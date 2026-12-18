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

enum FolderPhase: Equatable {
  case checking, waiting
  case scanning(Int)

  var label: String {
    switch self {
    case .checking: "Checking folder access…"
    case .waiting: "Waiting for macOS access"
    case .scanning(0): "Scanning files…"
    case .scanning(let n): "Scanning · \(n.formatted()) files found"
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
  }

  var automaticScan: Bool {
    UserDefaults.standard.object(forKey: "autoScanFolder") as? Bool ?? true
  }

  func prepareStartupFolder(base: URL? = nil) {
    guard automaticScan, selectionRoot == nil, folderTask == nil else { return }
    let base = base ?? home
    let remembered = try? journal?.load(StartupFolder.self).first
    let folder = remembered?.location.url ?? base.child("Downloads")
    let sync = drives.filter(\.sync).map(\.url)
    beginFolderAccess(folder)
    let id = folderGeneration
    folderTask = Task.detached(priority: .utility) {
      let result = Result { () throws -> Scan in
        guard let checked = StartupFolder(folder, home: base),
          !sync.contains(where: { folder.within($0) }),
          remembered == nil || remembered?.location.identity == checked.location.identity
        else { throw Problem("Choose a local folder to start scanning.") }
        try Self.checkFolderAccess(folder)
        var count = 0
        var last = Date()
        // Queued progress from an old scan must not overwrite a replacement scan.
        let publish: (Int) -> Void = { count in
          DispatchQueue.main.async {
            guard self.folderTask != nil, self.folderGeneration == id else { return }
            self.folderPhase = .scanning(count)
          }
        }
        publish(0)
        let result = try Scan.run(
          [folder], inside: true, localOnly: true,
          excludedFolders: Set(sync.map { $0.standardizedFileURL.path })
        ) { batch in
          try Task.checkCancellation()
          count += batch.count
          if Date().timeIntervalSince(last) >= 0.15 {
            publish(count)
            last = Date()
          }
        }
        try check(checked.location.connected, "The folder changed. Choose it again.")
        return result
      }
      await MainActor.run {
        guard !Task.isCancelled else { return }
        self.endFolderAccess()
        self.folderTask = nil
        guard self.selectionRoot == nil else { return }
        switch result {
        case .success(let scan):
          self.selectionRoot = folder
          self.scan = scan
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

struct FileIdeas {
  struct Summary: Identifiable {
    let id: FileFocus
    var count = 0
    var allocated: Int64 = 0
  }
  var suggestions = [FileFocus: Summary]()
  var categories = [String: Int64]()
  var possibleMatches = false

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

  static func compute(_ files: [Item], duplicates: [URL: Int], now: Date) -> Self {
    var result = Self()
    var seen = Set<String>()
    var sizes = Set<Int64>()
    var kept = Set<Int>()
    for file in files {
      if Task.isCancelled { break }
      let unique = seen.insert(file.stamp.key).inserted
      result.categories[file.category, default: 0] += unique ? file.allocated : 0
      guard unique, !file.linked else { continue }
      if !result.possibleMatches && file.size > 0 && !sizes.insert(file.size).inserted {
        result.possibleMatches = true
      }
      if file.loose { result.add(.loose, file.allocated) }
      if let group = duplicates[file.id] {
        // One copy per group must remain.
        result.add(.duplicates, kept.insert(group).inserted ? 0 : file.allocated)
      } else if let kind = reviewKind(file, now: now) {
        result.add(kind, file.allocated)
      }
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
  func refreshIdeas() {
    ideasTask?.cancel()
    let files = scan.files
    let groups = duplicates
    let now = Date()
    referenceDate = now
    if files.isEmpty {
      ideas = FileIdeas()
      return
    }
    ideasTask = Task.detached(priority: .utility) {
      let calculated = FileIdeas.compute(files, duplicates: groups, now: now)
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
