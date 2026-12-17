import CryptoKit
import Foundation
import Security

// Each transfer owns an ephemeral session. Reject redirects and unexpected responses before
// accepting a body. Bound the decoded length even when the server sends no Content-Length.
public typealias CloudProgress = @Sendable (String, Int64, Int64) -> Void

// Accessed by the serial URLSession delegate until its continuation resumes.
final class CloudSink: @unchecked Sendable {
  // Optional streamed range checks run on the same serial queue as file writes.
  var validateResponse: ((HTTPURLResponse) throws -> Void)?
  var consume: ((Data) throws -> Void)?
  // Set before resuming the waiting task. HTTP errors, TLS errors and client-side
  // failures never authorize another request.
  var interrupted = false
  let file: FileHandle?
  let progress: CloudProgress
  var hash = SHA256()
  var count: Int64 = 0
  init(_ file: FileHandle?, progress: @escaping CloudProgress) {
    self.file = file
    self.progress = progress
  }
  var checksum: String { hex(hash.finalize()) }
}

final class CloudResponse: @unchecked Sendable {
  // Written on the delegate queue and read only after completion.
  var http: HTTPURLResponse?
  var status: Int { http?.statusCode ?? 0 }
  func header(_ field: String) -> String? { http?.value(forHTTPHeaderField: field) }
}

final class TransferDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
  #if DEBUG
    // An ephemeral CA is available only to the isolated loopback integration checks.
    var loopbackCA: Data?
    func urlSession(
      _ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
      completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
      let space = challenge.protectionSpace
      guard let loopbackCA, space.host == "127.0.0.1",
        space.authenticationMethod == NSURLAuthenticationMethodServerTrust,
        let trust = space.serverTrust,
        let anchor = SecCertificateCreateWithData(nil, loopbackCA as CFData)
      else {
        completionHandler(.performDefaultHandling, nil)
        return
      }
      guard SecTrustSetAnchorCertificates(trust, [anchor] as CFArray) == errSecSuccess,
        SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess,
        SecTrustEvaluateWithError(trust, nil)
      else {
        completionHandler(.cancelAuthenticationChallenge, nil)
        return
      }
      completionHandler(.useCredential, URLCredential(trust: trust))
    }
  #endif
  private var responseInfo: CloudResponse?
  private var body = Data()
  private var sink: CloudSink?
  private var progress: CloudProgress?
  private var received: Int { sink.map { Int($0.count) } ?? body.count }
  func urlSession(
    _ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
    totalBytesSent: Int64, totalBytesExpectedToSend: Int64
  ) {
    progress?("Uploading", totalBytesSent, totalBytesExpectedToSend)
  }
  private var failure: Problem?
  private let limit: Int
  private let expected: Set<Int>
  private let completion: CheckedContinuation<Data, Error>
  init(limit: Int, expected: Set<Int>, completion: CheckedContinuation<Data, Error>) {
    self.limit = limit
    self.expected = expected
    self.completion = completion
  }
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
  ) {
    failure = Problem("Redirect refused. Enter the final HTTPS address.")
    completionHandler(nil)
  }
  func urlSession(
    _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
  ) {
    responseInfo?.http = response as? HTTPURLResponse
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    if !expected.contains(status) {
      failure = Problem(
        "Unexpected HTTP \(status). Check the folder address and access permissions.")
    } else if dataTask.originalRequest?.httpMethod != "HEAD"
      && response.expectedContentLength > limit
    {
      failure = Problem("Server response exceeds the size limit.")
    }
    if failure == nil, let response = response as? HTTPURLResponse {
      do { try sink?.validateResponse?(response) } catch {
        failure = Problem(error.localizedDescription)
      }
    }
    completionHandler(failure == nil ? .allow : .cancel)
  }
  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
    guard failure == nil else { return }
    guard data.count <= limit - received else {
      failure = Problem("Server response exceeds the size limit.")
      dataTask.cancel()
      return
    }
    if let consume = sink?.consume {
      do {
        try consume(data)
        sink?.count += Int64(data.count)
      } catch {
        failure = Problem(error.localizedDescription)
        dataTask.cancel()
      }
    } else if let sink {
      do { try sink.file?.write(contentsOf: data) } catch {
        failure = Problem("Could not save download. Check disk space and access.")
        dataTask.cancel()
        return
      }
      sink.hash.update(data: data)
      sink.count += Int64(data.count)
      sink.progress(
        sink.file == nil ? "Checking remote copy" : "Downloading", sink.count,
        dataTask.countOfBytesExpectedToReceive)
    } else {
      body.append(data)
    }
  }
  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    defer { session.finishTasksAndInvalidate() }
    if let failure {
      completion.resume(throwing: failure)
    } else if let error {
      if let code = (error as? URLError)?.code,
        [.networkConnectionLost, .timedOut, .notConnectedToInternet].contains(code)
      {
        sink?.interrupted = true
      }
      completion.resume(
        throwing: Problem("HTTPS transfer failed. Check the connection and server certificate."))
    } else if task.originalRequest?.httpMethod != "HEAD",
      let response = task.response as? HTTPURLResponse,
      response.expectedContentLength >= 0,
      response.value(forHTTPHeaderField: "Content-Encoding") == nil,
      response.expectedContentLength != received
    {
      sink?.interrupted = true
      completion.resume(throwing: Problem("Incomplete response. Try the download again."))
    } else {
      completion.resume(returning: body)
    }
  }
  static func perform(
    _ request: URLRequest, config: URLSessionConfiguration, limit: Int,
    expected: Set<Int>, source: URL? = nil, sink: CloudSink? = nil, progress: CloudProgress? = nil,
    loopbackCA: Data? = nil, responseInfo: CloudResponse? = nil
  ) async throws -> Data {
    try Task.checkCancellation()
    final class Active: @unchecked Sendable {
      let lock = NSLock()
      var task: URLSessionTask?
      func cancel() { lock.withLock { task?.cancel() } }
    }
    let active = Active()
    let result: Data = try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        let delegate = TransferDelegate(limit: limit, expected: expected, completion: continuation)
        delegate.responseInfo = responseInfo
        delegate.sink = sink
        delegate.progress = progress
        #if DEBUG
          delegate.loopbackCA = loopbackCA
        #endif
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        autoreleasepool {
          active.lock.withLock {
            if let source {
              active.task = session.uploadTask(with: request, fromFile: source)
            } else {
              active.task = session.dataTask(with: request)
            }
            active.task?.resume()
            if Task.isCancelled { active.task?.cancel() }
          }
        }
      }
    } onCancel: {
      active.cancel()
    }
    try Task.checkCancellation()
    return result
  }

}

