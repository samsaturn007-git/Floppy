import Core
import SwiftUI

enum AppRemoval {
  static func validID(_ value: String) -> Bool {
    PreferencePlan.valid(value.lowercased()) && value.lowercased() != "local.floppy.mac"
      && !["com.apple", "com.appleinternal"].contains(value.lowercased())
      && value.components(separatedBy: ".").allSatisfy { !$0.isEmpty && $0.first != "-" }
  }

  // Managed preferences can be installed at the computer or user level.
  // A policy file is enough to defer to the administrator. Never parse its contents.
  static func unmanaged(_ bundle: String,
                        policies: URL = URL(fileURLWithPath: "/Library/Managed Preferences")) -> Bool {
    guard validID(bundle),
      !CFPreferencesAppValueIsForced("DisableUninstall" as CFString, bundle as CFString),
      (CFPreferencesCopyAppValue("DisableUninstall" as CFString, bundle as CFString) as? Bool) != true
    else { return false }
    for root in [policies, policies.child(NSUserName())] {
      var info = stat()
      if lstat(root.child(bundle + ".plist").path, &info) == 0 || errno != ENOENT { return false }
    }
    return true
  }

  static func paths(_ bundle: String, name: String, library: URL, extended: Bool) -> [(URL, Bool)] {
    guard validID(bundle) else { return [] }
    let relative = [
      "Caches/" + bundle, "Preferences/" + bundle + ".plist", "Application Support/" + bundle,
      "Containers/" + bundle, "Saved Application State/" + bundle + ".savedState",
      "HTTPStorages/" + bundle,
      "HTTPStorages/" + bundle + ".binarycookies", "WebKit/" + bundle,
      "Cookies/" + bundle + ".binarycookies",
      "Logs/" + bundle, "Application Scripts/" + bundle, "WebKit/WebsiteData/" + bundle,
      "Application Support/CrashReporter/" + bundle + ".plist", "Caches/" + bundle + ".ShipIt",
    ]
    var result = relative.map { (library.child($0), false) }.filter { $0.0.exists }
    guard extended else { return result }
    let byHost = library.child("Preferences/ByHost")
    for file in (try? fm.contentsOfDirectory(atPath: byHost.path)) ?? [] {
      guard file.hasPrefix(bundle + "."), file.hasSuffix(".plist"),
        UUID(uuidString: String(file.dropFirst(bundle.count + 1).dropLast(6))) != nil
      else { continue }
      result.append((byHost.child(file), false))
    }
    // A display name alone can't establish ownership. Require explicit selection for each match.
    if name.count >= 3 && !name.hasPrefix(".") && !name.contains("/") && !name.contains(".")
      && ![
        "floppy", "apple", "google", "microsoft", "adobe", "mozilla", "cloudstorage", "com",
        "support",
        "crashreporter", "fileprovider", "mobilesync", "icloud", "dock", "finder", "shared",
        "system", "developer",
      ]
      .contains(name.lowercased())
    {
      for folder in ["Application Support", "Caches", "Logs"] {
        let path = library.child(folder).child(name)
        if path.exists { result.append((path, true)) }
      }
    }
    return result
  }

  // A reverse-DNS filename alone doesn't establish ownership. Only offer a
  // per-user launch agent whose label and executable both match this copy.
  static func agent(_ app: Installed, library: URL) -> URL? {
    guard validID(app.bundle),
      let url = try? library.safeChild("LaunchAgents/" + app.bundle + ".plist")
    else { return nil }
    var info = stat()
    guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
      info.st_uid == getuid(), info.st_nlink == 1, info.st_size > 0, info.st_size <= 256 * 1024,
      info.st_flags & UInt32(SF_DATALESS) == 0, !url.isSync, !url.inVault,
      let data = try? Data(contentsOf: url),
      let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
      plist["Label"] as? String == app.bundle,
      let path = (plist["Program"] as? String) ?? (plist["ProgramArguments"] as? [String])?.first,
      path.hasPrefix(app.id.path + "/Contents/"), !path.contains("\0")
    else { return nil }
    let program = URL(fileURLWithPath: path, isDirectory: false)
    guard program.within(app.id), (try? Stamp(program)) != nil, fm.isExecutableFile(atPath: path)
    else { return nil }
    return url
  }

