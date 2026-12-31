import Core
import Foundation

struct RoomVolume: Identifiable {
  let id: String
  let device: Int32
  let url: URL
  let space: DiskHeadroom
  let target: Int64
  let apfs: Bool
  var pressure: Double { Double(max(0, target - space.free)) / Double(max(1, target)) }

  static func read(_ url: URL, policy: RoomPolicy) -> Self? {
    guard let info = DiskHeadroom.read(url),
          let values = try? url.resourceValues(forKeys: [.volumeUUIDStringKey, .volumeURLKey]),
          let id = values.volumeUUIDString, let volume = values.volume, let stamp = try? Stamp(url, directory: true)
    else { return nil }
    var data = statfs()
    let apfs = statfs(url.path, &data) == 0 && withUnsafeBytes(of: data.f_fstypename) {
      String(cString: $0.baseAddress!.assumingMemoryBound(to: CChar.self)) == "apfs"
    }
    return Self(id: id, device: stamp.device, url: volume, space: info,
                target: min(info.total, max(1, policy.targets[id] ?? info.goal)), apfs: apfs)
  }

  static func volumes(_ root: URL?, policy: RoomPolicy) -> [Self] {
    var paths = [root, fm.homeDirectoryForCurrentUser].compactMap { $0 }
    paths += (fm.mountedVolumeURLs(includingResourceValuesForKeys: [.volumeIsLocalKey],
                                   options: .skipHiddenVolumes) ?? []).filter {
      $0.path.hasPrefix("/Volumes/") && (try? $0.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal) == true
    }
    var seen = Set<String>()
    return paths.compactMap { read($0, policy: policy) }.filter { seen.insert($0.id).inserted }
      .sorted {
        if ($0.id == policy.preferredVolume) != ($1.id == policy.preferredVolume) { return $0.id == policy.preferredVolume }
        return $0.pressure == $1.pressure ? $0.id < $1.id : $0.pressure > $1.pressure
      }
  }
}

struct RoomInventory {
  struct Entry: Identifiable {
    let file: Item
    let reason: String?
    let bytes: Int64
    var id: URL { file.url }
  }
  struct Group: Identifiable {
    let id: URL
    let entries: [Entry]
    let eligible: [Entry]
    let size: Int64
    init(id: URL, entries: [Entry]) {
      self.id = id
      self.entries = entries
      eligible = entries.filter { $0.reason == nil }
      size = eligible.reduce(0) { RoomEstimate.add($0, $1.bytes) }
    }
  }

  var volumes = [RoomVolume]()
  var root: URL?
  var scanDevice: Int32?
  var scope = ""
  var groups = [Group]()
  var downloads = [DriveCache.Download]()
  var cacheError: String?
  var scanned = 0
  var skipped = 0
  var eligible: [Entry] { groups.flatMap(\.eligible) }

  static func groups(_ files: [Item], device: Int32, protected: Set<String>, pins: Set<URL>,
                     keepers: Set<URL>, policy: RoomPolicy, now: Date = Date()) throws -> [Group] {
    let excluded = ScanExclusions(protected)
    var seen = Set<String>(), folders = [URL: [Entry]]()
    for file in files where file.stamp.device == device {
      try Task.checkCancellation()
      guard seen.insert(file.stamp.key).inserted else { continue }
      let reason = RoomSource.reason(file, device: device, excluded: excluded, pinned: pins,
        keepers: keepers, ignored: policy.ignored, now: now)
      let size = reason == nil ? RoomSource.reclaimable(file.url, allocated: file.allocated) : 0
      folders[file.url.parent, default: []].append(Entry(file: file, reason: reason, bytes: size))
    }
    return folders.map { folder, entries in
      Group(id: folder, entries: entries.sorted {
        if ($0.reason == nil) != ($1.reason == nil) { return $0.reason == nil }
        if ($0.file.used == nil) != ($1.file.used == nil) { return $0.file.used != nil }
        if $0.file.date != $1.file.date { return $0.file.date < $1.file.date }
        return $0.file.name < $1.file.name
      })
    }.sorted {
      if $0.size != $1.size { return $0.size > $1.size }
      return $0.id.path < $1.id.path
    }
  }