public enum CloudProvider: String, CaseIterable, Sendable {
  case webDAV = "WebDAV"
  case s3 = "S3 compatible"
  case google = "Google Cloud Storage"
}
public struct CloudStore: Sendable {
  public private(set) var address: URL
  public let provider: CloudProvider
  private let username: String, password: String, region: String, token: String
  var uploadRegion: String { provider == .s3 ? region : "" }
  #if DEBUG
    private var loopbackCA: Data?
  #endif
  private var fixture: URLProtocol.Type?
  public init(
    address: String, username: String, password: String, provider: CloudProvider = .webDAV,
    region: String = "us-east-1", token: String = ""
  ) throws {
    guard let url = URL(string: address, encodingInvalidCharacters: false),
      url.scheme?.lowercased() == "https", let host = url.host, !host.isEmpty,
      url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
      !address.contains("\\")
    else {
      throw Problem("Use a direct HTTPS address without credentials, query or fragment.")
    }
    try check(
      ![username, password, token, region].contains(where: {
        $0.rangeOfCharacter(from: .controlCharacters) != nil
      }),
      "Credentials cannot contain control characters.")
    let path = url.path(percentEncoded: false)
    try check(
      !path.components(separatedBy: "/").contains(where: { $0 == "." || $0 == ".." })
        && !url.path(percentEncoded: true).lowercased().contains("%2f"),
      "Use a direct folder or object path.")
    switch provider {
    case .webDAV:
      try check(
        !username.contains(":") && username.isEmpty == password.isEmpty,
        "Enter both the account name and app password, or leave both empty.")
    case .s3:
      try check(
        username.isEmpty == password.isEmpty && (!username.isEmpty || token.isEmpty),
        "Enter the access key and secret together, or leave all credentials blank for public reads."
      )
      try check(
        region.range(of: "^[a-z0-9-]{1,64}$", options: .regularExpression) != nil
          && (username.isEmpty
            || username.range(of: "^[A-Za-z0-9._-]+$", options: .regularExpression) != nil),
        "Check the S3 region and access key ID.")
    case .google:
      try check(
        host.lowercased() == "storage.googleapis.com" && (url.port ?? 443) == 443
          && !path.split(separator: "/").isEmpty && username.isEmpty,
        "Use https://storage.googleapis.com/bucket/ and a Google Cloud access token.")
    }
    self.address = url
    self.provider = provider
    self.username = username
    self.password = password
    self.region = region
    self.token = token
  }
  @_spi(Checks) public mutating func useFixture(_ type: URLProtocol.Type) { fixture = type }
  #if DEBUG
    @_spi(Checks) public mutating func useTestCA(_ der: Data) throws {
      try check(address.host == "127.0.0.1", "Loopback test only.")
      loopbackCA = der
    }
  #endif
  // Requests for resumable transfers use the same TLS, redirect and cancellation controls.
  func sessionRequest(
    _ url: URL, _ method: String, fields: [String: String] = [:],
    data: Data? = nil, expected: Set<Int>, sink: CloudSink? = nil,
    progress: CloudProgress? = nil
  ) async throws -> (CloudResponse, Data) {
    try check(
      url.scheme == "https" && url.host == address.host && url.port == address.port
        && url.user == nil && url.password == nil && url.fragment == nil,
      "Transfer destination changed.")
    let reading = method == "GET" || method == "HEAD"
    try check(
      reading || provider == .webDAV || !password.isEmpty, "Cloud uploads require credentials.")
    // URLSession can keep many finished request bodies alive on fast connections.
    // Send each encrypted part from a private temporary file to bound resident memory.
    var partFile: URL?
    defer { if let partFile { _ = unlink(partFile.path) } }
    if method == "PUT", let data, !data.isEmpty, fixture == nil {
      let temp = fm.temporaryDirectory.child(".floppy-\(UUID()).part")
      let handle = try createHandle(temp)
      partFile = temp
      try autoreleasepool { try handle.write(contentsOf: data) }
      try handle.close()
    }
    let request = try autoreleasepool { () throws -> URLRequest in
      var request = URLRequest(url: url)
      request.httpMethod = method
      if partFile == nil { request.httpBody = data }
      request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
      request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
      for (name, value) in fields { request.setValue(value, forHTTPHeaderField: name) }
      switch provider {
      case .s3:
        if username.isEmpty { break }
        try S3Signature.apply(
          &request, id: username, secret: password, region: region, token: token,
          payloadHash: data.map { hex(SHA256.hash(data: $0)) })
      case .webDAV:
        if !username.isEmpty {
          request.setValue(
            "Basic " + Data("\(username):\(password)".utf8).base64EncodedString(),
            forHTTPHeaderField: "Authorization")
        }
      case .google:
        if url.query == nil && !password.isEmpty {
          request.setValue("Bearer " + password, forHTTPHeaderField: "Authorization")
        }
      }
      return request
    }
    let info = CloudResponse()
    let config = URLSessionConfiguration.ephemeral
    config.httpShouldSetCookies = false
    config.httpCookieStorage = nil
    config.urlCredentialStorage = nil
    config.urlCache = nil
    config.requestCachePolicy = .reloadIgnoringLocalCacheData
    if sink?.consume != nil {
      config.allowsExpensiveNetworkAccess = false
      config.allowsConstrainedNetworkAccess = false
    }
    config.timeoutIntervalForResource = 86400
    if let fixture { config.protocolClasses = [fixture] }
    var anchor: Data?
    #if DEBUG
      anchor = loopbackCA
    #endif
    let body = try await TransferDelegate.perform(
      request, config: config,
      limit: sink == nil ? 512 * 1024 : FileShare.packageLimit, expected: expected,
      source: partFile, sink: sink, progress: progress, loopbackCA: anchor, responseInfo: info)
    return (info, body)
  }

