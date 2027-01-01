import Core
import Foundation
import SwiftUI

/// One replaceable snapshot per inventory, separate from the activity journal.
/// Writes, clears and reads are ordered, including when a comparison finishes
/// while the file list is still being encoded.
final class ScanSnapshots {
  enum Kind: String, CaseIterable {
    case files, personal, mac, matches, personalMatches, macMatches, disk, apps
    static func inventory(_ scope: LaunchScan) -> Self {
      switch scope { case .last: .files; case .personal: .personal; case .mac: .mac }
    }
    static func comparisons(_ scope: LaunchScan) -> Self {
      switch scope { case .last: .matches; case .personal: .personalMatches; case .mac: .macMatches }
    }
  }
  private let directory: URL
  private let queue = DispatchQueue(label: "Floppy.ScanSnapshots", qos: .utility)
  init(state: URL) { directory = state.child("ScanSnapshots") }

  struct Inventory: Codable {
    let id: UUID
    let folder: Location
    let scope: LaunchScan
    let files: [Item.Snapshot]
    let skipped: Int
    let issue: String?
  }
  struct Matches: Codable {
    let id: UUID
    let minimum: Int64
    let local: Bool
    let groups: [URL: Int]
  }
  struct Record<Value: Codable>: Codable {
    let date: Date
    let home: String
    let excluded: Set<String>
    let value: Value
  }

  private func path(_ kind: Kind) -> URL { directory.child(kind.rawValue + "-v1.json") }
  private func prepare() throws {
    if !directory.exists {
      try fm.createDirectory(at: directory, withIntermediateDirectories: true,
                             attributes: [.posixPermissions: 0o700])
    }
    _ = try Stamp(directory, directory: true)
    var folder = directory
    var attributes = URLResourceValues()
    attributes.isExcludedFromBackup = true
    try folder.setResourceValues(attributes)
  }
  func save<Value: Codable>(_ kind: Kind, home: URL, excluded: Set<String>, failed: @escaping () -> Void,
                            value: @escaping () throws -> Value?) {
    let date = Date()
    queue.async { [self] in
      do {
        try prepare()
        guard let payload = try value() else {
          try? fm.removeItem(at: path(kind))
          return
        }
        let record = Record(date: date, home: try Location.fingerprint(home), excluded: excluded, value: payload)
        let data = try JSONEncoder().encode(record)
        try data.write(to: path(kind), options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path(kind).path)
      } catch { DispatchQueue.main.async { failed() } }
    }
  }

  func read<Value: Codable>(_ kind: Kind, home: URL, excluded: Set<String>) -> Record<Value>? {
    queue.sync {
      let file = path(kind)
      guard (try? Stamp(directory, directory: true)) != nil,
            let stamp = try? Stamp(file), stamp.size > 0,
            let data = try? Data(contentsOf: file, options: .mappedIfSafe),
            let record = try? JSONDecoder().decode(Record<Value>.self, from: data),
            record.home == (try? Location.fingerprint(home)), record.excluded == excluded else { return nil }
      return record
    }
  }

  // Preserve each launch scope independently. Without a preferred scope,
  // choose the most recent file list without decoding all three inventories.
  func inventoryKind(for requested: LaunchScan?) -> Kind {
    if let requested { return .inventory(requested) }
    return queue.sync {
      let kinds = LaunchScan.allCases.map(Kind.inventory)
      func modified(_ kind: Kind) -> Date { (try? Stamp(path(kind)))?.date ?? .distantPast }
      return kinds.max { modified($0) < modified($1) } ?? .files
    }
  }

  func clear() {
    queue.async { [self] in
      guard (try? Stamp(directory, directory: true)) != nil else { return }
      for kind in Kind.allCases { try? fm.removeItem(at: path(kind)) }
    }
  }
  func flush() { queue.sync {} }
}

extension Model {
  func clearSnapshots() {
    snapshotRevision &+= 1
    snapshots.clear()
    snapshotProblem = nil
    restoringSnapshots = false
    inventoryID = nil
  }

  func saveSnapshot<T: Codable>(_ kind: ScanSnapshots.Kind, _ value: @escaping () throws -> T?) {
    guard keepSnapshots, journal != nil else { return }
    let revision = snapshotRevision
    snapshots.save(kind, home: home, excluded: storageExclusions, failed: { [weak self] in
      guard let self, revision == self.snapshotRevision else { return }
      self.snapshotProblem = "Couldn’t save the last scan. Check available storage and permissions."
    }, value: value)
  }

  private var inventoryScope: LaunchScan { macScan ? .mac : personalScan ? .personal : .last }

