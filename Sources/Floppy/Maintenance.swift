import Core
import SwiftUI

enum CacheReviewLevel: String, CaseIterable {
  case cautious = "Conservative"
  case standard = "Standard"
  case advanced = "Advanced"
  var days: Int { self == .cautious ? 30 : self == .standard ? 7 : 0 }
  var detail: String {
    days == 0 ? "Includes recent caches and verified npm projects." : "Idle for at least \(days) days."
  }
  func allows(_ row: MaintenanceEntry, now: Date = Date()) -> Bool {
    guard row.protection == nil, let snapshot = row.snapshot else { return false }
    if self == .advanced { return true }
    if row.project != nil { return false }
    return row.id.name != "DerivedData" && now.timeIntervalSince(snapshot.latest) >= Double(days * 86400)
  }
}

enum MaintenanceScope: String, CaseIterable, Identifiable {
  var id: Self { self }
  case apps = "App caches"
  case tools = "Developer"
  case system = "System Data"

  var detail: String {
    switch self {
    case .apps: "Quit the app or browser first. Clearing a cache can require new downloads. Browser history and passwords stay in place."
    case .tools: "Close build tools first. Rebuilding caches can require downloads. To find idle node_modules folders, scan your projects in Free Up Space."
    case .system: "Read-only estimates for common Library folders. Manage backups, simulators and archives in the app that created them."
    }
  }
}

struct MaintenanceEntry: Identifiable {
  let id: URL
  let title: String
  let bundle: String?
  let size: Int64
  let snapshot: Snapshot?
  let note: String
  var project: ProjectCleanup?
  var protection: String?

  // Compare the whole tree before moving a cache. Editing an existing file
  // does not change the top-level folder's modification date.
  struct Snapshot: Equatable {
    let directory: Stamp
    var size: Int64 = 0
    var count = 0
    var signature = 0
    var latest = Date.distantPast

