import Darwin
import Foundation

public struct RemovalPart: Identifiable {
  public let id: URL, label: String, directory: Bool, stamp: Stamp, parentKey: String
  public let size: Int64?
  public var byName = false
  public var isBundle = false

  public init(_ url: URL, _ label: String, directory: Bool, size: Int64?) throws {
    self.id = url
    self.label = label
    self.directory = directory
    stamp = try Stamp(url, directory: directory)
    parentKey = try Stamp(url.parent, directory: true).key
    self.size = size
  }

  public static func files(_ items: [Item], root: URL, knownSync: [URL], reviewedLocalMove: Bool = false) throws -> [RemovalPart] {
    try items.map { item -> RemovalPart in
      try check(
        item.url.within(root) && item.stamp.matches(item.url) && eligibleForTrash(item.url, reviewedLocalMove: reviewedLocalMove)
          && !knownSync.contains { item.url.within($0) } && !item.url.inVault
          && !["Developer", "Caches & logs"].contains(item.category)
          && (try? item.url.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal) == true,
        "\(item.name) changed or is protected. Use Finder for managed, synced or special files.")
      let part = try RemovalPart(item.url, "File", directory: false, size: item.allocated)
      try check(part.stamp == item.stamp, "The file changed during review.")
      return part
    }
  }
  public func checkCurrent() throws {
    try check(
      try Stamp(id, directory: directory) == stamp
        && Stamp(id.parent, directory: true).key == parentKey && !id.inVault && !id.isSync,
      "\(id.name) changed or is protected. Review again.")
  }
}

public struct TrashRecord: Identifiable, Codable {
  public var id = UUID(), time = Date()
  public let original: URL, destination: URL, stamp: Stamp, parentKey: String, directory: Bool
  public let title: String
  public let bundle: String?
  public let batch: UUID
  public var restored: Date?
  public private(set) var restoredTo: URL?
  public var cloudPath: String?
  private var offlineCopy: Receipt?
  private var placeholder: Stamp?
  public private(set) var measuredBytes: Int64?

  public var hasCloudShortcut: Bool { cloudPath != nil && placeholder != nil }
  public func matchesShortcut(to target: URL) -> Bool {
    guard let placeholder, let current = try? Stamp(original, symbolicLink: true),
          Self.sameFile(current, placeholder),
          let path = try? fm.destinationOfSymbolicLink(atPath: original.path) else { return false }
    return path == target.path
  }

  public var presentInTrash: Bool {
    guard canPutBack, destination.pathComponents.contains(".Trash")
        || destination.pathComponents.contains(".Trashes"),
      let current = try? Stamp(destination, directory: directory) else { return false }
    return current.key == stamp.key && current.modified == stamp.modified && current.nanos == stamp.nanos
      && (directory || current.size == stamp.size)
  }
  public var canPutBack: Bool {
    guard restored == nil else { return false }
    // A crash before the atomic exchange leaves the original where it was.
    return placeholder == nil || (try? Stamp(original).key) != stamp.key
  }

  @discardableResult public static func move(
    _ part: RemovalPart, title: String, bundle: String? = nil, batch: UUID, db: Journal,
    cloudPath: String? = nil, offlineCopy: Receipt? = nil, shortcutTo: URL? = nil
  ) throws -> UUID {
    if let copy = offlineCopy {
      try check(
        copy.kind == "Offline" && copy.target == part.id && copy.after == part.stamp,
        "This offline copy changed. Review it again.")
    }
    try part.checkCurrent()
    if let shortcutTo {
      try check(!part.directory && offlineCopy == nil, "Use a shortcut for an ordinary cloud file.")
      return try moveWithShortcut(part, title: title, batch: batch, db: db,
                                  cloudPath: cloudPath, target: shortcutTo)
    }
    var result: NSURL?
    try fm.trashItem(at: part.id, resultingItemURL: &result)
    guard let result else { throw Problem("Moved to Trash. Use Finder to put this item back.") }
    let target = result as URL
    let record = TrashRecord(
      original: part.id, destination: target, stamp: part.stamp, parentKey: part.parentKey,
      directory: part.directory, title: title, bundle: bundle, batch: batch, cloudPath: cloudPath,
      offlineCopy: offlineCopy, measuredBytes: part.size)
    do {
      if let copy = offlineCopy {
        try db.transaction {
          try db.save(record)
          try db.remove(copy.id)
        }
      } else {
        try db.save(record)
      }
      return record.id
    } catch {
      throw Problem(
        "Moved \(part.id.name) to Trash. History could not be saved. Use Put Back in Finder.")
    }
  }