  static func initiallySelected(_ part: RemovalPart) -> Bool {
    part.isBundle
  }

  static func review(_ app: Installed, library: URL) throws -> [RemovalPart] {
    try check(unmanaged(app.bundle), "This app is protected or managed.")
    var result = [RemovalPart]()
    var seen = Set<String>()
    var candidates = paths(app.bundle, name: app.name, library: library, extended: true)
    if let agent = agent(app, library: library) { candidates.append((agent, false)) }
    for (path, byName) in candidates {
      let relative = path.pathComponents.dropFirst(library.pathComponents.count).joined(
        separator: "/")
      var s = stat()
      guard (try? library.safeChild(relative)) != nil, lstat(path.path, &s) == 0,
        s.st_uid == getuid(),
        s.st_mode & S_IFMT == S_IFDIR || (s.st_mode & S_IFMT == S_IFREG && s.st_nlink == 1),
        !path.isSync, !path.inVault, fm.isDeletableFile(atPath: path.path)
      else { continue }
      let directory = s.st_mode & S_IFMT == S_IFDIR
      var part = try RemovalPart(
        path, path.parent.name, directory: directory, size: try AppInventory.allocated(path))
      part.byName = byName
      if seen.insert(part.stamp.key).inserted { result.append(part) }
    }
    var package = try RemovalPart(
      app.id, "Application", directory: true, size: try AppInventory.allocated(app.id))
    package.isBundle = true
    return [package] + result
  }

  static func authorize(
    _ app: Installed, parts: [RemovalPart],
    folders: [URL] = AppInventory.folders,
    library: URL = fm.homeDirectoryForCurrentUser.child("Library")
  ) throws {
    try check(unmanaged(app.bundle), "This app is protected or managed.")
    let apps = try AppInventory.discover(in: folders, library: library)
    let matches = apps.filter { $0.bundle.caseInsensitiveCompare(app.bundle) == .orderedSame }
    try check(
      matches.count == 1
        && matches.first?.id.resolvingSymlinksInPath().path
          == app.id.resolvingSymlinksInPath().path,
      "More than one copy may use these files, or the app changed. Check Applications.")
    if parts.contains(where: { $0.byName }) {
      try check(
        apps.filter { $0.name.localizedCaseInsensitiveCompare(app.name) == .orderedSame }.count
          == 1,
        "Multiple apps share this name. Deselect name-only matches.")
    }
    let info = try app.id.safeChild("Contents/Info.plist")
    _ = try Stamp(info)
    let plist =
      try PropertyListSerialization.propertyList(from: Data(contentsOf: info), format: nil)
      as? [String: Any]
    try check(plist?["CFBundleIdentifier"] as? String == app.bundle, "App identifier changed.")
    try AppArchive.assess(app.id)
    for item in parts {
      try item.checkCurrent()
      if item.label == "LaunchAgents" {
        try check(agent(app, library: library) == item.id, "The launch agent changed. Review again.")
      }
    }
  }
}

extension Installed {
  var removable: Bool {
    guard eligible, AppRemoval.validID(bundle), id.pathExtension.lowercased() == "app",
      !id.isSync, !id.inVault, (try? Stamp(id, directory: true)) != nil,
      fm.isDeletableFile(atPath: id.path),
      AppRemoval.unmanaged(bundle),
      !id.child("Contents/Library/SystemExtensions").exists,
      !id.child("Contents/Library/LaunchDaemons").exists
    else { return false }
    return AppInventory.folders.contains { base in
      let delta = id.pathComponents.count - base.pathComponents.count
      return (1...2).contains(delta) && id.within(base)
        && id.pathComponents.starts(with: base.pathComponents)
        && (try? Stamp(id.parent, directory: true)) != nil
    }
  }
}