    static func read(_ url: URL, home: URL, excluded: [URL], npmRoot: URL? = nil) throws -> Self {
      try check(url.pathComponents.starts(with: home.pathComponents) && !url.isSync
        && !ScanExclusions.overlaps(url, excluded), "This location is protected.")
      let relative = url.pathComponents.dropFirst(home.pathComponents.count).joined(separator: "/")
      _ = try home.safeChild(relative)
      let original = try Stamp(url, directory: true)
      var info = stat()
      try check(try original.device == Stamp(home, directory: true).device
        && lstat(url.path, &info) == 0 && info.st_uid == getuid()
        && info.st_flags & UInt32(SF_DATALESS) == 0 && !url.inVault && fm.isDeletableFile(atPath: url.path),
        "This folder is unavailable or protected.")
      var failed = false
      guard let entries = fm.enumerator(at: url, includingPropertiesForKeys: [], errorHandler: { _, _ in
        failed = true
        return false
      }) else { throw Problem("Couldn’t read this cache.") }
      var result = Self(directory: original)
      result.latest = original.date
      for case let path as URL in entries {
        try Task.checkCancellation()
        let type = path.pathExtension.lowercased()
        guard lstat(path.path, &info) == 0, info.st_dev == original.device, info.st_uid == getuid(),
          info.st_flags & UInt32(SF_DATALESS) == 0, !path.isSync, path.name != Vault.header,
          !protectedCleanupName(path), !["photoslibrary", "app", "photolibrary"].contains(type),
          ![".ssh", ".gnupg"].contains(path.name.lowercased()),
          info.st_mode & S_IFMT == S_IFDIR || (info.st_mode & S_IFMT == S_IFREG && info.st_nlink == 1)
            || (info.st_mode & S_IFMT == S_IFLNK && ProjectCleanup.binLink(path, root: npmRoot))
        else { throw Problem("This cache contains protected, linked or inaccessible items.") }
        var hash = Hasher()
        // Compare the same contents again after an exclusive rename.
        hash.combine(path.pathComponents.suffix(entries.level).joined(separator: "/"))
        hash.combine(info.st_mode)
        hash.combine(info.st_ino)
        hash.combine(info.st_size)
        hash.combine(info.st_mtimespec.tv_sec)
        hash.combine(info.st_mtimespec.tv_nsec)
        hash.combine(info.st_ctimespec.tv_sec)
        hash.combine(info.st_ctimespec.tv_nsec)
        result.signature ^= hash.finalize()
        result.latest = max(result.latest, Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec)))
        result.count += 1
        if info.st_mode & S_IFMT == S_IFREG { result.size += info.st_blocks * 512 }
      }
      try check(try !failed && Stamp(url, directory: true) == original, "Cache changed during review.")
      return result
    }
  }

  private static let tools = CacheTool.allCases.map { ($0.title, $0.rawValue) }
    + [("Xcode builds", "Library/Developer/Xcode/DerivedData")]
  // Only dedicated cache trees. Browser profiles under Application Support
  // can contain local data, passwords, sessions and cookies.
  static func cachePaths(_ bundle: String) -> [String] {
    let browsers = BrowserScope.profiles
    let paths = [bundle] + (browsers[bundle.lowercased()].map { [$0] } ?? [])
    return paths.map { "Library/Caches/" + $0 }
  }

  static func eligible(_ bundle: String) -> Bool {
    AppRemoval.unmanaged(bundle)
  }

  private static let system = [
    ("iPhone & iPad backups", "Library/Application Support/MobileSync/Backup"),
    ("Simulator devices", "Library/Developer/CoreSimulator/Devices"),
    ("Xcode archives", "Library/Developer/Xcode/Archives"),
    ("Device support", "Library/Developer/Xcode/iOS DeviceSupport"),
    ("Adobe media cache", "Library/Application Support/Adobe/Common/Media Cache Files"),
    ("watchOS device support", "Library/Developer/Xcode/watchOS DeviceSupport"),
    ("Xcode documentation", "Library/Developer/Xcode/DocumentationCache"),
    ("Android virtual devices", ".android/avd"),
    ("CoreSimulator caches", "Library/Developer/CoreSimulator/Caches"),
    ("Diagnostic reports", "Library/Logs/DiagnosticReports"),
    ("Mail", "Library/Mail"), ("Message attachments", "Library/Messages/Attachments"),
  ]

  static func idleProjects(home: URL, files: [Item], excluded: [URL], now: Date) throws -> [Self] {
    var rows = [Self]()
    // Use only the current folder scan. Project cleanup always requires review.
    var projects = Set<URL>()
    for file in files where file.name == "package.json" && !file.url.isSync {
      if !file.url.pathComponents.contains("node_modules") { projects.insert(file.url.parent) }
    }
    let cutoff = now.addingTimeInterval(-30 * 86400)
    var totals = [URL: Int64]()
    var active = Set<URL>()
    for file in files where !projects.isEmpty {
      try Task.checkCancellation()
      let components = file.url.pathComponents
      if let i = components.firstIndex(of: "node_modules") {
        let project = URL(fileURLWithPath: NSString.path(withComponents: Array(components.prefix(i))),
                          isDirectory: true)
        if projects.contains(project) && !file.linked { totals[project, default: 0] += file.allocated }
      }
      if file.modified > cutoff {
        var parent = file.url.parent
        while parent.path != "/" && !parent.path.isEmpty {
          if projects.contains(parent) { active.insert(parent) }
          parent = parent.parent
        }
      }
    }
    // Broad scans skip dependencies to avoid retaining an Item for every
    // package file. Inspect the project only when Developer is requested.
    for project in projects where !active.contains(project) {
      try Task.checkCancellation()
      let size = totals[project] ?? 0
      let url = project.appendingPathComponent("node_modules", isDirectory: true)
      guard !ScanExclusions.overlaps(project, excluded), !url.isSync,
        (try? Stamp(url, directory: true)) != nil else { continue }
      var review: ProjectCleanup?
      var reason = "Idle 30+ days · clean Git tree · npm ci may download and run scripts"
      do { review = try ProjectCleanup.inspect(url, home: home, excluded: excluded, now: now) }
      catch { reason = "Keep · " + error.localizedDescription }
      try Task.checkCancellation()

      rows.append(Self(id: url, title: project.name + " · node_modules", bundle: nil,
                       size: review?.modules.size ?? size, snapshot: review?.modules,
                       note: reason, project: review))
    }
    return rows.sorted { $0.id.path < $1.id.path }
  }

  static func scan(_ scope: MaintenanceScope, home: URL, apps: [Installed], files: [Item],
                   excluded: [URL], now: Date = Date(), progress: (Int, Int) -> Void = { _, _ in }) throws -> [Self] {
    var rows = [Self]()
    var targets = [(String, String, String?)]()
    switch scope {
    case .apps:
      let groups = Dictionary(grouping: apps, by: { $0.bundle.lowercased() })
      for app in apps where eligible(app.bundle) && groups[app.bundle.lowercased()]?.count == 1 {
        for relative in cachePaths(app.bundle) {
          targets.append((app.name, relative, app.bundle))
        }
      }
    case .tools:
      targets = tools.map { ($0.0, $0.1, nil) }
      rows = try idleProjects(home: home, files: files, excluded: excluded, now: now)
    case .system: targets = system.map { ($0.0, $0.1, nil) }
    }
    let device = try Stamp(home, directory: true).device
    var last = Date.distantPast
    for (index, target) in targets.enumerated() {
      let (name, relative, bundle) = target
      if Date().timeIntervalSince(last) > 0.18 {
        progress(index, targets.count)
        last = Date()
      }
      try Task.checkCancellation()
      guard let url = try? home.safeChild(relative), (try? Stamp(url, directory: true).device) == device,
        !url.isSync, !url.inVault, !ScanExclusions.overlaps(url, excluded)
      else { continue }
      if scope != .system, let snapshot = try? Snapshot.read(url, home: home, excluded: excluded) {
        if snapshot.size > 0 {
          var protection: String?
          if let bundle {
            do { try BrowserScope.check(bundle, home: home) } catch { protection = error.localizedDescription }
          } else if relative == "Library/Developer/Xcode/DerivedData" {
            protection = "May include checkouts and local edits. Review in Xcode."
          }
          rows.append(Self(id: url, title: name, bundle: bundle, size: snapshot.size, snapshot: snapshot,
                           note: "\(snapshot.count.formatted()) items", protection: protection))
        }
      } else {
        var meter = DiskMeter()
        try meter.measure(url, group: .support, device: device)
        let size = meter.usage.measured
        let partial = !meter.usage.blocked.isEmpty || !meter.usage.skipped.isEmpty || meter.usage.errors > 0
        if size > 0 || partial {
          rows.append(Self(id: url, title: name, bundle: bundle, size: size, snapshot: nil,
                           note: partial ? "Incomplete measurement" : "View only"))
        }
      }
    }
    return rows.sorted { $0.size == $1.size ? $0.title < $1.title : $0.size > $1.size }
  }

  func toolActive(_ processes: Set<String>, home: URL) -> Bool {
    if project != nil || id.name == "node_modules" { return ProjectCleanup.active(processes) }
    if let tool = CacheTool.allCases.first(where: { home.child($0.rawValue).path == id.path }) {
      return tool.active(processes)
    }
    return !processes.isDisjoint(with: ["xcode", "xcodebuild", "swift", "swift-frontend", "xcbuild"])
  }

  func removal(home: URL, excluded: [URL], now: Date = Date(),
               processes: () throws -> Set<String> = CacheTool.processes) throws -> RemovalPart {
    try check(protection == nil, protection ?? "Protected location.")
    if let bundle { try BrowserScope.check(bundle, home: home) }
    if let project {
      try check(try !ProjectCleanup.active(processes()), "Close Node.js and other package tools first.")
      let current = try ProjectCleanup.inspect(id, home: home, excluded: excluded, now: now)
      let part = try RemovalPart(id, title, directory: true, size: size)
      try check(try current == project && current.modules == snapshot && current.modules.directory == part.stamp
        && !ProjectCleanup.active(processes()), "Project changed or in use. Refresh the review.")
      return part
    }
    let relative = id.pathComponents.dropFirst(home.pathComponents.count).joined(separator: "/")
    let valid = bundle.map { Self.eligible($0) && Self.cachePaths($0).contains(relative) }
      ?? Self.tools.contains { $0.1 == relative }
    guard valid, let snapshot, try Snapshot.read(id, home: home, excluded: excluded) == snapshot else {
      throw Problem("\(title) changed or is protected. Scan caches again.")
    }
    let part = try RemovalPart(id, title, directory: true, size: size)
    try check(part.stamp == snapshot.directory, "This cache changed. Scan again.")
    return part
  }
}

