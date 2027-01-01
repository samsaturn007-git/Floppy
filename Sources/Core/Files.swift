import CryptoKit
import Darwin
import Foundation

public let fm = FileManager.default
public struct Problem: LocalizedError {
  public let errorDescription: String?
  public init(_ message: String) { errorDescription = message }
}
public func check(_ condition: Bool, _ message: String) throws {
  if !condition { throw Problem(message) }
}
public func bytes(_ n: Int64) -> String {
  ByteCountFormatter.string(fromByteCount: n, countStyle: .file)
}
public func hex<D: Sequence>(_ data: D) -> String where D.Element == UInt8 {
  data.map { String(format: "%02x", $0) }.joined()
}
extension URL {
  public var name: String { lastPathComponent }
  public var parent: URL { deletingLastPathComponent() }
  public var exists: Bool {
    var s = stat()
    return lstat(path, &s) == 0
  }
  public var free: Int64 {
    (try? resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity).map(
      Int64.init) ?? -1
  }
  public var isSync: Bool {
    // The markers are ASCII path-component prefixes. Avoid allocating a
    // pathComponents array and four normalized Unicode strings per file.
    path.withCString { value in
      strstr(value, "/Library/CloudStorage/") != nil || strstr(value, "/Library/Mobile Documents/") != nil
        || strstr(value, "/Dropbox") != nil || strstr(value, "/OneDrive") != nil
    }
  }
  public func within(_ root: URL) -> Bool {
    let a = resolvingSymlinksInPath().standardizedFileURL.pathComponents
    let b = root.resolvingSymlinksInPath().standardizedFileURL.pathComponents
    return a.starts(with: b)
  }
  public func child(_ p: String) -> URL { appendingPathComponent(p) }
  public var inVault: Bool {
    var current = resolvingSymlinksInPath()
    while current.path != "/" && !current.path.isEmpty {
      if current.child(Vault.header).exists { return true }
      current = current.parent
    }
    return false
  }
  public func safeChild(_ relative: String, makeParents: Bool = false) throws -> URL {
    var base = self
    let parts = relative.components(separatedBy: "/")
    for (i, s) in parts.enumerated() {
      try check(!s.isEmpty && s != ".." && s != "." && !s.contains("\0"), "Unsafe path in archive.")
      base = base.child(s)
      if i < parts.count - 1 {
        if makeParents && !base.exists {
          try fm.createDirectory(at: base, withIntermediateDirectories: false)
        }
        _ = try Stamp(base, directory: true)
        try check(!base.child(Vault.header).exists, "Cannot write plain files inside a vault.")
      }
    }
    try check(base.parent.within(self), "Path outside destination.")
    return base
  }
  public func vacant() -> URL {
    if !exists { return self }
    let stem = String(decoding: deletingPathExtension().name.utf8.prefix(120), as: UTF8.self)
    let ext = pathExtension.isEmpty || pathExtension.utf8.count > 90 ? "" : "." + pathExtension
    var i = 2
    while true {
      let url = parent.child("\(stem) (\(i))\(ext)")
      if !url.exists { return url }
      i += 1
    }
  }
}
public struct Stamp: Codable, Hashable, Sendable {
  public var device: Int32, inode: UInt64, size: Int64, modified: Int, nanos: Int, changed: Int,
    cns: Int
  public var key: String { "\(device):\(inode)" }
  public var date: Date { Date(timeIntervalSince1970: Double(modified) + Double(nanos) / 1e9) }
  public init(_ url: URL, directory: Bool = false, symbolicLink: Bool = false) throws {
    var s = stat()
    try check(lstat(url.path, &s) == 0, "Item missing or inaccessible: \(url.name)")
    try check(
      s.st_mode & S_IFMT == (symbolicLink ? S_IFLNK : directory ? S_IFDIR : S_IFREG),
      "Unsupported item or symbolic link: \(url.name)")
    self.init(metadata: s)
  }
  // A scanner can build the identity and allocation from one no-follow read.
  init(metadata s: stat) {
    device = s.st_dev
    inode = s.st_ino
    size = s.st_size
    modified = s.st_mtimespec.tv_sec
    nanos = s.st_mtimespec.tv_nsec
    changed = s.st_ctimespec.tv_sec
    cns = s.st_ctimespec.tv_nsec
  }
  public func matches(_ u: URL) -> Bool { (try? Stamp(u)) == self }
}
public struct Location: Identifiable, Codable, Hashable {
  public var id = UUID(), url: URL, title: String, sync: Bool, vault: Bool, identity: String
  public var favorite: Bool?
  public static func fingerprint(_ u: URL) throws -> String {
    let s = try Stamp(u, directory: true)
    let volume = try u.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString
    return (volume ?? String(s.device)) + ":\(s.inode)"
  }
  public init(_ u: URL, sync: Bool = false, vault: Bool = false) throws {
    url = u.resolvingSymlinksInPath()
    title = url.name
    self.sync = sync || url.isSync
    self.vault = vault
    identity = try Self.fingerprint(url)
  }
  public var connected: Bool { (try? Self.fingerprint(url)) == identity }
  public var mode: String {
    vault ? "Private vault" : sync ? "Sync folder · local staging" : "Folder or disk"
  }
}
public let block = 1 << 20
public typealias ProgressHandler = (_ processed: Int64, _ phase: String) throws -> Void
public func readHandle(_ u: URL) throws -> FileHandle {
  let fd = open(u.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
  guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
  return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
}
public func createHandle(_ u: URL) throws -> FileHandle {
  let fd = open(u.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
  guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
  return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
}
public func publish(_ temp: URL, _ target: URL) throws {
  guard renamex_np(temp.path, target.path, UInt32(RENAME_EXCL)) == 0 else {
    throw Problem("Could not publish without replacing another file. Check access and try again.")
  }
}
public func digest(_ u: URL, progress: ProgressHandler = { _, _ in }) throws -> String {
  let input = try readHandle(u)
  defer { try? input.close() }
  var hasher = SHA256()
  var n: Int64 = 0
  // Drain Foundation file buffers on each iteration, including in command-line tools.
  while true {
    let length = try autoreleasepool { () throws -> Int in
      guard let data = try input.read(upToCount: block), !data.isEmpty else { return 0 }
      hasher.update(data: data)
      return data.count
    }
    if length == 0 { break }
    n += Int64(length)
    try progress(n, "Verifying")
  }
  return hex(hasher.finalize())
}
public struct Receipt: Codable, Identifiable {
  public var id = UUID(), time = Date(), source: URL, target: URL, before: Stamp, after: Stamp,
    hash: String
  public var originalParent: String?
  public var archiveInputs: [URL]?
  public var outputUndone: Date?
  public var alias: URL?
  public var releaseRequested: Date?
  public var trashedAt: Date?
  public var availableBefore: Int64?
  public var availableAfter: Int64?
  public var batch: UUID?
  public var kind: String, trash: URL?, restored: URL?, location: Location?
  public init(
    source: URL, target: URL, before: Stamp, after: Stamp, hash: String, kind: String,
    location: Location? = nil
  ) {
    self.source = source
    self.target = target
    self.before = before
    self.after = after
    self.hash = hash
    self.kind = kind
    self.location = location
  }
  public var releasable: Bool {
    guard kind == "Copy", let location, !location.sync, !location.vault,
      before.device != after.device, trash == nil, !source.isSync
    else { return false }
    return eligibleForTrash(source)
  }
  // Exercise the real restore path before cleanup, without creating files in the backup.
  public func checkRecovery(progress: ProgressHandler = { _, _ in }) throws {
    try check(after.matches(target), "The verified copy changed. Keep the original.")
    let folder = fm.temporaryDirectory.child("Floppy-restore-\(UUID())")
    try fm.createDirectory(
      at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? fm.removeItem(at: folder) }
    _ = try copyVerified(
      target, to: folder.child("restored"), stamp: after, kind: "Restore", expected: hash,
      progress: progress)
  }
  public mutating func release(progress: ProgressHandler = { _, _ in }) throws {
    try check(
      releasable && location?.connected == true && before.matches(source) && after.matches(target),
      "This pair is no longer eligible. Both files have been kept.")
    var st = stat()
    try check(
      lstat(source.path, &st) == 0 && st.st_nlink == 1 && st.st_mode & 0o111 == 0
        && st.st_flags == 0 && allowedFileAttributes(source, reviewedLocalMove: false),
      "Linked, executable or metadata-rich file. Keep the original.")
    let a = try digest(source, progress: progress)
    let b = try digest(target, progress: progress)
    try progress(0, "Finishing")
    try check(
      a == hash && b == hash && before.matches(source) && after.matches(target),
      "A version changed. Both files have been kept.")
    availableBefore = source.parent.free
    var out: NSURL?
    try fm.trashItem(at: source, resultingItemURL: &out)
    trash = out as URL? ?? source
    trashedAt = Date()
    availableAfter = source.parent.free
    releaseRequested = nil
  }
}
public func copyVerified(
  _ source: URL, to proposed: URL, stamp: Stamp, kind: String = "Copy", location: Location? = nil,
  expected: String? = nil, exact: Bool = false, progress: ProgressHandler = { _, _ in }
) throws -> Receipt {
  try check(stamp.matches(source), "Source changed since review. Scan again.")
  try check(location?.connected != false, "Destination disconnected or replaced.")
  try check(!proposed.parent.inVault, "Choose a destination outside the private vault.")
  let target = exact ? proposed : proposed.vacant()
  try check(!target.exists, "Approved name was taken. Review again.")
  let temp = target.parent.child(".floppy-\(UUID().uuidString).part")
  let free = target.parent.free
  try check(free < 0 || free > stamp.size, "Insufficient free space. Choose another drive.")
  let input = try readHandle(source)
  let output = try createHandle(temp)
  defer {
    try? input.close()
    try? output.close()
    if temp.exists { _ = unlink(temp.path) }
  }
  var hash = SHA256()
  var n: Int64 = 0
  while let data = try input.read(upToCount: block), !data.isEmpty {
    try output.write(contentsOf: data)
    hash.update(data: data)
    n += Int64(data.count)
    try progress(n, "Copying")
  }
  let h = hex(hash.finalize())
  try check(
    expected == nil || h == expected, "Archive digest differs from the receipt. Export stopped.")
  try check(
    n == stamp.size && stamp.matches(source), "Source changed while copying. Original kept.")
  guard
    fcopyfile(
      input.fileDescriptor, output.fileDescriptor, nil,
      copyfile_flags_t(COPYFILE_XATTR | COPYFILE_STAT)) == 0
  else { throw Problem("Unable to preserve file metadata.") }
  try output.synchronize()
  try output.close()
  if exact {
    try check(try digest(temp, progress: progress) == h, "Staged copy failed verification.")
  }
  try progress(n, "Publishing")
  try publish(temp, target)
  let final = try Stamp(target)
  let readback = try digest(target, progress: progress)
  try check(
    h == readback && final.matches(target) && stamp.matches(source) && location?.connected != false,
    "Verification failed or file changed. Review both versions before retrying.")
  return Receipt(
    source: source, target: target, before: stamp, after: final, hash: h, kind: kind,
    location: location)
}

private func allowedFileAttributes(_ url: URL, reviewedLocalMove: Bool) -> Bool {
  let n = listxattr(url.path, nil, 0, XATTR_NOFOLLOW)
  if n == 0 { return true }
  guard n > 0 && n < 1024 else { return false }
  var names = [CChar](repeating: 0, count: n)
  guard listxattr(url.path, &names, n, XATTR_NOFOLLOW) == n else { return false }
  // Moving an original into the local Trash preserves these attributes.
  // Copies, offloads and agent proposals keep the stricter provenance check.
  if !reviewedLocalMove { return names == "com.apple.provenance".utf8CString.map { $0 } }
  let allowed: Set<String> = [
    "com.apple.provenance", "com.apple.quarantine", "com.apple.metadata:kMDItemWhereFroms",
    "com.apple.metadata:kMDItemDownloadedDate", "com.apple.metadata:kMDItemIsScreenCapture",
    "com.apple.metadata:kMDItemScreenCaptureType", "com.apple.metadata:kMDItemScreenCaptureGlobalRect",
  ]
  return names.split(separator: 0).allSatisfy { allowed.contains(String(decoding: $0.map(UInt8.init(bitPattern:)), as: UTF8.self)) }
}

// Apply the same exclusions to individual files and whole cache trees.
public func protectedCleanupName(_ url: URL, includePersonal: Bool = true) -> Bool {
  if includePersonal {
    let protected = [".ollama", ".lmstudio", ".codex", ".claude", ".gemini", "huggingface",
                     "com.docker.docker", "docker.raw", "docker.qcow2", "backups.backupdb",
                     "mobilesync", "mail downloads", "group containers"]
    if ["gguf", "safetensors", "mlmodel", "mlpackage"].contains(url.pathExtension.lowercased())
      || url.pathComponents.contains(where: { protected.contains($0.lowercased()) })
      || url.path.lowercased().contains("/library/mail/") { return true }
  }
  return ["pem", "p12", "pfx", "p8", "ppk", "keychain", "keychain-db", "floppykit", "kdbx"]
    .contains(url.pathExtension.lowercased())
    || ["id_rsa", "id_dsa", "id_ed25519", "id_ecdsa"].contains(url.name.lowercased())
}

public func eligibleForTrash(_ url: URL, reviewedLocalMove: Bool = false) -> Bool {
  let path = url.standardizedFileURL.pathComponents.map { $0.lowercased() }
  guard !protectedCleanupName(url),
    !path.contains(where: { $0 == ".ssh" || $0 == ".gnupg" || $0.hasSuffix(".photoslibrary")
      || $0.hasSuffix(".photolibrary") || $0.hasSuffix(".app") }),
    !["system", "bin", "sbin", "usr", "library"].contains(path.dropFirst().first ?? "")
  else { return false }
  var s = stat()
  guard lstat(url.path, &s) == 0, s.st_nlink == 1, s.st_mode & S_IFMT == S_IFREG,
    s.st_mode & 0o111 == 0, s.st_flags == 0,
    s.st_uid == getuid(), allowedFileAttributes(url, reviewedLocalMove: reviewedLocalMove)
  else { return false }
  let acl = acl_get_file(url.path, ACL_TYPE_EXTENDED)
  if let a = acl {
    acl_free(UnsafeMutableRawPointer(a))
    return false
  }
  return !url.isSync && url.pathExtension != "floppykit"
}
public func verifyPair(_ item: Item, keeper: Item, progress: ProgressHandler = { _, _ in }) throws
  -> Receipt
{
  try check(
    !item.linked && !keeper.linked && item.stamp.key != keeper.stamp.key && item.size == keeper.size
      && item.size > 0 && item.stamp.matches(item.url) && keeper.stamp.matches(keeper.url),
    "Files changed or linked. Compare again.")
  let h = try digest(item.url, progress: progress)
  let b = try digest(keeper.url, progress: progress)
  try check(
    h == b && fm.contentsEqual(atPath: item.url.path, andPath: keeper.url.path)
      && item.stamp.matches(item.url) && keeper.stamp.matches(keeper.url),
    "Files differ or changed. Neither was removed.")
  return Receipt(
    source: item.url, target: keeper.url, before: item.stamp, after: keeper.stamp, hash: h,
    kind: "Duplicate")
}
public func trashDuplicate(_ verified: Receipt) throws -> Receipt {
  var r = verified
  try check(
    r.kind == "Duplicate" && r.before.key != r.after.key && eligibleForTrash(r.source)
      && !r.target.isSync && r.before.matches(r.source) && r.after.matches(r.target),
    "Changed, synced, linked, executable or metadata-rich file. Both kept.")
  var out: NSURL?
  try fm.trashItem(at: r.source, resultingItemURL: &out)
  r.trash = out as URL? ?? r.source
  r.trashedAt = Date()
  return r
}
