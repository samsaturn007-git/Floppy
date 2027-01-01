import Core
import SwiftUI

struct DriveView: View {
  @EnvironmentObject var m: Model
  let d: Location
  @Local var inspect: Item?
  @Local private var options = StorageOptions()
  var visible: [Entry] {
    m.entries.filter {
      $0.deleted == nil && (m.query.isEmpty || $0.path.localizedCaseInsensitiveContains(m.query))
    }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      if d.connected && (!d.vault || m.unlocked == d.id) {
        WorkspaceBanner(
          identity: .location(d), title: d.title)
      }
      HStack(spacing: 12) {
        Label(d.url.path, systemImage: d.symbol).lineLimit(1).truncationMode(.middle)
          .foregroundStyle(FloppyStyle.muted).textSelection(.enabled).help(d.url.path)
        Spacer()
        Menu("Manage", systemImage: "ellipsis.circle") {
          Button("Show in Finder", systemImage: "folder") { reveal(d.url) }.disabled(!d.connected)
          Button(
            d.favorite == true ? "Remove from Favorites" : "Add to Favorites",
            systemImage: d.favorite == true ? "star.slash" : "star"
          ) {
            var updated = d
            updated.favorite = d.favorite != true
            do {
              try m.journal?.save(updated)
              try m.reload()
            } catch { m.alert = error.localizedDescription }
          }
          if d.vault && d.connected { KeyControls(drive: d) }
          if d.connected && !d.vault && !d.sync {
            Button("Pin Folder Offline…", systemImage: "pin") { m.pinFolder(d) }
          }
          Button("Rename Location…", systemImage: "pencil") { m.rename(d) }
          Button("Disconnect", systemImage: "eject") { m.disconnect(d) }
        }
      }.padding(.horizontal, 4)
      if !d.connected {
        StartPanel(
          title: "Reconnect this location",
          detail:
            "Floppy can’t find the original folder. Reconnect the drive or open your cloud app, then try again.",
          identity: .location(d, icon: "externaldrive.badge.exclamationmark")
        ) {
          Button("Try Again", systemImage: "arrow.clockwise") { m.refresh() }.buttonStyle(
            WorkspaceAction())
        }
      } else if d.vault && m.unlocked != d.id {
        StartPanel(
          title: "Vault locked", detail: "Unlock this vault to see its files and restore a copy.",
          identity: .location(d, icon: "lock.fill")
        ) {
          KeyControls(drive: d)
          Button("Unlock with Recovery Kit…", systemImage: "key") { m.unlock(d) }
            .buttonStyle(WorkspaceAction()).controlSize(.large).disabled(m.busy != nil)
        }
      } else {
        ActionRows {
          Button("Copy Files…", systemImage: "doc.on.doc") {
            m.prepare(choose("Review Copy", files: true, multiple: true))
          }
          .buttonStyle(WorkspaceAction())
          if d.vault, let vault = m.session {
            Button("Verify All", systemImage: "checkmark.circle") {
              let items = m.entries.filter { $0.deleted == nil }
              m.run("Checking vault") { c, _ in
                for item in items { try vault.verify(item, progress: c.tick) }
                return "Verified \(items.count) active versions"
              }
            }
          }
          if d.vault {
            Button("Export All…", systemImage: "square.and.arrow.up") {
              m.export(m.entries.filter { $0.deleted == nil })
            }.disabled(
              !m.entries.contains { $0.deleted == nil })
            Button("Lock", systemImage: "lock") { m.lock() }
          } else {
            if m.readingLocation {
              ProgressView().controlSize(.small)
              Text("Reading folder…").foregroundStyle(FloppyStyle.muted)
            } else if m.listingError == nil {
              Text(
                "\(m.listing.count) \(m.listing.count == 1 ? "file" : "files") · \(m.listingSkipped) skipped"
              )
              .foregroundStyle(FloppyStyle.muted)
            }
          }
        }.disabled(m.busy != nil)
        if d.vault {
          Label("Export saves a readable copy outside the vault. Keep your originals.",
                systemImage: "lock.open")
            .font(.callout).foregroundStyle(FloppyStyle.muted)
          if m.entries.contains(where: { $0.deleted == nil }) { controls }
          let sections = options.sections(visible)
          List {
            ForEach(sections) { section in
              Section {
                ForEach(section.rows) { e in VaultRow(e: e) }
              } header: {
                if !section.id.isEmpty { Text(section.id) }
              }
            }
          }.listSurface().overlay {
            if sections.allSatisfy({ $0.rows.isEmpty }) { emptyFiles }
          }
        } else {
          Label(
            d.sync
              ? "This shows the local folder. Check your cloud app to see which files have uploaded."
              : "Regular files only. Quick Look and opening a file may download its contents.",
            systemImage: d.sync ? "cloud" : "info.circle"
          ).font(.callout).foregroundStyle(FloppyStyle.muted)
          if !m.listing.isEmpty { controls }
          let query = FileQuery(m.query)
          let sections = options.sections(
            m.query.isEmpty ? m.listing : m.listing.filter(query.matches))
          List {
            ForEach(sections) { section in
              Section {
                ForEach(section.rows) { f in driveFile(f) }
              } header: {
                if !section.id.isEmpty { Text(section.id) }
              }
            }
          }.listSurface().overlay {
            if sections.allSatisfy({ $0.rows.isEmpty }) && !m.readingLocation { emptyFiles }
          }
        }
      }
    }.padding(22).sheet(item: $inspect) { f in Inspector(f: f).sheetStyle() }
  }

  private var controls: some View {
    ListOptions(filter: $options.filter, order: $options.order, grouping: $options.grouping)
      .help(
        d.vault
          ? "Dates use the time each version was saved." : "Dates use the last modification time.")
  }

  private func driveFile(_ f: Item) -> some View {
    FileActions {
      HStack {
        FileGlyph(category: f.category)
        VStack(alignment: .leading) {
          MatchHighlight(f.relative, query: m.query).lineLimit(1).truncationMode(.middle)
            .help(f.relative)
          Text(bytes(f.size)).foregroundStyle(.secondary)
        }
      }
    } actions: {
      Button("Inspect", systemImage: "info.circle") { inspect = f }
      Button("Keep Offline", systemImage: "arrow.down.circle") { m.keep(f, d) }
        .disabled(m.busy != nil)
      Button("Restore…", systemImage: "clock.arrow.circlepath") { m.restoreFile(f) }
        .disabled(m.busy != nil)
      Button("Show in Finder", systemImage: "folder") { reveal(f.url) }
        .labelStyle(.iconOnly).help("Show in Finder")
    }.padding(.vertical, 4)
  }

  @ViewBuilder private var emptyFiles: some View {
    if let error = m.listingError, !d.vault {
      VStack(spacing: 8) {
        Label("Couldn’t read this folder", systemImage: "exclamationmark.triangle").font(.headline)
        Text(error).foregroundStyle(FloppyStyle.muted).lineLimit(2).help(error)
        Button("Try Again", systemImage: "arrow.clockwise") { m.browse(d.id) }
      }.padding()
    } else if options.filter != .all {
      Button("Show All Files") {
        options.filter = .all
        m.query = ""
      }
    } else if !m.query.isEmpty {
      NoMatches(items: "files", query: $m.query)
    } else {
      VStack(spacing: 8) {
        Tile(icon: d.symbol, color: FloppyStyle.jade, size: 36)
        Text(d.vault ? "No files in this vault" : "No supported files here").font(.headline)
        Text("Choose Copy Files or drop files here to add a copy.")
          .foregroundStyle(FloppyStyle.muted)
      }.padding().multilineTextAlignment(.center)
    }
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
        Tile(icon: "lock.doc.fill", color: FloppyStyle.jade, size: 32)
        VStack(alignment: .leading, spacing: 3) {
          MatchHighlight(e.path, query: m.query).fontWeight(.medium).lineLimit(2).truncationMode(.middle).help(e.path)
          Text(bytes(e.size) + " · " + e.created.formatted()).font(.callout).foregroundStyle(FloppyStyle.muted)
          if let date = e.deadline {
            Text("30-day mark · " + date.formatted() + " · Manual deletion only").font(.caption)
          }
        }
      }
    } actions: {
      if e.deleted == nil {
        Button("Finder…", systemImage: "folder") { m.mountStream(e) }.disabled(m.stream != nil)
          .help("Mount this version read-only for 15 minutes")
      }
      if VaultPreview.supported(e) { Button("Preview", systemImage: "eye") { preview = true } }
      Button("Export…", systemImage: "square.and.arrow.up") { m.export([e]) }
      if e.deleted != nil {
        Button("Restore", systemImage: "arrow.uturn.backward") { m.change(e) }
        Button("Delete Forever…", systemImage: "trash.slash", role: .destructive) {
          m.change(e, purge: true)
        }.foregroundStyle(Color(light: 0xA62634, dark: 0xFF9397))
      } else {
        Button("Delete…", systemImage: "trash", role: .destructive) { m.change(e) }
      }
    }.padding(.vertical, 5).disabled(m.busy != nil).sheet(isPresented: $preview) {
      VaultPreview(entry: e).sheetStyle()
    }
  }
}
private struct TrashActions: View {
  @EnvironmentObject var m: Model

