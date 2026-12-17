import CryptoKit
import Darwin
import Foundation

// A checkpoint belongs to one HTTPS object, representation and destination. It contains
// no URL, account credentials, share key or plaintext filename.
private struct DownloadRecord: Codable {
  let id: String
  let version: String
  let size: Int64
  let inode: UInt64
  var offset: Int64 = 0
  var checksum = hex(SHA256.hash(data: Data()))
}

// The delegate writes on its serial queue. Only inspect the result after it completes.
private final class DownloadWriter {
  let file: FileHandle, part: URL, record: URL, progress: CloudProgress
  var state: DownloadRecord
  var previous: Stamp?
  var position: Int64 = 0
  var hash = SHA256()
  let interval: Int64 = 16 * Int64(block)

  init(
    directory: URL, id: String, tag: String, size: Int64, fresh: Bool,
    progress: @escaping CloudProgress
  ) throws {
    self.progress = progress
    part = directory.child("content.part")
    record = directory.child("progress.json")
    let flags = O_RDWR | O_NOFOLLOW | O_NONBLOCK | (fresh ? (O_CREAT | O_EXCL) : 0)
    let fd = open(part.path, flags, 0o600)
    try check(fd >= 0, "Cannot open the partial download. Choose a new local folder.")
    file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    var info = stat()
    try check(
      fstat(fd, &info) == 0 && info.st_mode & S_IFMT == S_IFREG && info.st_nlink == 1
        && info.st_uid == geteuid() && info.st_mode & 0o077 == 0, "Unsafe partial download.")
    if fresh {
      state = DownloadRecord(id: id, version: tag, size: size, inode: info.st_ino)
      try save()
    } else {
      let stamp = try Stamp(record)
      try check(stamp.size <= 16384, "Invalid download checkpoint.")
      previous = stamp
      let handle = try readHandle(record)
      defer { try? handle.close() }
      state = try JSONDecoder().decode(
        DownloadRecord.self, from: handle.read(upToCount: 16384) ?? Data())
      try check(
        state.id == id && state.version == tag && state.size == size,
        "The remote file changed. Choose a new folder to start over.")
      try check(
        state.inode == info.st_ino && (0...size).contains(state.offset)
          && (state.offset...size).contains(info.st_size),
        "Partial download changed. Choose a new folder.")
      while position < state.offset {
        try Task.checkCancellation()
        try autoreleasepool {
          let n = min(block, Int(state.offset - position))
          guard let bytes = try file.read(upToCount: n), bytes.count == n else {
            throw Problem("Incomplete local download.")
          }
          hash.update(data: bytes)
          position += Int64(n)
        }
        progress("Checking saved bytes", position, state.offset)
      }
      try check(
        hex(hash.finalize()) == state.checksum && stamp.matches(record),
        "Saved data changed. Choose a new folder to restart.")
      // A process exit can leave bytes after the last synchronized checkpoint.
      if info.st_size != position { try file.truncate(atOffset: UInt64(position)) }
      try file.seek(toOffset: UInt64(position))
    }
  }
  func save() throws {
    try file.synchronize()
    let local = try Stamp(part)
    try check(local.inode == state.inode && local.size == position, "Partial download changed.")
    state.offset = position
    state.checksum = hex(hash.finalize())
    let temp = record.parent.child(".floppy-\(UUID()).part")
    let out = try createHandle(temp)
    defer {
      try? out.close()
      _ = unlink(temp.path)
    }
    try out.write(contentsOf: JSONEncoder().encode(state))
    try out.synchronize()
    try out.close()
    if let previous {
      try check(
        previous.matches(record) && rename(temp.path, record.path) == 0,
        "Download checkpoint changed.")
    } else {
      try publish(temp, record)
    }
    previous = try Stamp(record)
  }
  func append(_ data: Data) throws {
    try check(Int64(data.count) <= state.size - position, "Unexpected extra download data.")
    var start = data.startIndex
    while start < data.endIndex {
      let n = min(data.endIndex - start, Int(interval - position % interval))
      let piece = data[start..<(start + n)]
      try file.write(contentsOf: piece)
      hash.update(data: piece)
      position += Int64(n)
      start += n
      if position % interval == 0 && position < state.size {
        try save()
        progress("Download saved", position, state.size)
      }
    }
    progress("Downloading", position, state.size)
  }
}

