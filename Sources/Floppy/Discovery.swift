import Core
import SwiftUI

// Remember the identity of a local folder, never its inventory.
struct StartupFolder: Codable, Identifiable {
  static let key = UUID(uuidString: "B9AF51C4-6762-432D-B24E-1EAA2ACA602D")!
  var id: UUID { Self.key }
  let location: Location

  init?(_ folder: URL, home: URL) {
    guard let local = try? Location(folder), !local.sync, !local.url.isSync,
      local.url.within(home), local.url.path != home.resolvingSymlinksInPath().path,
      !local.url.within(home.child("Library")), !local.url.inVault,
      !local.url.pathComponents.contains(where: { $0.hasPrefix(".") }),
      (try? local.url.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal) == true
    else { return nil }
    location = local
  }
}

// Use a common root for review and undo, but never enumerate the whole home
// directory. In particular, Library contains the mounted drive and its cache.
struct PersonalFolders {
  static let names = ["Downloads", "Desktop", "Documents", "Movies", "Pictures", "Music"]
  let roots: [URL]
  let skipped: [String]

  init(home: URL, excluded: Set<String>) throws {
    let exclusions = ScanExclusions(excluded)
    let device = try Stamp(home, directory: true).device
    var available = [URL](), skipped = [String]()
    for name in Self.names {
      try Task.checkCancellation()
      let folder = home.appendingPathComponent(name, isDirectory: true)
      guard !exclusions.covers(folder.path), !folder.isSync,
            let stamp = try? Stamp(folder, directory: true), stamp.device == device,
            !folder.inVault, let handle = opendir(folder.path) else {
        skipped.append(name)
        continue
      }
      closedir(handle)
      available.append(folder)
    }
    try check(!available.isEmpty, "No local personal folders available. Check access and Scan Options, or choose a folder.")
    roots = available
    self.skipped = skipped
  }
}

enum LaunchScan: String, CaseIterable, Codable {
  case last = "Last folder"
  case personal = "My files"
  case mac = "This Mac"

  var detail: String {
    switch self {
    case .last: "The last local folder you chose, or Downloads."
    case .personal: "Downloads, Desktop, Documents, Movies, Pictures and Music."
    case .mac: "Visible files in your home folder, including custom folders. Skips Library, apps, installed dependencies and sync locations."
    }
  }

  static func localExclusions(home: URL, excluded: Set<String>) -> Set<String> {
    excluded.union(["Library", "Applications", "iCloud Drive"].map { home.child($0).path })
  }
}

enum FolderPhase: Equatable {
  case checking, waiting
  case scanning

  var label: String {
    switch self {
    case .checking: "Checking folder access…"
    case .waiting: "Waiting for macOS access"
    case .scanning: "Scanning files…"
    }
  }
}

extension Model {
  // Opening a protected directory can block until the user responds to macOS.
  // Keep that wait off the main actor and separate from time spent reading files.
  nonisolated static func checkFolderAccess(_ folder: URL) throws {
    try Task.checkCancellation()
    guard let handle = opendir(folder.path) else {
      if errno == EACCES || errno == EPERM {
        throw Problem("Access denied. Choose the folder to grant access.")
      }
      throw Problem("Folder unavailable. Choose another folder.")
    }
    closedir(handle)
    try Task.checkCancellation()
  }

  func beginFolderAccess(_ folder: URL) {
    folderGeneration &+= 1
    savedFileDate = nil
    inventoryID = nil
    scanReading = .init()
    backgroundScan = false
    linkedDiskGeneration = nil
    folderTarget = folder
    folderIssue = nil
    folderPhase = .checking
    accessHint?.cancel()
    accessHint = Task { [weak self] in
      try? await Task.sleep(for: .seconds(1.5))
      guard !Task.isCancelled, self?.folderPhase == .checking else { return }
      self?.folderPhase = .waiting
    }
  }

  func endFolderAccess() {
    accessHint?.cancel()
    accessHint = nil
    folderPhase = nil
    backgroundScan = false
  }

  var automaticScan: Bool {
    UserDefaults.standard.object(forKey: "autoScanFolder") as? Bool ?? false
  }

