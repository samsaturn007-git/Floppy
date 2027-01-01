import Core
import Darwin
import Foundation

enum DiskGroup: String, CaseIterable, Identifiable, Codable {
  case developer = "Developer"
  case system = "System & Library"
  case support = "App data"
  case caches = "Caches & temp"
  case home = "Home files"
  case apps = "Applications"
  case media = "Media"
  case containers = "App containers"
  case trash = "Bin"
  case remainder = "Unmeasured"

  var id: Self { self }
}

struct DiskEntry: Identifiable, Codable {
  var name: String
  var url: URL?
  var size: Int64
  var children: [DiskEntry] = []
  var isDirectory = false
  var canExplore: Bool {
    guard isDirectory, let url else { return false }
    return url.pathExtension.lowercased() != "photoslibrary"
  }
  var id: String { url?.path ?? name }
}

struct MapFolder {
  let entry: DiskEntry
  let omitted: Int
  let changed: Bool
}

// Keep the breadcrumb trail with a running measurement. The map can be
// dismissed while the task runs, then pick up the result exactly once.
struct MapMeasurement {
  let id = UUID()
  let request: DiskEntry
  let group: DiskGroup?
  var folders: [MapFolder]
  var measured: Int64 = 0
  var finished = false
  var fraction: Double? {
    request.size > 0 ? min(0.99, Double(measured) / Double(request.size)) : nil
  }
  var status: String {
    let percent = fraction.map { "About \(Int($0 * 100))% of previous size. " } ?? ""
    return percent + bytes(measured) + " measured"
  }
}

struct DiskSlice: Identifiable {
  let id: DiskGroup
  let size: Int64
  let entries: [DiskEntry]
}

struct DiskAccounting: Codable {
  var volumes: [DiskEntry] = []
  var dataBytes: Int64?
  var snapshots: Int?
}

struct DiskUsage: Codable {
  var entries: [DiskGroup: [DiskEntry]] = [:]
  var accounting = DiskAccounting()
  // Counts are per location, never byte estimates for unreadable files.
  var blocked: [String: Int] = [:]
  var skipped: [String: Int] = [:]
  var errors = 0
  var additional: [String: Int64] = [:]
  var measured: Int64 { entries.values.joined().reduce(0) { $0 + $1.size } }
  mutating func failed(_ label: String, _ code: Int32) {
    if code == EPERM || code == EACCES {
      blocked[label, default: 0] += 1
    } else if code != ENOENT {
      errors += 1
    }
  }
  var locations = 0, completed = 0
  var fraction: Double? { locations > 0 ? Double(completed) / Double(locations) : nil }
  var progressText: String {
    guard let fraction else { return "Finding locations…" }
    return "\(Int(100 * fraction))% · \(completed) of \(locations) locations"
  }
  var current: String?
  var finished: Date?
  var interrupted = false

  // Shared APFS blocks can make estimates exceed physical usage. In that case
  // capacity bars show the true used/free split and leave estimates to the chart.
  func capacitySlices(used: Int64) -> [DiskSlice] {
    let amount = measured
    guard amount > 0, amount <= used else { return [] }
    return slices(used: used).filter { $0.size > 0 }
  }

  func slices(used: Int64) -> [DiskSlice] {
    let groups = entries
    var result = DiskGroup.allCases.compactMap { key -> DiskSlice? in
      guard let list = groups[key], !list.isEmpty else { return nil }
      return DiskSlice(
        id: key, size: list.reduce(0) { $0 + $1.size },
        entries: list.sorted { $0.size > $1.size })
    }
    let remaining = used - result.reduce(0) { $0 + $1.size }
    result.sort { $0.size == $1.size ? $0.id.rawValue < $1.id.rawValue : $0.size > $1.size }
    if remaining > 0 {
      result.append(DiskSlice(id: .remainder, size: remaining, entries: []))
    }
    return result
  }
}