  var body: some View {
    Button("Show Trash", systemImage: "folder") {
      Task {
        if !(await finder(.show)) {
          m.alert = "Open Trash from the Dock or allow Finder access in Privacy & Security → Automation."
        }
      }
    }.disabled(m.emptyingTrash)
    Button(m.emptyingTrash ? "Emptying…" : "Empty Trash…", systemImage: "trash", role: .destructive) {
      requestEmpty()
    }.disabled(m.busy != nil || m.emptyingTrash)
  }

  private enum Action: String, Sendable {
    case show = "tell application id \"com.apple.finder\" to open trash"
    case empty = "tell application id \"com.apple.finder\" to empty trash"
  }

  // Finder shows the combined Trash for connected volumes and owns all
  // removal and permission prompts. Neither command accepts path input.
  private func finder(_ action: Action) async -> Bool {
    await Task.detached {
      let process = Process()
      process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
      process.arguments = ["-e", action.rawValue]
      process.standardOutput = FileHandle.nullDevice
      process.standardError = FileHandle.nullDevice
      do { try process.run() } catch { return false }
      process.waitUntilExit()
      return process.terminationStatus == 0
    }.value
  }

  private func requestEmpty() {
    guard m.idle else { return }
    let alert = NSAlert()
    alert.alertStyle = .critical
    alert.messageText = "Permanently empty the entire Mac Trash?"
    alert.informativeText = "Finder will delete everything in your Trash, including files from other apps and connected disks. This applies even to items hidden by a filter. You won’t be able to use Put Back. Vault versions stay in Floppy."
    alert.addButton(withTitle: "Cancel")
    alert.addButton(withTitle: "Empty Trash Permanently").hasDestructiveAction = true
    guard alert.runModal() == .alertSecondButtonReturn, m.idle else { return }
    m.emptyingTrash = true
    Task {
      let success = await finder(.empty)
      m.emptyingTrash = false
      m.refresh()
      if success {
        m.notice = "Finder finished emptying Trash."
        m.stopStorage()
        m.measureStorage()
      } else {
        m.alert = "Finder couldn’t confirm completion. Check Trash in the Dock and Finder access in Privacy & Security → Automation."
      }
    }
  }
}