  func prepareStartupFolder(base: URL? = nil, scope: LaunchScan? = nil) {
    guard automaticScan, selectionRoot == nil, folderTask == nil else { return }
    let base = base ?? home
    let mode = scope ?? (LaunchScan(rawValue: UserDefaults.standard.string(forKey: "launchScope") ?? "") ?? .last)
    let remembered = mode == .last ? try? journal?.load(StartupFolder.self).first : nil
    let folder = mode == .last ? remembered?.location.url ?? base.child("Downloads") : base
    guard !scanOptions.excludes(folder) else { return }
    let excluded = mode == .mac ? LaunchScan.localExclusions(home: base, excluded: storageExclusions) : storageExclusions
    let sync = drives.filter(\.sync).map(\.url)
    beginFolderAccess(folder)
    let id = folderGeneration
    folderTask = Task.detached(priority: .utility) {
      let result = Result { () throws -> Scan in
        let checked = try Location(folder)
        guard !sync.contains(where: { folder.within($0) }), !checked.sync, !folder.inVault,
          mode != .last || StartupFolder(folder, home: base) != nil,
          remembered == nil || remembered?.location.identity == checked.identity
        else { throw Problem("Choose a local folder to start scanning.") }
        try Self.checkFolderAccess(folder)
        let personal = mode == .personal ? try PersonalFolders(home: base, excluded: excluded) : nil
        DispatchQueue.main.async {
          guard self.folderTask != nil, self.folderGeneration == id else { return }
          self.folderPhase = .scanning
        }
        let result = try Scan.run(
          personal?.roots ?? [folder], inside: personal == nil, localOnly: true,
          excludedFolders: excluded, skipDependencies: mode == .mac, meter: self.meter(for: id)
        )
        try check(checked.connected, "The folder changed. Choose it again.")
        return result
      }
      await MainActor.run {
        guard !Task.isCancelled, self.folderGeneration == id else { return }
        self.endFolderAccess()
        self.folderTask = nil
        guard self.selectionRoot == nil else { return }
        switch result {
        case .success(let scan):
          self.selectionRoot = folder
          self.personalScan = mode == .personal
          self.macScan = mode == .mac
          self.scan = scan
          self.saveInventory()
          self.compareLocalIfRequested()
        case .failure(let error): self.folderIssue = error.localizedDescription
        }
      }
    }
  }

  func stopStartupFolder() {
    guard selectionRoot == nil else { return }
    folderTask?.cancel()
    folderTask = nil
    endFolderAccess()
    folderTarget = nil
    folderIssue = nil
  }

  func rememberFolder(_ folder: URL?) {
    guard let journal else { return }
    do {
      if automaticScan, let folder, !drives.contains(where: { $0.sync && folder.within($0.url) }),
        let remembered = StartupFolder(folder, home: home)
      {
        try journal.save(remembered)
      } else {
        try journal.remove(StartupFolder.key)
      }
    } catch { alert = error.localizedDescription }
  }

  func refreshPage() {
    refresh()
    switch route {
    case .page(.spaceMap): measureStorage()
    case .page(.apps): loadApplications()
    case .page(.clean), .page(.organize), .page(.overview):
      if route == .page(.overview) { measureStorage(); loadApplications() }
      if let root = selectionRoot, busy == nil {
        startScan(root, stay: true)
      } else if selectionRoot == nil {
        if folderPhase == .waiting || folderIssue != nil {
          chooseScan(stay: route == .page(.overview))
        } else {
          prepareStartupFolder()
        }
      }
    case .page(.automations): pollJobs()
    default: break
    }
  }
}

enum FileFocus: String, CaseIterable {
  case installers = "Older installers"
  case large = "Large files"
  case older = "Older files"
  case loose = "Loose files"
  case managed = "Tool data"
  case duplicates = "Duplicates"