// Keep a bounded preview for the whole disk. The map requests one complete level at a time.
struct DiskMeter {
  private struct FileID: Hashable {
    let device: dev_t
    let inode: ino_t
  }
  private var links = Set<FileID>()
  private var protectedPaths = ScanExclusions()
  var excluded: Set<String> = [] { didSet { protectedPaths = ScanExclusions(excluded) } }
  private(set) var usage = DiskUsage()

  // APFS reports shared container space through statfs. Use the volume allocations
  // themselves and match the home device, never a similarly named external disk.
  static func accounting(from data: Data, device: String) -> DiskAccounting {
    guard
      let plist = try? PropertyListSerialization.propertyList(from: data, format: nil)
        as? [String: Any],
      let containers = plist["Containers"] as? [[String: Any]]
    else { return DiskAccounting() }
    let labels = [
      "System": "macOS", "Preboot": "Startup resources", "Recovery": "macOS Recovery",
      "VM": "Virtual memory", "Update": "System updates",
    ]
    for container in containers {
      guard let volumes = container["Volumes"] as? [[String: Any]],
        volumes.contains(where: { $0["DeviceIdentifier"] as? String == device })
      else { continue }
      var grouped = [String: Int64]()
      var dataBytes: Int64?
      var sum: Int64 = 0
      var complete = true
      for volume in volumes {
        guard let size = volume["CapacityInUse"] as? Int64, size >= 0,
          let id = volume["DeviceIdentifier"] as? String
        else {
          complete = false
          continue
        }
        sum += size
        if id == device {
          dataBytes = size
          continue
        }
        let role = (volume["Roles"] as? [String])?.first ?? ""
        let label = labels[role] ?? ("Other APFS volume · " + (volume["Name"] as? String ?? id))
        if size > 0 { grouped[label, default: 0] += size }
      }
      if complete, let capacity = container["CapacityCeiling"] as? Int64,
        let free = container["CapacityFree"] as? Int64, capacity - free > sum
      {
        grouped["APFS container overhead"] = capacity - free - sum
      }
      let allocations = grouped.map { DiskEntry(name: $0.key, size: $0.value) }
      return DiskAccounting(volumes: allocations, dataBytes: dataBytes)
    }
    return DiskAccounting()
  }

  private static func diskInfo(_ arguments: [String]) -> Data? {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/sbin/diskutil")
    process.arguments = arguments
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    do { try process.run() } catch { return nil }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return process.terminationStatus == 0 ? data : nil
  }