struct Deleted: View {
  @EnvironmentObject var m: Model
  var body: some View {
    if m.trashRecords.isEmpty && m.session == nil
      && !m.receipts.contains(where: { $0.trash != nil && $0.restored == nil })
    {
      StartPanel(
        title: "No deleted files to show",
        detail:
          "Files sent to the Mac Trash through Floppy appear here. To see deleted vault files, open the vault in Locations and unlock it.",
        identity: .page(.deleted)
      ) {
        TrashActions()
        Button("Restore Files…", systemImage: "clock.arrow.circlepath") { m.panel = .restore }
          .buttonStyle(WorkspaceAction()).disabled(m.busy != nil)
      }
    } else {
      deletedFiles
    }
  }
  private var deletedFiles: some View {
    let removed = m.trashRecords.filter {
      m.query.isEmpty || $0.title.localizedCaseInsensitiveContains(m.query)
        || $0.original.path.localizedCaseInsensitiveContains(m.query)
    }
    let versions = m.entries.filter {
      $0.deleted != nil && (m.query.isEmpty || $0.path.localizedCaseInsensitiveContains(m.query))
    }
    let trash = m.receipts.filter {
      $0.trash != nil && $0.restored == nil
        && (m.query.isEmpty || $0.source.name.localizedCaseInsensitiveContains(m.query)
          || $0.target.name.localizedCaseInsensitiveContains(m.query))
    }
    return WorkspacePage {
      let count = removed.count + versions.count + trash.count
      WorkspaceBanner(identity: .page(.deleted), title: "\(count) \(count == 1 ? "item" : "items")")
      LazyVStack(alignment: .leading, spacing: 16) {
        VStack(alignment: .leading, spacing: 10) {
          HStack {
            Text("Mac Trash").font(.headline)
            Spacer()
            TrashActions()
          }
          Text("Files use space until you empty Trash. Check Finder for items from other apps and disks.")
            .foregroundStyle(FloppyStyle.muted).fixedSize(horizontal: false, vertical: true)
        }.padding(16).card()
        if !removed.isEmpty { RemovedItems(records: removed) }
        if m.query.isEmpty || !versions.isEmpty {
          LazyVStack(alignment: .leading, spacing: 10) {
            PanelHeading(
              title: "Vault versions",
              detail:
                "Files stay in your vault until you permanently delete them. The 30-day reminder won’t remove them.",
              icon: "lock.shield", color: FloppyStyle.jade)
            if m.session == nil {
              Text("Unlock a vault in Locations to review deleted versions.").foregroundStyle(
                FloppyStyle.muted)
            } else if versions.isEmpty {
              Text("No deleted versions in this vault.").foregroundStyle(FloppyStyle.muted)
            }
            ForEach(versions) { e in
              Divider()
              VaultRow(e: e)
            }
          }.padding(16).card()
        }
        if m.query.isEmpty || !trash.isEmpty {
          LazyVStack(alignment: .leading, spacing: 10) {
            PanelHeading(
              title: "Mac Trash history",
              detail:
                "Finder manages the Trash. You can restore from a verified copy even after emptying the Trash.",
              icon: "trash", color: FloppyStyle.amber)
            if trash.isEmpty {
              Text("No files to restore from Trash.").foregroundStyle(FloppyStyle.muted)
            }
            ForEach(trash) { r in
              Divider()
              HStack {
                ReceiptLine(r: r, query: m.query)
                Button("Restore", systemImage: "arrow.uturn.backward") {
                  m.restore(r, original: true)
                }
                .disabled(m.busy != nil)
              }
            }
          }.padding(16).card()
        }
      }
    }.overlay {
      if removed.isEmpty && trash.isEmpty && versions.isEmpty && !m.query.isEmpty {
        NoMatches(items: "deleted files", query: $m.query)
      }
    }
  }
}
private struct ActivitySummary: View {
  let count: Int
  let copied: Int64
  let outstanding: Int
  @Binding var days: Int