  func saveInventory() {
    guard let root = selectionRoot, keepSnapshots else { return }
    let id = UUID(), result = scan, issue = folderIssue
    inventoryID = id
    let mode = inventoryScope
    saveSnapshot(.inventory(mode)) { () throws -> ScanSnapshots.Inventory? in
      guard !root.inVault, !root.isSync,
            (try? root.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal) == true,
            let location = try? Location(root), location.url.path == root.path else { return nil }
      return ScanSnapshots.Inventory(id: id, folder: location, scope: mode,
        files: result.files.map(Item.Snapshot.init), skipped: result.skipped, issue: issue)
    }
  }

  func saveMatches() {
    guard let inventoryID else { return }
    let matches = ScanSnapshots.Matches(id: inventoryID, minimum: scanOptions.minimumBytes,
                                       local: comparedLocalOnly, groups: duplicates)
    saveSnapshot(.comparisons(inventoryScope)) { matches }
  }

  /// Called once after launch permissions and connected locations are known.
  /// A newer scan or exclusion change always wins over a late disk read.
  @discardableResult
  func restoreScans(launch: Bool = true) -> Task<Void, Never> {
    let store = snapshots, home = home, excluded = storageExclusions
    let version = snapshotRevision, folder = folderGeneration, disk = diskGeneration, apps = appGeneration
    let filesVersion = scanRevision, enabled = keepSnapshots && journal != nil
    let requested = launch && automaticScan ? LaunchScan(rawValue: UserDefaults.standard.string(forKey: "launchScope") ?? "") ?? .last : nil
    restoringSnapshots = enabled
    return Task {
      let summaries = await Task.detached(priority: .userInitiated) { () -> (ScanSnapshots.Record<DiskUsage>?, ScanSnapshots.Record<[Installed]>?) in
        guard enabled else { return (nil, nil) }
        return (store.read(.disk, home: home, excluded: excluded), store.read(.apps, home: home, excluded: excluded))
      }.value
      defer { if snapshotRevision == version { restoringSnapshots = false } }
      guard version == snapshotRevision, storageExclusions == excluded else { return }
      if disk == diskGeneration, diskTask == nil {
        if let saved = summaries.0, saved.value.finished != nil, !saved.value.interrupted, saved.value.current == nil {
          diskUsage = saved.value
          savedDiskDate = saved.date
        } else if launch && automaticStorage { measureStorage() }
      }
      if apps == appGeneration, appTask == nil, let saved = summaries.1 {
        self.apps = saved.value
        appsChecked = saved.value.count
        savedAppsDate = saved.date
      }
      let restored = await Task.detached(priority: .userInitiated) { () -> (ScanSnapshots.Inventory, Scan, Date, ScanSnapshots.Matches?)? in
        guard enabled else { return nil }
        let kind = store.inventoryKind(for: requested)
        guard let record: ScanSnapshots.Record<ScanSnapshots.Inventory> = store.read(kind, home: home, excluded: excluded) else { return nil }
        let saved = record.value, root = saved.folder.url
        guard requested == nil || requested == saved.scope, saved.folder.connected, !root.inVault, !root.isSync,
              (try? root.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal) == true,
              !ScanExclusions(excluded).covers(root.path),
              (try? Self.checkFolderAccess(root)) != nil,
              let items = try? Item.restore(saved.files, under: root, excluded: excluded) else { return nil }
        var inventory = Scan()
        inventory.files = items
        inventory.skipped = saved.skipped
        let prior: ScanSnapshots.Record<ScanSnapshots.Matches>? = store.read(.comparisons(saved.scope), home: home, excluded: excluded)
        return (saved, inventory, record.date, prior?.value)
      }.value
      guard version == snapshotRevision, storageExclusions == excluded, folder == folderGeneration,
            filesVersion == scanRevision, !folderLoading, selectionRoot == nil else { return }
      if let (saved, inventory, date, prior) = restored {
        selectionRoot = saved.folder.url
        personalScan = saved.scope == .personal
        macScan = saved.scope == .mac
        inventoryID = saved.id
        folderIssue = saved.issue
        savedFileDate = date
        scan = inventory
        if let prior, prior.id == saved.id, prior.minimum == scanOptions.minimumBytes {
          duplicates = prior.groups
          compared = true
          comparedLocalOnly = prior.local
        } else if launch { compareLocalIfRequested() }
        if launch {
          AccessibilityNotification.Announcement("Saved scan loaded. \(inventory.files.count) files. Refresh to check for changes.").post()
        }
      } else if launch && automaticScan { prepareStartupFolder() }
    }
  }
}
