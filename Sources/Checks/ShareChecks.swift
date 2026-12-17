@_spi(Checks) import Core
import Foundation

private final class Fixture: URLProtocol, @unchecked Sendable {
  static let lock = NSLock()
  static var package = Data()
  static var valid = false
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func stopLoading() {}
  override func startLoading() {
    let url = request.url!
    var status = 200
    var body = Data()
    var headers = [String: String]()
    if url.path.hasPrefix("/quota/") {
      status = 507
    } else if url.path.hasPrefix("/refuse/") {
      status = 412
    } else if url.path == "/large" {
      headers["Content-Length"] = String(EncryptedShare.packageLimit + 1)
    } else if url.path == "/login" {
      status = 401
    } else if url.path == "/redirect" {
      status = 302
      headers["Location"] = "https://other.invalid/path"
    } else if request.httpMethod == "PUT" {
      Self.lock.withLock {
        Self.valid =
          request.value(forHTTPHeaderField: "If-None-Match") == "*"
          && request.value(forHTTPHeaderField: "Authorization") == "Basic "
            + Data("fixture:test".utf8).base64EncodedString()
          && url.pathExtension == "floppyshare"
        Self.package = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
          stream.open()
          defer { stream.close() }
          var chunk = [UInt8](repeating: 0, count: 65536)
          while true {
            let n = stream.read(&chunk, maxLength: chunk.count)
            if n <= 0 { break }
            Self.package.append(contentsOf: chunk.prefix(n))
          }
        }
      }
      status = 201
    } else {
      body = Self.lock.withLock { Self.package }
      if url.path.hasPrefix("/changed/") { body.append(1) }
    }
    client?.urlProtocol(
      self,
      didReceive: HTTPURLResponse(
        url: url, statusCode: status,
        httpVersion: "HTTP/1.1", headerFields: headers)!, cacheStoragePolicy: .notAllowed)
    if !body.isEmpty { client?.urlProtocol(self, didLoad: body) }
    client?.urlProtocolDidFinishLoading(self)
  }
}

func shareChecks(_ source: URL, _ output: URL, _ bytes: Data) throws {
  let boundary = output.child("Share-size-test")
  try Data().write(to: boundary)
  let blank = try EncryptedShare(file: boundary)
  let restored = try EncryptedShare.open(blank.package, code: blank.code, into: output)
  try check(try Stamp(restored).size == 0, "Empty share")
  let writer = try FileHandle(forWritingTo: boundary)
  try writer.truncate(atOffset: UInt64(EncryptedShare.limit + 1))
  try mustFail { _ = try EncryptedShare(file: boundary) }
  if CommandLine.arguments.contains("--large") {
    try writer.truncate(atOffset: UInt64(EncryptedShare.limit))
    let full = try EncryptedShare(file: boundary)
    let readback = try EncryptedShare.open(full.package, code: full.code, into: output)
    try check(try digest(readback) == digest(boundary), "Share size boundary")
    print("PASS legacy v1 sharing at 32 MiB and rejection above its format limit")
  }
  try writer.close()
  let share = try EncryptedShare(file: source)
  let google = try CloudStore(
    address: "https://storage.googleapis.com/example-bucket/", username: "", password: "synthetic",
    provider: .google)
  let put = try google.uploadRequest(share)
  try check(
    put.httpMethod == "PUT" && put.value(forHTTPHeaderField: "x-goog-if-generation-match") == "0"
      && put.value(forHTTPHeaderField: "Authorization") == "Bearer synthetic"
      && put.httpBody == share.package && put.url?.lastPathComponent == share.object,
    "Google conditional upload")
  try mustFail {
    _ = try CloudStore(
      address: "https://example.invalid/bucket", username: "", password: "test", provider: .google)
  }
  try mustFail {
    _ = try CloudStore(
      address: "https://example.invalid/bucket", username: "test", password: "", provider: .s3)
  }
  try mustFail { _ = try google.object(named: "../unrelated") }
  try mustFail { _ = try google.object(named: "https://elsewhere.invalid/test") }
  print("PASS offline Google Cloud upload headers, provider and child-path checks")
  let saved = try share.save(into: output)
  let package = try EncryptedShare.readPackage(saved)
  try check(
    package == share.package && package.range(of: Data(source.name.utf8)) == nil, "Share metadata")
  let other = try EncryptedShare(file: source)
  try mustFail { _ = try EncryptedShare.open(package, code: other.code, into: output) }
  try mustFail { _ = try EncryptedShare.open(package.dropLast(), code: share.code, into: output) }
  var changed = package
  changed[block] ^= 1
  try mustFail { _ = try EncryptedShare.open(changed, code: share.code, into: output) }
  let opened = try EncryptedShare.open(package, code: share.code, into: output)
  try check(
    try opened != output.child(source.name) && (try Data(contentsOf: opened)) == bytes,
    "Share collision")
  try check(
    try (opened as NSURL).resourceValues(forKeys: [.quarantinePropertiesKey])[
      .quarantinePropertiesKey] != nil, "Missing quarantine")
  for bad in [
    "http://example.invalid", "https://name@example.invalid/a", "https://example.invalid/?x",
    "https://example.invalid/#key",
  ] {
    try mustFail { _ = try CloudStore(address: bad, username: "", password: "") }
  }
  print(
    "PASS encrypted share, wrong key, truncation, altered data, quarantine, collision and URL policy"
  )
  let done = DispatchSemaphore(value: 0)
  final class Result: @unchecked Sendable { var problem: Error? }
  let result = Result()
  Task.detached {
    defer { done.signal() }
    do {
      func server(_ path: String) throws -> CloudStore {
        var dav = try CloudStore(
          address: "https://fixture.invalid" + path, username: "fixture", password: "test")
        dav.useFixture(Fixture.self)
        return dav
      }
      let target = try await server("/files").upload(share)
      try check(
        Fixture.lock.withLock { Fixture.valid && Fixture.package == package }, "PUT headers or body"
      )
      try check(target.path == "/files/" + share.object, "Wrong upload destination")
      try check(try await server(target.path).download() == package, "Remote share download")
      for path in ["/changed", "/refuse", "/quota", "/login", "/large", "/redirect"] {
        do {
          if ["/changed", "/quota", "/refuse"].contains(path) {
            _ = try await server(path).upload(share)
          } else {
            _ = try await server(path).download()
          }
        } catch { continue }
        throw Problem("Expected failure for \(path)")
      }
      print(
        "PASS simulated WebDAV PUT, GET, changed readback, precondition, quota, login, size and redirect errors"
      )
      try await resumeChecks(output)
      try await downloadChecks(output)
    } catch { result.problem = error }
  }
  try check(done.wait(timeout: .now() + 20) == .success, "Share test timeout")
  if let problem = result.problem { throw problem }
}

