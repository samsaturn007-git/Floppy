import Core
import SwiftUI

struct Connect: View {
  @EnvironmentObject var m: Model
  var body: some View {
    VStack(alignment: .leading, spacing: 15) {
      HStack {
        VStack(alignment: .leading, spacing: 5) {
          Text(m.plan.isEmpty ? "Connect a drive" : "Choose a destination").font(
            .system(size: 23, weight: .bold, design: .rounded))
          Text(
            m.plan.isEmpty
              ? "Use storage you already own." : "\(m.plan.count) selected · Review before copying"
          ).foregroundStyle(.secondary)
        }
        Spacer()
        Mascot(size: 55)
      }
      option(
        "externaldrive", "Choose a folder or disk",
        "Local, external or mounted network storage. Files stay readable in Finder. Use the cloud option for sync folders."
      ) { m.connect("folder") }
      option(
        "cloud", "Connect my cloud",
        "Choose an existing sync folder. Your provider can read files and controls quota, browser access and pricing. Originals stay here."
      ) { m.connect("sync") }
      option(
        "lock.shield", "Create a private vault",
        "Encrypt names and file contents. Copy-only preview with a separate recovery kit. Requires Floppy or its recovery tool."
      ) { m.panel = .create }
      option(
        "key", "Open an existing vault",
        "Choose the vault folder and use its recovery kit to browse or export."
      ) { m.connect("vault") }
      HStack {
        Button("Connect a server…", systemImage: "network") { m.panel = .network }
        Button("Direct Cloud…", systemImage: "cloud") { m.panel = .cloud }
        Spacer()
        Button("Cancel") { m.panel = nil }.keyboardShortcut(.cancelAction)
      }
    }.padding(20).frame(width: 550).background(FloppyStyle.canvas)
  }
  func option(_ icon: String, _ title: String, _ subtitle: String, _ action: @escaping () -> Void)
    -> some View
  {
    Button(action: action) {
      HStack(spacing: 15) {
        Tile(
          icon: icon,
          color: icon == "key"
            ? .orange
            : icon == "lock.shield"
              ? FloppyStyle.violet : icon == "cloud" ? FloppyStyle.blue : FloppyStyle.mint)
        VStack(alignment: .leading, spacing: 4) {
          Text(title).font(.headline)
          Text(subtitle).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        Spacer()
        Image(systemName: "chevron.right").foregroundStyle(.secondary)
      }.padding(12)
    }.buttonStyle(CardButton())
  }
}
struct CreateVault: View {
  @EnvironmentObject var m: Model
  @Local var root: URL?
  @Local var kitURL: URL?
  @Local var kit = Kit()
  @Local var answer = ""
  @Local var error = ""
  var body: some View {
    VStack(alignment: .leading, spacing: 15) {
      SheetBody {
        Text("Create a private vault").font(.title.bold())
        Text(
          "Anyone holding the kit can unlock this vault. Keep it on a separate, secure disk. Losing it means losing access. Use one Mac at a time."
        ).fixedSize(horizontal: false, vertical: true)
        Button("1. Choose Vault Location…") {
          let p = NSSavePanel()
          p.nameFieldStringValue = "Private Vault"
          p.prompt = "Choose"
          if p.runModal() == .OK {
            root = p.url
            kitURL = nil
            kit = Kit()
            answer = ""
          }
        }
        if let root {
          Text(root.path).foregroundStyle(.secondary)
          Button("2. Save Recovery Kit…") {
            let p = NSSavePanel()
            p.nameFieldStringValue = "Recovery.floppykit"
            if p.runModal() == .OK, let u = p.url {
              do {
                try check(
                  !u.within(root)
                    && u.parent.resolvingSymlinksInPath().path
                      != root.parent.resolvingSymlinksInPath().path
                    && !m.insideVault(u.parent), "Choose a separate folder away from the vault.")
                try kit.save(u)
                kitURL = u
                error = ""
              } catch { self.error = error.localizedDescription }
            }
          }
          if kitURL != nil {
            Text(
              "3. Open the kit in a text editor. Type the first six characters of the secret value.")
            SecureField("Six characters", text: $answer)
          }
        }
        if !error.isEmpty { Text(error).foregroundStyle(.orange) }
      }
      HStack {
        Button("Cancel") { m.panel = nil }.keyboardShortcut(.cancelAction)
        Spacer()
        Button("Create & Test") {
          guard let root, let kitURL else { return }
          do {
            let read = try Kit(file: kitURL)
            try check(
              answer == read.challenge && read.vault == kit.vault, "The challenge does not match.")
            let vault = try Vault.create(root, kit: read)
            let d = try Location(root, vault: true)
            m.session = vault
            m.unlocked = d.id
            m.entries = []
            try m.add(d)
            m.sample(d)
          } catch { self.error = error.localizedDescription }
        }.disabled(answer.count != 6 || kitURL == nil).keyboardShortcut(.defaultAction)
      }
    }.padding(26).frame(width: 470)
  }
}
struct Review: View {
  @EnvironmentObject var m: Model
  var drive: Location? { m.drives.first { $0.id == m.destination } }
  var sum: Int64 { m.plan.reduce(0) { $0 + $1.size } }
  var body: some View {
    VStack(alignment: .leading, spacing: 15) {
      SheetBody(spacing: 10) {
        PanelHeading(
          title: "Review copy",
          detail: "\(m.plan.count) \(m.plan.count == 1 ? "file" : "files") · \(bytes(sum)) · \(m.skipped) skipped",
          icon: "doc.on.doc.fill")
        List(m.plan) { f in
          HStack {
            Image(systemName: "doc.fill").foregroundStyle(FloppyStyle.link)
            Text(f.relative).lineLimit(1).truncationMode(.middle)
            Spacer()
            Text(bytes(f.size))
          }.help(f.url.path)
        }.frame(height: 110).clipShape(RoundedRectangle(cornerRadius: 12))
        HStack {
          Picker("Destination", selection: $m.destination) {
            if drive == nil { Text("Choose a destination").tag(nil as UUID?) }
            ForEach(m.drives) { d in Text(d.title).tag(Optional(d.id)) }
          }
          Button("Add…") { m.panel = .connect }
        }
        if let d = drive {
          Text(d.url.path).textSelection(.enabled).foregroundStyle(.secondary)
          if d.connected {
            let free = d.url.free
            if free >= 0 { Text(bytes(free) + " available at destination").font(.callout) }
          }
          Text(
            d.vault
              ? "Encrypted preview · file bytes, name and modification time only."
              : d.sync
                ? "Provider-readable · local staging only. Remote upload is unverified."
                : "Ordinary files · provider can read them. Occupied names are numbered.")
          Label("Keep originals · no space reclaimed", systemImage: "checkmark.shield.fill").bold()
            .padding(12).frame(maxWidth: .infinity, alignment: .leading).background(
              FloppyStyle.mint.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
          if !d.connected { Text("Reconnect this drive before copying.") }
        }
      }
      HStack {
        Button("Cancel") { m.panel = nil }.keyboardShortcut(.cancelAction)
        Spacer()
        if let d = drive {
          if d.vault && m.unlocked != d.id {
            Button("Unlock…") { m.unlock(d) }
          } else {
            Button("Copy & Verify") { m.transfer(d) }.keyboardShortcut(.defaultAction).disabled(
              m.plan.isEmpty || !d.connected || m.busy != nil)
          }
        }
      }
    }.padding(26).frame(width: 510)
  }
}

struct RestorePicker: View {
  @EnvironmentObject var m: Model
  @Local private var query = ""
  var copies: [Receipt] {
    m.receipts.filter {
      $0.kind != "Organize" && $0.kind != "Offline"
        && (query.isEmpty || $0.target.path.localizedCaseInsensitiveContains(query)
          || $0.source.name.localizedCaseInsensitiveContains(query))
    }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      PanelHeading(
        title: "Restore files",
        detail: "Choose a verified copy or browse a drive. Unlock a vault to export its files.",
        icon: "arrow.counterclockwise", color: FloppyStyle.mint)
      if !m.receipts.isEmpty || !m.drives.isEmpty {
        TextField("Search copies and drives", text: $query).textFieldStyle(.roundedBorder)
        List {
          let locations = m.drives.filter {
            query.isEmpty || $0.title.localizedCaseInsensitiveContains(query)
          }
          if !locations.isEmpty {
            Section("Locations") {
              ForEach(locations) { drive in
                Button {
                  m.panel = nil
                  m.route = .drive(drive.id)
                } label: {
                  HStack {
                    Label(drive.title, systemImage: drive.vault ? "lock.shield" : "externaldrive")
                    Spacer()
                    Image(systemName: "chevron.right")
                  }.contentShape(Rectangle()).padding(.vertical, 6)
                }.buttonStyle(.plain)
              }
            }
          }
          Section("File receipts") {
            let matches = copies
            if matches.isEmpty {
              Text(query.isEmpty ? "No copies to restore yet." : "No matching copies.")
                .foregroundStyle(.secondary)
            }
            ForEach(matches) { receipt in
              HStack {
                ReceiptLine(r: receipt)
                Button("Restore To…") { if m.restore(receipt) { m.panel = nil } }.disabled(
                  m.busy != nil)
              }.help(receipt.target.path)
            }
          }
        }.frame(height: 280).clipShape(RoundedRectangle(cornerRadius: 12))
      } else {
        Text(
          "No drives connected yet. Connect the folder, disk or vault that contains your backup."
        )
        .frame(maxWidth: .infinity, alignment: .leading).padding().card()
      }
      HStack {
        Button("Cancel") { m.panel = nil }.keyboardShortcut(.cancelAction)
        Spacer()
        Button("Connect Drive…") { m.panel = .connect }.buttonStyle(.borderedProminent)
      }
    }.padding(26).frame(width: 530)
  }
}
