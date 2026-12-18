import Core
import SwiftUI

struct DriveView: View {
  @EnvironmentObject var m: Model
  let d: Location
  @Local var inspect: Item?
  var visible: [Entry] {
    m.entries.filter {
      $0.deleted == nil && (m.query.isEmpty || $0.path.localizedCaseInsensitiveContains(m.query))
    }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack(spacing: 12) {
        Tile(icon: d.vault ? "lock.shield" : d.sync ? "cloud" : "externaldrive", color: .blue)
        VStack(alignment: .leading, spacing: 4) {
          Text(d.mode).bold()
          Text(d.url.path).lineLimit(2).foregroundStyle(.secondary).textSelection(.enabled)
        }
        Spacer()
        Menu("Manage") {
          Button("Show in Finder") { reveal(d.url) }
          Button(d.favorite == true ? "Remove from Favorites" : "Add to Favorites") {
            var updated = d
            updated.favorite = d.favorite != true
            do {
              try m.journal?.save(updated)
              try m.reload()
            } catch { m.alert = error.localizedDescription }
          }
          if d.vault { KeyControls(drive: d) }
          if !d.vault && !d.sync { Button("Pin Folder Offline…") { m.pinFolder(d) } }
          Button("Rename Location…") { m.rename(d) }
          Button("Disconnect") { m.disconnect(d) }
        }
      }.padding(16).card()
      if !d.connected {
        ContentUnavailableView(
          "Reconnect the original drive", systemImage: "externaldrive.badge.exclamationmark",
          description: Text("The folder is missing or its identity changed. Reconnect and refresh.")
        )
      } else if d.vault && m.unlocked != d.id {
        Spacer()
        VStack(spacing: 12) {
          Tile(icon: "lock.fill", color: .purple, size: 60)
          Text("Vault locked").font(.title2.bold())
          Text("Use your recovery kit to open this vault.").foregroundStyle(.secondary)
          KeyControls(drive: d)
          Button("Unlock Vault…") { m.unlock(d) }.buttonStyle(.borderedProminent)
        }.frame(maxWidth: .infinity)
        Spacer()
      } else {
        ActionRows {
          Button("Copy Files…") { m.prepare(choose("Review", files: true, multiple: true)) }
            .buttonStyle(.borderedProminent)
          Button("Test Recovery") { m.sample(d) }
          if d.vault, let vault = m.session {
            Button("Verify All") {
              let items = m.entries.filter { $0.deleted == nil }
              m.run("Checking vault") { c, _ in
                for item in items { try vault.verify(item, progress: c.tick) }
                return "Verified \(items.count) active versions"
              }
            }
          }
          if d.vault {
            Button("Export All…") { m.export(m.entries.filter { $0.deleted == nil }) }.disabled(
              !m.entries.contains { $0.deleted == nil })
            Button("Lock") { m.lock() }
          } else {
            Text("\(m.listing.count) \(m.listing.count == 1 ? "file" : "files") · \(m.skipped) skipped")
              .foregroundStyle(.secondary)
          }
        }.disabled(m.busy != nil)
        if d.vault {
          Text("Copy-only preview · Export creates readable files. Keep your originals.")
            .foregroundStyle(.secondary)
          List(visible) { e in VaultRow(e: e) }
        } else {
          Text(
            d.sync
              ? "Local staging only. Check upload and offline status in your provider’s app."
              : "Regular files only. Quick Look and opening a file may download its contents."
          ).foregroundStyle(.secondary)
          List(m.listing.filter { m.query.isEmpty || $0.matches(m.query) }) { f in
            FileActions {
              HStack {
                Image(systemName: "doc")
                VStack(alignment: .leading) {
                  Text(f.relative).lineLimit(1).truncationMode(.middle).help(f.relative)
                  Text(bytes(f.size)).foregroundStyle(.secondary)
                }
              }
            } actions: {
              Button("Inspect") { inspect = f }
              Button("Keep Offline") { m.keep(f, d) }
              Button("Restore…") { m.restoreFile(f) }
              Button("Reveal") { reveal(f.url) }
            }.padding(.vertical, 4)
          }
        }
      }
    }.padding(22).sheet(item: $inspect) { f in Inspector(f: f) }
  }
}
extension Model {
  func rename(_ drive: Location) {
    let a = NSAlert()
    a.messageText = "Rename this location in Floppy"
    let input = NSTextField(string: drive.title)
    input.frame = NSRect(x: 0, y: 0, width: 280, height: 24)
    a.accessoryView = input
    a.addButton(withTitle: "Rename")
    a.addButton(withTitle: "Cancel")
    guard a.runModal() == .alertFirstButtonReturn,
      !input.stringValue.trimmingCharacters(in: .whitespaces).isEmpty
    else { return }
    do {
      var d = drive
      d.title = input.stringValue
      try journal?.save(d)
      try reload()
    } catch { alert = error.localizedDescription }
  }
  func restoreFile(_ f: Item) {
    guard let url = choose("Restore Here").first else { return }
    let hash = receipts.first { $0.target.path == f.url.path }?.hash
    run("Restoring") { c, db in
      let result = try copyVerified(
        f.url, to: url.child(f.name), stamp: f.stamp, kind: "Restore", expected: hash,
        progress: c.tick)
      try db.save(result)
      return "Verified restore · \(result.target.name)"
    }
  }
  func export(_ list: [Entry]) {
    guard let vault = session, let dir = choose("Export Here").first, !list.isEmpty,
      confirm(
        "Export \(list.count) readable files?",
        "Anyone with access to \(dir.path) can read these copies. Batch exports save a checkpoint and checksums with filenames here. Existing names are preserved.",
        "Export")
    else { return }
    let id = unlocked
    run("Exporting vault") { c, _ in
      if list.count == 1 {
        try vault.export(list[0], to: dir, progress: c.tick)
      } else {
        _ = try vault.exportBatch(list, to: dir, progress: c.tick)
      }
      return "Verified \(list.count) plaintext exports"
    } done: {
      if self.unlocked == id { reveal(dir) }
    }
  }
  func change(_ e: Entry, purge: Bool = false) {
    guard let v = session, idle else { return }
    if purge
      && !confirm(
        "Permanently purge this version?", "This cannot be undone. Keep a verified backup.",
        "Purge", destructive: true)
    {
      return
    }
    if !purge && e.deleted == nil
      && !confirm(
        "Move to Recently Deleted?",
        "This affects all Macs using this vault. The encrypted file continues to use space until purged.",
        "Move to Recently Deleted")
    {
      return
    }
    do {
      if purge { try v.purge(e) } else { try v.setDeleted(e, e.deleted == nil) }
      entries = v.entries
    } catch { alert = error.localizedDescription }
  }
}
private struct FileActions<Details: View, Actions: View>: View {
  @ViewBuilder var details: Details
  @ViewBuilder var actions: Actions

  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack {
        details.frame(minWidth: 200, alignment: .leading)
        Spacer()
        actions
      }
      VStack(alignment: .leading, spacing: 8) {
        details
        ActionRows { actions }
      }
    }.frame(maxWidth: .infinity, alignment: .leading)
      .accessibilityElement(children: .contain)
  }
}

