import CryptoKit
import Darwin
import Foundation

private func randomKey() -> Data { SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) } }
private func seal(_ d: Data, _ key: Data, _ context: String) throws -> Data {
  try AES.GCM.seal(d, using: SymmetricKey(data: key), authenticating: Data(context.utf8)).combined!
}
private func unseal(_ d: Data, _ key: Data, _ context: String) throws -> Data {
  do {
    return try AES.GCM.open(
      AES.GCM.SealedBox(combined: d), using: SymmetricKey(data: key),
      authenticating: Data(context.utf8))
  } catch {
    throw Problem(
      "Authentication failed. Wrong recovery kit or damaged data (\(context.prefix(16))).")
  }
}
public struct Kit: Codable {
  public let vault: UUID, secret: Data
  public init(file: URL) throws {
    self = try JSONDecoder().decode(Self.self, from: Data(contentsOf: file))
    try check(secret.count == 32, "Malformed recovery kit.")
  }
  public init() {
    vault = UUID()
    secret = randomKey()
  }
  public func save(_ file: URL) throws {
    let h = try createHandle(file)
    defer { try? h.close() }
    try h.write(contentsOf: JSONEncoder().encode(self))
    try h.synchronize()
  }
  public var challenge: String { String(secret.base64EncodedString().prefix(6)) }
}
public struct Entry: Codable, Identifiable, Hashable {
  public let id: UUID, path: String, size: Int64, date: Date, hash: String, created: Date
  fileprivate let key: Data
  public var deleted: Date?
  public var deadline: Date? { deleted?.addingTimeInterval(30 * 86400) }
}
private struct Catalog: Codable { var generation = 0, items = [Entry]() }
public final class Vault {
  public static let header = "Floppy.v1"
  public let root: URL, id: UUID
  private let master: Data
  private let previewCache = PreviewCache()
  public var cachedBytes: Int { previewCache.byteCount }
  public func setPreviewCache(bytes: Int) { previewCache.resize(bytes) }
  private var catalog = Catalog()
  public var entries: [Entry] { catalog.items }
  private func index(_ revision: Int) -> URL { root.child("catalog-\(revision).gcm") }
  private func label(_ n: Int) -> String { "index:\(id):\(n)" }
  public static func create(_ root: URL, kit: Kit) throws -> Vault {
    try fm.createDirectory(
      at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    let key = randomKey()
    try seal(key, kit.secret, "key:\(kit.vault)").write(
      to: root.child(header), options: .withoutOverwriting)
    try seal(JSONEncoder().encode(Catalog()), key, "index:\(kit.vault):0").write(
      to: root.child("catalog-0.gcm"), options: .withoutOverwriting)
    return try Vault(root, kit: kit)
  }
  public init(_ root: URL, kit: Kit) throws {
    self.root = root
    id = kit.vault
    _ = try Stamp(root, directory: true)
    _ = try Stamp(root.child(Self.header))
    master = try unseal(Data(contentsOf: root.child(Self.header)), kit.secret, "key:\(kit.vault)")
    try refresh()
  }
  private func read(_ revision: Int) throws -> Catalog {
    _ = try Stamp(index(revision))
    let data = try unseal(Data(contentsOf: index(revision)), master, label(revision))
    let value = try JSONDecoder().decode(Catalog.self, from: data)
    try check(value.generation == revision, "Invalid vault revision.")
    return value
  }
  public func refresh() throws {
    let generations = try fm.contentsOfDirectory(atPath: root.path).compactMap { name -> Int? in
      guard name.hasPrefix("catalog-"), name.hasSuffix(".gcm") else { return nil }
      return Int(name.dropFirst(8).dropLast(4))
    }
    guard let latest = generations.max(), latest >= catalog.generation else {
      throw Problem("Missing manifest. Reconnect the complete vault.")
    }
    catalog = try read(latest)
  }
  private func commit(_ change: (inout [Entry]) throws -> Void) throws {
    let handle = try readHandle(root.child(Self.header))
    defer { try? handle.close() }
    try check(
      flock(handle.fileDescriptor, LOCK_EX | LOCK_NB) == 0,
      "Vault busy. Retry after the other writer finishes.")
    try refresh()
    var next = catalog
    try change(&next.items)
    next.generation += 1
    let temp = root.child(".\(UUID()).part")
    let revision = next.generation
    let data = try seal(JSONEncoder().encode(next), master, label(revision))
    let out = try createHandle(temp)
    defer { try? out.close() }
    try out.write(contentsOf: data)
    try out.synchronize()
    try out.close()
    try publish(temp, index(revision))
    catalog = try read(revision)
    if revision > 1 { _ = unlink(index(revision - 2).path) }
  }
  public func setDeleted(_ item: Entry, _ flag: Bool) throws {
    try commit { items in
      guard let i = items.firstIndex(of: item) else {
        throw Problem("Item changed. Refresh the vault.")
      }
      items[i].deleted = flag ? Date() : nil
    }
  }
  public func purge(_ item: Entry) throws {
    try check(item.deleted != nil, "Move to Recently Deleted first.")
    try commit { items in
      guard let i = items.firstIndex(of: item) else {
        throw Problem("Item changed. Refresh the vault.")
      }
      items.remove(at: i)
    }
    let payload = root.child(item.id.uuidString)
    try check(
      unlink(payload.path) == 0,
      "The catalog was updated but the encrypted payload could not be removed.")
  }
  private func context(_ uuid: UUID, _ offset: Int64, _ total: Int64) -> String {
    "file:\(id):\(uuid):\(offset):\(total)"
  }
  @discardableResult public func store(
    _ file: URL, path: String, stamp: Stamp, progress: ProgressHandler = { _, _ in }
  ) throws -> Entry {
    try check(stamp.matches(file), "Source changed. Review the file again.")
    let uuid = UUID()
    let key = randomKey()
    let object = root.child(uuid.uuidString)
    let free = root.free
    try check(
      free < 0 || free > stamp.size + (stamp.size / Int64(block) + 1) * 28,
      "Not enough space for the encrypted copy.")
    let input = try readHandle(file)
    let out = try createHandle(object)
    var publishing = false
    defer { if !publishing { _ = unlink(object.path) } }
    defer {
      try? input.close()
      try? out.close()
    }
    var hasher = SHA256()
    var n: Int64 = 0
    while n < stamp.size {
      let count = Int(min(Int64(block), stamp.size - n))
      guard let d = try input.read(upToCount: count), d.count == count else {
        throw Problem("Incomplete source read.")
      }
      try out.write(contentsOf: seal(d, key, context(uuid, n, stamp.size)))
      hasher.update(data: d)
      n += Int64(d.count)
      try progress(n, "Encrypting")
    }
    try out.synchronize()
    try out.close()
    let item = Entry(
      id: uuid, path: path, size: n, date: stamp.date, hash: hex(hasher.finalize()),
      created: Date(), key: key)
    try stream(item, progress: progress)
    try check(stamp.matches(file), "Source changed during encryption. Original kept.")
    publishing = true
    try commit { $0.append(item) }
    return item
  }
  private func stream(_ item: Entry, out: FileHandle? = nil, progress: ProgressHandler) throws {
    let input = try readHandle(root.child(item.id.uuidString))
    defer { try? input.close() }
    var n: Int64 = 0
    var hasher = SHA256()
    while n < item.size {
      let length = Int(min(item.size - n, Int64(block))) + 28
      guard let data = try input.read(upToCount: length), data.count == length else {
        throw Problem("Missing encrypted block at byte \(n).")
      }
      let d = try unseal(data, item.key, context(item.id, n, item.size))
      try out?.write(contentsOf: d)
      hasher.update(data: d)
      n += Int64(d.count)
      try progress(n, out == nil ? "Verifying" : "Restoring")
    }
    let trailing = try input.read(upToCount: 1)
    try check(
      (trailing?.isEmpty ?? true) && hex(hasher.finalize()) == item.hash,
      "Vault digest or length mismatch.")
  }
  public func verify(_ item: Entry, progress: ProgressHandler = { _, _ in }) throws {
    try stream(item, progress: progress)
  }
  @discardableResult public func export(
    _ item: Entry, to folder: URL, progress: ProgressHandler = { _, _ in }
  ) throws -> URL {
    try check(!folder.within(root) && !folder.inVault, "Choose a destination outside the vault.")
    let free = folder.free
    try check(free < 0 || free > item.size, "Not enough space for the readable copy.")
    let target = try folder.safeChild(item.path, makeParents: true).vacant()
    let temp = target.parent.child(".floppy-\(UUID()).part")
    let out = try createHandle(temp)
    defer {
      try? out.close()
      if temp.exists { _ = unlink(temp.path) }
    }
    try stream(item, out: out, progress: progress)
    try out.synchronize()
    try out.close()
    try fm.setAttributes([.modificationDate: item.date], ofItemAtPath: temp.path)
    try check(try digest(temp, progress: progress) == item.hash, "Export digest mismatch.")
    try publish(temp, target)
    return target
  }
}

extension Vault {
  // Checkpoint paths are relative to the explicit plaintext export directory.
  public func exportBatch(_ items: [Entry], to folder: URL, progress: ProgressHandler = { _, _ in })
    throws -> Int
  {
    try check(!folder.within(root) && !folder.inVault, "Choose a folder outside this vault.")
    let state = folder.child(".floppy-export-\(id).json")
    var saved = [String: String]()
    if state.exists {
      _ = try Stamp(state)
      saved = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: state))
    }
    var report = ""
    var written = 0
    for item in items {
      try progress(0, "Checking exports")
      let uuid = item.id.uuidString
      var relative: String?
      if let path = saved[uuid], let previous = try? folder.safeChild(path),
        let stamp = try? Stamp(previous), stamp.size == item.size
      {
        let h = try digest(previous, progress: progress)
        if h == item.hash && stamp.matches(previous) { relative = path }
      }
      if relative == nil {
        let result = try export(item, to: folder, progress: progress)
        relative = result.pathComponents.dropFirst(folder.pathComponents.count).joined(
          separator: "/")
        saved[uuid] = relative
        try JSONEncoder().encode(saved).write(to: state, options: .atomic)
        written += 1
      }
      report += "\(item.hash)  \(relative!)\n"
    }
    try Data(report.utf8).write(
      to: folder.child("Floppy-checksums.txt").vacant(), options: .withoutOverwriting)
    return written
  }
}

