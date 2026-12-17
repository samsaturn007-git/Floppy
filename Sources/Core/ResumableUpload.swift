import CryptoKit
import Darwin
import Foundation

/// The local .floppyshare is a complete encrypted copy. Only the .floppyresume
/// record changes. It is authenticated and encrypted separately using a derived key.
public struct PendingUpload: Sendable {
  public let checkpoint: URL
  public let code: String

  public static func prepare(
    file: URL, expected: Stamp, folder: URL, store: CloudStore,
    progress: @escaping CloudProgress = { _, _, _ in }
  ) throws -> PendingUpload {
    try check(expected.matches(file), "Source changed. Choose it again.")
    try check(
      !folder.isSync && !folder.inVault,
      "Choose a private local folder outside sync and vault storage.")
    let staged = try FileShare(file: file, stagingIn: folder, progress: progress)
    try check(expected.matches(file), "Source changed during preparation.")
    let package = try staged.save()
    let checkpoint = package.deletingPathExtension().appendingPathExtension("floppyresume")
    let state = UploadState(
      endpoint: store.address.absoluteString, provider: store.provider.rawValue,
      region: store.uploadRegion, object: package.name, checksum: staged.checksum,
      size: staged.stamp.size)
    do {
      try state.save(checkpoint, code: staged.code)
    } catch {
      // Only discard our own newly published encrypted copy when setup failed.
      if let current = try? Stamp(package), current.key == staged.stamp.key {
        _ = unlink(package.path)
      }
      throw error
    }
    return PendingUpload(checkpoint: checkpoint, code: staged.code)
  }
}

private struct UploadState: Codable {
  static let partSize = 16 * block
  let endpoint: String, provider: String, region: String, object: String, checksum: String,
    size: Int64
  var session = ""
  var tags = [String]()
  var offset: Int64 = 0
  var finishing = false
  var verified = false

  static func key(_ code: String) throws -> SymmetricKey {
    HKDF<SHA256>.deriveKey(
      inputKeyMaterial: SymmetricKey(data: try EncryptedShare.validateCode(code)),
      salt: Data("Floppy.Resume.v1".utf8), info: Data("upload checkpoint".utf8), outputByteCount: 32
    )
  }
  static func read(_ url: URL, code: String) throws -> Self {
    try check(
      url.pathExtension == "floppyresume" && !url.inVault && !url.isSync,
      "Choose a Floppy resume file.")
    let stamp = try Stamp(url)
    try check(stamp.size < 1024 * 1024, "Invalid resume file.")
    let input = try readHandle(url)
    defer { try? input.close() }
    let data = try input.read(upToCount: 1024 * 1024) ?? Data()
    let key = try key(code)
    let state: Self
    do {
      let clear = try AES.GCM.open(
        AES.GCM.SealedBox(combined: data), using: key, authenticating: Data(url.name.utf8))
      state = try JSONDecoder().decode(Self.self, from: clear)
    } catch { throw Problem("Incorrect share key or damaged resume file.") }
    let stem = url.deletingPathExtension().name
    try check(
      UUID(uuidString: stem) != nil && state.object == stem + ".floppyshare" && state.size > 0
        && state.size <= FileShare.packageLimit && (0...state.size).contains(state.offset),
      "Invalid upload checkpoint.")
    return state
  }
  func save(_ url: URL, code: String, replacing previous: Stamp? = nil) throws {
    let bytes = try AES.GCM.seal(
      JSONEncoder().encode(self), using: Self.key(code),
      authenticating: Data(url.name.utf8)
    ).combined!
    let temp = url.parent.child(".floppy-\(UUID()).part")
    let handle = try createHandle(temp)
    defer {
      try? handle.close()
      _ = unlink(temp.path)
    }
    try handle.write(contentsOf: bytes)
    try handle.synchronize()
    try handle.close()
    if let previous {
      try check(previous.matches(url), "Resume file changed. Upload stopped.")
      try check(rename(temp.path, url.path) == 0, "Could not update the upload checkpoint.")
    } else {
      try publish(temp, url)
    }
  }
}

