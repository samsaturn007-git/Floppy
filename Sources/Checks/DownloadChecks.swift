@_spi(Checks) import Core
import Foundation

// A tiny representation lets each failure reuse the same checkpoint.
private final class DownloadServer: URLProtocol, @unchecked Sendable {
  enum Mode: CaseIterable {
    case reconnect, untrusted, disconnect, weak, changed, ignored, condition, wrongTag, wrongStart,
      wrongSize, encoded,
      valid
  }
  static let lock = NSLock()
  static var mode = Mode.disconnect
  static var reads = 0
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func stopLoading() {}
  override func startLoading() {
    let head = request.httpMethod == "HEAD"
    let mode = Self.lock.withLock {
      if !head { Self.reads += 1 }
      return Self.mode
    }
    var status = 200
    var headers = ["ETag": "\"one\"", "Content-Length": "10"]
    var body = Data()
    if head {
      if mode == .weak { headers["ETag"] = "W/\"one\"" }
      if mode == .changed { headers["ETag"] = "\"two\"" }
    } else if request.httpMethod != "GET"
      || request.value(forHTTPHeaderField: "If-Match") != "\"one\""
    {
      status = 400
    } else if mode == .untrusted {
      client?.urlProtocol(self, didFailWithError: URLError(.serverCertificateUntrusted))
      return
    } else if mode == .disconnect
      || (mode == .reconnect && request.value(forHTTPHeaderField: "Range") == nil)
    {
      body = Data("abc".utf8)
    } else if request.value(forHTTPHeaderField: "Range") != "bytes=3-" {
      status = 416
    } else {
      status = 206
      headers["Content-Length"] = "7"
      headers["Content-Range"] = "bytes 3-9/10"
      body = Data("defghij".utf8)
      switch mode {
      case .ignored: status = 200
      case .condition: status = 412
      case .wrongTag: headers["ETag"] = "\"two\""
      case .wrongStart: headers["Content-Range"] = "bytes 2-8/10"
      case .wrongSize: headers["Content-Range"] = "bytes 3-9/11"
      case .encoded: headers["Content-Encoding"] = "br"
      case .valid, .reconnect: break
      default: status = 400
      }
    }
    client?.urlProtocol(
      self,
      didReceive: HTTPURLResponse(
        url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!,
      cacheStoragePolicy: .notAllowed)
    if !body.isEmpty { client?.urlProtocol(self, didLoad: body) }
    client?.urlProtocolDidFinishLoading(self)
  }
}

func downloadChecks(_ directory: URL) async throws {
  try await pageChecks()
  let dir = directory.child(UUID().uuidString)
  try fm.createDirectory(at: dir, withIntermediateDirectories: false)
  defer { try? fm.removeItem(at: dir) }
  var server = try CloudStore(
    address: "https://files.invalid/sample.dat", username: "", password: "", provider: .s3)
  server.useFixture(DownloadServer.self)
  let original = dir.child("sample.dat")
  try Data("original".utf8).write(to: original)
  func fail(_ mode: DownloadServer.Mode, reason: String) async throws {
    DownloadServer.lock.withLock { DownloadServer.mode = mode }
    do {
      _ = try await server.resumableDownload(into: dir, retryInterruptions: mode != .disconnect)
      throw Problem("Accepted invalid download \(mode)")
    } catch let error as Problem where error.localizedDescription.contains(reason) {}
  }
  try await fail(.disconnect, reason: "Incomplete")
  guard
    let name = try fm.contentsOfDirectory(atPath: dir.path).first(where: {
      $0.hasSuffix(".floppydownload")
    })
  else {
    throw Problem("Missing download progress")
  }
  let work = dir.child(name)
  let part = work.child("content.part")
  let saved = try Stamp(part)
  let state = work.child("progress.json")
  let metadata = try Data(contentsOf: state)
  try check(metadata.range(of: Data("files.invalid".utf8)) == nil, "Saved a URL in download state")
  try check(
    try (part as NSURL).resourceValues(forKeys: [.quarantinePropertiesKey])[
      .quarantinePropertiesKey] != nil, "Unquarantined partial")
  for (mode, why) in [
    (DownloadServer.Mode.weak, "strong ETag"), (.changed, "remote file changed"),
    (.ignored, "HTTP 200"), (.condition, "HTTP 412"), (.wrongTag, "different version"),
    (.wrongStart, "different version"), (.wrongSize, "different version"),
    (.encoded, "different version"),
  ] {
    try await fail(mode, reason: why)
    try check(
      try Data(contentsOf: part) == Data("abc".utf8) && Data(contentsOf: state) == metadata,
      "Invalid data appended")
  }
  let beforeTLS = DownloadServer.lock.withLock { DownloadServer.reads }
  try await fail(.untrusted, reason: "HTTPS transfer failed")
  let count = DownloadServer.lock.withLock { DownloadServer.reads }
  try check(count == beforeTLS + 1, "Retried an untrusted server certificate")
  let handle = try FileHandle(forUpdating: part)
  try handle.write(contentsOf: Data("bad".utf8))
  try await fail(.valid, reason: "Saved data changed")
  try check(
    DownloadServer.lock.withLock { DownloadServer.reads == count }, "Fetched after local corruption"
  )
  try handle.seek(toOffset: 0)
  try handle.write(contentsOf: Data("abc".utf8))
  try handle.close()
  try check(try Stamp(part).inode == saved.inode, "Download part replaced")
  let file = try await server.resumableDownload(into: dir)
  try check(
    try Data(contentsOf: file) == Data("abcdefghij".utf8)
      && Data(contentsOf: original) == Data("original".utf8) && !work.exists,
    "Unexpected resume output")
  let beforeRetry = DownloadServer.lock.withLock {
    DownloadServer.mode = .reconnect
    return DownloadServer.reads
  }
  let recovered = try await server.resumableDownload(into: dir, retryInterruptions: true)
  try check(
    try Data(contentsOf: recovered) == Data("abcdefghij".utf8)
      && DownloadServer.lock.withLock { DownloadServer.reads == beforeRetry + 2 },
    "Truncated response automatic restart failed")
  let partToChange = server.downloadWorkspace(in: dir, decrypting: false).child("content.part")
  do {
    _ = try await server.resumableDownload(into: dir, retryInterruptions: true) { stage, _, _ in
      if stage.hasPrefix("Retry ") {
        try? Data("zzz".utf8).write(to: partToChange, options: .atomic)
      }
    }
    throw Problem("Unexpected success after replacement during backoff")
  } catch let error as Problem
    where error.localizedDescription.contains("changed while reconnecting")
  {}
  try check(
    try Data(contentsOf: partToChange) == Data("zzz".utf8)
      && DownloadServer.lock.withLock { DownloadServer.reads == beforeRetry + 3 },
    "Reconnected despite a replaced partial file")
  print(
    "PASS simulated automatic resume from short body, no retry after bad TLS or local replacement during backoff"
  )
  print(
    "PASS short response restart, unchanged collision, quarantined partial, wrong ETag, ranges, 200/412, encoding, altered prefix and cleanup"
  )
}

private final class PageServer: URLProtocol, @unchecked Sendable {
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func stopLoading() {}
  override func startLoading() {
    let url = request.url!
    let query = url.query(percentEncoded: true)
    let base = "delimiter=%2F&list-type=2&max-keys=100&prefix=demo%2F"
    let first = query == base
    let second = query == "continuation-token=a%2Bb%2F%3D%26more%3D1&" + base
    let valid =
      (first || second) && url.host == "storage.invalid" && url.path == "/bucket"
      && (request.value(forHTTPHeaderField: "Authorization") ?? "").hasPrefix("AWS4-HMAC-SHA256 ")
    let body = """
      <ListBucketResult>
        <Contents><Key>demo/\(first ? "one" : "two")</Key></Contents>
        <Contents><Key>elsewhere/document</Key></Contents>
        <IsTruncated>true</IsTruncated>
        <NextContinuationToken>a+b/=&amp;more=1</NextContinuationToken>
      </ListBucketResult>
      """
    client?.urlProtocol(
      self,
      didReceive: HTTPURLResponse(
        url: url, statusCode: valid ? 200 : 400, httpVersion: "HTTP/1.1", headerFields: nil)!,
      cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: Data(body.utf8))
    client?.urlProtocolDidFinishLoading(self)
  }
}
private func pageChecks() async throws {
  var folder = try CloudStore(
    address: "https://storage.invalid/bucket/demo/", username: "fixture", password: "local",
    provider: .s3)
  folder.useFixture(PageServer.self)
  let first = try await folder.list()
  try check(first.hasNextPage && first.names == ["one"], "First page or prefix mismatch.")
  do {
    _ = try await folder.list(matching: "changed", after: first)
    throw Problem("Allowed a token with a different prefix")
  } catch let e as Problem where e.localizedDescription.hasPrefix("List the folder again") {}
  do {
    _ = try await folder.list(after: first)
    throw Problem("Accepted a repeated continuation token")
  } catch let e as Problem where e.localizedDescription.hasPrefix("Invalid or repeated") {}
  print(
    "PASS S3 page signing and continuation encoding, rejected changed prefix and repeated token")
}
