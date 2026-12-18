@_spi(Checks) import Core
import CryptoKit
import Foundation

private final class TokenFixture: URLProtocol, @unchecked Sendable {
  static let lock = NSLock()
  static var authorization: [String: String] = [:]
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func stopLoading() {}
  override func startLoading() {
    let page = Self.lock.withLock { Self.authorization }
    var form = request.httpBody ?? Data()
    if let stream = request.httpBodyStream {
      stream.open()
      defer { stream.close() }
      var buffer = [UInt8](repeating: 0, count: 8192)
      let n = stream.read(&buffer, maxLength: buffer.count)
      if n > 0 { form.append(contentsOf: buffer.prefix(n)) }
    }
    let params = Self.params(URLComponents(string: "?" + String(decoding: form, as: UTF8.self)))
    let verifier = Data((params["code_verifier"] ?? "").utf8)
    let challenge = Data(SHA256.hash(data: verifier)).base64EncodedString()
      .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
      .replacingOccurrences(of: "=", with: "")
    guard request.url?.absoluteString == "https://oauth2.googleapis.com/token",
      request.httpMethod == "POST",
      params["code"] == "sample+code", params["client_id"] == page["client_id"],
      params["grant_type"] == "authorization_code", params["client_secret"] == "dummy",
      params["redirect_uri"] == page["redirect_uri"], verifier.count >= 43,
      challenge == page["code_challenge"],
      let scope = page["scope"]
    else {
      client?.urlProtocol(self, didFailWithError: Problem("OAuth form"))
      return
    }
    client?.urlProtocol(
      self,
      didReceive: HTTPURLResponse(
        url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!,
      cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(
      self,
      didLoad: Data(
        """
        {"token_type":"Bearer","access_token":"fixture","scope":"\(scope)","expires_in":3600}
        """.utf8))
    client?.urlProtocolDidFinishLoading(self)
  }
  static func params(_ components: URLComponents?) -> [String: String] {
    var values = [String: String]()
    for item in components?.queryItems ?? [] { values[item.name] = item.value }
    return values
  }
  static func simulate(_ url: URL, write: Bool, deny: Bool) -> Bool {
    let page = params(URLComponents(url: url, resolvingAgainstBaseURL: false))
    guard url.host == "accounts.google.com", url.scheme == "https",
      page["code_challenge_method"] == "S256",
      page["client_secret"] == nil, page["code_verifier"] == nil,
      page["scope"] == "https://www.googleapis.com/auth/devstorage."
        + (write ? "read_write" : "read_only"),
      let state = page["state"], state.count >= 43,
      let base = page["redirect_uri"], base.hasPrefix("http://127.0.0.1:")
    else { return false }
    lock.withLock { authorization = page }
    Task.detached {
      let session = URLSession(configuration: .ephemeral)
      defer { session.invalidateAndCancel() }
      _ = try? await session.data(from: URL(string: base + "?state=wrong&code=ignored")!)
      let answer = deny ? "error=access_denied" : "code=sample%2Bcode"
      _ = try? await session.data(from: URL(string: base + "?state=" + state + "&" + answer)!)
    }
    return true
  }
}

func oauthChecks(_ base: URL) throws {
  let file = base.child("desktop.json")
  try Data("{}".utf8).write(to: file)
  try mustFail { _ = try GoogleOAuth(file: file) }
  try Data(
    #"{"installed":{"client_id":"test-client.apps.googleusercontent.com","client_secret":"dummy","token_uri":"https://unused.invalid"}}"#
      .utf8
  ).write(to: file)
  try mustFail { _ = try GoogleOAuth.bundled() }
  var config = try GoogleOAuth(file: file)
  config.useFixture(TokenFixture.self)
  let client = config
  final class Outcome: @unchecked Sendable { var error: Error? }
  let result = Outcome()
  let done = DispatchSemaphore(value: 0)
  Task.detached {
    defer { done.signal() }
    do {
      try await checkNextcloud()
      for write in [false, true] {
        let auth = try await client.authorize(write: write) {
          TokenFixture.simulate($0, write: write, deny: false)
        }
        try check(
          auth.token == "fixture" && auth.expires.timeIntervalSinceNow > 3500, "Token expiry")
      }
      do {
        _ = try await client.authorize(write: false) {
          TokenFixture.simulate($0, write: false, deny: true)
        }
        throw Problem("Consent denial accepted.")
      } catch let error as Problem where error.localizedDescription.contains("declined") {}
      let cancelled = Task { try await client.authorize(write: false) { _ in true } }
      try await Task.sleep(for: .milliseconds(100))
      cancelled.cancel()
      do {
        _ = try await cancelled.value
        throw Problem("Expected OAuth cancellation")
      } catch is CancellationError {}
      print(
        "PASS Google OAuth loopback, PKCE, wrong state ignored, both scopes, simulated exchange, denial and cancellation"
      )
    } catch { result.error = error }
  }
  try check(done.wait(timeout: .now() + 15) == .success, "OAuth test timed out")
  if let error = result.error { throw error }
}

private final class NextcloudFixture: URLProtocol, @unchecked Sendable {
  static let lock = NSLock()
  static var polled = false
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func stopLoading() {}
  override func startLoading() {
    let url = request.url!
    let path = url.path
    let base = "https://cloud.example"
    var body = ""
    var status = 200
    if request.httpMethod == "POST", url.host == "cloud.example" {
      if path.hasSuffix("/index.php/login/v2") {
        let site = path.hasPrefix("/evil/") ? "https://other.example" : base
        let login = path.hasPrefix("/login/") ? "http://cloud.example" : base
        let endpoint = path.hasPrefix("/grant/") ? "/grant-poll" : "/poll"
        body = """
          {"login":"\(login)/browser","poll":{"endpoint":"\(site)\(endpoint)","token":"a+b&x"}}
          """
      } else if path == "/poll" || path == "/grant-poll" {
        var form = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
          stream.open()
          defer { stream.close() }
          var bytes = [UInt8](repeating: 0, count: 256)
          let count = stream.read(&bytes, maxLength: bytes.count)
          if count > 0 { form.append(contentsOf: bytes.prefix(count)) }
        }
        if String(decoding: form, as: UTF8.self) == "token=a%2Bb%26x" {
          let repeated = Self.lock.withLock {
            let old = Self.polled
            Self.polled = true
            return old
          }
          status = repeated ? 200 : 404
          let site = path == "/grant-poll" ? "https://other.example" : base
          body =
            repeated
            ? """
            {"server":"\(site)/team","loginName":"test person","appPassword":"test-grant"}
            """ : "{}"
        }
      }
    }
    guard !body.isEmpty else {
      client?.urlProtocol(self, didFailWithError: Problem("Unexpected Nextcloud request"))
      return
    }
    client?.urlProtocol(
      self,
      didReceive: HTTPURLResponse(
        url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!,
      cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: Data(body.utf8))
    client?.urlProtocolDidFinishLoading(self)
  }
}

private func checkNextcloud() async throws {
  let login = try NextcloudLogin(server: " cloud.example/team/ ")
  try check(
    login.server.absoluteString == "https://cloud.example/team/", "Nextcloud server normalization")
  for pasted in [
    "cloud.example/team/index.php/apps/files/files/413?dir=%2FFinance#preview",
    "cloud.example/team/apps/files/", "cloud.example/team/index.php/",
    "cloud.example/team/remote.php/dav/files/user/", "cloud.example/team/index.php/login",
  ] {
    try check(try NextcloudLogin(server: pasted).server == login.server, "Pasted Nextcloud URL")
  }
  for bad in [
    "http://cloud.example/index.php/apps/files/", "https://me:secret@cloud.example/apps/files/",
    "", "http://cloud.example", "https://user:pass@cloud.example", "cloud.example/#bad",
    "cloud.example?secret", "cloud.example/../dir",
  ] {
    try mustFail { _ = try NextcloudLogin(server: bad) }
  }
  try mustFail { _ = try NextcloudLogin.filesURL(login.server, user: "a/b") }
  let dav = try NextcloudLogin.address("cloud.example/team/remote.php/dav/files/t/")
  try check(try NextcloudLogin.filesURL(dav, user: "t") == dav, "Manual Nextcloud endpoint changed")
  var client = login
  client.useFixture(NextcloudFixture.self)
  NextcloudFixture.lock.withLock { NextcloudFixture.polled = false }
  let access = try await client.authorize { $0.absoluteString == "https://cloud.example/browser" }
  try check(
    access.endpoint.absoluteString
      == "https://cloud.example/team/remote.php/dav/files/test%20person/"
      && access.username == "test person" && access.appPassword == "test-grant",
    "Nextcloud login grant")
  for path in ["evil", "login", "grant"] {
    var test = try NextcloudLogin(server: "cloud.example/" + path)
    test.useFixture(NextcloudFixture.self)
    do {
      _ = try await test.authorize { _ in path == "grant" }
      throw Problem("Unexpected Nextcloud handoff")
    } catch let error as Problem where error.localizedDescription.contains("different server") {}
  }
  NextcloudFixture.lock.withLock { NextcloudFixture.polled = false }
  let active = client
  let cancel = Task { try await active.authorize { _ in true } }
  try await Task.sleep(for: .milliseconds(80))
  cancel.cancel()
  do {
    _ = try await cancel.value
    throw Problem("Nextcloud did not cancel")
  } catch is CancellationError {} catch let error as URLError where error.code == .cancelled {}
  print(
    "PASS Nextcloud browser grant, pending poll, manual fallback, cancellation and cross-origin rejection"
  )
}