extension Model {
  var protectedLocations: [URL] { storageExclusions.map { URL(fileURLWithPath: $0, isDirectory: true) } }

  func moveCaches(_ rows: [MaintenanceEntry], level: CacheReviewLevel, permanent: Bool) {
    let projects = rows.filter { $0.project != nil }
    let details = projects.isEmpty ? "" : "\nIncludes installed npm dependencies and local edits. Reinstalling with npm ci can download packages and run project scripts."
    let title = permanent ? "Permanently delete \(rows.count) folders?" : "Move \(rows.count) folders to Trash?"
    let paths = rows.map { $0.title + " · " + bytes($0.size) + "\n" + $0.id.path }.joined(separator: "\n\n")
    let recovery = permanent ? "This skips Trash. You cannot undo it." : "Use Put Back before emptying Trash."
    guard idle, !rows.isEmpty, confirm(title, recovery + " Quit affected apps and tools first. Rebuilding may require downloads."
      + details + "\n\n" + paths, permanent ? "Delete Permanently" : "Move to Trash", destructive: true) else { return }
    let home = home, excluded = protectedLocations, batch = UUID()
    run("Checking caches") { control, db in
      if rows.contains(where: { $0.bundle != nil }) {
        let apps = try AppInventory.discover(in: AppInventory.folders, library: home.child("Library"))
        let groups = Dictionary(grouping: apps, by: { $0.bundle.lowercased() })
        for bundle in rows.compactMap(\.bundle) {
          try check(groups[bundle.lowercased()]?.count == 1, "The app inventory changed. Refresh caches.")
        }
      }
      for row in rows {
        try control.tick(0, row.title)
        try check(level.allows(row), "Cache outside the selected review level.")
        let part = try row.removal(home: home, excluded: excluded)
        if let bundle = row.bundle {
          try check(DispatchQueue.main.sync {
            !NSWorkspace.shared.runningApplications.contains {
              $0.bundleIdentifier?.caseInsensitiveCompare(bundle) == .orderedSame ||
                $0.bundleIdentifier?.lowercased().hasPrefix(bundle.lowercased() + ".") == true
            }
          }, "Quit \(row.title) before clearing its cache.")
        } else if row.project == nil {
          let running = try CacheTool.processes()
          try check(!row.toolActive(running, home: home), "Close the tool before moving \(row.title).")
        }
        try control.checkpoint()
        try row.finish(part, title: row.project == nil ? row.title + " cache" : row.title,
          home: home, excluded: excluded, permanent: permanent, batch: batch, db: db, control: control)
      }
      if permanent { return "Permanently deleted \(rows.count) folders · see Activity" }
      return "Moved \(rows.count) folders to Trash · restore in Recently Deleted"
    } done: {
      self.measureStorage()
      if !projects.isEmpty, let root = self.selectionRoot { self.startScan(root, stay: true) }
    }
  }
}