  private static func systemVolumes(home: URL) -> DiskAccounting {
    var stats = statfs()
    guard statfs(home.path, &stats) == 0 else { return DiskAccounting() }
    let device = withUnsafeBytes(of: &stats.f_mntfromname) { raw in
      String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self).split(separator: "/").last
    }
    guard let device, let data = diskInfo(["apfs", "list", "-plist"]) else {
      return DiskAccounting()
    }
    var report = accounting(from: data, device: String(device))
    if report.dataBytes != nil,
      let snapshots = diskInfo(["apfs", "listSnapshots", "-plist", String(device)]),
      let table = try? PropertyListSerialization.propertyList(from: snapshots, format: nil)
        as? [String: Any]
    {
      report.snapshots = (table["Snapshots"] as? [Any])?.count
    }
    return report
  }

  static func folder(
    _ url: URL, home: URL, excluding exclusions: Set<String>, progress: (Int64) -> Void = { _ in }
  ) throws -> (entry: DiskEntry, omitted: Int) {
    var homeInfo = stat(), info = stat()
    guard lstat(home.path, &homeInfo) == 0, lstat(url.path, &info) == 0,
      info.st_mode & S_IFMT == S_IFDIR, info.st_dev == homeInfo.st_dev,
      info.st_flags & UInt32(SF_DATALESS) == 0, !url.inVault,
      url.pathExtension.lowercased() != "photoslibrary"
    else { throw Problem("This folder is unavailable or outside the storage scan.") }
    var meter = DiskMeter()
    meter.excluded = exclusions
    try meter.measure(url, group: .home, device: homeInfo.st_dev, allChildren: true) { progress($0.measured) }
    try Task.checkCancellation()
    let result = meter.usage
    let omitted = result.blocked.values.reduce(0, +) + result.skipped.values.reduce(0, +)
      + result.errors
    guard let entry = result.entries[.home]?.first else {
      throw Problem(omitted == 0 ? "No allocated files remain in this folder."
        : "No files could be measured here. Some items were inaccessible or excluded.")
    }
    return (entry, omitted)
  }

  mutating func measure(
    _ url: URL, group: DiskGroup, device: dev_t, label: String? = nil,
    extra: String? = nil, allChildren: Bool = false, progress: (DiskUsage) -> Void = { _ in }
  ) throws {
    try Task.checkCancellation()
    var info = stat()
    let name = label ?? url.lastPathComponent
    guard !protectedPaths.covers(url.path),
      !url.isSync
    else {
      usage.skipped["Synced folders and vaults", default: 0] += 1
      return
    }
    guard lstat(url.path, &info) == 0 else {
      usage.failed(name, errno)
      return
    }
    guard info.st_dev == device, info.st_mode & S_IFMT != S_IFLNK else { return }
    if info.st_flags & UInt32(SF_DATALESS) != 0 {
      usage.skipped["Cloud-only items", default: 0] += 1
      return
    }
    var total: Int64 = 0
    var children = [DiskEntry]()
    var next = Date().addingTimeInterval(0.45)
    var count = 0
    try url.withUnsafeFileSystemRepresentation { path in
      guard let path else { return }
      let roots: [UnsafeMutablePointer<CChar>?] = [UnsafeMutablePointer(mutating: path), nil]
      guard let tree = fts_open(roots, FTS_NOCHDIR | FTS_PHYSICAL | FTS_XDEV, nil)
      else {
        usage.failed(name, errno)
        return
      }
      defer { fts_close(tree) }
      var before: Int64 = 0
      while let node = fts_read(tree) {
        count += 1
        if count == 1 || count % 1024 == 0 {
          try Task.checkCancellation()
          if Date() >= next {
            var partial = usage
            if total > 0 {
              partial.entries[group, default: []].append(
                DiskEntry(name: name, url: url, size: total,
                          isDirectory: info.st_mode & S_IFMT == S_IFDIR))
            }
            progress(partial)
            next = Date().addingTimeInterval(0.45)
          }
        }
        let entry = node.pointee
        let kind = Int32(entry.fts_info)
        if kind == FTS_D {
          let folder = String(cString: entry.fts_path)
          if entry.fts_level == 1 { before = total }
          if let file = entry.fts_statp?.pointee, file.st_flags & UInt32(SF_DATALESS) != 0 {
            usage.skipped["Cloud-only folders", default: 0] += 1
            fts_set(tree, node, FTS_SKIP)
            continue
          }
          if protectedPaths.matches(folder) || folder.hasSuffix(".floppykit")
            || folder.hasSuffix("/Dropbox") || folder.hasSuffix("/OneDrive")
            || (entry.fts_level <= 1 && access(folder + "/" + Vault.header, F_OK) == 0)
          {
            usage.skipped["Synced folders and vaults", default: 0] += 1
            fts_set(tree, node, FTS_SKIP)
          }
          continue
        }
        if kind == FTS_ERR || kind == FTS_DNR || kind == FTS_NS {
          let reason = entry.fts_errno
          // Retain just the first folder below a broad location when reporting a denial.
          let first = String(cString: entry.fts_path).dropFirst(url.path.count + 1).split(
            separator: "/"
          ).first
          let scope =
            ["Library/Application Support", "/Library", "/private/var/db"].contains(name)
            ? first.map { name + "/" + $0 } ?? name : name
          usage.failed(scope, reason)
          continue
        }
        if kind == FTS_F, let file = entry.fts_statp?.pointee, file.st_dev == device {
          if file.st_nlink > 1
            && !links.insert(FileID(device: file.st_dev, inode: file.st_ino)).inserted
          {
            continue
          }
          if entry.fts_level == 1 { before = total }
          total += file.st_blocks * 512
        } else if kind != FTS_DP {
          continue
        }
        if entry.fts_level == 1 && total > before {
          let child = URL(
            fileURLWithPath: String(cString: entry.fts_path), isDirectory: kind == FTS_DP)
          children.append(
            DiskEntry(name: child.lastPathComponent, url: child, size: total - before,
                      isDirectory: kind == FTS_DP))
          if !allChildren && children.count >= 100 {
            children = Array(children.sorted { $0.size > $1.size }.prefix(25))
          }
        }
      }
    }
    if total > 0 {
      if let extra { usage.additional[extra, default: 0] += total }
      children.sort { $0.size == $1.size ? $0.name < $1.name : $0.size > $1.size }
      var largest = allChildren ? children : Array(children.prefix(25))
      let rest = total - largest.reduce(0) { $0 + $1.size }
      if !largest.isEmpty && rest > 0 {
        largest.append(DiskEntry(name: "Other items", size: rest))
      }
      usage.entries[group, default: []].append(
        DiskEntry(name: name, url: url, size: total, children: largest,
                  isDirectory: info.st_mode & S_IFMT == S_IFDIR))
    }
  }

  struct Root {
    let url: URL
    let group: DiskGroup
    var label: String?
    var extra: String?
  }

  // Enumerate first. The lists below classify entries, they do not limit coverage.
  private mutating func children(_ parent: URL, device: dev_t) -> [URL] {
    var info = stat()
    guard lstat(parent.path, &info) == 0, info.st_dev == device,
      info.st_mode & S_IFMT == S_IFDIR, info.st_flags & UInt32(SF_DATALESS) == 0,
      !protectedPaths.covers(parent.path)
    else { return [] }
    guard let directory = opendir(parent.path) else {
      usage.failed(parent.name, errno)
      return []
    }
    defer { closedir(directory) }
    var result = [URL]()
    while let entry = readdir(directory) {
      let name = withUnsafeBytes(of: &entry.pointee.d_name) { raw in
        String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
      }
      if name == "." || name == ".." { continue }
      result.append(parent.appendingPathComponent(name, isDirectory: false))
    }
    return result.sorted { $0.path < $1.path }
  }

  mutating func homeRoots(_ home: URL, device: dev_t) -> [Root] {
    let tools: Set<String> = [
      ".npm", ".nvm", ".gradle", ".cargo", ".rustup", ".pyenv", ".bun",
      ".pub-cache", ".m2", ".swiftpm", ".yarn", ".vscode", ".android", "go", "Developer",
      "Projects",
    ]
    let known: Set<String> = [
      ".local", ".config", ".ollama", ".codex", ".docker", ".lmstudio", ".claude",
    ]
    let support: Set<String> = [
      "Application Support", "Preferences", "Fonts", "Saved Application State",
      "HTTPStorages", "WebKit", "Google",
    ]
    var roots = [Root]()
    for item in children(home, device: device) {
      let name = item.name
      switch name {
      case "Library":
        for folder in children(item, device: device) {
          let leaf = folder.name
          switch leaf {
          case "Caches", "Logs": roots.append(Root(url: folder, group: .caches))
          case "Developer", "Android", "Java", "pnpm", "Python", "org.swift.swiftpm":
            roots.append(Root(url: folder, group: .developer, label: "Library/" + leaf))
          case "Containers", "Group Containers", "Daemon Containers":
            roots.append(Root(url: folder, group: .containers, extra: leaf))
          case "CloudStorage", "Mobile Documents":
            usage.skipped["Cloud provider locations", default: 0] += 1
          default:
            roots.append(
              Root(
                url: folder, group: .support, label: "Library/" + leaf,
                extra: support.contains(leaf) ? nil : "Other user Library data"))
          }
        }
      case "Applications":
        roots.append(Root(url: item, group: .apps, label: "Personal Applications"))
      case "Music", "Movies", "Pictures": roots.append(Root(url: item, group: .media))
      case ".Trash": roots.append(Root(url: item, group: .trash, label: "Bin", extra: "Bin"))
      case ".cache": roots.append(Root(url: item, group: .caches))
      case "iCloud Drive": usage.skipped["Cloud provider locations", default: 0] += 1
      case _ where tools.contains(name): roots.append(Root(url: item, group: .developer))
      case _ where name.hasPrefix("."):
        roots.append(
          Root(url: item, group: .support, extra: known.contains(name) ? nil : "Hidden home items"))
      default: roots.append(Root(url: item, group: .home))
      }
    }
    return roots
  }

  private mutating func localRoots(home: URL, device: dev_t) -> [Root] {
    let mount = URL(fileURLWithPath: "/System/Volumes/Data", isDirectory: true)
    var info = stat()
    guard lstat(mount.path, &info) == 0, info.st_dev == device else { return [] }
    var roots = [Root]()
    // Use the regular Finder path for Data volume firmlinks when they refer to
    // the same directory. Never walk both names, other users or external mounts.
    func canonical(_ item: URL) -> URL {
      let alias = URL(
        fileURLWithPath: String(item.path.dropFirst(mount.path.count)), isDirectory: true)
      var left = stat()
      var right = stat()
      if lstat(item.path, &left) == 0 && lstat(alias.path, &right) == 0,
        left.st_dev == right.st_dev, left.st_ino == right.st_ino
      {
        return alias
      }
      return item
    }
    for entry in children(mount, device: device) {
      let item = canonical(entry)
      switch entry.name {
      case "Applications": roots.append(Root(url: item, group: .apps, label: "Applications"))
      case "System": roots.append(Root(url: item, group: .system, label: "System resources"))
      case "Library": roots.append(Root(url: item, group: .system, label: "/Library"))
      case "opt": roots.append(Root(url: item, group: .developer, label: "/opt"))
      case "Users":
        for user in children(item, device: device) {
          if user.name == "Shared" && user.path != home.path {
            roots.append(Root(url: user, group: .home, label: "/Users/Shared"))
          } else if user.path != home.path && !user.name.hasPrefix(".") {
            usage.skipped["Other user accounts", default: 0] += 1
          }
        }
      case "Volumes", "home", "mnt", "Network": continue
      case "usr":
        for folder in children(entry, device: device) {
          let local = folder.name == "local"
          roots.append(
            Root(
              url: canonical(folder), group: local ? .developer : .system,
              label: "/usr/" + folder.name, extra: local ? nil : "Other system folders"))
        }
      case "private":
        for folder in children(item, device: device) {
          if folder.name == "var" {
            for sub in children(folder, device: device) where sub.name != "vm" {
              let cache = ["folders", "log", "tmp"].contains(sub.name)
              roots.append(
                Root(
                  url: sub, group: cache ? .caches : .system, label: "/private/var/" + sub.name,
                  extra: ["folders", "log", "db"].contains(sub.name) ? nil : "Other system folders")
              )
            }
          } else {
            let temp = folder.name == "tmp"
            roots.append(
              Root(
                url: folder, group: temp ? .caches : .system, label: "/private/" + folder.name,
                extra: temp ? nil : "Other system folders"))
          }
        }
      default:
        roots.append(
          Root(url: item, group: .system, label: "/" + item.name, extra: "Other system folders"))
      }
    }
    return roots
  }

  mutating func scan(home: URL, progress: (DiskUsage) -> Void) throws -> DiskUsage {
    var info = stat()
    guard lstat(home.path, &info) == 0 else { throw Problem("Home folder unavailable.") }
    usage.accounting = Self.systemVolumes(home: home)
    usage.entries[.system] = usage.accounting.volumes
    var roots = homeRoots(home, device: info.st_dev)
    roots += localRoots(home: home, device: info.st_dev)
    // Give newly discovered locations and long-running categories early visibility.
    func priority(_ root: Root) -> Int {
      if root.group == .trash { return 0 }
      if root.group == .containers { return 1 }
      if root.extra != nil { return 2 }
      if root.group == .apps { return 3 }
      return 4
    }
    roots.sort { priority($0) < priority($1) }
    var last = Date.distantPast
    var seenRoots = Set<FileID>()
    usage.locations = roots.count
    for target in roots {
      defer { usage.completed += 1 }
      let root = target.url
      var targetInfo = stat()
      if lstat(root.path, &targetInfo) == 0 {
        let id = FileID(device: targetInfo.st_dev, inode: targetInfo.st_ino)
        if targetInfo.st_mode & S_IFMT == S_IFDIR && !seenRoots.insert(id).inserted { continue }
      }
      let group = target.group
      let label = target.label
      usage.current = label ?? root.name
      if Date().timeIntervalSince(last) > 0.3
        || [
          "Downloads", "Desktop", "Documents", "Containers", "Group Containers", "Pictures",
          "Music", ".Trash",
        ].contains(root.name)
      {
        progress(usage)
        last = Date()
      }
      try measure(
        root, group: group, device: info.st_dev, label: label, extra: target.extra,
        progress: progress)
    }
    try Task.checkCancellation()
    usage.current = nil
    usage.finished = Date()
    return usage
  }
}

