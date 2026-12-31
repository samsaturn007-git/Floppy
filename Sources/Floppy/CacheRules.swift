import Core
import CryptoKit
import IOKit.ps
import AppKit

struct CacheConditions {
  let idle: TimeInterval
  let externalPower: Bool
  let reviewing: Bool

  var ready: Bool { idle.isFinite && idle >= 300 && externalPower && !reviewing }

  @MainActor static func current(_ model: Model) -> Self {
    let power = IOPSCopyPowerSourcesInfo()?.takeRetainedValue()
    let source = power.flatMap { IOPSGetProvidingPowerSourceType($0)?.takeUnretainedValue() as String? }
    let reviewing = model.panel != nil || model.editingSchedule || model.welcome || model.showingSpaceHistory ||
      model.emptyingTrash || model.folderLoading || model.comparingLocal || NSApp?.modalWindow != nil ||
      NSApp?.windows.contains(where: { $0.attachedSheet != nil }) == true
    let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOHIDSystem"))
    var idle: TimeInterval = 0
    if service != 0 {
      defer { IOObjectRelease(service) }
      if let time = IORegistryEntryCreateCFProperty(service, "HIDIdleTime" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber {
        idle = time.doubleValue / 1_000_000_000
      }
    }
    return Self(idle: idle,
                externalPower: source == kIOPSACPowerValue, reviewing: reviewing)
  }
}

extension CacheSchedule {
  // Fingerprint the exact approved policy, without runtime counters or dates.
  // Missing approvals from earlier releases never grant authority.
  func signature(_ exclusions: Set<String>) -> String? {
    struct Policy: Encodable {
      let version = 1
      let home: String?
      let frequency: Frequency
      let tools: [String]
      let projects: [ScheduledProject]
      let apps: [ScheduledAppCache]
      let exclusions: [String]
      let threshold: Int
      let dryRun, permanent: Bool
    }
    let value = Policy(home: homeIdentity, frequency: frequency, tools: tools.map(\.rawValue).sorted(),
      projects: projects ?? [], apps: appCaches ?? [], exclusions: exclusions.sorted(),
      threshold: thresholdGB ?? 20, dryRun: dryRun != false, permanent: permanent == true)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    guard let data = try? encoder.encode(value) else { return nil }
    return hex(SHA256.hash(data: data))
  }
  func approved(_ exclusions: Set<String>) -> Bool {
    approval != nil && approval == signature(exclusions) && permanent != true &&
      [5, 10, 20, 50, 100].contains(thresholdGB ?? 20) &&
      (dryRun != false || (tools == [.go] && (projects ?? []).isEmpty && (appCaches ?? []).isEmpty))
  }

  // Automatic writes are file-scoped. An approved directory never approves
  // unrelated future contents. Only Go package archives with a matching
  // content-address, cache shard and package descriptor can enter Trash.
  static func generated(_ file: URL, in root: URL, now: Date, control: Control) throws -> RemovalPart {
    let key = String(file.name.dropLast(2))
    try check(file.parent.parent.standardizedFileURL.path == root.standardizedFileURL.path && file.name.hasSuffix("-d") &&
      key.count == 64 && key.allSatisfy { $0.isHexDigit } && file.parent.name == String(key.prefix(2))
      && eligibleForTrash(file) && !file.inVault, "Unrecognized or protected cache file.")
    let stamp = try Stamp(file)
    try check(try stamp.device == Stamp(root, directory: true).device &&
      Stamp(file.parent, directory: true).device == stamp.device &&
      now.timeIntervalSince(stamp.date) >= 7 * 86400, "Recent or unavailable output.")
    let input = try readHandle(file)
    defer { try? input.close() }
    let prefix = Data("!<arch>\n__.PKGDEF".utf8)
    try check(try input.read(upToCount: prefix.count) == prefix, "Not a compiled Go archive.")
    try check(try digest(file) { _, _ in try control.checkpoint() } == key && stamp.matches(file),
              "The generated file changed.")
    var info = stat()
    try check(lstat(file.path, &info) == 0, "Output unavailable.")
    let part = try RemovalPart(file, "Go build", directory: false, size: info.st_blocks * 512)
    try check(part.stamp == stamp, "Output changed.")
    return part
  }