private final class UploadRun {
  let store: CloudStore, checkpoint: URL, code: String, package: URL, target: URL,
    progress: CloudProgress
  let stamp: Stamp
  let input: FileHandle
  var checkpointStamp: Stamp
  var state: UploadState
  init(store: CloudStore, checkpoint: URL, code: String, progress: @escaping CloudProgress) throws {
    self.store = store
    self.checkpoint = checkpoint
    self.code = code
    self.progress = progress
    let initial = try UploadState.read(checkpoint, code: code)
    try check(
      initial.endpoint == store.address.absoluteString
        && initial.provider == store.provider.rawValue
        && initial.region == store.uploadRegion,
      "Use the same provider, folder URL and region as the original upload.")
    target = store.address.appendingPathComponent(initial.object)
    package = checkpoint.parent.child(initial.object)
    stamp = try Stamp(package)
    input = try readHandle(package)
    try check(flock(input.fileDescriptor, LOCK_EX | LOCK_NB) == 0, "This upload is already open.")
    checkpointStamp = try Stamp(checkpoint)
    state = try UploadState.read(checkpoint, code: code)
    try check(
      state.endpoint == initial.endpoint && state.provider == initial.provider
        && state.region == initial.region && state.checksum == initial.checksum
        && state.size == stamp.size,
      "Local resume files changed.")
  }
  deinit { try? input.close() }

  func save() throws {
    try check(stamp.matches(package), "Local encrypted copy changed. Upload stopped.")
    try state.save(checkpoint, code: code, replacing: checkpointStamp)
    checkpointStamp = try Stamp(checkpoint)
  }
  func part() throws -> Data {
    try Task.checkCancellation()
    try check(stamp.matches(package), "Local encrypted copy changed.")
    let n = min(UploadState.partSize, Int(state.size - state.offset))
    try input.seek(toOffset: UInt64(state.offset))
    return try autoreleasepool {
      guard n > 0, let data = try input.read(upToCount: n), data.count == n else {
        throw Problem("Incomplete local encrypted file.")
      }
      return data
    }
  }
  func acknowledged(_ offset: Int64) throws {
    state.offset = offset
    try save()
    progress("Saved on server", offset, state.size)
    try Task.checkCancellation()
  }
  func verify(allowMissing: Bool) async throws -> Bool {
    let sink = CloudSink(nil, progress: progress)
    let (response, _) = try await store.sessionRequest(
      target, "GET", expected: allowMissing ? [200, 404] : [200], sink: sink)
    if response.status == 404 { return false }
    try check(
      sink.count == state.size && sink.checksum == state.checksum,
      "Remote file differs from the encrypted copy. No replacement attempted.")
    if state.verified { return true }
    state.session = ""
    state.tags.removeAll()
    state.verified = true
    state.offset = state.size
    try save()
    return true
  }

  func run() async throws -> URL {
    let size = state.size
    progress("Checking local package", 0, size)
    let hash = try digest(package) { [progress] n, _ in
      try Task.checkCancellation()
      progress("Checking local package", n, size)
    }
    try check(
      stamp.matches(package) && hash == state.checksum, "Local package changed. Upload stopped.")
    // A lost final response is ambiguous. Check the published object before sending more data.
    if state.verified || state.finishing {
      if try await verify(allowMissing: !state.verified) { return target }
    }
    progress("Resuming", state.offset, size)
    switch store.provider {
    case .s3: try await s3()
    case .google: try await google()
    case .webDAV: try await webDAV()
    }
    _ = try await verify(allowMissing: false)
    return target
  }