// A filtered table is never proof that all the other copies still exist.
// Keep one stable representative from the full scan, preferring an unselected
// copy, then the oldest selected one. Require its original stamp at commit.
enum CopyPreference: String, CaseIterable {
  case oldest = "Keep oldest"
  case newest = "Keep newest"

  func prefers(_ candidate: Item, to current: Item) -> Bool {
    if candidate.modified == current.modified { return candidate.url.path < current.url.path }
    return self == .oldest ? candidate.modified < current.modified : candidate.modified > current.modified
  }
}

struct CleanupSelection: Identifiable {
  let id = UUID()
  let root: URL
  private(set) var items: [Item]
  let matches: [URL: Int]
  let keepers: [Int: Item]

  init(root: URL, items: [Item], scan: [Item], matches: [URL: Int],
       preference: CopyPreference = .oldest) {
    self.root = root
    self.items = items
    self.matches = matches
    let selected = Set(items.map(\.id))
    let touched = Set(items.compactMap { matches[$0.id] })
    var chosen = [Int: Item]()
    if !touched.isEmpty {
      for item in scan {
        guard let group = matches[item.id], touched.contains(group) else { continue }
        if let old = chosen[group] {
          if selected.contains(item.id) != selected.contains(old.id) {
            if selected.contains(item.id) { continue }
          } else if !preference.prefers(item, to: old) { continue }
        }
        chosen[group] = item
      }
    }
    keepers = chosen
  }

  // One pass over the scan makes this a union even for a large, old installer
  // that also has exact matches. Keepers are chosen across the complete scan.
  static func combined(root: URL, files: [Item], matches: [URL: Int], now: Date,
                       groups: Set<CleanupGroup>, preference: CopyPreference, protected: URL? = nil) throws -> Self {
    var items = [Item]()
    var seen = Set<String>()
    let keepFolder = ScanExclusions(protected.map { [$0.standardizedFileURL.path] } ?? [])
    let captures = groups.contains(.screenshots) || groups.contains(.recordings)
    for file in files {
      try Task.checkCancellation()
      guard !file.linked, !["Developer", "Caches & logs"].contains(file.category),
        (groups.contains(.large) && file.size >= 100_000_000)
          || (groups.contains(.copies) && matches[file.id] != nil)
          || (groups.contains(.installers) && file.category == "Installers")
          || (groups.contains(.downloads) && CleanupGroup.oldDownload(file, now: now))
          || (captures && CleanupGroup.capture(file).map(groups.contains) == true),
        !file.url.isSync, !protectedCleanupName(file.url),
        protected == nil || !keepFolder.covers(file.url.standardizedFileURL.path),
        seen.insert(file.stamp.key).inserted else { continue }
      items.append(file)
    }
    var plan = Self(root: root, items: items, scan: files, matches: matches, preference: preference)
    let keep = Set(plan.keepers.values.map(\.id))
    plan.items.removeAll { keep.contains($0.id) }
    plan.items.sort { $0.allocated > $1.allocated }
    return plan
  }

  func keeper(_ url: URL) -> Item? { matches[url].flatMap { keepers[$0] } }

  func checkKeeper(_ url: URL) throws {
    guard matches[url] != nil else { return }
    guard let kept = keeper(url), kept.id != url, kept.stamp.matches(kept.url) else {
      throw Problem("A matching copy changed or is missing. Compare these files again.")
    }
  }

  func partsForPreview(_ item: Item, sync: [URL]) throws {
    try checkKeeper(item.id)
    _ = try RemovalPart.files([item], root: root, knownSync: sync, reviewedLocalMove: true)
  }

  func parts(_ selected: Set<URL>, knownSync: [URL]) throws -> [RemovalPart] {
    let files = items.filter { selected.contains($0.id) }
    try check(!files.isEmpty && selected.count == files.count, "Review this selection again.")
    for item in files {
      try Task.checkCancellation()
      try checkKeeper(item.id)
    }
    return try RemovalPart.files(files, root: root, knownSync: knownSync, reviewedLocalMove: true)
  }
}