  static func goOutputs(home: URL, excluded: [URL], now: Date, batch: UUID, control: Control,
                        db: Journal, dryRun: Bool, processes: () throws -> Set<String>,
                        eligible: () -> Bool) throws -> (Int, Int64, Int) {
    let root = try home.safeChild(CacheTool.go.rawValue)
    let base = try Stamp(root, directory: true)
    try check(try base.device == Stamp(home, directory: true).device && !ScanExclusions.overlaps(root, excluded)
              && !root.inVault && !root.isSync && root.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal == true,
              "Excluded or managed cache.")
    var count = 0, size: Int64 = 0, skipped = 0
    for directory in try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: []) {
      try control.checkpoint()
      guard directory.name.count == 2, directory.name.allSatisfy(\.isHexDigit),
            (try? Stamp(directory, directory: true).device) == base.device else { continue }
      for file in try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: []) where file.name.hasSuffix("-d") {
        try control.checkpoint()
        guard let part = try? generated(file, in: root, now: now, control: control) else { skipped += 1; continue }
        if !dryRun {
          try control.checkpoint()
          try check(try !CacheTool.go.active(processes()) && eligible()
                    && Stamp(home.safeChild(CacheTool.go.rawValue), directory: true).key == base.key
                    && eligibleForTrash(file), "The Mac, schedule or build changed. Remaining files kept.")
          try control.checkpoint()
          try TrashRecord.move(part, title: "Go build", batch: batch, db: db)
        }
        count += 1
        size += part.size ?? 0
        if count == 100 { return (count, size, skipped) }
      }
    }
    return (count, size, skipped)
  }

  static func execute(_ tools: Set<CacheTool>, home: URL, excluded: [URL], now: Date,
                      batch: UUID, control c: Control, db: Journal, projects: [ScheduledProject] = [],
                      appCaches: [ScheduledAppCache] = [], inventory: [Installed]? = nil,
                      dryRun: Bool = true, eligible: () -> Bool = { false },
                      appRunning: (String) -> Bool = ScheduledAppCache.running,
                      processes: () throws -> Set<String> = CacheTool.processes) -> String {
    var matched = 0, skipped = 0, size: Int64 = 0
    guard dryRun || (tools == [.go] && projects.isEmpty && appCaches.isEmpty && eligible()) else {
      return "Skipped · only verified Go output can move automatically"
    }
    do {
      for tool in CacheTool.allCases where tools.contains(tool) {
        try c.tick(0, tool.title)
        let running = try processes()
        if tool.active(running) { skipped += 1; continue }
        if tool == .go {
          let result = try goOutputs(home: home, excluded: excluded, now: now, batch: batch, control: c,
                                     db: db, dryRun: dryRun, processes: processes, eligible: eligible)
          matched += result.0
          size += result.1
          skipped += result.2
        } else if let entry = try? tool.review(home: home, excluded: excluded, running: running, now: now) {
          matched += 1
          size += entry.size
        } else { skipped += 1 }
      }
      for project in projects {
        try c.checkpoint()
        guard !ProjectCleanup.active(try processes()),
              let entry = try? project.review(home: home, excluded: excluded, now: now)
        else { skipped += 1; continue }
        matched += 1
        size += entry.size
      }
      if !appCaches.isEmpty {
        let apps = try inventory ?? AppInventory.discover(in: AppInventory.folders, library: home.child("Library"))
        let allowed = Set(ScheduledAppCache.candidates(home: home, excluded: excluded, inventory: apps))
        for cache in appCaches {
          try c.checkpoint()
          guard allowed.contains(cache), !appRunning(cache.bundle),
                let (entry, _) = try? cache.reviewed(home: home, excluded: excluded, now: now),
                !appRunning(cache.bundle) else { skipped += 1; continue }
          matched += 1
          size += entry.size
        }
      }
      try c.checkpoint()
      let action = dryRun ? "Dry run · \(matched) for review" : "\(matched) moved to Trash"
      return "\(action) (\(bytes(size))) · \(skipped) skipped"
    } catch is CancellationError { return "Stopped · see Recently Deleted for completed moves" }
    catch { return "Failed · check access, idle time and running tools. Review completed moves in Recently Deleted." }
  }
}