  func transfer(
    _ target: URL, upload: Data? = nil, listing: Bool = false, staged: FileShare? = nil,
    sink: CloudSink? = nil, progress: CloudProgress? = nil
  ) async throws -> Data {
    try Task.checkCancellation()
    try check(
      target.scheme == address.scheme && target.host == address.host && target.port == address.port,
      "Destination changed.")
    let config = URLSessionConfiguration.ephemeral
    config.httpShouldSetCookies = false
    config.httpCookieStorage = nil
    config.urlCredentialStorage = nil
    config.urlCache = nil
    config.requestCachePolicy = .reloadIgnoringLocalCacheData
    config.timeoutIntervalForResource = staged != nil || sink != nil ? 86400 : 180
    if let fixture { config.protocolClasses = [fixture] }
    let request = try makeRequest(target, upload: upload, listing: listing, staged: staged)
    let putting = upload != nil || staged != nil
    var anchor: Data?
    #if DEBUG
      anchor = loopbackCA
    #endif
    return try await TransferDelegate.perform(
      request, config: config,
      limit: listing
        ? 2 * block
        : putting ? 65536 : sink != nil ? FileShare.packageLimit : EncryptedShare.packageLimit,
      expected: listing && provider == .webDAV ? [207] : putting ? [200, 201, 204] : [200],
      source: staged?.url, sink: sink, progress: progress, loopbackCA: anchor)
  }
  private func makeRequest(_ target: URL, upload: Data?, listing: Bool, staged: FileShare? = nil)
    throws -> URLRequest
  {
    var request = URLRequest(url: target)

    request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
    request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
    if listing && provider == .webDAV {
      request.httpMethod = "PROPFIND"
      request.setValue("1", forHTTPHeaderField: "Depth")
      request.setValue("application/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
      request.httpBody = Data(
        #"<propfind xmlns="DAV:"><prop><getcontentlength/></prop></propfind>"#.utf8)
    }
    if upload != nil || staged != nil {
      request.httpMethod = "PUT"
      if provider == .google {
        request.setValue("0", forHTTPHeaderField: "x-goog-if-generation-match")
      } else {
        request.setValue("*", forHTTPHeaderField: "If-None-Match")
      }
      request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
      request.httpBody = upload
    }
    switch provider {
    case .s3:
      if !username.isEmpty {
        try S3Signature.apply(
          &request, id: username, secret: password, region: region, token: token,
          payloadHash: staged?.checksum)
      }
    case .webDAV:
      if !username.isEmpty {
        request.setValue(
          "Basic " + Data("\(username):\(password)".utf8).base64EncodedString(),
          forHTTPHeaderField: "Authorization")
      }
    case .google:
      if !password.isEmpty {
        request.setValue("Bearer " + password, forHTTPHeaderField: "Authorization")
      }
    }
    return request
  }

  // Inspect provider-specific headers without starting a network operation.
  @_spi(Checks) public func uploadRequest(_ share: EncryptedShare) throws -> URLRequest {
    try makeRequest(
      address.appendingPathComponent(share.object), upload: share.package, listing: false)
  }

  public func upload(_ share: EncryptedShare) async throws -> URL {
    try check(provider == .webDAV || !password.isEmpty, "Cloud uploads require credentials.")
    let target = address.appendingPathComponent(share.object)
    _ = try await transfer(target, upload: share.package)
    try check(
      try await transfer(target) == share.package, "Remote bytes differ. Do not share this upload.")
    return target
  }
  public func download() async throws -> Data { try await transfer(address) }

  public func object(named name: String) throws -> CloudStore {
    try check(
      !name.isEmpty && !name.hasPrefix(".") && !name.contains("/") && !name.contains("\\")
        && name.rangeOfCharacter(from: .controlCharacters) == nil, "Select a file in this folder.")
    var object = self
    object.address = address.appendingPathComponent(name)
    return object
  }
  public func upload(_ staged: FileShare, progress: @escaping CloudProgress = { _, _, _ in })
    async throws -> URL
  {
    try check(provider == .webDAV || !password.isEmpty, "Cloud uploads require credentials.")
    let target = address.appendingPathComponent(staged.object)
    try check(staged.stamp.matches(staged.url), "Staged share changed.")
    _ = try await transfer(target, staged: staged, progress: progress)
    let sink = CloudSink(nil, progress: progress)
    _ = try await transfer(target, sink: sink)
    try check(
      sink.count == staged.stamp.size && sink.checksum == staged.checksum,
      "Remote readback failed. Do not share this upload.")
    return target
  }

  // A plain download verifies only the local write against the HTTPS response.
  public func saveDownload(
    into folder: URL, code: String? = nil,
    progress: @escaping CloudProgress = { _, _, _ in }
  ) async throws -> URL {
    try check(!address.hasDirectoryPath, "Select a file or enter a direct file URL.")
    _ = try Stamp(folder, directory: true)
    try check(!folder.inVault, "Choose a folder outside the vault.")
    if let code {
      _ = try EncryptedShare.validateCode(code)
    } else {
      try EncryptedShare.validateName(address.lastPathComponent)
    }
    let temp = folder.child(".floppy-\(UUID()).part")
    let out = try createHandle(temp)
    defer {
      try? out.close()
      _ = unlink(temp.path)
    }
    let sink = CloudSink(out, progress: progress)
    _ = try await transfer(address, sink: sink)
    try out.synchronize()
    try out.close()
    if let code { return try FileShare.open(temp, code: code, into: folder, progress: progress) }
    try check(sink.count <= FileShare.packageLimit, "Download too large.")
    let target = try folder.safeChild(address.lastPathComponent).vacant()
    try FileShare.finish(
      temp, target: target, checksum: sink.checksum, quarantine: true, progress: progress)
    return target
  }
}