// Segments correspond to measured folders, never to promised savings.
// Small segments can also be explored by hovering their row in the list.
struct MaintenanceChart: View {
  let rows: [MaintenanceEntry]
  @Binding var focus: URL?
  let scroll: (URL) -> Void

  static var colors: [Color] {
    let palette = FloppyStyle.colors
    let series = palette.storage
    return palette.samples + [series.deep, series.soft, series.bright, series.pale]
  }
  static func color(_ index: Int) -> Color { colors[index % colors.count] }

  var body: some View {
    let total = rows.reduce(Int64(0)) { $0 + $1.size }
    let current = rows.first(where: { $0.id == focus })
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Text(current?.title ?? "Storage by folder").font(.headline).lineLimit(1).truncationMode(.middle)
        Spacer()
        if let current {
          Text(bytes(current.size) + " · " + (Double(current.size) / Double(max(1, total))).formatted(.percent))
            .foregroundStyle(FloppyStyle.link).monospacedDigit().fixedSize()
        } else {
          Text("\(rows.count.formatted()) folders · " + bytes(total)).foregroundStyle(FloppyStyle.muted)
        }
      }
      GeometryReader { bounds in
        HStack(spacing: 0) {
          ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
            if row.size > 0 {
              segment(row, index: index, width: bounds.size.width, total: total)
            }
          }
        }.clipShape(Capsule())
      }.frame(height: 12)
    }
  }
  private func segment(_ row: MaintenanceEntry, index: Int, width: CGFloat, total: Int64) -> some View {
    let fraction = CGFloat(row.size) / CGFloat(max(1, total))
    let alpha: Double = focus == nil || focus == row.id ? 1 : 0.32
    let tint: Color = Self.color(index)
    return Button { scroll(row.id) } label: {
      tint.opacity(alpha).frame(width: width * fraction)
    }.buttonStyle(.plain)
      .onHover { inside in
        if inside { focus = row.id } else if focus == row.id { focus = nil }
      }
      .accessibilityLabel("Show " + row.title + ", " + bytes(row.size))
      .help(row.title + " · " + bytes(row.size) + " · Click to locate")
  }
}

