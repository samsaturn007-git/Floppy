import Core
import CoreServices
import Foundation

// A successful mount is only considered stable after a minute. A helper that
// starts and then repeatedly crashes must not trigger a tight restart loop.
struct DriveRetry {
  private(set) var attempts = 0
  private(set) var due: Date?
  private var mountedAt: Date?
  private(set) var wanted = false

  mutating func mounted(now: Date = Date()) {
    wanted = true
    mountedAt = now
    due = nil
  }

  mutating func interrupted(now: Date = Date(), jitter: Double = .random(in: 0.9...1.1)) {
    if let mountedAt, now.timeIntervalSince(mountedAt) >= 60 { attempts = 0 }
    mountedAt = nil
    wanted = true
    let delays: [TimeInterval] = [2, 5, 10, 20, 40, 60, 120]
    let delay = delays[min(attempts, delays.count - 1)] * max(0.9, min(1.1, jitter))
    due = now.addingTimeInterval(min(120, delay))
    attempts += 1
  }

  mutating func expedite() {
    if due != nil { due = .distantPast }
  }

  func ready(online: Bool, now: Date = Date()) -> Bool {
    wanted && online && due.map { $0 <= now } == true
  }
}

// Finder list changes and alias resolution can block. Perform them in order
// off the main actor. Never edit Finder's preference files or global settings.
struct DriveLinks {
  static let queue = DispatchQueue(label: "local.floppy.finder-links", qos: .utility)
  let disk: CloudDisk
  let desktop: URL
  let name: String
  private var receipt: URL { disk.root.child("DesktopAlias.json") }
  private struct Alias: Codable {
    let name: String
    let stamp: Stamp
  }

  func updateDesktop(show: Bool) throws {
    let filename = name + " Drive"
    if let data = try? Data(contentsOf: receipt), let prior = try? JSONDecoder().decode(Alias.self, from: data),
       prior.name.hasSuffix(" Drive"), !prior.name.contains("/") {
      let saved = desktop.appendingPathComponent(prior.name, isDirectory: false)
      if let current = try? Stamp(saved), current.key == prior.stamp.key,
         current.size == prior.stamp.size, current.date == prior.stamp.date,
         (try? saved.resourceValues(forKeys: [.isAliasFileKey]).isAliasFile) == true {
        if show && prior.name == filename,
           (try? URL(resolvingAliasFileAt: saved, options: [.withoutUI, .withoutMounting]))?.path == disk.mount.path {
          return
        }
        try check(current.matches(saved) && unlink(saved.path) == 0, "Couldn’t remove the old drive alias.")
      }
      try fm.removeItem(at: receipt)
    }
    guard show && disk.mounted else { return }
    let destination = desktop.appendingPathComponent(filename, isDirectory: false)
    var info = stat()
    try check(lstat(destination.path, &info) != 0 && errno == ENOENT,
              "Check Desktop access or choose a different drive name. An existing item won’t be replaced.")
    let data = try disk.mount.bookmarkData(options: .suitableForBookmarkFile, includingResourceValuesForKeys: nil, relativeTo: nil)
    let temp = desktop.appendingPathComponent(".floppy-" + UUID().uuidString, isDirectory: false)
    try URL.writeBookmarkData(data, to: temp)
    defer { unlink(temp.path) }
    try check(disk.mounted, "Drive ejected.")
    let entry = Alias(name: filename, stamp: try Stamp(temp))
    try JSONEncoder().encode(entry).write(to: receipt, options: .atomic)
    try publish(temp, destination)
  }

  // macOS offers this legacy public API on current desktop releases. Verify
  // readback and offer drag-to-Favorites when the service is unavailable.
  func updateSidebar(show: Bool) throws {
    let key = "local.floppy.finder.mount"
    let marker = disk.mount.path
    let unavailable = Problem("Drag the drive below to Finder Favorites to add it manually.")
    guard let list = LSSharedFileListCreate(nil, kLSSharedFileListFavoriteItems.takeUnretainedValue(), nil)?.takeRetainedValue()
    else { throw unavailable }
    func snapshot() throws -> [LSSharedFileListItem] {
      guard let entries = LSSharedFileListCopySnapshot(list, nil)?.takeRetainedValue() as? [LSSharedFileListItem]
      else { throw unavailable }
      return entries
    }
    func owned(_ item: LSSharedFileListItem) -> Bool {
      LSSharedFileListItemCopyProperty(item, key as CFString)?.takeRetainedValue() as? String == marker
    }
    func matches(_ item: LSSharedFileListItem) -> Bool {
      let flags = UInt32(kLSSharedFileListNoUserInteraction | kLSSharedFileListDoNotMountVolumes)
      let url = LSSharedFileListItemCopyResolvedURL(item, flags, nil)?.takeRetainedValue() as URL?
      return url?.path == marker
    }
    let entries = try snapshot()
    for entry in entries where owned(entry) {
      if show && matches(entry) && LSSharedFileListItemCopyDisplayName(entry).takeRetainedValue() as String == name { return }
      guard LSSharedFileListItemRemove(list, entry) == noErr else { throw unavailable }
    }
    guard show && disk.mounted else { return }
    let remaining = try snapshot()
    if remaining.contains(where: matches) { return } // respect existing user favorites
    // Swift ARC must never retain the C sentinel kLSSharedFileListItemLast.
    guard let last = remaining.last,
      LSSharedFileListInsertItemURL(list, last, name as CFString, nil, disk.mount as CFURL,
                                     [key: marker] as CFDictionary, nil) != nil,
      try snapshot().contains(where: { owned($0) && matches($0) }) else { throw unavailable }
  }
}