  var title: String {
    switch self {
    case .installers: return "Review older installers"
    case .large: return "Back up large files"
    case .older: return "Review older files"
    case .loose: return "Organize loose files"
    case .managed: return "Review build files and logs"
    case .duplicates: return "Review exact duplicates"
    }
  }
  var detail: String {
    switch self {
    case .installers:
      return "No recorded changes or access for 30 days. Check whether you still need them."
    case .large:
      return "Files of 100 MB or more. Verify a copy on another disk before clearing space."
    case .older: return "No recent access or changes in 90 days. Consider an archive."
    case .loose: return "Preview suggested folders for files at the top level."
    case .managed: return "Inspect these files in the app that created them."
    case .duplicates:
      return "Select two files in a match group or review the first pair. Keep one copy."
    }
  }
  var icon: String {
    switch self {
    case .installers: "shippingbox"
    case .large: "externaldrive"
    case .older: "archivebox"
    case .loose: "folder.badge.gearshape"
    case .managed: "hammer"
    case .duplicates: "doc.on.doc"
    }
  }
}

struct DiskHeadroom {
  let name: String
  let total, free: Int64
  var goal: Int64 { min(total, max(15_000_000_000, min(total / 10, 50_000_000_000))) }
  var shortfall: Int64 { max(0, goal - free) }
  var pressure: Double { Double(shortfall) / Double(max(1, goal)) }

  static func read(_ url: URL) -> Self? {
    guard let v = try? url.resourceValues(forKeys: [.volumeNameKey, .volumeTotalCapacityKey,
      .volumeAvailableCapacityKey, .volumeIsLocalKey, .volumeIsReadOnlyKey]),
          v.volumeIsLocal == true, v.volumeIsReadOnly == false,
          let total = v.volumeTotalCapacity, let free = v.volumeAvailableCapacity,
          total > 0, free >= 0, free <= total else { return nil }
    return Self(name: v.volumeName ?? "Local disk", total: Int64(total), free: Int64(free))
  }
}

struct FileIdeas {
  struct Summary: Identifiable {
    let id: FileFocus
    var count = 0
    var allocated: Int64 = 0
  }
  var suggestions = [FileFocus: Summary]()
  var categories = [String: Int64]()
  struct ReviewTotal {
    var count = 0
    var allocated: Int64 = 0
  }
  var review = [CleanupGroup: ReviewTotal]()
  var cloudCandidate: Item?
  var candidateBytes: Int64 = 0
  var candidateDisk: DiskHeadroom?
  var possibleMatches = false
  var reviewPlan: CleanupSelection?
  var reviewBytes: Int64 = 0
  var rankedGroups: [CleanupGroup] {
    CleanupGroup.allCases.sorted {
      let a = review[$0]?.allocated ?? -1, b = review[$1]?.allocated ?? -1
      return a > b
    }
  }

  private mutating func include(_ group: CleanupGroup, bytes: Int64) {
    review[group, default: ReviewTotal()].count += 1
    review[group, default: ReviewTotal()].allocated += bytes
  }

  var ranked: [Summary] {
    suggestions.values.sorted {
      if $0.id == .duplicates || $1.id == .duplicates {
        return $0.id == .duplicates && $1.id != .duplicates
      }
      if $0.id == .loose || $1.id == .loose { return $1.id == .loose && $0.id != .loose }
      return $0.allocated == $1.allocated
        ? $0.id.rawValue < $1.id.rawValue : $0.allocated > $1.allocated
    }
  }

  static func reviewKind(_ f: Item, now: Date) -> FileFocus? {
    guard !f.linked, !f.url.isSync, f.allocated > 0 else { return nil }
    if ["Developer", "Caches & logs"].contains(f.category) { return .managed }
    guard f.readyToOrganize else { return nil }
    let age = now.timeIntervalSince(max(f.date, f.stamp.date))
    if f.category == "Installers", age >= 30 * 86400 { return .installers }
    if f.size >= 100_000_000 { return .large }
    if age >= 90 * 86400 { return .older }
    return nil
  }