struct VaultRow: View {
  @EnvironmentObject var m: Model
  let e: Entry
  @Local var preview = false
  var body: some View {
    FileActions {
      HStack {
        Image(systemName: "lock.doc")
        VStack(alignment: .leading, spacing: 3) {
          Text(e.path).lineLimit(2).truncationMode(.middle).help(e.path)
          Text(bytes(e.size) + " · " + e.created.formatted()).foregroundStyle(.secondary)
          if let date = e.deadline {
            Text("30-day mark · " + date.formatted() + " · manual purge").font(.caption)
          }
        }
      }
    } actions: {
      if e.deleted == nil {
        Button("Finder…") { m.mountStream(e) }.disabled(m.stream != nil)
          .help("Mount this version read-only for 15 minutes")
      }
      if VaultPreview.supported(e) { Button("Preview") { preview = true } }
      Button("Export…") { m.export([e]) }
      if e.deleted != nil {
        Button("Restore") { m.change(e) }
        Button("Purge…", role: .destructive) { m.change(e, purge: true) }
      } else {
        Button("Delete…") { m.change(e) }
      }
    }.padding(.vertical, 5).disabled(m.busy != nil).sheet(isPresented: $preview) {
      VaultPreview(entry: e)
    }
  }
}
struct Deleted: View {
  @EnvironmentObject var m: Model
  var body: some View {
    List {
      Section {
        PanelHeading(
          title: "Vault versions",
          detail:
            "The 30-day mark is a reminder. Versions stay in the vault until you purge them manually.",
          icon: "lock.shield", color: FloppyStyle.violet
        ).padding(.vertical, 8)
        if m.session == nil {
          Text("Unlock a vault in Locations to review deleted versions.").foregroundStyle(
            .secondary)
        } else if !m.entries.contains(where: { $0.deleted != nil }) {
          Text("No deleted versions in this vault.")
        }
        ForEach(
          m.entries.filter {
            $0.deleted != nil
              && (m.query.isEmpty || $0.path.localizedCaseInsensitiveContains(m.query))
          }
        ) { e in VaultRow(e: e) }
      }
      Section {
        PanelHeading(
          title: "Mac Trash history",
          detail:
            "Finder controls retention. These receipts can outlast the contents of Trash. Restore uses the verified destination.",
          icon: "trash", color: .orange
        ).padding(.vertical, 8)
        ForEach(
          m.receipts.filter {
            $0.trash != nil && $0.restored == nil
              && (m.query.isEmpty || $0.source.name.localizedCaseInsensitiveContains(m.query))
          }
        ) { r in
          HStack {
            ReceiptLine(r: r)
            Button("Restore") { m.restore(r, original: true) }
          }
        }
      }
    }
  }
}
struct History: View {
  @EnvironmentObject var m: Model
  var body: some View {
    if m.receipts.isEmpty && m.pending.isEmpty && m.interrupted.isEmpty {
      StartPanel(
        title: "No file receipts yet",
        detail:
          "Verified copies, restores and moves will appear here. Vault history stays inside the unlocked vault.",
        icon: "clock.arrow.circlepath", color: FloppyStyle.mint
      ) {
        Button("Choose Files…") { m.prepare(choose("Review", files: true, multiple: true)) }
          .buttonStyle(.borderedProminent).disabled(m.busy != nil)
      }
    } else {
      List {
        ForEach(m.interrupted) { job in
          VStack(alignment: .leading) {
            Text("Interrupted move · " + job.source.name).bold()
            Text(job.target.path)
            Button("Reconcile") {
              m.run("Checking move") { _, db in
                try job.reconcile(db)
                return "Checked both locations"
              }
            }
          }
        }
        if !m.pending.isEmpty {
          HStack {
            Text("\(m.pending.count) unfinished copies").font(.headline)
            Spacer()
            Button("Resume All") { m.resumeJobs(m.pending.filter { $0.relative != nil }) }.disabled(
              m.busy != nil)
          }
        }
        ForEach(m.pending) { p in
          VStack(alignment: .leading) {
            Label(p.source.name, systemImage: "exclamationmark.triangle").bold()
            Text(p.message).foregroundStyle(.secondary)
            Text(p.target.path).textSelection(.enabled)
            Text("\(bytes(p.copied ?? 0)) of \(bytes(p.stamp.size)) saved").foregroundStyle(
              .secondary)
            ActionRows {
              if p.relative != nil { Button("Resume") { m.resumeJobs([p]) } }
              if p.stage.exists { Button("Reveal Partial") { reveal(p.stage) } }
              Button("Review Again") {
                do {
                  m.review([
                    try Item(
                      p.source,
                      relative: p.target.pathComponents.dropFirst(p.drive.url.pathComponents.count)
                        .joined(separator: "/"))
                  ])
                  m.destination = m.drives.contains(p.drive) ? p.drive.id : m.drives.first?.id
                } catch { m.alert = error.localizedDescription }
              }
              Button("Forget…") { m.discardJob(p) }
            }.disabled(m.busy != nil)
          }.padding(10)
        }
        ForEach(
          m.receipts.filter {
            m.query.isEmpty || $0.source.path.localizedCaseInsensitiveContains(m.query)
              || $0.target.path.localizedCaseInsensitiveContains(m.query)
          }
        ) { r in
          DisclosureGroup {
            ReceiptDetails(r: r)
          } label: {
            ReceiptLine(r: r)
          }.padding(6)
        }
      }
    }
  }
}
struct ReceiptDetails: View {
  @EnvironmentObject var m: Model
  let r: Receipt
  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("From  " + r.source.path)
      Text("To  " + r.target.path)
      Text("SHA-256  " + r.hash).font(.system(.caption, design: .monospaced))
      if r.releaseRequested != nil {
        Text(
          "Interrupted cleanup · check Finder and Trash. Restore the verified copy if the original is missing."
        ).foregroundStyle(.orange)
      }
      if let before = r.availableBefore, let after = r.availableAfter, before >= 0, after >= 0 {
        Text(
          "Available before " + bytes(before) + " · after " + bytes(after)
            + " · other activity may affect these readings"
        ).foregroundStyle(.secondary)
      }
      if let u = r.restored { Text("Recovered to " + u.path) }
      if r.kind == "Copy", let d = r.location, !d.sync, m.drives.contains(where: { $0.id == d.id })
      {
        HStack {
          if let alias = r.alias {
            if r.aliasResolves {
              Button("Reveal Alias") { reveal(alias) }
              Text(alias.path).lineLimit(1).truncationMode(.middle)
            } else {
              Label(
                "Alias unavailable · reconnect or restore", systemImage: "exclamationmark.triangle")
            }
          }
          if r.alias == nil || !r.aliasResolves {
            Button(r.alias == nil ? "Create Finder Alias…" : "Repair with New Alias…") {
              guard let folder = choose("Save Finder Alias").first,
                confirm(
                  "Point to the verified copy?",
                  "The alias opens the copy on the connected drive. It needs that drive to be available. Existing files and aliases stay in place.",
                  "Create Alias")
              else { return }
              m.run("Checking alias target") { c, db in
                var updated = r
                try updated.makeAlias(in: folder, progress: c.tick)
                try db.save(updated)
                return "Alias created and checked in Finder"
              }
            }
          }
        }.disabled(m.busy != nil)
      }
      ActionRows {
        Button("Reveal") { reveal(r.target) }
        Button("Recheck") {
          m.run("Verifying copy") { c, _ in
            let version = try Stamp(r.target)
            try check(
              try digest(r.target, progress: c.tick) == r.hash && version.matches(r.target),
              "File differs from this receipt. Keep all versions.")
            return "Contents match the recorded digest"
          }
        }
        if r.kind == "Offline" {
          Button("Remove Download…") { m.removePin(r) }
        } else if r.kind == "Organize" {
          if r.restored == nil { Button("Undo Move") { m.undo(r) } }
        } else {
          Button("Restore To…") { m.restore(r) }
          Button("Restore Original") { m.restore(r, original: true) }
          if r.releasable, r.releaseRequested == nil, let d = r.location,
            m.drives.contains(where: { $0.id == d.id && !$0.sync })
          {
            if UserDefaults.standard.bool(forKey: "tested-" + d.identity) {
              Button("Trash Original…", role: .destructive) { m.release(r) }
            } else {
              Button("Test Recovery First") { m.sample(d) }
            }
          }
        }
      }.disabled(m.busy != nil)
    }.textSelection(.enabled).padding(10)
  }
}
