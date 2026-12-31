import Core
import Foundation

// Finder folder names are part of the on-disk VFS keys and legacy shortcuts.
// A label can change independently. No credential, source path or file name
// is copied into the route receipt.
extension DriveAccount {
  var displayName: String { label ?? name }

  var finderLimit: String {
    switch provider {
    case .folder: return "Local staging only. Use the sync app to confirm online changes."
    case .google: return "Use Google Drive to export native documents. Shared items can have different permissions."
    case .microsoft: return "Connected drive only. Your organization can restrict downloads and edits."
    case .dropbox: return "Shared folders can pause saves during competing changes."
    case .box: return "Retention depends on your Box account. Check access before editing."
    case .webDAV: return "Range support varies by server. Close other editors before saving."
    case .nextcloud: return "Server permissions and available space can change during a transfer."
    }
  }
}

struct FinderRoute: Codable, Equatable {
  struct Mapping: Codable, Equatable {
    let id: UUID
    let provider: DriveProvider
    let folder: String
  }
  let mappings: [Mapping]
  let stream: Bool
  let previous: Bool
  let switched: Date

  static func snapshot(_ accounts: [DriveAccount]) -> [Mapping] {
    accounts.map { Mapping(id: $0.id, provider: $0.provider, folder: $0.name) }
  }
}

extension CloudDisk {
  var routeURL: URL { root.child("FinderRoute.json") }
  func route(for items: [DriveAccount]) throws -> FinderRoute? {
    guard routeURL.exists else { return nil }
    _ = try Stamp(routeURL)
    let route = try JSONDecoder().decode(FinderRoute.self, from: Data(contentsOf: routeURL))
    return route.mappings == FinderRoute.snapshot(items) ? route : nil
  }

  func label(_ account: DriveAccount, as proposed: String) throws -> [DriveAccount] {
    try withMountLock {
      try withAccountLock(account.id) {
        var items = try accounts()
        guard let i = items.firstIndex(of: account) else { throw Problem("Reload this account first.") }
        let value = proposed.trimmingCharacters(in: .whitespacesAndNewlines)
        let label = value.isEmpty ? account.name : value
        try check(label.utf8.count <= 64 && label.allSatisfy { $0.isLetter || $0.isNumber || " -_".contains($0) },
                  "Use up to 64 bytes of letters, numbers, spaces, hyphens or underscores.")
        try check(!items.contains { $0.id != account.id &&
          [$0.name, $0.displayName].contains { $0.localizedCaseInsensitiveCompare(label) == .orderedSame } },
          "Choose a label that identifies just this account.")
        items[i].label = label == account.name ? nil : label
        try JSONEncoder().encode(items).write(to: accountsURL, options: .atomic)
        return items
      }
    }
  }

  // Validate the exact shortcut and target recorded by build 35 or later.
  // No search by basename, repair by guessing, or change to a user's link.
  func validateLinks(_ records: [TrashRecord], accounts: [DriveAccount]) throws {
    for record in records where record.restored == nil {
      guard let path = record.cloudPath, record.hasCloudShortcut else { continue }
      let url = try mount.safeChild(path)
      try check(try accounts.contains { path.hasPrefix($0.name + "/") }
        && record.matchesShortcut(to: url) && Stamp(url).size == record.stamp.size,
        "Check the shortcut for \(record.original.name) in Activity before switching.")
    }
  }

  // Only for the private read-only probe, after a normal eject and while
  // holding the mount lock. Never wait forever or signal a mounted writer.
  func finishFinderProbe(_ probe: Process, grace: Duration = .seconds(3)) throws {
    let deadline = ContinuousClock.now.advanced(by: grace)
    while probe.isRunning && ContinuousClock.now < deadline {
      Thread.sleep(forTimeInterval: 0.05)
    }
    guard probe.isRunning else { return }
    if !mounted && !ownerRunning { probe.terminate() }
    throw Problem("The Finder check didn’t close in time. Your previous setting is unchanged. Try again.")
  }

  // The same stopped volume is used for both routes. Probe the next route
  // read-only while all account locks are held. Commit one atomic preference
  // only after normal unmount. A crash leaves either valid route mountable.
  func switchFinder(accounts reviewed: [DriveAccount], from streaming: Bool, limit: Int,
                    volume: FinderVolume, days: Int, journal: Journal) throws -> FinderRoute {
    try withMountLock {
      func locked(_ rest: ArraySlice<DriveAccount>) throws -> FinderRoute {
        if let first = rest.first {
          return try withAccountLock(first.id) { try locked(rest.dropFirst()) }
        }
        try check(try !reviewed.isEmpty && !mounted && !ownerRunning && !gameDisk.mounted &&
                  accounts() == reviewed && DriveCache(root: cache, beforeMount: true).pending == 0
                  && downloads().isEmpty && !journal.load(CloudPlacement.self).contains { !$0.finished },
                  "Finish pending saves, transfers and downloads before switching Finder access.")
        if let old = try route(for: reviewed) {
          try check(old.stream == streaming, "Finder access changed. Check the current setting first.")
        }
        let links = try journal.load(TrashRecord.self)
        let probe = try startLocked(limit: limit, streamReads: !streaming, volume: volume,
                                    cacheDays: days, readOnly: true, preload: false)
        do {
          for item in reviewed { _ = try Stamp(mount.child(item.name), directory: true) }
          try validateLinks(links, accounts: reviewed)
        } catch {
          if mounted { try eject() }
          try finishFinderProbe(probe)
          throw error
        }
        try eject()
        try finishFinderProbe(probe)
        try check(try !mounted && !ownerRunning && accounts() == reviewed &&
          DriveCache(root: cache, beforeMount: true).pending == 0, "Check the disconnected drive before switching.")
        let receipt = FinderRoute(mappings: FinderRoute.snapshot(reviewed), stream: !streaming,
                                  previous: streaming, switched: Date())
        try JSONEncoder().encode(receipt).write(to: routeURL, options: .atomic)
        return receipt
      }
      return try locked(reviewed[...])
    }
  }

  var cancelListingRequest: URL { root.child("CancelListing") }
  func cancelListing() throws {
    try check(mounted && (activity()?.listing ?? 0) > 0, "The folder request has finished.")
    try Data().write(to: cancelListingRequest, options: .atomic)
  }
}