  func suggested(for disk: RoomVolume) -> (Set<String>, Set<URL>) {
    var gap = disk.target - disk.space.free
    var local = Set<String>(), sources = Set<URL>()
    for entry in downloads where entry.stamp.device == disk.device && gap > 0 && local.count < 1000 {
      if local.insert(entry.id).inserted { gap -= entry.allocated }
    }
    for entry in eligible where entry.file.stamp.device == disk.device && gap > 0 && entry.bytes > 0 {
      if sources.insert(entry.id).inserted { gap -= entry.bytes }
    }
    return (local, sources)
  }

  func estimate(_ volume: RoomVolume, local: Set<String>, sources: Set<URL>, move: Bool) -> RoomEstimate {
    let files = eligible.filter { sources.contains($0.id) && $0.file.stamp.device == volume.device }
    let clean = downloads.filter { local.contains($0.id) && $0.stamp.device == volume.device }
    return RoomEstimate(free: volume.space.free, target: volume.target,
      clean: clean.reduce(0) { RoomEstimate.add($0, $1.allocated) },
      pending: move ? files.reduce(0) { RoomEstimate.add($0, $1.bytes) } : 0,
      upload: CloudFit.total(files.map(\.file)))
  }
}

struct RoomChoice: Identifiable {
  let fit: CloudFit
  let queued: Int64
  let measured: Date?
  let preferred, existing: Bool
  let recent: Date?
  let seconds: Double?
  let reason: String?
  var id: UUID { fit.id }
  var account: DriveAccount { fit.account }
  var allowed: Bool { reason == nil }
  var available: Int64? { fit.free.map { max(0, $0 - queued) } }

  // A lower ceiling set by the owner takes precedence over the app's transfer ceiling.
  static func limit(_ account: DriveAccount, _ policy: RoomPolicy) -> Int64 {
    let ceiling: Int64 = account.provider == .box ? 250_000_000 : 100_000_000_000
    return min(ceiling, policy.limits[account.id] ?? ceiling)
  }

  static func compatible(_ files: [Item], account: DriveAccount, policy: RoomPolicy) -> Bool {
    let limit = limit(account, policy)
    guard Set(files.map { $0.name.lowercased() }).count == files.count else { return false }
    return files.allSatisfy { item in
      let name = item.name
      return item.size > 0 && item.size <= limit && DriveFile.allowed(name)
        && name.utf8.count <= 240 && !name.hasSuffix(".") && !name.hasSuffix(" ")
        && name.rangeOfCharacter(from: .controlCharacters) == nil
        && name.rangeOfCharacter(from: CharacterSet(charactersIn: "\\:*?\"<>|")) == nil
    }
  }