struct MaintenanceView: View {
  @EnvironmentObject private var m: Model
  @Environment(\.dismiss) private var dismiss
  @Local private var scope: MaintenanceScope
  init(initialScope: MaintenanceScope = .apps) {
    _scope = Local(initialValue: initialScope)
  }
  @Local private var system = false
  @Local private var level = CacheReviewLevel.standard
  @Local private var rows = [MaintenanceEntry]()
  @Local private var chosen = Set<URL>()
  @Local private var loading = true
  @Local private var error: String?
  @Local private var revision = 0
  @Local private var running = Set<String>()
  @Local private var busyTools = Set<URL>()
  @Local private var focus: URL?
  @Local private var availableOnly = false
  @Local private var permanent = false
  @Local private var progress = (done: 0, total: 0)
  private var fraction: Double? {
    progress.total > 0 ? Double(progress.done) / Double(progress.total) : nil
  }

  private func mayLeave() -> Bool {
    !loading || confirm("Abort cache scan?", "Unfinished measurements will be discarded.", "Abort Scan", destructive: true)
  }

  private func active(_ row: MaintenanceEntry) -> Bool {
    row.bundle.map { bundle in
      running.contains { $0 == bundle.lowercased() || $0.hasPrefix(bundle.lowercased() + ".") }
    } == true || busyTools.contains(row.id)
  }

