@_spi(Checks) import Core
import Foundation

// An in-process URLProtocol consumes every request. No account or external writes.
private final class ResumeServer: URLProtocol, @unchecked Sendable {
  static let lock = NSLock()
  static var requests = [String]()
  static var accepted = Data()
  static var size = 0
  static var failure = ""
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func stopLoading() {}

  private func payload() throws -> Data {
    if let data = request.httpBody { return data }
    guard let stream = request.httpBodyStream else { return Data() }
    stream.open()
    defer { stream.close() }
    var data = Data()
    var chunk = [UInt8](repeating: 0, count: 65536)
    while true {
      let n = stream.read(&chunk, maxLength: chunk.count)
      try check(n >= 0, "Unreadable fixture upload")
      if n == 0 { return data }
      data.append(contentsOf: chunk.prefix(n))
    }
  }

  override func startLoading() {
    let url = request.url!
    var status = 200
    var headers = [String: String]()
    var body = Data()
    var dropped = false
    do {
      try Self.lock.withLock {
        let method = request.httpMethod ?? ""
        let auth = request.value(forHTTPHeaderField: "Authorization")
        let range = request.value(forHTTPHeaderField: "Content-Range") ?? ""
        Self.requests.append(method + range)
        try check(
          auth == (method == "PUT" ? nil : "Bearer offline"), "Unexpected session authorization")
        switch method {
        case "POST":
          try check(
            request.value(forHTTPHeaderField: "x-goog-resumable") == "start"
              && request.value(forHTTPHeaderField: "x-goog-if-generation-match") == "0",
            "Missing Google conditions")
          status = 201
          headers["Location"] = url.absoluteString + "?upload_id=fixture"
        case "PUT":
          try check(url.query == "upload_id=fixture", "Wrong session")
          let data = try payload()
          let n = Self.accepted.count
          if data.isEmpty {
            try check(range == "bytes */\(Self.size)", "Missing status probe")
          } else {
            try check(
              range == "bytes \(n)-\(n+data.count-1)/\(Self.size)", "Unexpected restart range")
            if n == 0 {
              Self.accepted.append(data.prefix(8 * block))
              dropped = true
            } else {
              Self.accepted.append(data)
              dropped = Self.accepted.count == Self.size
            }
          }
          status = 308
          headers["Range"] = "bytes=0-\(Self.accepted.count-1)"
        case "GET":
          body = Self.accepted
        default: throw Problem("Unexpected method")
        }
      }
    } catch {
      Self.lock.withLock { Self.failure = error.localizedDescription }
      dropped = true
    }
    if dropped {
      client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
      return
    }
    client?.urlProtocol(
      self,
      didReceive: HTTPURLResponse(
        url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!,
      cacheStoragePolicy: .notAllowed)
    if !body.isEmpty { client?.urlProtocol(self, didLoad: body) }
    client?.urlProtocolDidFinishLoading(self)
  }
}

func resumeChecks(_ root: URL) async throws {
  let dir = root.child(UUID().uuidString)
  try fm.createDirectory(at: dir, withIntermediateDirectories: false)
  defer {
    try? fm.removeItem(at: dir)
    ResumeServer.lock.withLock { ResumeServer.accepted = Data() }
  }
  try await rejectedResumeChecks(dir)
  let file = dir.child("restart.bin")
  let handle = try createHandle(file)
  try handle.truncate(atOffset: UInt64(33 * block + 55))
  try handle.close()
  func store(_ folder: String) throws -> CloudStore {
    var value = try CloudStore(
      address: "https://storage.googleapis.com/floppy-offline.invalid/" + folder + "/",
      username: "", password: "offline", provider: .google)
    value.useFixture(ResumeServer.self)
    return value
  }
  let server = try store("demo")
  let pending = try PendingUpload.prepare(
    file: file, expected: Stamp(file), folder: dir, store: server)
  let job = pending.checkpoint
  let package = job.deletingPathExtension().appendingPathExtension("floppyshare")
  let size = Int(try Stamp(package).size)
  ResumeServer.lock.withLock {
    ResumeServer.size = size
    ResumeServer.failure = ""
    ResumeServer.requests = []
    ResumeServer.accepted = Data()
  }
  func refused(_ target: CloudStore, _ code: String) async throws {
    do { _ = try await target.resume(job, code: code) } catch { return }
    throw Problem("Unexpected resume success")
  }
  try await refused(server, Data(count: 32).base64EncodedString())
  try await refused(store("wrong"), pending.code)
  let original = try Data(contentsOf: job)
  var bad = original
  bad[0] ^= 1
  try bad.write(to: job)
  try await refused(server, pending.code)
  try original.write(to: job)
  let edit = try FileHandle(forUpdating: package)
  let first = try edit.read(upToCount: 1)!
  try edit.seek(toOffset: 0)
  try edit.write(contentsOf: Data([first[0] ^ 1]))
  try await refused(server, pending.code)
  try edit.seek(toOffset: 0)
  try edit.write(contentsOf: first)
  try edit.close()
  try check(
    ResumeServer.lock.withLock { ResumeServer.requests.isEmpty }, "Invalid upload reached server")
  try await refused(server, pending.code)  // 8 MiB saved, no reply
  try await refused(server, pending.code)  // final commit, no reply
  _ = try await server.resume(job, code: pending.code)
  _ = try await server.resume(job, code: pending.code)
  let expected = [
    "POST", "PUTbytes 0-\(16 * block-1)/\(size)", "PUTbytes */\(size)",
    "PUTbytes \(8 * block)-\(24 * block-1)/\(size)", "PUTbytes \(24 * block)-\(size-1)/\(size)",
    "GET", "GET",
  ]
  try ResumeServer.lock.withLock {
    try check(ResumeServer.failure.isEmpty, ResumeServer.failure)
    try check(
      ResumeServer.requests == expected, "Incorrect recovery requests \(ResumeServer.requests)")
    try check(try Data(contentsOf: package) == ResumeServer.accepted, "Wrong resumed package")
  }
  print(
    "PASS simulated Google 8 MiB partial acceptance, 308 probe, lost final reply, verification-only retries, wrong key, changed destination, checkpoint and package tampering"
  )
}

// Refuse ambiguous success, a changed WebDAV prefix and a redirected Google session.
private final class RejectedResume: URLProtocol, @unchecked Sendable {
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func stopLoading() {}
  override func startLoading() {
    let url = request.url!
    var status = 200
    var headers = [String: String]()
    var body = Data()
    switch (url.host, request.httpMethod) {
    case ("bucket.invalid", "POST") where url.query == "uploads=":
      body = Data(
        "<InitiateMultipartUploadResult><UploadId>a+b/==</UploadId></InitiateMultipartUploadResult>"
          .utf8)
    case ("bucket.invalid", "PUT")
    where url.query(percentEncoded: true) == "partNumber=1&uploadId=a%2Bb%2F%3D%3D":
      headers["ETag"] = "\"part1\""
    case ("bucket.invalid", "POST")
    where url.query(percentEncoded: true) == "uploadId=a%2Bb%2F%3D%3D"
      && request.value(forHTTPHeaderField: "If-None-Match") == "*":
      body = Data("<Error><Code>InternalError</Code></Error>".utf8)
    case ("dav.invalid", "HEAD"):
      headers["ETag"] = "\"v1\""
    case ("dav.invalid", "GET") where request.value(forHTTPHeaderField: "If-Match") == "\"v1\"":
      body = Data("Incorrect prefix".utf8)
    case ("storage.googleapis.com", "POST"):
      status = 201
      headers["Location"] = "https://unexpected.invalid" + url.path + "?upload_id=wrong"
    default: status = 400
    }
    client?.urlProtocol(
      self,
      didReceive: HTTPURLResponse(
        url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!,
      cacheStoragePolicy: .notAllowed)
    if !body.isEmpty { client?.urlProtocol(self, didLoad: body) }
    client?.urlProtocolDidFinishLoading(self)
  }
}

private func rejectedResumeChecks(_ dir: URL) async throws {
  let source = dir.child("small")
  try Data("offline only".utf8).write(to: source)
  for (provider, host, reason) in [
    (CloudProvider.s3, "bucket.invalid", "S3 did not confirm"),
    (.webDAV, "dav.invalid", "WebDAV partial file changed."),
    (.google, "storage.googleapis.com", "Google returned an unexpected session address."),
  ] {
    var store = try CloudStore(
      address: "https://" + host + "/test/", username: provider == .google ? "" : "demo",
      password: "offline", provider: provider)
    store.useFixture(RejectedResume.self)
    let job = try PendingUpload.prepare(
      file: source, expected: Stamp(source), folder: dir, store: store)
    do {
      _ = try await store.resume(job.checkpoint, code: job.code)
      throw Problem("Accepted invalid \(provider.rawValue) upload")
    } catch let error as Problem where error.localizedDescription.hasPrefix(reason) {}
  }
  print(
    "PASS rejected S3 error inside HTTP 200, mismatched WebDAV prefix and changed Google session host"
  )
}