extension Vault {
  // A bounded authenticated range for previews and small encrypted preference snapshots.
  public func read(_ item: Entry, offset: Int64, count: Int) throws -> Data {
    try check(
      offset >= 0 && offset <= item.size && count >= 0 && count <= 8 * block,
      "Unsupported vault read range.")
    let file = root.child(item.id.uuidString)
    let info = try Stamp(file)
    let size = Int64(block)
    try check(
      info.size == item.size + 28 * ((item.size + size - 1) / size),
      "Unexpected encrypted object size.")
    var handle: FileHandle?
    defer { try? handle?.close() }
    var position = (offset / size) * size
    let end = offset + min(Int64(count), item.size - offset)
    var output = Data()
    while position < end {
      let key = PreviewCache.Key(entry: item.id, stamp: info, offset: position)
      let cached = previewCache.value(key)
      let box: Data
      if let cached {
        box = cached
      } else {
        let bytes = Int(min(size, item.size - position)) + 28
        if handle == nil { handle = try readHandle(file) }
        try handle?.seek(toOffset: UInt64(position + 28 * (position / size)))
        guard let chunk = try handle?.read(upToCount: bytes), chunk.count == bytes else {
          throw Problem("Vault block unavailable.")
        }
        box = chunk
      }
      let data = try unseal(box, item.key, context(item.id, position, item.size))
      if cached == nil { previewCache.insert(box, for: key) }
      let first = Int(max(0, offset - position))
      let last = Int(min(size, end - position))
      output.append(data[first..<last])
      position += size
    }
    try check(info.matches(file), "Object changed during the read.")
    if offset == 0 && output.count == item.size {
      try check(hex(SHA256.hash(data: output)) == item.hash, "Snapshot digest mismatch.")
    }
    return output
  }
  @discardableResult public func record(_ data: Data, path: String) throws -> Entry {
    try check(!data.isEmpty && data.count <= block, "Settings snapshot is empty or too large.")
    let id = UUID()
    let key = randomKey()
    let n = Int64(data.count)
    let item = Entry(
      id: id, path: path, size: n, date: Date(), hash: hex(SHA256.hash(data: data)),
      created: Date(), key: key)
    let file = root.child(id.uuidString)
    let h = try createHandle(file)
    defer { try? h.close() }
    try h.write(contentsOf: seal(data, key, context(id, 0, n)))
    try h.synchronize()
    try h.close()
    try verify(item)
    try commit { $0.append(item) }
    return item
  }
}