  private func refreshRunning() {
    running = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier?.lowercased() })
    chosen.subtract(rows.filter(active).map(\.id))
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        UtilityTitle(title: "Caches & System Data", icon: "internaldrive")
        Spacer()
        Button("Explain…") { system = true }.glassAction()
        if scope != .system {
          Picker("Review level", selection: $level) {
            ForEach(CacheReviewLevel.allCases, id: \.self) { Text($0.rawValue).tag($0) }
          }.labelsHidden().fixedSize().help(level.detail).accessibilityLabel("Review level")
            .onChange(of: level) { chosen = []; focus = nil; permanent = false }
        }
        Button("Refresh", systemImage: "arrow.clockwise") { revision += 1 }.glassAction().disabled(loading)
      }
      Picker("Location", selection: Binding(get: { scope }, set: { if mayLeave() { scope = $0 } })) {
        ForEach(MaintenanceScope.allCases, id: \.self) { Text($0.rawValue) }
      }.utilitySelector()
      Text(scope.detail + (scope == .system ? "" : " " + level.detail))
        .foregroundStyle(FloppyStyle.muted).fixedSize(horizontal: false, vertical: true)
      cacheList
      if scope != .system {
        HStack {
          Toggle("Skip Trash", isOn: $permanent)
          Text(permanent ? "Permanent deletion · no Put Back" : "Restore later in Recently Deleted")
            .foregroundStyle(permanent ? FloppyStyle.amber : FloppyStyle.muted)
          Spacer()
          Button("Select Available") {
            chosen = Set(rows.filter { level.allows($0) && !active($0) }.map(\.id))
          }.disabled(loading || rows.isEmpty)
          Button("Clear") { chosen = [] }.disabled(chosen.isEmpty)
        }.font(.callout)
      }
      footer
    }.padding(20).frame(width: 660)
      .sheet(isPresented: $system) { SystemTools(group: scope == .system ? .library : .developer).sheetStyle() }
      .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)) {
        _ in refreshRunning()
      }
      .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)) {
        _ in refreshRunning()
      }
      .interactiveDismissDisabled(loading)
      .onChange(of: scope) { availableOnly = false; permanent = false }
      .task(id: "\(scope.rawValue)-\(revision)") {
        await loadRows()
      }
  }

  private var cacheList: some View {
    let available = rows.filter { level.allows($0) && !active($0) }
    let visible = availableOnly && scope != .system ? available : rows
    return ScrollViewReader { reader in
      VStack(spacing: 10) {
        if !rows.isEmpty {
          MaintenanceChart(rows: visible, focus: $focus) { reader.scrollTo($0, anchor: .center) }
          if scope != .system {
            HStack {
              Label(bytes(available.reduce(0) { $0 + $1.size }) + " available to review", systemImage: "checkmark.shield")
                .foregroundStyle(FloppyStyle.link).font(.callout)
              Spacer()
              if let largest = available.first {
                Button("Review largest") {
                  availableOnly = true
                  focus = largest.id
                  DispatchQueue.main.async { reader.scrollTo(largest.id, anchor: .center) }
                }.buttonStyle(.link).accessibilityHint(largest.title + ", " + bytes(largest.size))
              }
              Toggle("Available only", isOn: $availableOnly)
                .onChange(of: availableOnly) { focus = nil }
            }
          }
        }
        List(Array(visible.enumerated()), id: \.element.id) { index, row in
          entry(row, index: index).id(row.id)
        }.listSurface()
          .overlay {
            if loading {
              VStack(spacing: 8) {
                ScanArtwork(fraction: fraction).frame(width: 222, height: 222).scaleEffect(0.62).frame(height: 148)
                Text(fraction.map { "\(Int($0 * 100))% · \(progress.done) of \(progress.total) locations checked" } ?? "Finding local folders…").foregroundStyle(FloppyStyle.muted)
              }
            }
            else if rows.isEmpty { Text(error ?? "No matching folders were accessible.").foregroundStyle(.secondary) }
            else if visible.isEmpty {
              Button("No available folders · Show All") { availableOnly = false }.buttonStyle(.link)
            }
          }
      }.frame(height: 248)
    }
  }

  private var footer: some View {
    HStack {
      let selection = rows.filter { chosen.contains($0.id) }
      if scope == .system {
        Label("Read only", systemImage: "lock").foregroundStyle(FloppyStyle.muted)
      } else {
        Text(selection.isEmpty ? "Nothing selected" : "\(selection.count) selected · " + bytes(selection.reduce(0) { $0 + $1.size }))
          .font(.headline).monospacedDigit()
      }
      Spacer()
      Button("Done") { if mayLeave() { dismiss() } }.keyboardShortcut(.cancelAction)
      if scope != .system {
        Button(permanent ? "Delete Permanently…" : "Move to Trash…", role: .destructive) {
          m.moveCaches(selection, level: level, permanent: permanent)
          if m.busy != nil { dismiss() }
        }.disabled(loading || selection.isEmpty || m.busy != nil)
      }
    }
  }

  private func loadRows() async {
    loading = true
    progress = (0, 0)
    permanent = false
    error = nil
    chosen = []
    rows = []
    busyTools = []
    focus = nil
    refreshRunning()
    #if LAYOUT_CHECKS
      // This harness only uses synthetic data and never scans the user's cache.
      let sample = [("Studio Editor", 1260), ("Browser", 870), ("Notes", 360), ("Sketch Pad", 175)]
      if let stamp = try? Stamp(m.home, directory: true) {
        rows = sample.map { name, mb in
          let size = Int64(mb) * 1_000_000
          let snapshot = MaintenanceEntry.Snapshot(directory: stamp, size: size, count: mb,
                                                   latest: mb == 870 ? Date() : .distantPast)
          return MaintenanceEntry(id: URL(fileURLWithPath: "/Users/Example/Library/Caches/" + name),
            title: name, bundle: nil, size: size, snapshot: snapshot, note: "\(mb) items")
        }
      }
      loading = false
    #else
    let token = revision
    let section = scope, home = m.home, files = m.scan.files, excluded = m.protectedLocations
    let worker = Task.detached(priority: .utility) {
      let apps = section == .apps
        ? try AppInventory.discover(in: AppInventory.folders, library: home.child("Library")) : []
      let entries = try MaintenanceEntry.scan(section, home: home, apps: apps, files: files, excluded: excluded) { done, total in
        DispatchQueue.main.async {
          if scope == section && revision == token && loading { progress = (done, total) }
        }
      }
      var busy = Set<URL>()
      if section == .tools {
        let processes = try CacheTool.processes()
        for row in entries where row.toolActive(processes, home: home) { busy.insert(row.id) }
      }
      return (entries, busy)
    }
    do {
      let result = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
      guard !Task.isCancelled else { return }
      rows = result.0
      busyTools = result.1
    } catch {
      guard !Task.isCancelled else { return }
      self.error = error.localizedDescription
    }
    loading = false
    #endif
  }

  private func entry(_ row: MaintenanceEntry, index: Int) -> some View {
    let busy = active(row)
    let eligible = level.allows(row) && scope != .system
    return HStack(spacing: 10) {
      if eligible {
        Toggle(row.title, isOn: Binding(get: { chosen.contains(row.id) }, set: { value in
          if value { chosen.insert(row.id) } else { chosen.remove(row.id) }
        })).labelsHidden().disabled(busy)
      } else {
        Image(systemName: "lock").foregroundStyle(FloppyStyle.muted)
      }
      Circle().fill(MaintenanceChart.color(index)).frame(width: 9, height: 9)
      VStack(alignment: .leading, spacing: 3) {
        Text(row.title).font(.headline).lineLimit(1).truncationMode(.middle)
        Text(row.id.path).lineLimit(1).truncationMode(.middle).help(row.id.path)
        Text(row.protection ?? (busy ? (scope == .tools ? "Close active tools, then refresh" : "Quit the app first") :
             row.project != nil && !eligible ? "Choose Advanced to review npm dependencies" :
             row.snapshot != nil && !eligible ? "Outside this review level" : row.note))
          .font(.callout).foregroundStyle(busy ? FloppyStyle.amber : FloppyStyle.muted)
      }
      Spacer()
      Text(row.size == 0 ? "Unknown" : bytes(row.size)).monospacedDigit().fixedSize()
      Button("Reveal", systemImage: "folder") { reveal(row.id) }.labelStyle(.iconOnly)
    }.padding(.vertical, 4).contentShape(Rectangle())
      .onHover { inside in
        if inside { focus = row.id } else if focus == row.id { focus = nil }
      }
      .listRowBackground(focus == row.id ? FloppyStyle.selected : Color.clear)
  }
}