// Keep a count-only summary alongside the per-file Trash records. A crash
// leaves an interrupted batch whose completed items are still individually recoverable.
struct CleanupReceipt: Codable, Identifiable {
  var id: UUID { UUID(uuidString: "A03B73B5-5066-458D-9EAC-F7DFAA98E20F")! }
  enum Outcome: String, Codable { case interrupted, completed, cancelled, failed }
  let batch: UUID
  let date: Date
  let selected, skipped: Int
  var outcome = Outcome.interrupted
  var moved = 0
  var pendingBytes: Int64 = 0
  var label: String {
    switch outcome {
    case .completed: "Moved to Trash"
    case .cancelled: "Cleanup stopped"
    case .interrupted: "Check interrupted cleanup"
    case .failed: "Cleanup needs review"
    }
  }
}

extension Model {
  func removeParts(_ parts: [RemovalPart], app: Installed, reset: Bool = false,
                   snapshots: [URL: MaintenanceEntry.Snapshot] = [:]) {
    let title = reset ? "Reset selected data for \(app.name)?" : "Uninstall \(app.name)?"
    let detail = reset ? "The app stays installed. Close all helpers. Settings or saved windows can reset."
      : "Support data can include documents and sign-ins. Confirm this is an unmanaged app."
    let paths = parts.map(\.id.path).joined(separator: "\n")
    guard idle, !parts.isEmpty, app.removable, AppCare.helpers(app).isEmpty,
      confirm(title, detail + " Use Put Back before you empty Trash.\n\n" + paths, "Move to Trash", destructive: true)
    else { return }
    let home = home, excluded = protectedLocations, batch = UUID()
    let library = home.child("Library")
    run(reset ? "Resetting selected app data" : "Checking app and related data") { c, db in
      let package = try Stamp(app.id, directory: true)
      try AppCare.validate(app, parts: parts, folders: AppInventory.folders, library: library,
                           excluded: excluded, reset: reset)
      for part in parts.sorted(by: { !$0.isBundle && $1.isBundle }) {
        try c.tick(0, part.label)
        if part.directory && !part.isBundle {
          let fresh = try MaintenanceEntry.Snapshot.read(part.id, home: home, excluded: excluded)
          try check(fresh == snapshots[part.id], "App data changed. Refresh the review.")
        }
        try check(try Stamp(app.id, directory: true) == package && !AppCare.service(app, library: library)
          && DispatchQueue.main.sync { app.removable && AppCare.helpers(app).isEmpty },
          "The app changed, is running or has a service. Use the vendor’s tools.")
        try c.checkpoint()
        try TrashRecord.move(part, title: app.name, bundle: app.bundle, batch: batch, db: db)
      }
      return "\(parts.count) items moved to Trash · restore in Recently Deleted"
    } done: { self.loadApplications() }
  }

