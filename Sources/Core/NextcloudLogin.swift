import Foundation

/// Nextcloud Login Flow v2. Only the system browser sees the user's password.
public struct NextcloudLogin: Sendable {
  public struct Access: Sendable {
    public let endpoint: URL
    public let username: String
    public let appPassword: String
  }
  private struct Request: Decodable {
    struct Poll: Decodable { let token: String, endpoint: URL }
    let poll: Poll, login: URL
  }
  private struct Grant: Decodable {
    let server: String, loginName: String, appPassword: String
  }

  public let server: URL
  private var fixture: URLProtocol.Type?
  public init(server: String) throws {
    self.server = try Self.serverRoot(server)
  }

  /// A user often pastes the address of Files or the WebDAV link from Files settings.
  /// Keep the installation prefix, never pass folder names or browser queries to login.
  public static func serverRoot(_ input: String) throws -> URL {
    let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !value.contains("\\"), !value.contains(where: { $0.isNewline }),
      var parts = URLComponents(string: value.contains("://") ? value : "https://" + value),
      let url = parts.url, !url.pathComponents.contains(".."), !url.pathComponents.contains(".")
    else { return try address(input) }
    let path = parts.percentEncodedPath
    let formats = [
      "/index.php/apps/files", "/apps/files", "/remote.php/dav/files",
      "/remote.php/webdav", "/index.php/login",
    ]
    let matched = formats.compactMap { suffix -> String.Index? in
      guard let range = path.range(of: suffix),
        range.upperBound == path.endIndex || path[range.upperBound] == "/"
      else { return nil }
      return range.lowerBound
    }.min()
    if let matched {
      parts.percentEncodedPath = String(path[...matched])
      parts.query = nil
      parts.fragment = nil
    } else if path.hasSuffix("/index.php") || path.hasSuffix("/index.php/") {
      parts.percentEncodedPath = String(path.dropLast(path.last == "/" ? 10 : 9))
    }
    guard let base = parts.string else { throw Problem("Check the Nextcloud address.") }
    return try address(base)
  }
  @_spi(Checks) public mutating func useFixture(_ type: URLProtocol.Type) { fixture = type }

  public static func address(_ input: String) throws -> URL {
    let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
    let value = trimmed.contains("://") ? trimmed : "https://" + trimmed
    guard !trimmed.isEmpty, !value.contains("\\"), !value.contains(where: { $0.isNewline }),
      let url = URL(string: value), valid(url), url.query == nil,
      !url.pathComponents.contains(".."), !url.pathComponents.contains(".")
    else {
      throw Problem("Enter the server’s HTTPS address without a password, query or fragment.")
    }
    return url
  }

  private static func valid(_ url: URL) -> Bool {
    url.scheme?.lowercased() == "https" && url.host?.isEmpty == false && url.user == nil
      && url.password == nil && url.fragment == nil
  }

  private func verify(_ url: URL) throws {
    try check(
      Self.valid(url) && url.host?.lowercased() == server.host?.lowercased()
        && (url.port ?? 443) == (server.port ?? 443),
      "Nextcloud returned a different server. Use your account’s final HTTPS address.")
  }

  public static func filesURL(_ url: URL, user: String) throws -> URL {
    try check(
      !user.isEmpty && user != "." && user != ".." && !user.contains("/")
        && !user.contains("\\") && !user.contains(where: { $0.isNewline || $0 == "\0" }),
      "Check the Nextcloud username.")
    let components = url.pathComponents
    if components.contains("remote.php") { return url }
    return url.appendingPathComponent("remote.php/dav/files")
      .appendingPathComponent(user, isDirectory: true)
  }

  private func post(_ url: URL, token: String? = nil) async throws -> Data? {
    try verify(url)
    var request = URLRequest(url: url, timeoutInterval: 20)
    request.httpMethod = "POST"
    request.setValue("Floppy for macOS", forHTTPHeaderField: "User-Agent")
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    if let token {
      request.httpBody = Data(("token=" + S3Signature.encode(token)).utf8)
      request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
    } else {
      request.httpBody = Data()
    }
    let config = URLSessionConfiguration.ephemeral
    config.httpCookieStorage = nil
    config.urlCredentialStorage = nil
    config.urlCache = nil
    if let fixture { config.protocolClasses = [fixture] }
    let response = CloudResponse()
    let data = try await TransferDelegate.perform(
      request, config: config, limit: 65536,
      expected: token == nil ? [200] : [200, 404], responseInfo: response)
    return response.status == 404 ? nil : data
  }

  public func authorize(open: @escaping @Sendable (URL) async -> Bool) async throws -> Access {
    let endpoint = server.appendingPathComponent("index.php/login/v2")
    guard let data = try await post(endpoint),
      let flow = try? JSONDecoder().decode(Request.self, from: data),
      !flow.poll.token.isEmpty, flow.poll.token.utf8.count <= 4096
    else {
      throw Problem("Nextcloud sign-in is unavailable. Check the address or use an app password.")
    }
    try verify(flow.login)
    try verify(flow.poll.endpoint)
    try Task.checkCancellation()
    guard await open(flow.login) else { throw Problem("Couldn’t open the browser. Try again.") }
    let end = ContinuousClock.now.advanced(by: .seconds(300))
    while ContinuousClock.now < end {
      try Task.checkCancellation()
      if let result = try await post(flow.poll.endpoint, token: flow.poll.token) {
        guard let grant = try? JSONDecoder().decode(Grant.self, from: result),
          !grant.appPassword.isEmpty
        else {
          throw Problem("Nextcloud didn’t grant access. Try signing in again.")
        }
        let base = try Self.address(grant.server)
        try verify(base)
        return Access(
          endpoint: try Self.filesURL(base, user: grant.loginName),
          username: grant.loginName, appPassword: grant.appPassword)
      }
      try await Task.sleep(for: .seconds(2))
    }
    throw Problem("Nextcloud sign-in timed out. Please try again.")
  }
}