extension MaintenanceEntry {
  // Both manual and scheduled review produce the same checked directory.
  // Isolate it before deleting so an app recreating its cache at the old path
  // cannot accidentally lose new data. Never empty the user's Trash here.
  func finish(_ part: RemovalPart, title: String, home: URL, excluded: [URL],
              permanent: Bool, batch: UUID, db: Journal, control: Control) throws {
    guard let snapshot, snapshot.directory == part.stamp, part.directory, part.id == id,
          snapshot.size > 0, part.size == snapshot.size else { throw Problem("Refresh cache review.") }
    try control.checkpoint()
    if !permanent {
      try TrashRecord.move(part, title: title, bundle: bundle, batch: batch, db: db)
      return
    }

    let relative = id.pathComponents.dropFirst(home.pathComponents.count).joined(separator: "/")
    let allowed = bundle.map { Self.eligible($0) && Self.cachePaths($0).contains(relative) }
      ?? Self.tools.contains { $0.1 == relative }
    guard (allowed || (project?.modules == snapshot && id.name == "node_modules")),
      !ScanExclusions.overlaps(id, excluded), id.pathComponents.starts(with: home.pathComponents),
      try home.safeChild(relative).path == id.path else { throw Problem("Protected folder.") }

    let container = id.parent.child(".floppy-cleanup-" + UUID().uuidString)
    try part.checkCurrent()
    try fm.createDirectory(at: container, withIntermediateDirectories: false,
                           attributes: [.posixPermissions: 0o700])
    defer { _ = rmdir(container.path) }
    let staged = container.appendingPathComponent(id.name, isDirectory: true)
    try part.checkCurrent()
    try publish(id, staged)
    do {
      let current = try Snapshot.read(staged, home: home, excluded: excluded,
                                      npmRoot: project == nil ? nil : staged)
      // Moving the root updates ctime. Every child and the root inode,
      // modification time, count and total must still match the review.
      let expected = Snapshot(directory: current.directory, size: snapshot.size, count: snapshot.count,
                              signature: snapshot.signature, latest: snapshot.latest)
      try check(current.directory.key == part.stamp.key && current == expected
                && current.directory.modified == part.stamp.modified && current.directory.nanos == part.stamp.nanos, "Contents changed. Review the cache again.")
      try control.checkpoint()
      try check(try Stamp(staged, directory: true) == current.directory, "The staged cache changed.")
      try fm.removeItem(at: staged)
    } catch {
      if staged.exists {
        do { try publish(staged, id) }
        catch { throw Problem("Cleanup stopped. Check the original folder and \(staged.path).") }
      }
      throw error
    }
    do { try db.save(CacheDeletion(date: Date(), title: title, size: size, batch: batch)) }
    catch { throw Problem("Permanently deleted \(title), but couldn’t save the activity record.") }
  }
}