  private func s3() async throws {
    func url(_ query: String) throws -> URL {
      guard var parts = URLComponents(url: target, resolvingAgainstBaseURL: false) else {
        throw Problem("Invalid bucket address.")
      }
      parts.percentEncodedQuery = query
      guard let url = parts.url else { throw Problem("Invalid S3 session.") }
      return url
    }
    if state.session.isEmpty {
      let (_, bytes) = try await store.sessionRequest(
        url("uploads="), "POST",
        fields: ["Content-Type": "application/octet-stream"], data: Data(), expected: [200])
      let xml = try S3Reply.parse(bytes, root: "InitiateMultipartUploadResult")
      guard let id = xml.id, !id.isEmpty, id.utf8.count < 4096 else {
        throw Problem("Missing S3 upload ID.")
      }
      state.session = id
      try save()
    }
    let upload = "uploadId=" + S3Signature.encode(state.session)
    try check(
      state.offset == min(state.size, Int64(state.tags.count * UploadState.partSize)),
      "Invalid part sequence.")
    while state.offset < state.size {
      let data = try part()
      let number = state.tags.count + 1
      let (response, _) = try await store.sessionRequest(
        url("partNumber=\(number)&" + upload), "PUT",
        fields: ["Content-Type": "application/octet-stream"], data: data, expected: [200])
      guard let tag = response.header("ETag"), !tag.isEmpty, tag.utf8.count < 512,
        tag.rangeOfCharacter(from: .controlCharacters) == nil
      else { throw Problem("S3 omitted the part ETag.") }
      state.tags.append(tag)
      try acknowledged(state.offset + Int64(data.count))
    }
    let parts = state.tags.enumerated().map { index, tag in
      let escaped = tag.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(
        of: "<", with: "&lt;"
      ).replacingOccurrences(of: ">", with: "&gt;")
      return "<Part><PartNumber>\(index+1)</PartNumber><ETag>\(escaped)</ETag></Part>"
    }.joined()
    let body = Data(("<CompleteMultipartUpload>" + parts + "</CompleteMultipartUpload>").utf8)
    state.finishing = true
    try save()
    let (_, bytes) = try await store.sessionRequest(
      url(upload), "POST",
      fields: ["Content-Type": "application/xml", "If-None-Match": "*"], data: body, expected: [200]
    )
    _ = try S3Reply.parse(bytes, root: "CompleteMultipartUploadResult")
  }

  private func google() async throws {
    let resuming = !state.session.isEmpty
    if !resuming {
      let (response, _) = try await store.sessionRequest(
        target, "POST",
        fields: [
          "x-goog-resumable": "start", "x-goog-if-generation-match": "0",
          "Content-Type": "application/octet-stream",
        ],
        data: Data(), expected: [200, 201])
      state.session = response.header("Location") ?? ""
    }
    guard let url = URL(string: state.session), url.scheme == "https",
      url.host == "storage.googleapis.com",
      url.path(percentEncoded: true) == target.path(percentEncoded: true), url.port == target.port,
      url.user == nil, url.password == nil, url.fragment == nil, url.query != nil
    else {
      throw Problem("Google returned an unexpected session address.")
    }
    if !resuming { try save() }
    func send(_ bytes: Data, range: String, start: Int64?) async throws {
      let (r, _) = try await store.sessionRequest(
        url, "PUT", fields: ["Content-Range": range, "Content-Type": "application/octet-stream"],
        data: bytes, expected: [200, 201, 308])
      if r.status != 308 {
        try acknowledged(state.size)
        return
      }
      var offset: Int64 = 0
      if let raw = r.header("Range") {
        guard raw.hasPrefix("bytes=0-"), let end = Int64(raw.dropFirst(8)), end >= 0,
          end < state.size
        else {
          throw Problem("Invalid Google upload range.")
        }
        offset = end + 1
      }
      if let start {
        try check(
          offset > start && offset <= start + Int64(bytes.count),
          "Google did not confirm the expected bytes.")
      }
      try acknowledged(offset)
    }
    if resuming { try await send(Data(), range: "bytes */\(state.size)", start: nil) }
    while state.offset < state.size {
      let data = try part()
      let end = state.offset + Int64(data.count)
      if end == state.size {
        state.finishing = true
        try save()
      }
      try await send(
        data, range: "bytes \(state.offset)-\(end-1)/\(state.size)", start: state.offset)
    }
  }

