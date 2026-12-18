import Core
import SwiftUI

struct Connect: View {
  var restoring = false
  private var back: Panel? {
    if restoring { return m.drives.isEmpty && m.receipts.isEmpty ? nil : .restore }
    return m.plan.isEmpty || m.drives.isEmpty ? nil : .review
  }
  @EnvironmentObject var m: Model
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      VStack(alignment: .leading, spacing: 5) {
        Text(
          restoring
            ? "Where is your backup?"
            : m.plan.isEmpty ? "Connect a drive" : "Where should the copy go?"
        )
        .font(.title.weight(.semibold))
        Text(
          restoring
            ? "Choose the folder, drive or vault that contains your files."
            : m.plan.isEmpty
              ? "Choose where you want to store files."
              : "\(m.plan.count) selected · You’ll review the copy before it starts."
        )
        .foregroundStyle(FloppyStyle.muted)
      }
      VStack(spacing: 0) {
        if !restoring && m.plan.isEmpty {
          option(
            "externaldrive.badge.icloud", FloppyStyle.jade, "Cloud Drive in Finder",
            "Bring Google Drive, Dropbox, OneDrive, Box, Nextcloud and WebDAV together."
          ) {
            m.panel = nil
            m.route = .page(.cloudDrive)
          }
          Divider().padding(.leading, 60)
        }
        option(
          "externaldrive.fill", FloppyStyle.jade, "Folder or disk",
          "Pick a folder on this Mac, a USB drive or a mounted server. For synced folders, choose Cloud folder below."
        ) {
          m.connect("folder")
        }
        Divider().padding(.leading, 60)
        option(
          "cloud.fill", FloppyStyle.slate, "Cloud folder",
          "Select a folder that already syncs. Your provider can read the files and sets storage limits and fees."
        ) {
          m.connect("sync")
        }
        Divider().padding(.leading, 60)
        if !restoring {
          option(
            "lock.shield.fill", FloppyStyle.jade, "Create a private vault",
            "Encrypt names and files. Keep your originals and save the recovery kit separately. Requires Floppy or its recovery tool."
          ) {
            m.panel = .create
          }
          Divider().padding(.leading, 60)
        }
        option(
          "key.fill", FloppyStyle.amber, "Open an existing vault",
          "Choose its folder, then use the recovery kit to unlock your files."
        ) {
          m.connect("vault")
        }
      }.padding(4).card()
      HStack {
        Button("Connect a Server…", systemImage: "network") {
          m.panel = restoring ? .restoreNetwork : .network
        }
        Button("Direct Cloud…", systemImage: "cloud") {
          m.panel = restoring ? .restoreCloud : .cloud
        }
        Spacer()
        if let back {
          Button("Back", systemImage: "chevron.left") { m.panel = back }.keyboardShortcut(
            .cancelAction)
        } else {
          Button("Cancel") { m.panel = nil }.keyboardShortcut(.cancelAction)
        }
      }
    }.padding(22).frame(width: 550).background(FloppyStyle.canvas)
  }

  func option(
    _ icon: String, _ color: Color, _ title: String, _ subtitle: String,
    _ action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      HStack(spacing: 14) {
        Tile(icon: icon, color: color, size: 34)
        VStack(alignment: .leading, spacing: 4) {
          Text(title).font(.headline)
          Text(subtitle).foregroundStyle(FloppyStyle.muted).fixedSize(
            horizontal: false, vertical: true)
        }
        Spacer(minLength: 0)
        Image(systemName: "chevron.right").foregroundStyle(.secondary)
      }.padding(.horizontal, 14).padding(.vertical, 11)
    }.buttonStyle(RowButton())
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
        PanelHeading(
          title: "Create a private vault",
          detail:
            "Anyone with the recovery kit can open this vault. Save it on a separate, secure disk. If you lose it, you lose access. Use one Mac at a time.",
          icon: "lock.shield.fill")
        Button("1. Choose Vault Location…", systemImage: "folder") {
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
          Text(root.path).foregroundStyle(FloppyStyle.muted).textSelection(.enabled)
          Button("2. Save Recovery Kit…", systemImage: "key") {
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
          if let kitURL {
            Text(kitURL.path).foregroundStyle(FloppyStyle.muted).textSelection(.enabled)
            Text(
              "3. Open the kit in a text editor. Type the first six characters of the secret value."
            )
            SecureField("Six characters", text: $answer)
          }
        }
        if !error.isEmpty { Text(error).foregroundStyle(.orange) }
      }
      HStack {
        Button("Back", systemImage: "chevron.left") { m.panel = .connect }.keyboardShortcut(
          .cancelAction)
        Spacer()
        Button("Create Vault", systemImage: "checkmark.shield") {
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
          } catch { self.error = error.localizedDescription }
        }.glassAction(primary: true).disabled(answer.count != 6 || kitURL == nil).keyboardShortcut(
          .defaultAction)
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
          detail:
            "\(m.plan.count) \(m.plan.count == 1 ? "file" : "files") · \(bytes(sum)) · \(m.skipped) skipped",
          icon: "doc.on.doc.fill")
        List(m.plan) { f in
          HStack {
            FileGlyph(category: f.category)
            Text(f.relative).lineLimit(1).truncationMode(.middle)
            Spacer()
            Text(bytes(f.size))
          }.help(f.url.path)
        }.frame(height: 110).listSurface()
        HStack {
          Picker("Destination", selection: $m.destination) {
            if drive == nil { Text("Choose a destination").tag(nil as UUID?) }
            ForEach(m.drives) { d in Label(d.title, systemImage: d.symbol).tag(Optional(d.id)) }
          }
          Button("Add…", systemImage: "plus") { m.panel = .connect }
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
                ? "Your provider can read the files. Check its app to confirm the upload."
                : "Files stay readable. Floppy adds a number if the name is taken.")
          Label(
            "Your originals stay in place. Copying won’t free up space.",
            systemImage: "checkmark.shield.fill"
          ).bold()
            .padding(12).frame(maxWidth: .infinity, alignment: .leading).background(
              FloppyStyle.jade.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
          if !d.connected { Text("Reconnect this drive before copying.") }
        }
      }
      HStack {
        Button("Cancel") { m.panel = nil }.keyboardShortcut(.cancelAction)
        Spacer()
        if let d = drive, d.vault && m.unlocked != d.id {
          Button("Unlock…", systemImage: "lock.open") { m.unlock(d) }
            .glassAction(primary: true).disabled(!d.connected || m.busy != nil)
        } else {
          Button("Copy & Verify", systemImage: "doc.on.doc") {
            if let drive { m.transfer(drive) }
          }.glassAction(primary: true).keyboardShortcut(.defaultAction)
            .disabled(m.plan.isEmpty || drive?.connected != true || m.busy != nil)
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
        icon: "clock.arrow.circlepath", color: FloppyStyle.jade)
      PanelSearch(prompt: "Search copies and drives", query: $query)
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
                  Image(systemName: drive.symbol).foregroundStyle(FloppyStyle.jade).frame(width: 22)
                  MatchHighlight(drive.title, query: query).lineLimit(1).truncationMode(.middle)
                  Spacer()
                  Image(systemName: "chevron.right")
                }.contentShape(Rectangle()).padding(.vertical, 6)
              }.buttonStyle(RowButton()).help(drive.title)
            }
          }
        }
        Section("Saved copies") {
          let matches = copies
          if matches.isEmpty {
            Text(query.isEmpty ? "No copies to restore yet." : "No matching copies.")
              .foregroundStyle(.secondary)
          }
          ForEach(matches) { receipt in
            HStack {
              ReceiptLine(r: receipt, query: query)
              Button("Restore To…", systemImage: "clock.arrow.circlepath") {
                if m.restore(receipt) { m.panel = nil }
              }.disabled(
                m.busy != nil)
            }.help(receipt.target.path)
          }
        }
      }.frame(height: 256).listSurface()
      HStack {
        Button("Cancel") { m.panel = nil }.keyboardShortcut(.cancelAction)
        Spacer()
        Button("Connect a Drive…", systemImage: "externaldrive.badge.plus") {
          m.panel = .restoreSource
        }
        .glassAction(primary: true)
      }
    }.padding(26).frame(width: 530)
  }
}
