import CryptoKit
import Foundation
import Network

public struct GoogleAuthorization: Sendable {
  public let token: String
  public let expires: Date
}

public struct GoogleOAuth: Sendable {
  private struct Config: Decodable {
    struct Desktop: Decodable {
      let client_id: String
      let client_secret: String
    }
    let installed: Desktop
  }
  public let clientID: String
  public let clientSecret: String
  private var fixture: URLProtocol.Type?
  /// Missing publisher credentials must never select a different OAuth application.
  public static func bundled(in bundle: Bundle = .main) throws -> GoogleOAuth {
    guard let url = bundle.url(forResource: "GoogleDesktop", withExtension: "json") else {
      throw Problem(
        "This build is missing Floppy’s Google sign-in configuration. Install a configured build or connect a synced folder."
      )
    }
    return try GoogleOAuth(file: url)
  }

  public init(file: URL) throws {
    _ = try Stamp(file)
    let input = try readHandle(file)
    defer { try? input.close() }
    guard try Stamp(file).size <= 65536, let data = try input.read(upToCount: 65537),
      let client = try? JSONDecoder().decode(Config.self, from: data).installed,
      client.client_id.range(
        of: #"^[A-Za-z0-9_-]+\.apps\.googleusercontent\.com$"#, options: .regularExpression) != nil,
      !client.client_secret.isEmpty, client.client_secret.utf8.count < 2048,
      client.client_secret.rangeOfCharacter(from: .controlCharacters) == nil,
      client.client_id.count < 256
    else { throw Problem("Google sign-in is misconfigured in this build. Please update Floppy.") }
    clientID = client.client_id
    clientSecret = client.client_secret
  }

  @_spi(Checks) public mutating func useFixture(_ type: URLProtocol.Type) { fixture = type }

  public func authorize(write: Bool, open: @escaping @Sendable (URL) -> Bool) async throws
    -> GoogleAuthorization
  {
    let verifier = Self.random()
    let challenge = Self.base64(Data(SHA256.hash(data: Data(verifier.utf8))))
    let state = Self.random()
    let scope = "https://www.googleapis.com/auth/devstorage." + (write ? "read_write" : "read_only")
    let callback = try OAuthCallback(state: state)
    let id = clientID
    let (code, redirect) = try await callback.receive { redirect in
      var page = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
      page.queryItems = [
        URLQueryItem(name: "client_id", value: id),
        URLQueryItem(name: "redirect_uri", value: redirect),
        URLQueryItem(name: "response_type", value: "code"),
        URLQueryItem(name: "scope", value: scope),
        URLQueryItem(name: "state", value: state),
        URLQueryItem(name: "code_challenge", value: challenge),
        URLQueryItem(name: "code_challenge_method", value: "S256"),
        URLQueryItem(name: "access_type", value: "online"),
        URLQueryItem(name: "prompt", value: "select_account"),
      ]
      guard let url = page.url else { return false }
      return open(url)
    }
    try Task.checkCancellation()
    var fields = [
      "client_id": id, "code": code, "grant_type": "authorization_code",
      "redirect_uri": redirect, "code_verifier": verifier,
    ]
    fields["client_secret"] = clientSecret
    var request = URLRequest(
      url: URL(string: "https://oauth2.googleapis.com/token")!, timeoutInterval: 30)
    request.httpMethod = "POST"
    request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
    request.httpBody = Data(
      fields.map { $0.key + "=" + S3Signature.encode($0.value) }.joined(separator: "&").utf8)
    let config = URLSessionConfiguration.ephemeral
    config.urlCache = nil
    config.httpCookieStorage = nil
    config.urlCredentialStorage = nil
    config.timeoutIntervalForResource = 30
    if let fixture { config.protocolClasses = [fixture] }
    let data: Data
    do {
      data = try await TransferDelegate.perform(
        request, config: config, limit: 65536, expected: [200])
    } catch {
      try Task.checkCancellation()
      throw Problem(
        "Google token exchange failed. Check the desktop client, network and consent settings.")
    }
    struct Response: Decodable {
      let token_type: String, access_token: String, expires_in: Int, scope: String
    }
    guard let reply = try? JSONDecoder().decode(Response.self, from: data),
      reply.token_type.lowercased() == "bearer",
      reply.scope.split(separator: " ").contains(Substring(scope)), reply.expires_in > 0,
      !reply.access_token.isEmpty,
      reply.access_token.rangeOfCharacter(from: .whitespacesAndNewlines) == nil
    else { throw Problem("Google did not grant the requested storage access.") }
    return GoogleAuthorization(
      token: reply.access_token, expires: Date().addingTimeInterval(Double(reply.expires_in)))
  }
  static func base64(_ data: Data) -> String {
    data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(
      of: "/", with: "_"
    ).replacingOccurrences(of: "=", with: "")
  }
  private static func random() -> String {
    SymmetricKey(size: .bits256).withUnsafeBytes { base64(Data($0)) }
  }
}

// All mutable listener state is confined to queue. Only the matching callback can finish the flow.
private final class OAuthCallback: @unchecked Sendable {
  private let queue = DispatchQueue(label: "local.floppy.google")
  private let listener: NWListener
  private let state: String
  private var pending: CheckedContinuation<(String, String), Error>?
  private var clients: [ObjectIdentifier: NWConnection] = [:]
  private var interrupted = false
  private var host = ""
  private var redirect: String { "http://" + host + "/" }
  init(state: String) throws {
    self.state = state
    let config = NWParameters.tcp
    config.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
    listener = try NWListener(using: config)
  }
  func receive(open: @escaping @Sendable (String) -> Bool) async throws -> (String, String) {
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        let cancelled = Task.isCancelled
        queue.async { [self] in
          pending = continuation
          if cancelled || interrupted {
            finish(.failure(CancellationError()))
            return
          }
          listener.stateUpdateHandler = { [weak self] status in
            guard let self, self.pending != nil else { return }
            switch status {
            case .ready:
              guard let port = self.listener.port, self.host.isEmpty else { return }
              self.host = "127.0.0.1:\(port)"
              if !open(self.redirect) {
                self.finish(.failure(Problem("Could not open the browser.")))
              }
            case .failed: self.finish(.failure(Problem("Google callback unavailable.")))
            default: break
            }
          }
          listener.newConnectionHandler = { [weak self] client in
            guard let self, self.pending != nil, self.clients.count < 8 else {
              client.cancel()
              return
            }
            self.clients[ObjectIdentifier(client)] = client
            client.start(queue: self.queue)
            self.queue.asyncAfter(deadline: .now() + 5) { [weak self, weak client] in
              if let client { self?.close(client) }
            }
            self.read(client, Data())
          }
          listener.start(queue: queue)
          queue.asyncAfter(deadline: .now() + 180) { [weak self] in
            self?.finish(.failure(Problem("Sign-in timed out. Please try again.")))
          }
        }
      }
    } onCancel: {
      self.queue.async {
        self.interrupted = true
        self.finish(.failure(CancellationError()))
      }
    }
  }
  private func finish(_ result: Result<(String, String), Error>) {
    guard let pending else { return }
    self.pending = nil
    listener.cancel()
    for client in clients.values { client.cancel() }
    clients.removeAll()
    pending.resume(with: result)
  }
  private func close(_ client: NWConnection) {
    clients.removeValue(forKey: ObjectIdentifier(client))?.cancel()
  }
  private func read(_ client: NWConnection, _ previous: Data) {
    client.receive(minimumIncompleteLength: 1, maximumLength: 8192) {
      [weak self] next, _, closed, error in
      guard let self, self.pending != nil, let next, !next.isEmpty, error == nil,
        previous.count + next.count <= 16384
      else {
        client.cancel()
        return
      }
      let bytes = previous + next
      guard let end = bytes.range(of: Data("\r\n\r\n".utf8)) else {
        if closed { self.close(client) } else { self.read(client, bytes) }
        return
      }
      let lines = String(decoding: bytes[..<end.lowerBound], as: UTF8.self).components(
        separatedBy: "\r\n")
      let fields = lines[0].components(separatedBy: " ")
      let hosts = lines.filter { $0.lowercased().hasPrefix("host:") }
      guard fields.count == 3, fields[0] == "GET", fields[1].hasPrefix("/?"),
        hosts.count == 1, hosts[0].dropFirst(5).trimmingCharacters(in: .whitespaces) == self.host,
        let params = URLComponents(string: fields[1])?.queryItems,
        params.filter({ $0.name == "state" }).map({ $0.value }) == [self.state]
      else {
        self.close(client)
        return
      }
      let codes = params.filter { $0.name == "code" }
      let result: Result<(String, String), Error>
      if !params.contains(where: { $0.name == "error" }), codes.count == 1,
        let code = codes[0].value, !code.isEmpty
      {
        result = .success((code, self.redirect))
      } else {
        result = .failure(Problem("Google sign-in declined or incomplete."))
      }
      let response =
        "HTTP/1.1 200 OK\r\nContent-Type: text/plain; charset=utf-8\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nConnection: close\r\n\r\nReturn to Floppy to check sign-in. You can close this tab."
      self.clients.removeValue(forKey: ObjectIdentifier(client))
      client.send(
        content: Data(response.utf8), completion: .contentProcessed { _ in client.cancel() })
      self.finish(result)
    }
  }
}
