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

  public static func files(_ items: [Item], root: URL, knownSync: [URL]) throws -> [RemovalPart] {
    try items.map { item -> RemovalPart in
      try check(
        item.url.within(root) && item.stamp.matches(item.url) && eligibleForTrash(item.url)
          && !knownSync.contains { item.url.within($0) } && !item.url.inVault
          && !["Developer", "Caches & logs"].contains(item.category)
          && (try? item.url.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal) == true,
        "\(item.name) changed or is protected. Use Finder for managed, synced or special files.")
      return try RemovalPart(item.url, "File", directory: false, size: item.allocated)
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
  public var cloudPath: String?
  private var offlineCopy: Receipt?

  @discardableResult public static func move(
    _ part: RemovalPart, title: String, bundle: String? = nil, batch: UUID, db: Journal,
    cloudPath: String? = nil, offlineCopy: Receipt? = nil
  ) throws -> UUID {
    if let copy = offlineCopy {
      try check(
        copy.kind == "Offline" && copy.target == part.id && copy.after == part.stamp,
        "This offline copy changed. Review it again.")
    }
    try part.checkCurrent()
    var result: NSURL?
    try fm.trashItem(at: part.id, resultingItemURL: &result)
    guard let result else { throw Problem("Moved to Trash. Use Finder to put this item back.") }
    let target = result as URL
    let record = TrashRecord(
      original: part.id, destination: target, stamp: part.stamp, parentKey: part.parentKey,
      directory: part.directory, title: title, bundle: bundle, batch: batch, cloudPath: cloudPath,
      offlineCopy: offlineCopy)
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

  public func restore(_ db: Journal) throws {
    try check(
      destination.pathComponents.contains(".Trash")
        || destination.pathComponents.contains(".Trashes"),
      "The recorded item is outside Trash.")
    try check(
      restored == nil && !original.exists,
      "The original location is occupied. Move the new item first.")
    try check(
      try Stamp(original.parent, directory: true).key == parentKey && !original.parent.inVault,
      "The destination folder changed. Use Finder to put this item back.")
    let current = try Stamp(destination, directory: directory)
    try check(
      current.key == stamp.key && current.modified == stamp.modified && current.nanos == stamp.nanos
        && (directory || current.size == stamp.size), "The Trash item changed. Check it in Finder.")
    try publish(destination, original)
    var updated = self
    updated.restored = Date()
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
}