  func trashSelected(_ review: CleanupSelection, checked: Set<URL>) {
    guard idle, !checked.isEmpty else { return }
    guard !comparingLocal, !folderLoading, selectionRoot == review.root, duplicates == review.matches else {
      alert = "The scan or comparison changed. Reopen the review to check your selection."
      return
    }
    let knownSync = protectedLocations
    let batch = UUID()
    run("Moving files to Trash") { c, db in
      var result = CleanupReceipt(batch: batch, date: Date(), selected: checked.count,
                                  skipped: review.items.count - checked.count)
      try db.save(result)
      do {
        let parts = try review.parts(checked, knownSync: knownSync)
        for part in parts {
          try c.tick(0, part.id.name)
          try review.checkKeeper(part.id)
          try TrashRecord.move(part, title: part.id.name, batch: batch, db: db)
          result.moved += 1
          result.pendingBytes += part.size ?? 0
        }
        result.outcome = .completed
        try db.save(result)
      } catch {
        result.outcome = error is CancellationError ? .cancelled : .failed
        try? db.save(result)
        throw error
      }
      return "\(result.moved) moved to Trash · restore in Recently Deleted"
    } done: {
      self.startScan(review.root, stay: true)
    }
  }
  func putBack(_ records: [TrashRecord]) {
    guard idle, !records.isEmpty else { return }
    let alternate = records.count == 1 ? records[0].numberedTarget : nil
    if let alternate {
      guard confirm("Keep both files?", "The original path is occupied. Restore the file as " + alternate.path + "?", "Keep Both") else { return }
    } else if records.count > 1, records.contains(where: { $0.numberedTarget != nil }) {
      alert = "A file already exists at a restore location. Choose Put Back for that item to keep both."
      return
    }
    run("Putting items back") { c, db in
      for record in records {
        try c.tick(0, record.original.name)
        if let bundle = record.bundle {
          try check(
            NSRunningApplication.runningApplications(withBundleIdentifier: bundle).isEmpty,
            "Quit the app before restoring its files.")
        }
        try record.restore(db, numbered: alternate)
      }
      return "Restored \(records.count) items"
    } done: {
      if records.contains(where: { $0.bundle != nil }) { self.loadApplications() }
      if let root = self.selectionRoot, records.contains(where: { $0.original.within(root) }) {
        self.startScan(root, stay: true)
      }
    }
  }
}

struct RemovalReview: View {
  @EnvironmentObject var m: Model
  @Environment(\.dismiss) private var dismiss
  let app: Installed
  var reset = false
  @Local private var blocked = [URL: String]()
  @Local private var snapshots = [URL: MaintenanceEntry.Snapshot]()
  @Local private var parts = [RemovalPart]()
  @Local private var checked = Set<URL>()
  @Local private var issue: String?

  var body: some View {
    let selected = parts.filter { checked.contains($0.id) }
    VStack(alignment: .leading, spacing: 12) {
      Text((reset ? "Reset or repair " : "Uninstall ") + app.name).font(.title2.bold()).lineLimit(1).truncationMode(.middle)
      Text(
        reset ? "For a broken window, try Saved Application State first. Select Caches to trigger a rebuild or Preferences to reset settings. Keep the app installed."
          : "Only the application starts selected. Related data can include personal work and sign-ins."
      )
      .fixedSize(horizontal: false, vertical: true)
      if let issue {
        Text(issue).foregroundStyle(.red)
      } else if parts.isEmpty {
        ProgressView("Measuring…").frame(maxWidth: .infinity, minHeight: 170)
      } else {
        List(parts) { part in
          HStack {
            Toggle(
              isOn: Binding(
                get: { checked.contains(part.id) },
                set: { value in
                  if value { checked.insert(part.id) } else { checked.remove(part.id) }
                })
            ) {
              VStack(alignment: .leading) {
                Text(part.label + (part.byName ? " · Name only" : "")).font(.headline)
                Text((part.id.path as NSString).abbreviatingWithTildeInPath)
                  .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(
                    part.id.path)
                if let reason = blocked[part.id] {
                  Text(reason).font(.caption).foregroundStyle(.secondary).lineLimit(2).help(reason)
                }
              }
            }.disabled(part.isBundle || blocked[part.id] != nil)
            Spacer()
            Text(part.size.map(bytes) ?? "Unknown").monospacedDigit()
            Button("Reveal", systemImage: "folder") { reveal(part.id) }.labelStyle(.iconOnly)
          }.padding(.vertical, 4)
        }.frame(height: 265).listSurface()
        Text(
          "\(checked.count) selected · \(bytes(selected.compactMap(\.size).reduce(0,+))) measured"
        )
        .font(.headline)
      }
      Text(
        "Shared groups, privileged services, protected items and other users’ data stay in place. Use the vendor’s uninstaller for those components."
      )
      .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
      HStack {
        Spacer()
        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
        Button("Move to Trash…", role: .destructive) {
          m.removeParts(selected, app: app, reset: reset, snapshots: snapshots)
          if m.busy != nil { dismiss() }
        }.disabled(selected.isEmpty || (!reset && !selected.contains(where: \.isBundle)) || m.busy != nil)
      }
    }.padding(20).frame(width: 560)
      .task {
        do {
          let home = m.home, excluded = m.protectedLocations, library = home.child("Library")
          let result = try await Task.detached(priority: .background) {
            let review = try AppRemoval.review(app, library: library)
            let inventory = try AppInventory.discover(in: AppInventory.folders, library: library)
            var reasons = [URL: String](), trees = [URL: MaintenanceEntry.Snapshot]()
            for part in review {
              reasons[part.id] = AppCare.blocked(app, part: part, inventory: inventory, library: library,
                                                excluded: excluded, reset: reset)
              if reasons[part.id] == nil && part.directory && !part.isBundle {
                do { trees[part.id] = try MaintenanceEntry.Snapshot.read(part.id, home: home, excluded: excluded) }
                catch { reasons[part.id] = "Linked, protected or changing data. Keep in place." }
              }
            }
            return (review, reasons, trees)
          }.value
          parts = result.0
          blocked = result.1
          snapshots = result.2
          checked = Set(parts.filter { AppRemoval.initiallySelected($0) && !reset && blocked[$0.id] == nil }.map(\.id))
        } catch { issue = error.localizedDescription }
      }
  }
}