  private func stat(_ value: String, _ label: String, _ symbol: String, _ color: Color) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Label(label, systemImage: symbol).font(.callout.weight(.medium)).foregroundStyle(color)
      Text(value).font(FloppyStyle.amount(20)).lineLimit(1).monospacedDigit().minimumScaleFactor(0.65)
    }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
  }
  private var stats: some View {
    HStack(spacing: 16) {
      stat(count.formatted(), "Records", "list.bullet", FloppyStyle.link)
      Divider()
      stat(copied == 0 ? "0 bytes" : bytes(copied), "Copied", "doc.on.doc", LoadHistory.Metric.gpu.color)
      Divider()
      stat(outstanding.formatted(), "Unfinished", "clock", outstanding > 0 ? FloppyStyle.amber : FloppyStyle.muted)
    }.frame(height: 47)
  }
  private var period: some View {
    Picker("Activity period", selection: $days) {
      Text("7 days").tag(7)
      Text("30 days").tag(30)
      Text("All time").tag(0)
    }.labelsHidden().pickerStyle(.segmented).fixedSize()
      .help("Filter completed records. Unfinished work stays visible.")
      .accessibilityHint("Unfinished work stays visible in every period.")
  }
  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 16) { stats.frame(minWidth: 315); period }
      VStack(spacing: 10) { stats; period }
    }.padding(.horizontal, 15).padding(.vertical, 12).glassPlate(17)
      .onChange(of: days) {
        let range = days == 0 ? "All time" : "Last \(days) days"
        AccessibilityNotification.Announcement("\(range). \(count) records. \(bytes(copied)) copied. \(outstanding) unfinished.").post()
      }
  }
}