  private static func moveWithShortcut(
    _ part: RemovalPart, title: String, batch: UUID, db: Journal, cloudPath: String?, target: URL
  ) throws -> UUID {
    let trash = try fm.url(for: .trashDirectory, in: .userDomainMask,
                           appropriateFor: part.id, create: true)
    try check(trash.pathComponents.contains(".Trash") || trash.pathComponents.contains(".Trashes"),
              "Couldn’t locate Trash for this file.")
    let folder = trash.child(".floppy-offload-" + UUID().uuidString)
    try fm.createDirectory(at: folder, withIntermediateDirectories: false,
                           attributes: [.posixPermissions: 0o700])
    defer { _ = rmdir(folder.path) }
    let staged = folder.child(part.id.name)
    try fm.createSymbolicLink(atPath: staged.path, withDestinationPath: target.path)
    let shortcut = try shortcutStamp(staged)
    defer { if (try? shortcutStamp(staged).key) == shortcut.key { try? fm.removeItem(at: staged) } }
    let resolved = staged.resolvingSymlinksInPath()
    try check(try Stamp(target) == Stamp(resolved), "The shortcut couldn’t open the cloud file.")
    let destination = trash.child(part.id.name).vacant()
    try publish(staged, destination)
    var exchanged = false
    defer {
      if !exchanged, (try? shortcutStamp(destination).key) == shortcut.key {
        try? fm.removeItem(at: destination)
      }
    }
    let record = TrashRecord(
      original: part.id, destination: destination, stamp: part.stamp, parentKey: part.parentKey,
      directory: false, title: title, bundle: nil, batch: batch, cloudPath: cloudPath,
      offlineCopy: nil, placeholder: shortcut, measuredBytes: part.size)
    // The recorded destination is fixed before swapping. After a crash the
    // original is either at its original path or at this exact Trash path.
    try db.save(record)
    do {
      try part.checkCurrent()
      try check((try? shortcutStamp(destination).key) == shortcut.key, "The staged shortcut changed.")
      try exchange(destination, part.id)
      exchanged = true
      let swapped = try Stamp(destination)
      let installed = try shortcutStamp(part.id)
      try check(sameFile(swapped, part.stamp) && sameFile(installed, shortcut),
                "The source or shortcut changed during offload.")
      return record.id
    } catch {
      if exchanged, (try? shortcutStamp(part.id).key) == shortcut.key, destination.exists,
        (try? exchange(destination, part.id)) != nil
      {
        exchanged = false
      }
      if !exchanged {
        try? db.remove(record.id)
        throw error
      }
      throw Problem("The offload could not finish. Check \(destination.path) and the verified cloud copy.")
    }
  }

  // Only ordinary reviewed files may take a numbered path. App data,
  // offline snapshots and shortcuts have a specific destination contract.
  public var numberedTarget: URL? {
    guard !directory, bundle == nil, offlineCopy == nil, placeholder == nil,
          restored == nil, original.exists, !original.parent.isSync else { return nil }
    return original.vacant()
  }

  public func restore(_ db: Journal, numbered: URL? = nil) throws {
    if let numbered {
      try check(numberedTarget == numbered && numbered != original && !numbered.exists,
                "The alternate location changed. Review the restore again.")
    }
    let target = numbered ?? original
    try check(
      destination.pathComponents.contains(".Trash")
        || destination.pathComponents.contains(".Trashes"),
      "The recorded item is outside Trash.")
    let replacingShortcut: Bool
    if let placeholder, let current = try? Self.shortcutStamp(original) {
      replacingShortcut = Self.sameFile(current, placeholder)
    } else {
      replacingShortcut = false
    }
    try check(
      restored == nil && (!target.exists || replacingShortcut),
      "The original location is occupied. Move the new item first.")
    try check(
      try Stamp(original.parent, directory: true).key == parentKey && !original.parent.inVault,
      "The destination folder changed. Use Finder to put this item back.")
    let current = try Stamp(destination, directory: directory)
    try check(
      current.key == stamp.key && current.modified == stamp.modified && current.nanos == stamp.nanos
        && (directory || current.size == stamp.size), "The Trash item changed. Check it in Finder.")
    if replacingShortcut, let placeholder {
      try check(Self.sameFile(try Self.shortcutStamp(original), placeholder),
                "The shortcut changed. Move it first.")
      try Self.exchange(destination, original)
      let displaced = try? Self.shortcutStamp(destination)
      guard let displaced, Self.sameFile(displaced, placeholder) else {
        if (try? Stamp(original).key) == current.key {
          try? Self.exchange(destination, original)
        }
        throw Problem("The shortcut changed during restore. Check the original location and Trash.")
      }
      try? fm.removeItem(at: destination)
    } else {
      try publish(destination, target)
    }
    var updated = self
    updated.restored = Date()
    updated.restoredTo = target
    if var copy = offlineCopy {
      copy.after = try Stamp(original)
      try db.transaction {
        try db.save(copy)
        try db.save(updated)
      }
    } else {
      try db.save(updated)
    }
  }

  private static func sameFile(_ a: Stamp, _ b: Stamp) -> Bool {
    a.key == b.key && a.size == b.size && a.modified == b.modified && a.nanos == b.nanos
  }

  private static func shortcutStamp(_ url: URL) throws -> Stamp {
    if let link = try? Stamp(url, symbolicLink: true) { return link }
    return try Stamp(url)
  }

  private static func exchange(_ a: URL, _ b: URL) throws {
    try check(renamex_np(a.path, b.path, UInt32(RENAME_SWAP)) == 0,
              "Couldn’t safely replace the file at its original location.")
  }
}