extension Model {
  var storageExclusions: Set<String> {
    Set(managedRoots.map { $0.standardizedFileURL.path }).union(scanOptions.excluded)
  }
  var automaticStorage: Bool {
    UserDefaults.standard.object(forKey: "autoMeasureStorage") as? Bool ?? false
  }
  func measureMapFolder(_ request: DiskEntry, group: DiskGroup?, folders: [MapFolder]) {
    guard mapTask == nil, let url = request.url else { return }
    let scan = MapMeasurement(request: request, group: group, folders: folders)
    mapMeasurement = scan
    let home = home, exclusions = storageExclusions
    mapTask = Task.detached(priority: .userInitiated) {
      let result = Result {
        try DiskMeter.folder(url, home: home, excluding: exclusions) { measured in
          DispatchQueue.main.async {
            guard self.mapMeasurement?.id == scan.id, self.mapTask != nil else { return }
            self.mapMeasurement?.measured = measured
          }
        }
      }
      await MainActor.run {
        guard !Task.isCancelled, self.mapMeasurement?.id == scan.id else { return }
        self.mapTask = nil
        switch result {
        case .success(let folder):
          var finished = scan
          finished.folders.append(MapFolder(entry: folder.entry, omitted: folder.omitted, changed: folder.entry.size != request.size))
          finished.finished = true
          self.mapMeasurement = finished
        case .failure(let error):
          self.mapMeasurement = nil
          self.alert = error.localizedDescription
        }
      }
    }
  }