  static func compute(_ files: [Item], duplicates: [URL: Int], now: Date, root: URL? = nil,
                      managed: [URL] = [], pins: Set<URL> = [], ignored: Set<String> = [],
                      excluded: Set<String> = []) -> Self {
    var result = Self()
    let protected = ScanExclusions(excluded)
    var seen = Set<String>()
    var sizes = Set<Int64>()
    var kept = Set<Int>()
    var volumes = [Int32: DiskHeadroom]()
    var unavailable = Set<Int32>()
    for file in files {
      if Task.isCancelled { break }
      let unique = seen.insert(file.stamp.key).inserted
      result.categories[file.category, default: 0] += unique ? file.allocated : 0
      let space = unique ? file.allocated : 0
      if file.size >= 100_000_000 { result.include(.large, bytes: space) }
      if file.category == "Installers" { result.include(.installers, bytes: space) }
      if let group = CleanupGroup.capture(file) { result.include(group, bytes: space) }
      if CleanupGroup.oldDownload(file, now: now) { result.include(.downloads, bytes: space) }
      guard unique, !file.linked else { continue }
      if !result.possibleMatches && file.size > 0 && !sizes.insert(file.size).inserted {
        result.possibleMatches = true
      }
      if file.loose { result.add(.loose, file.allocated) }
      if let group = duplicates[file.id] {
        // One copy per group must remain.
        let extra = kept.insert(group).inserted ? 0 : file.allocated
        result.add(.duplicates, extra)
        result.include(.copies, bytes: extra)
      } else if let kind = reviewKind(file, now: now) {
        result.add(kind, file.allocated)
        let device = file.stamp.device
        guard kind == .large, ["Audio", "Images", "Videos", "Archives"].contains(file.category),
              now.timeIntervalSince(max(file.date, file.modified)) >= 90 * 86400,
              !file.url.pathComponents.contains("Library"), !unavailable.contains(device) else { continue }
        guard let disk = volumes[device] ?? DiskHeadroom.read(file.url) else {
          unavailable.insert(device)
          continue
        }
        volumes[device] = disk
        let previous = result.candidateDisk?.pressure ?? 0
        guard disk.pressure > previous || (disk.pressure == previous && file.allocated > result.candidateBytes),
              !managed.contains(where: { file.url.within($0) }),
              RoomSource.reason(file, device: device, excluded: protected, pinned: pins,
                                keepers: [], ignored: ignored, now: now) == nil else { continue }
        let reclaimable = RoomSource.reclaimable(file.url, allocated: file.allocated)
        guard reclaimable > 0, disk.pressure > previous || reclaimable > result.candidateBytes else { continue }
        result.candidateBytes = reclaimable
        result.candidateDisk = disk
        result.cloudCandidate = file
      }
    }
    if let root, !result.review.isEmpty, !Task.isCancelled {
      result.reviewPlan = try? CleanupSelection.combined(root: root, files: files, matches: duplicates,
        now: now, groups: Set(result.review.keys), preference: .oldest)
      result.reviewBytes = result.reviewPlan?.items.reduce(0) { $0 + $1.allocated } ?? 0
    }
    return result
  }

  private mutating func add(_ kind: FileFocus, _ bytes: Int64) {
    var summary = suggestions[kind] ?? Summary(id: kind)
    summary.count += 1
    summary.allocated += bytes
    suggestions[kind] = summary
  }
}

extension Item {
  var readyToOrganize: Bool {
    !linked && !url.isSync && !["Developer", "Caches & logs"].contains(category)
      && FolderJob.stableType(url)
  }
  var loose: Bool { !relative.contains("/") && readyToOrganize }
  var modified: Date { stamp.date }
  var formatName: String {
    url.pathExtension.isEmpty ? "No extension" : url.pathExtension.uppercased()
  }
  var parentName: String { (relative as NSString).deletingLastPathComponent }
}

extension Model {
  var pinnedFolders: Set<String> { Set(jobs.filter { $0.pin && !$0.paused }.map { $0.location.url.path }) }

  var managedRoots: [URL] {
    drives.filter { $0.sync || $0.vault }.map(\.url) + connectedFolders
  }

  func refreshIdeas() {
    ideasTask?.cancel()
    let files = scan.files
    let groups = duplicates
    let managed = managedRoots
    let excluded = storageExclusions.union(pinnedFolders)
    let ignored = roomPolicy.ignored, pins = roomPins
    let root = selectionRoot
    let now = Date()
    referenceDate = now
    if files.isEmpty || folderLoading {
      ideas = FileIdeas()
      return
    }
    ideasTask = Task.detached(priority: .utility) {
      let calculated = FileIdeas.compute(files, duplicates: groups, now: now, root: root, managed: managed,
                                         pins: pins, ignored: ignored, excluded: excluded)
      await MainActor.run {
        guard !Task.isCancelled else { return }
        self.ideas = calculated
      }
    }
  }
  func show(_ focus: FileFocus) {
    route = .page(focus == .loose ? .organize : .clean)
    fileFilter = focus.rawValue
  }
}