  static func ranked(_ fits: [CloudFit], files: [Item], scope: String, policy: RoomPolicy,
                     activity: DriveActivity?, rows: [CloudPlacement], pauses: [ArchivePause],
                     now: Date = Date(), manual: Bool = false, control: PlacementControl, move: Bool) -> [Self] {
    let total = CloudFit.total(files)
    return fits.map { fit -> Self in
      let account = fit.account
      let queued = RoomEstimate.reserved(rows, account: account.id)
      let measured = activity?.space[account.remote]?.measured
      let verified = rows.filter { $0.finished && $0.account == account.id && $0.verifiedAt != nil }
      let previous = verified.filter { ($0.verifiedAt ?? .distantPast) > now.addingTimeInterval(-30 * 86400) }
      let last = previous.compactMap(\.verifiedAt).max()
      let existing = !files.isEmpty && files.allSatisfy { file in
        verified.contains { $0.source == file.url && $0.stamp == file.stamp && $0.version != nil }
      }
      let rates = previous.compactMap { row -> Double? in
        guard let end = row.verifiedAt, row.stamp.size >= 10_000_000 else { return nil }
        let duration = end.timeIntervalSince(row.reviewed)
        return duration > 0 && duration < 86400 ? Double(row.stamp.size) / duration : nil
      }.sorted()
      let seconds = rates.isEmpty ? nil : Double(total) / rates[rates.count / 2]
      let reason: String?
      if !policy.permits(account.id, scope: scope, manual: manual) {
        switch policy.owners[account.id] ?? .unknown {
        case .work: reason = "Work account · no permission for this folder"
        case .blocked: reason = "Blocked by your policy"
        default: reason = "Choose Personal or Work before planning"
        }
      } else if pauses.contains(where: { $0.account == account.id && ($0.until ?? .distantFuture) > now }) {
        reason = "Account paused · check Activity"
      } else if control.halted {
        reason = "New placements paused on this Mac"
      } else if control.stage(account.provider.rawValue) == .browse {
        reason = "Browse only · check Release Pilot"
      } else if move && control.stage(account.provider.rawValue) != .move {
        reason = "Choose Copy & Verify for this provider"
      } else if !compatible(files, account: account, policy: policy) {
        reason = "Check duplicate names, characters and the \(bytes(limit(account, policy))) file limit"
      } else if let block = fit.block {
        reason = block.rawValue
      } else if !RoomEstimate.fits(total, free: fit.free ?? 0, queued: queued) {
        reason = "Too little space after queue and reserve"
      } else { reason = nil }
      return Self(fit: fit, queued: queued, measured: measured, preferred: policy.preferred == account.id,
                  existing: existing, recent: last, seconds: seconds, reason: reason)
    }.sorted { lhs, rhs in
      if lhs.allowed != rhs.allowed { return lhs.allowed }
      if lhs.preferred != rhs.preferred { return lhs.preferred }
      if lhs.existing != rhs.existing { return lhs.existing }
      if (lhs.recent != nil) != (rhs.recent != nil) { return lhs.recent != nil }
      if lhs.seconds != rhs.seconds { return (lhs.seconds ?? .infinity) < (rhs.seconds ?? .infinity) }
      if lhs.available != rhs.available { return (lhs.available ?? -1) > (rhs.available ?? -1) }
      return lhs.id.uuidString < rhs.id.uuidString
    }
  }

  var reasons: String {
    if let reason { return reason }
    var parts = [String]()
    if preferred { parts.append("Preferred") }
    if existing { parts.append("Earlier verified copy") }
    if recent != nil { parts.append("Recent success") }
    if let seconds { parts.append("~\(max(1, Int(ceil(seconds / 60)))) min from history") }
    parts += ["Fits with reserve", "Allowed for this folder"]
    return parts.prefix(2).joined(separator: " · ")
  }

  func behind(_ top: Self) -> String {
    if preferred != top.preferred { return "Preferred drive ranks first" }
    if existing != top.existing { return "Earlier verified copy ranks first" }
    if (recent == nil) != (top.recent == nil) { return "No recent success" }
    if seconds != top.seconds { return "Slower or unknown transfer time" }
    return available == top.available ? "Equal fit · stable order" : "Less room after queue"
  }
}

struct RoomReview {
  let batch: UUID
  let scope, volume: String
  let move, reopen: Bool
  let free, queued: Int64
  func matches(_ choice: RoomChoice) -> Bool {
    choice.allowed && choice.fit.free == free && choice.queued == queued
  }
}

extension Model {
  var roomScope: String {
    guard let root = selectionRoot else { return "" }
    return (try? RoomPolicy.scope(root)) ?? ""
  }

  func changeRoomPolicy(_ update: (inout RoomPolicy) -> Void) {
    guard busy == nil, let journal else { return }
    do {
      var next = roomPolicy
      try journal.transaction {
        try check(try RoomPolicy.load(journal) == roomPolicy, "Storage choices changed. Reopen the plan.")
        update(&next)
        try journal.save(next)
      }
      roomPolicy = next
    } catch { alert = error.localizedDescription }
  }

}

extension CloudHub {
  func choices(_ files: [Item], model: Model, scope: String, manual: Bool = false, move: Bool = false) -> [RoomChoice] {
    RoomChoice.ranked(fits(size: CloudFit.total(files)), files: files, scope: scope, policy: model.roomPolicy,
                      activity: activity, rows: model.placements, pauses: model.archivePauses, manual: manual,
                      control: model.placementControl, move: move)
  }
  func protectedForPlanning(_ model: Model) -> Set<String> {
    model.storageExclusions.union(model.pinnedFolders).union(workspaces.map { $0.url.path }).union([disk.root.path])
  }
}