func largeShareChecks(_ root: URL) throws -> (file: URL, package: URL, key: String) {
  let source = root.child("Large – sample.txt")
  let writer = try createHandle(source)
  try writer.truncate(atOffset: UInt64(FileShare.limit))
  try FileShare.validate(source)
  try writer.truncate(atOffset: UInt64(FileShare.limit) + 1)
  try mustFail { try FileShare.validate(source) }
  try writer.truncate(atOffset: 0)
  try writer.seek(toOffset: 0)
  for i in 0..<33 { try writer.write(contentsOf: Data(repeating: UInt8(i), count: block)) }
  try writer.write(contentsOf: Data("tail".utf8))
  try writer.close()
  let share = try FileShare(file: source, stagingIn: root)
  let package = try share.save()
  let restored = try FileShare.open(package, code: share.code, into: root)
  try check(try digest(restored) == digest(source) && restored != source, "V2 roundtrip failed")
  let original = try fm.contentsOfDirectory(atPath: root.path).sorted()
  try mustFail {
    _ = try FileShare.open(
      package, code: Data(repeating: 0, count: 32).base64EncodedString(), into: root)
  }
  let edited = root.child("Modified.bin")
  try fm.copyItem(at: package, to: edited)
  let h = try FileHandle(forUpdating: edited)
  let size = try Stamp(edited).size
  try h.seek(toOffset: UInt64(size - 1))
  let byte = try h.read(upToCount: 1)!.first!
  try h.seek(toOffset: UInt64(size - 1))
  try h.write(contentsOf: Data([byte ^ 1]))
  try mustFail { _ = try FileShare.open(edited, code: share.code, into: root) }
  try h.truncate(atOffset: UInt64(size - 3))
  try h.close()
  try mustFail { _ = try FileShare.open(edited, code: share.code, into: root) }
  try fm.removeItem(at: edited)
  try check(
    try fm.contentsOfDirectory(atPath: root.path).sorted() == original, "Failed share left output")
  print(
    "PASS v2 33 MiB round trip, wrong key, late corruption, truncation, cleanup and sparse 4 GiB validation"
  )
  return (source, package, share.code)
}

func maximumShareCheck() throws {
  let root = fm.temporaryDirectory.child("FloppyBoundary-\(UUID())")
  try fm.createDirectory(
    at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
  defer { try? fm.removeItem(at: root) }
  try check(
    root.free > 3 * FileShare.limit, "Allow at least 12 GiB free for the optional boundary check.")
  let file = root.child("Boundary.bin")
  let handle = try createHandle(file)
  try handle.truncate(atOffset: UInt64(FileShare.limit))
  try handle.seek(toOffset: UInt64(FileShare.limit - 4))
  try handle.write(contentsOf: Data("last".utf8))
  try handle.close()
  let share = try FileShare(file: file, stagingIn: root)
  let package = try share.save()
  let restored = try FileShare.open(package, code: share.code, into: root)
  try check(
    try Stamp(restored).size == FileShare.limit && digest(restored) == digest(file), "4 GiB restore"
  )
  var usage = rusage()
  try check(
    getrusage(RUSAGE_SELF, &usage) == 0 && usage.ru_maxrss < 512 * block,
    "Large-share memory regression. Expected peak RSS below 512 MiB in the isolated check.")
  print("Peak resident bytes in maximum share check", usage.ru_maxrss)
  print(
    "PASS 4 GiB v2 local encryption, staged readback, decryption, length and SHA-256 comparison")
}