// Review groups intentionally overlap. A large recording can be found by
// either route, so their sizes are never added together as a savings claim.
enum CleanupGroup: String, CaseIterable, Identifiable {
  case large = "100 MB or More"
  case copies = "Duplicates"
  case screenshots = "Screenshots"
  case recordings = "Screen recordings"
  case downloads = "Old downloads"
  case installers = "Installers"

  var id: String { rawValue }
  var title: String { self == .large ? "Large files" : rawValue }
  var description: String {
    switch self {
    case .large: "100 MB and larger"
    case .copies: "Exact content matches"
    case .screenshots: "Screen captures"
    case .recordings: "Recorded videos"
    case .downloads: "Unchanged for 90 days"
    case .installers: "Disk images and packages"
    }
  }
  var icon: String {
    switch self {
    case .large: "doc.text.fill"
    case .copies: "square.on.square.fill"
    case .screenshots: "camera.viewfinder"
    case .recordings: "video.fill"
    case .downloads: "arrow.down.circle.fill"
    case .installers: "shippingbox.fill"
    }
  }
  var color: Color {
    if let series = FloppyStyle.artworkSeries {
      return switch self {
      case .large: FloppyStyle.colors.graph
      case .copies: series.secondary
      case .screenshots: series.deep
      case .recordings: series.cool
      case .downloads: series.tertiary
      case .installers: series.soft
      }
    }
    return switch self {
    case .large: Color(light: 0x2657C9, dark: 0x86B3FF)
    case .copies: Color(light: 0x7642BD, dark: 0xC99BFF)
    case .screenshots: Color(light: 0x027975, dark: 0x53DBCB)
    case .recordings: Color(light: 0xAD3B64, dark: 0xF08BAF)
    case .downloads: FloppyStyle.amber
    case .installers: FloppyStyle.jade
    }
  }

  static func capture(_ f: Item) -> Self? {
    guard f.category == "Images" || f.category == "Videos" else { return nil }
    if f.screenCapture { return f.category == "Images" ? .screenshots : .recordings }
    let name = f.url.deletingPathExtension().name.lowercased()
    let prefixes = f.category == "Images"
      ? ["screenshot", "screen shot", "cleanshot", "simulator screenshot"]
      : ["screen recording", "screenrecording", "cleanshot", "simulator screen recording"]
    guard prefixes.contains(where: { prefix in
      guard name.hasPrefix(prefix) else { return false }
      return name.dropFirst(prefix.count).first.map { " -_(".contains($0) || $0.isNumber } ?? true
    }) else { return nil }
    return f.category == "Images" ? .screenshots : .recordings
  }

  static func oldDownload(_ f: Item, now: Date) -> Bool {
    now.timeIntervalSince(f.modified) >= 90 * 86400
      && f.url.pathComponents.dropLast().contains("Downloads")
  }
}

extension ScanMeter.Reading {
  var spoken: String {
    let amount = fraction.map { $0 >= 1 ? "Finishing. " : "About \(min(99, Int(($0 * 100).rounded()))) percent complete. " }
    return (amount ?? "") + "\(files.formatted()) files. " + Core.bytes(bytes)
      + (skipped > 0 ? ". \(skipped) skipped" : "")
  }

  var status: String {
    let amount = fraction.map { $0 >= 1 ? "Finishing" : "≈\(min(99, Int(($0 * 100).rounded())))%" }
    return [amount, "\(files.formatted()) files", Core.bytes(bytes),
            skipped > 0 ? "\(skipped) skipped" : nil].compactMap { $0 }.joined(separator: " · ")
  }
}

extension Model {
  nonisolated func meter(for generation: Int, control: Control? = nil) -> ScanMeter {
    ScanMeter { reading in
      try control?.checkpoint()
      try Task.checkCancellation()
      DispatchQueue.main.async {
        guard self.folderLoading, self.folderGeneration == generation else { return }
        self.scanReading = reading
      }
    }
  }