extension CloudStore {
  private func downloadID(decrypting: Bool) -> String {
    return hex(
      SHA256.hash(
        data: Data(
          [
            provider.rawValue, uploadRegion, address.absoluteString,
            decrypting ? "decrypt" : "raw",
          ].joined(separator: "\n").utf8)))
  }
  public func downloadWorkspace(in folder: URL, decrypting: Bool) -> URL {
    let id = downloadID(decrypting: decrypting)
    return folder.resolvingSymlinksInPath().child("Floppy-\(id.prefix(20)).floppydownload")
  }
  public func resumableDownload(
    into folder: URL, code: String? = nil, retryInterruptions: Bool = false,
    progress: @escaping CloudProgress = { _, _, _ in }
  ) async throws -> URL {
    try Task.checkCancellation()
    try check(!address.hasDirectoryPath, "Enter a direct file URL.")
    if let code {
      _ = try EncryptedShare.validateCode(code)
    } else {
      try EncryptedShare.validateName(address.lastPathComponent)
    }
    let root = folder.resolvingSymlinksInPath()
    let identity = try Stamp(root, directory: true).key
    try check(
      !root.inVault && !root.isSync, "Use a private local folder outside sync and vault storage.")
    let id = downloadID(decrypting: code != nil)
    let dir = downloadWorkspace(in: root, decrypting: code != nil)
    progress("Checking server", 0, 0)
    let (head, _) = try await sessionRequest(address, "HEAD", expected: [200])
    guard let tag = head.header("ETag"), tag.count >= 2, tag.utf8.count <= 1024,
      tag.hasPrefix("\""), tag.hasSuffix("\""),
      tag.dropFirst().dropLast().utf8.allSatisfy({ $0 == 33 || (35...126).contains($0) }),
      let size = head.http?.expectedContentLength, size >= 0,
      size <= (code == nil ? FileShare.limit : FileShare.packageLimit),
      (head.header("Content-Encoding") ?? "identity").lowercased() == "identity"
    else {
      throw Problem(
        "Resume requires a strong ETag, unencoded bytes and a known length within the file limit.")
    }
    try Task.checkCancellation()
    try check(
      try Stamp(root, directory: true).key == identity && !root.inVault, "Destination changed.")
    let fresh = mkdir(dir.path, 0o700) == 0
    try check(fresh || errno == EEXIST, "Cannot create a download folder.")
    let lock = open(dir.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
    try check(lock >= 0, "Cannot open the download folder.")
    defer { close(lock) }
    var info = stat()
    try check(
      fstat(lock, &info) == 0 && info.st_uid == geteuid() && info.st_mode & 0o077 == 0
        && flock(lock, LOCK_EX | LOCK_NB) == 0, "Download already running or folder is not private."
    )
    let writer = try DownloadWriter(
      directory: dir, id: id, tag: tag, size: size, fresh: fresh, progress: progress)
    // Quarantine even the unpublished partial copy before receiving any data.
    try FileShare.quarantineDownload(writer.part)
    let start = writer.position
    let available = root.free
    try check(
      available < 0 || available > size - start + (code == nil ? 0 : size),
      "Not enough space to resume this download.")
    progress("Resuming download", start, size)
    var retries = 0
    while writer.position < size {
      let start = writer.position
      var headers = ["If-Match": tag]
      if start > 0 { headers["Range"] = "bytes=\(start)-" }
      let sink = CloudSink(nil, progress: progress)
      sink.validateResponse = { response in
        let range = response.value(forHTTPHeaderField: "Content-Range")
        try check(
          response.value(forHTTPHeaderField: "ETag") == tag
            && (response.value(forHTTPHeaderField: "Content-Encoding") ?? "identity").lowercased()
              == "identity"
            && response.expectedContentLength == size - start
            && range == (start > 0 ? "bytes \(start)-\(size-1)/\(size)" : nil),
          "Server returned a different version or byte range. No bytes appended.")
      }
      sink.consume = writer.append
      do {
        _ = try await sessionRequest(
          address, "GET", fields: headers, expected: start == 0 ? [200] : [206], sink: sink)
        try check(writer.position == size, "Incomplete download. Resume to continue.")
      } catch {
        // Preserve the last short block on Pause or a cleanly observed disconnect.
        // Never mark an incomplete response as a completed object.
        if writer.position > writer.state.offset && writer.position < size { try writer.save() }
        try Task.checkCancellation()
        guard retryInterruptions, sink.interrupted, retries < 3, writer.position < size else {
          throw error
        }
        retries += 1
        let delay = 1 << retries
        let saved = try Stamp(writer.part)
        progress("Retry \(retries) of 3 in \(delay)s", writer.position, size)
        try await Task.sleep(for: .seconds(delay))
        try check(
          try saved.matches(writer.part) && writer.previous?.matches(writer.record) == true
            && Stamp(root, directory: true).key == identity
            && Stamp(dir, directory: true).inode == info.st_ino && !root.inVault,
          "Download changed while reconnecting.")
        // Every new response is checked against the original strong ETag and exact offset.
        continue
      }
      try writer.save()
    }
    try writer.file.close()
    try Task.checkCancellation()
    try check(
      try Stamp(root, directory: true).key == identity
        && Stamp(dir, directory: true).inode == info.st_ino
        && Stamp(writer.part).inode == writer.state.inode
        && writer.previous?.matches(writer.record) == true && !root.inVault,
      "Download folder changed.")
    let output: URL
    if let code {
      output = try FileShare.open(writer.part, code: code, into: root, progress: progress)
      if (try? Stamp(writer.part).inode) == writer.state.inode { _ = unlink(writer.part.path) }
    } else {
      output = try root.safeChild(address.lastPathComponent).vacant()
      try FileShare.finish(
        writer.part, target: output, checksum: writer.state.checksum, quarantine: true,
        progress: progress)
    }
    if writer.previous?.matches(writer.record) == true { _ = unlink(writer.record.path) }
    _ = rmdir(dir.path)
    return output
  }
}