  func stopMapFolder() {
    mapTask?.cancel()
    mapTask = nil
    mapMeasurement = nil
  }

  func mayLeaveMapFolder() -> Bool {
    guard let scan = mapMeasurement, mapTask != nil else { return true }
    guard confirm("Abort folder measurement?", "This stops measuring \(scan.request.name). Your files stay in place.",
                  "Abort Measurement", destructive: true) else { return false }
    if mapMeasurement?.id == scan.id { stopMapFolder() }
    return true
  }

  func measureStorage() {
    guard diskTask == nil else { return }
    guard mayLeaveMapFolder() else { return }
    mapMeasurement = nil
    refreshCapacity()
    let home = home
    let exclusions = storageExclusions
    savedDiskDate = nil
    diskGeneration &+= 1
    let generation = diskGeneration
    diskUsage = DiskUsage(current: fm.displayName(atPath: "/"))
    diskTask = Task.detached(priority: .utility) {
      var meter = DiskMeter()
      meter.excluded = exclusions
      do {
        let result = try meter.scan(home: home) { snapshot in
          DispatchQueue.main.async {
            guard self.diskGeneration == generation, self.diskTask != nil else { return }
            self.diskUsage = snapshot
          }
        }
        await MainActor.run {
          guard !Task.isCancelled else { return }
          self.diskTask = nil
          self.diskUsage = result
          self.saveSnapshot(.disk) { result }
          self.refreshCapacity()
        }
      } catch {
        await MainActor.run {
          guard !Task.isCancelled else { return }
          self.stopStorage()
        }
      }
    }
  }

  func stopStorage() {
    diskTask?.cancel()
    diskTask = nil
    diskUsage.current = nil
    diskUsage.interrupted = true
  }
}