struct History: View {
  @Local private var days = 0
  @Local private var systemReceipts = false
  @Local private var showingWeeks = false
  @Local private var filter = ActivityFilter.all
  @Local private var order = StorageOrder.standard
  @Local private var grouping = ActivityGroup.none
  @EnvironmentObject var m: Model
  var body: some View {
    if m.cacheDeletions.isEmpty && m.receipts.isEmpty && m.pending.isEmpty && m.interrupted.isEmpty && m.trashRecords.isEmpty && m.placements.isEmpty && m.cloudRemovals.isEmpty {
      StartPanel(
        title: "No activity yet",
        detail:
          "See past copies, recover files or undo a move here. Open a vault to see its private history.",
        identity: .page(.activity)
      ) {
        Button("System receipts", systemImage: "doc.plaintext") { systemReceipts = true }
          .sheet(isPresented: $systemReceipts) { SystemTools(tab: .receipts).sheetStyle() }
        Button("Copy Files…", systemImage: "doc.on.doc") {
          m.prepare(choose("Review Copy", files: true, multiple: true))
        }
        .buttonStyle(WorkspaceAction()).disabled(m.busy != nil)
      }
    } else {
      let start = days == 0 ? Date.distantPast : SpaceWindow.firstDay(days: days, now: Date())
      let matches = order.sorted(
        m.receipts.filter {
          ($0.outputUndone ?? $0.trashedAt ?? $0.time) >= start && filter.matches($0)
            && (m.query.isEmpty || $0.source.path.localizedCaseInsensitiveContains(m.query)
              || $0.target.path.localizedCaseInsensitiveContains(m.query)
              || $0.kind.localizedCaseInsensitiveContains(m.query))
        })
      let removed = m.trashRecords.filter {
        ($0.restored ?? $0.time) >= start &&
        (filter == .all || filter == .trash) &&
          (m.query.isEmpty || $0.title.localizedCaseInsensitiveContains(m.query)
           || $0.original.path.localizedCaseInsensitiveContains(m.query)
           || $0.cloudPath?.localizedCaseInsensitiveContains(m.query) == true)
      }
      let deleted = m.cacheDeletions.filter {
        $0.date >= start &&
        (filter == .all || filter == .trash) && (m.query.isEmpty || $0.title.localizedCaseInsensitiveContains(m.query))
      }
      let cloud = m.placements.filter {
        (!$0.finished || $0.changed >= start) &&
        filter == .all && (m.query.isEmpty || $0.source.path.localizedCaseInsensitiveContains(m.query)
          || $0.path.localizedCaseInsensitiveContains(m.query))
      }
      let online = m.cloudRemovals.filter {
        $0.date >= start &&
        (filter == .all || filter == .trash) && (m.query.isEmpty || $0.path.localizedCaseInsensitiveContains(m.query)
          || $0.accountName.localizedCaseInsensitiveContains(m.query))
      }
      let count = matches.count + removed.count + deleted.count + cloud.count + online.count
      VStack(alignment: .leading, spacing: 12) {
        let outstanding = m.pending.count + m.interrupted.count + m.outstandingPlacements
        HStack(spacing: 10) {
          WorkspaceBanner(identity: .page(.activity), title: "Activity")
          Button("System receipts", systemImage: "doc.plaintext") { systemReceipts = true }.glassAction()
            .sheet(isPresented: $systemReceipts) { SystemTools(tab: .receipts).sheetStyle() }
          Button("Last Four Weeks", systemImage: "chart.bar") { showingWeeks = true }.glassAction()
            .sheet(isPresented: $showingWeeks) { SpaceHistoryView(monitor: m.space, tab: 1).sheetStyle() }
        }
        ActivitySummary(count: count, copied: matches.lazy.filter { $0.kind == "Copy" }.reduce(Int64(0)) { $0 + $1.after.size },
                        outstanding: outstanding, days: $days)
        if !m.receipts.isEmpty {
          ListOptions(filter: $filter, order: $order, grouping: $grouping)
        }
        List {
          if !online.isEmpty {
            Section("Online removals") {
              ForEach(online) { item in
                VStack(alignment: .leading) {
                  Text(item.accountName + " / " + item.path).lineLimit(1).truncationMode(.middle)
                  Text(item.date.formatted() + " · " + bytes(item.size) + " · " + (item.confirmed
                    ? (item.action == "trash" ? "Check provider Trash for recovery" : "Removed online · recovery may be unavailable")
                    : "Unconfirmed · check the provider before retrying")).roomDetail()
                }
              }
            }
          }
          if !cloud.isEmpty {
            Section("Cloud transfers") {
              ForEach(cloud) { row in TransferRow(row: row, hub: .shared) }
            }
          }
          ForEach(m.interrupted) { job in
            VStack(alignment: .leading) {
              Text("Interrupted move · " + job.source.name).bold()
              Text(job.target.path)
              Button("Check Both Locations", systemImage: "arrow.triangle.2.circlepath") {
                m.run("Checking move") { _, db in
                  try job.reconcile(db)
                  return "Checked both locations"
                }
              }
            }
          }
          if !m.pending.isEmpty {
            HStack {
              Text(
                m.pending.count == 1 ? "1 unfinished copy" : "\(m.pending.count) unfinished copies"
              ).font(.headline)
              Spacer()
              let resumable = m.pending.filter { $0.relative != nil }
              if resumable.count > 1 {
                Button("Resume All", systemImage: "play") {
                  m.resumeJobs(resumable)
                }.disabled(m.busy != nil)
              }
            }
          }
          ForEach(m.pending) { p in
            VStack(alignment: .leading) {
              Label(p.source.name, systemImage: "exclamationmark.triangle.fill").bold()
                .foregroundStyle(FloppyStyle.amber)
              Text(p.message).foregroundStyle(.secondary)
              WorkspacePath(title: "To", path: p.target.path)
              if p.stamp.size > 0 {
                UsageBar(fraction: Double(p.copied ?? 0) / Double(p.stamp.size),
                         color: FloppyStyle.amber)
                  .accessibilityHidden(true).padding(.vertical, 4)
              }
              Text(
                "\((p.copied ?? 0) == 0 ? "0 bytes" : bytes(p.copied ?? 0)) of \(bytes(p.stamp.size)) saved"
              ).foregroundStyle(
                .secondary)
              ActionRows {
                if p.relative != nil { Button("Resume", systemImage: "play") { m.resumeJobs([p]) } }
                if p.stage.exists {
                  Button("Reveal Partial", systemImage: "folder") { reveal(p.stage) }
                }
                Button("Review Again", systemImage: "arrow.counterclockwise") {
                  do {
                    m.review([
                      try Item(
                        p.source,
                        relative: p.target.pathComponents.dropFirst(
                          p.drive.url.pathComponents.count
                        )
                        .joined(separator: "/"))
                    ])
                    m.destination = m.drives.contains(p.drive) ? p.drive.id : m.drives.first?.id
                  } catch { m.alert = error.localizedDescription }
                }
                Button("Forget…", systemImage: "trash") { m.discardJob(p) }
              }.disabled(m.busy != nil)
            }.padding(10)
          }
          if !deleted.isEmpty {
            DisclosureGroup("Permanent cleanup (\(deleted.count))") {
              ForEach(deleted) { record in
                HStack {
                  Text(record.title).lineLimit(1)
                  Spacer()
                  Text(bytes(record.size))
                  Text(record.date.formatted()).foregroundStyle(.secondary)
                }
              }
            }.padding(6)
          }
          if !removed.isEmpty {
            if filter == .trash || matches.isEmpty {
              RemovedItems(records: removed)
            } else {
              DisclosureGroup("In Trash (\(removed.count))") { RemovedItems(records: removed) }
                .padding(6)
            }
          }
          ForEach(ResultSection.make(matches, by: grouping == .none ? nil : grouping.label)) {
            section in
            Section {
              ForEach(section.rows) { r in
                DisclosureGroup {
                  ReceiptDetails(r: r)
                } label: {
                  ReceiptLine(r: r, query: m.query)
                }.padding(6)
              }
            } header: {
              if !section.id.isEmpty { Text(section.id) }
            }
          }
          if count == 0 && (!m.cacheDeletions.isEmpty || !m.receipts.isEmpty || !m.trashRecords.isEmpty || !m.placements.isEmpty || !m.cloudRemovals.isEmpty) {
            VStack(alignment: .leading, spacing: 8) {
              Text("No records match this period and filter.").foregroundStyle(FloppyStyle.muted)
              Button("Show All Activity") { m.query = ""; filter = .all; days = 0 }.glassAction()
            }.padding(.vertical, 12)
          }
        }.listSurface()
      }.padding(22)
        .onChange(of: m.activityReset) { days = 0; filter = .all; grouping = .none; order = .standard }
    }
  }
}
struct ReceiptDetails: View {
  @EnvironmentObject var m: Model
  let r: Receipt
  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      if let sources = r.archiveInputs {
        ForEach(sources, id: \.self) { WorkspacePath(title: "Included", path: $0.path) }
      } else { WorkspacePath(title: "From", path: r.source.path) }
      WorkspacePath(title: "To", path: r.target.path)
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
        Button("Show in Finder", systemImage: "folder") { reveal(r.target) }
        Button("Recheck", systemImage: "checkmark.shield") {
          m.run("Verifying copy") { c, _ in
            let version = try Stamp(r.target)
            try check(
              try digest(r.target, progress: c.tick) == r.hash && version.matches(r.target),
              "File differs from this receipt. Keep all versions.")
            return "Contents match the recorded digest"
          }
        }
        if r.createdOutput {
          if r.outputUndone != nil { Text("Undone · check Recently Deleted") }
          else { Button("Undo to Trash…") { m.undoOutput(r) } }
        } else if r.kind == "Verification" {
          Text("Local checksum only").foregroundStyle(.secondary)
        } else if r.kind == "Offline" {
          Button("Remove Download…") { m.removePin(r) }
        } else if r.kind == "Organize" {
          if r.restored == nil {
            Button("Undo Move", systemImage: "arrow.uturn.backward") { m.undo(r) }
          }
        } else {
          Button("Restore To…", systemImage: "clock.arrow.circlepath") { m.restore(r) }
          Button("Restore Original", systemImage: "arrow.uturn.backward") {
            m.restore(r, original: true)
          }
          if r.releasable, r.releaseRequested == nil, let d = r.location,
            m.drives.contains(where: { $0.id == d.id && !$0.sync })
          {
            Button("Trash Original…", systemImage: "trash", role: .destructive) { m.release(r) }
          }
        }
      }.disabled(m.busy != nil)
    }.textSelection(.enabled).padding(10)
  }
}