struct RemovedItems: View {
  @EnvironmentObject var m: Model
  let records: [TrashRecord]
  @Local private var available = Set<UUID>()
  @Local private var checking = true

  var body: some View {
    let present = records.filter { available.contains($0.id) }
    let measured = present.compactMap(\.measuredBytes).reduce(0, +)
    VStack(alignment: .leading, spacing: 10) {
      PanelHeading(
        title: "Floppy moves",
        detail: checking ? "Checking Trash…" :
          "\(present.count) of \(records.count) found · \(bytes(measured)) measured when moved",
        icon: "trash", color: FloppyStyle.amber)
      ForEach(ResultSection.make(records, by: { $0.batch.uuidString })) { group in
        Divider()
        let restorable = group.rows.filter { available.contains($0.id) }
        if restorable.count > 1 && m.query.isEmpty {
          HStack {
            Text(
              group.rows.first?.bundle == nil
                ? "\(group.rows.count) files" : group.rows.first?.title ?? ""
            ).bold()
            Spacer()
            Button("Restore \(restorable.count)") { m.putBack(restorable) }
          }
        }
        ForEach(group.rows) { record in
          HStack {
            VStack(alignment: .leading) {
              Text(record.title).font(.headline).lineLimit(1)
              if let cloud = record.cloudPath {
                Text(cloud).lineLimit(1).truncationMode(.middle).help(cloud).textSelection(.enabled)
              }
              Text(record.original.path).lineLimit(1).truncationMode(.middle).help(
                record.original.path
              )
              .foregroundStyle(.secondary)
            }
            Spacer()
            if available.contains(record.id) {
              if let size = record.measuredBytes { Text(bytes(size)).monospacedDigit() }
              Button("Put Back") { m.putBack([record]) }
            } else if !checking {
              Text("Unavailable or changed").foregroundStyle(.secondary).font(.callout)
                .help("Check Finder, reconnect the disk or refresh after restoring access.")
            }
          }
        }
      }
    }.disabled(m.busy != nil || m.emptyingTrash || checking).padding(16).card()
      .task(id: CheckIDs(revision: m.trashRevision, ids: records.map(\.id))) {
        checking = true
        let rows = records
        let task = Task.detached(priority: .utility) {
          Set(rows.lazy.filter { !Task.isCancelled && $0.presentInTrash }.map(\.id))
        }
        let found = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
        guard !Task.isCancelled else { return }
        available = found
        checking = false
      }
      .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
        m.trashRevision &+= 1
      }
  }
  private struct CheckIDs: Equatable {
    let revision: Int
    let ids: [UUID]
  }
}