  private func webDAV() async throws {
    let partial = target.appendingPathExtension("part")
    func head() async throws -> CloudResponse {
      for attempt in 0...5 {
        let (response, _) = try await store.sessionRequest(partial, "HEAD", expected: [200, 404])
        if response.status == 404 { return response }
        guard let tag = response.header("ETag") else { break }
        if tag.hasPrefix("\"") && tag.hasSuffix("\"") { return response }
        if attempt < 5 { try await Task.sleep(for: .milliseconds(300)) }
      }
      throw Problem("This WebDAV server needs strong ETags for resume. Use a single upload.")
    }
    var version = try await head()
    if version.status == 200 {
      // Check even the unacknowledged tail after a disconnect. Only extend an exact prefix.
      guard let tag = version.header("ETag") else { throw Problem("Missing WebDAV version.") }
      let sink = CloudSink(nil, progress: progress)
      _ = try await store.sessionRequest(
        partial, "GET", fields: ["If-Match": tag], expected: [200], sink: sink)
      try check(
        sink.count <= state.size && sink.count >= state.offset, "WebDAV partial file changed size.")
      var hash = SHA256()
      var position: Int64 = 0
      while position < sink.count {
        try Task.checkCancellation()
        let count = min(block, Int(sink.count - position))
        try autoreleasepool {
          guard let data = try input.read(upToCount: count), data.count == count else {
            throw Problem("Short package read.")
          }
          hash.update(data: data)
        }
        position += Int64(count)
      }
      try check(
        sink.checksum == hex(hash.finalize()),
        "WebDAV partial file changed. No replacement attempted.")
      try acknowledged(sink.count)
    } else {
      try check(state.offset == 0, "WebDAV partial file missing. Start a new upload.")
    }
    while state.offset < state.size {
      let data = try part()
      let end = state.offset + Int64(data.count)
      var headers = ["Content-Type": "application/octet-stream"]
      if version.status == 404 {
        headers["If-None-Match"] = "*"
      } else {
        headers["If-Match"] = version.header("ETag")
        headers["Content-Range"] = "bytes \(state.offset)-\(end-1)/\(state.size)"
      }
      _ = try await store.sessionRequest(
        partial, "PUT", fields: headers, data: data, expected: [200, 201, 204])
      version = try await head()
      try check(
        version.status == 200 && version.http?.expectedContentLength == end,
        "WebDAV partial writes unavailable. Check the .part file and use a single upload.")
      try acknowledged(end)
    }
    state.finishing = true
    try save()
    guard let tag = version.header("ETag") else { throw Problem("Missing WebDAV version.") }
    _ = try await store.sessionRequest(
      partial, "MOVE",
      fields: ["If-Match": tag, "Destination": target.absoluteString, "Overwrite": "F"],
      expected: [201])
  }
}

private final class S3Reply: NSObject, XMLParserDelegate {
  var root: String?
  var id: String?
  var depth = 0
  var collecting = false
  func parser(
    _ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
    qualifiedName: String?, attributes: [String: String]
  ) {
    depth += 1
    if depth == 1 { root = name }
    if depth == 2 && name == "UploadId" {
      collecting = true
      id = ""
    }
    if depth > 12 { parser.abortParsing() }
  }
  func parser(_ parser: XMLParser, foundCharacters string: String) {
    if collecting { id?.append(string) }
  }
  func parser(
    _ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?
  ) {
    collecting = false
    depth -= 1
  }
  static func parse(_ data: Data, root: String) throws -> S3Reply {
    guard let text = String(data: data, encoding: .utf8), !text.contains("<!"), !text.contains("\0")
    else { throw Problem("Unsupported S3 response.") }
    let reply = S3Reply()
    let parser = XMLParser(data: data)
    parser.delegate = reply
    parser.shouldProcessNamespaces = true
    parser.externalEntityResolvingPolicy = .never
    try check(parser.parse() && reply.root == root, "S3 did not confirm the multipart operation.")
    return reply
  }
}
extension CloudStore {
  public func resume(
    _ checkpoint: URL, code: String, progress: @escaping CloudProgress = { _, _, _ in }
  ) async throws -> URL {
    try await UploadRun(store: self, checkpoint: checkpoint, code: code, progress: progress).run()
  }
}