  var spokenStatus: String {
    var lines = [title]
    if restoringSnapshots { lines.append("Opening saved scans") }
    if let savedFileDate { lines.append("Saved files from " + savedFileDate.formatted() + ". Refresh to check for changes") }
    if let savedDiskDate { lines.append("Storage measured " + savedDiskDate.formatted()) }
    if let snapshotProblem { lines.append(snapshotProblem) }
    if folderLoading {
      lines.append(paused ? "Paused" : folderPhase?.label ?? "Checking files")
      if folderPhase == .scanning { lines.append(scanReading.spoken) }
    } else if let busy, !comparingManually { lines.append(busy + ". " + progress) }
    else if selectionRoot != nil { lines.append("\(scan.files.count) scanned files. \(bytes(ideas.reviewBytes)) to review") }
    if comparingLocal || comparingManually { lines.append(comparisonStatus) }
    if diskTask != nil { lines.append("Disk measurement. " + diskUsage.progressText) }
    if let mapMeasurement, !mapMeasurement.finished {
      lines.append("Measuring " + mapMeasurement.request.name + ". " + mapMeasurement.status)
    }
    if checkingApps { lines.append("Measured \(appsChecked) of \(apps.count) apps") }
    if let notice { lines.append(notice) }
    if capacity > 0 { lines.append(bytes(free) + " free") }
    return lines.joined(separator: ". ")
  }

  var viewingFiles: Bool {
    route == .page(.clean) || route == .page(.organize) || route == .page(.overview)
  }

  var activeFileScan: Bool { folderLoading && (folderTask != nil || work != nil) }

  func abortFileScan() {
    if folderTask != nil {
      stopStartupFolder()
      notice = "Scan cancelled"
    } else if folderLoading { cancel() }
    if diskGeneration == linkedDiskGeneration, diskTask != nil { stopStorage() }
  }

  func requestStopScan() {
    let generation = folderGeneration
    guard activeFileScan, confirm("Abort this scan?", "The partial file list will be discarded. Your files will stay in place.",
                                  "Abort Scan", destructive: true), activeFileScan, generation == folderGeneration else { return }
    abortFileScan()
  }

  /// Centralize the decision for Back, View menu, sidebar, tray and deep links.
  /// A continued scan is left alone until its workspace is visited again.
  func leaveScan(closing: Bool = false) {
    let files = activeFileScan && (closing || (viewingFiles && !backgroundScan))
    let disk = diskTask != nil && (closing || route == .page(.spaceMap) || route == .page(.overview)
                                  || (diskGeneration == linkedDiskGeneration && viewingFiles && !backgroundScan))
    let compare = (comparingLocal || comparingManually) && (closing || viewingFiles)
    let map = mapTask != nil && (closing || route == .page(.spaceMap))
    let apps = appTask != nil && (closing || route == .page(.apps))
    guard files || disk || compare || apps || map, let decide = scanDecision else { return }
    let names = [files ? "File scan" : nil, disk ? "Disk measurement" : nil,
                 map ? "Folder measurement" : nil,
                 compare ? "Duplicate comparison" : nil, apps ? "Application scan" : nil].compactMap { $0 }
    let mapID = mapMeasurement?.id
    let generation = folderGeneration, diskID = diskGeneration, comparison = comparisonRevision
    let job = control
    guard decide(names.joined(separator: ", ")) else {
      if files && generation == folderGeneration && activeFileScan { backgroundScan = true }
      return
    }
    if files && generation == folderGeneration && activeFileScan { abortFileScan() }
    if disk && diskID == diskGeneration && diskTask != nil { stopStorage() }
    if map && mapID == mapMeasurement?.id && mapTask != nil { stopMapFolder() }
    if compare && comparison == comparisonRevision {
      if comparingLocal { cancelLocalComparison() }
      if comparingManually && control === job { cancel() }
    }
    if apps && appTask != nil { stopApplications() }
  }

  var comparisonFraction: Double? {
    comparisonTotal > 0 ? min(1, Double(comparisonBytes) / Double(comparisonTotal)) : nil
  }
  var comparisonStatus: String {
    guard let fraction = comparisonFraction else { return "Finding files of matching sizes…" }
    if fraction == 1 { return "Verifying matches…" }
    return "\(Int(fraction * 100))% · \(bytes(comparisonBytes)) of \(bytes(comparisonTotal)) compared"
  }
}
