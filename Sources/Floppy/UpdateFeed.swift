import CryptoKit
import Foundation

struct UpdateError: LocalizedError {
  let errorDescription: String?
  init(_ description: String) { errorDescription = description }
}

struct MacUpdate: Codable, Sendable {
  struct Release: Decodable {
    struct Asset: Decodable { let name, state: String; let size: Int }
    let tag_name: String
    let draft: Bool
    let assets: [Asset]
  }
  private struct Envelope: Decodable { let payload, signature: Data }
  let platform, tag, asset, sha256: String
  let build, bytes: Int
  static let repository = "samsaturn007-git/Floppy"
  static let manifest = "Floppy-Update.json"
  static let archive = "Floppy-Mac.zip"
  static let session: URLSession = {
    let config = URLSessionConfiguration.ephemeral
    config.httpCookieStorage = nil
    config.urlCredentialStorage = nil
    config.timeoutIntervalForRequest = 60
    config.timeoutIntervalForResource = 1800
    config.httpAdditionalHeaders = ["User-Agent": "Floppy-Updates"]
    return URLSession(configuration: config)
  }()

  static func version(_ tag: String) -> [Int]? {
    guard let parts = tag.wholeMatch(of: #/v([0-9]{1,5})\.([0-9]{1,5})\.([0-9]{1,5})-mac(?:-rc\.([1-9][0-9]{0,4}))?/#) else { return nil }
    return [Int(parts.1)!, Int(parts.2)!, Int(parts.3)!, parts.4.flatMap { Int($0) } ?? 100000]
  }

  static func select(_ releases: [Release], after current: String) throws -> Release? {
    guard var best = version(current) else { throw UpdateError("Missing Mac release version.") }
    var result: Release?
    for r in releases where !r.draft {
      guard let v = version(r.tag_name), best.lexicographicallyPrecedes(v),
            [archive, manifest].allSatisfy({ name in r.assets.contains { $0.name == name && $0.state == "uploaded" } })
      else { continue }
      best = v
      result = r
    }
    return result
  }

  static func verified(_ data: Data, for release: Release, after build: Int, key: Data) throws -> Self {
    let envelope = try JSONDecoder().decode(Envelope.self, from: data)
    let publicKey = try Curve25519.Signing.PublicKey(rawRepresentation: key)
    guard publicKey.isValidSignature(envelope.signature, for: envelope.payload) else {
      throw UpdateError("The update signature did not match Floppy.")
    }
    let update = try JSONDecoder().decode(Self.self, from: envelope.payload)
    guard update.platform == "mac", update.asset == archive, update.tag == release.tag_name,
          version(update.tag) != nil, update.build > build, (1...1_073_741_824).contains(update.bytes),
          release.assets.first(where: { $0.name == archive })?.size == update.bytes,
          update.sha256.wholeMatch(of: #/[0-9a-f]{64}/#) != nil
    else { throw UpdateError("Unexpected Mac update. The current app will stay in place.") }
    return update
  }

  private static func url(_ tag: String, _ name: String) -> URL {
    URL(string: "https://github.com/\(repository)/releases/download/\(tag)/\(name)")!
  }
  private static func check(_ response: URLResponse) throws {
    guard (response as? HTTPURLResponse)?.statusCode == 200, response.url?.scheme == "https" else {
      throw UpdateError("GitHub could not provide this update. Try again later.")
    }
  }
  static func latest(current: String, build: Int, key: Data) async throws -> Self? {
    let endpoint = URL(string: "https://api.github.com/repos/\(repository)/releases?per_page=50")!
    let (data, response) = try await session.data(from: endpoint)
    try check(response)
    guard data.count <= 4 * 1024 * 1024 else { throw UpdateError("Unexpected release list size.") }
    let releases = try JSONDecoder().decode([Release].self, from: data)
    guard let release = try select(releases, after: current) else { return nil }
    let (signed, result) = try await session.data(from: url(release.tag_name, manifest))
    try check(result)
    guard signed.count <= 8192 else { throw UpdateError("Unexpected update manifest size.") }
    return try verified(signed, for: release, after: build, key: key)
  }
  func download(for application: URL) async throws -> URL {
    try Self.checkLocation(application)
    let (file, response) = try await Self.session.download(from: Self.url(tag, asset))
    defer { try? FileManager.default.removeItem(at: file) }
    try Self.check(response)
    return try stage(file, beside: application)
  }
  private static func checkLocation(_ app: URL) throws {
    guard app.pathExtension == "app", !app.path.contains("/AppTranslocation/"),
          !app.path.hasPrefix("/Volumes/Floppy "),
          FileManager.default.isWritableFile(atPath: app.deletingLastPathComponent().path),
          try app.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else {
      throw UpdateError("Move Floppy to a writable Applications folder and reopen it to update.")
    }
  }
  func stage(_ zip: URL, beside app: URL) throws -> URL {
    try Self.checkLocation(app)
    let fm = FileManager.default
    guard try zip.resourceValues(forKeys: [.fileSizeKey]).fileSize == bytes else {
      throw UpdateError("The download is incomplete.")
    }
    let data = try Data(contentsOf: zip, options: .mappedIfSafe)
    guard SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == sha256 else {
      throw UpdateError("The downloaded app did not match its signed checksum.")
    }
    let work = app.deletingLastPathComponent().appendingPathComponent(".Floppy-Update-" + UUID().uuidString)
    try fm.createDirectory(at: work, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    do {
      try Self.run("/usr/bin/ditto", ["-x", "-k", zip.path, work.path])
      let next = work.appendingPathComponent("Floppy.app")
      try validateBundle(next)
      return next
    } catch {
      try? fm.removeItem(at: work)
      throw error
    }
  }

  private static func run(_ command: String, _ arguments: [String]) throws {
    let task = Process()
    task.executableURL = URL(fileURLWithPath: command)
    task.arguments = arguments
    try task.run()
    task.waitUntilExit()
    guard task.terminationStatus == 0 else { throw UpdateError("Could not verify the new application.") }
  }
  func validateBundle(_ app: URL) throws {
    let info = try Data(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
    guard let dict = try PropertyListSerialization.propertyList(from: info, format: nil) as? [String: Any],
          dict["CFBundleIdentifier"] as? String == "local.floppy.mac",
          dict["CFBundleExecutable"] as? String == "Floppy",
          dict["FloppyReleaseTag"] as? String == tag,
          dict["CFBundleVersion"] as? String == String(build),
          dict["CFBundleShortVersionString"] as? String == String(tag.dropFirst().prefix { $0 != "-" }),
          try app.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true
    else { throw UpdateError("The downloaded bundle does not match the signed release.") }
    try Self.run("/usr/bin/codesign", ["--verify","--deep","--strict","--all-architectures",app.path])
  }

  // The sibling staging directory keeps both files on one volume. A failed
  // atomic exchange leaves the original bundle exactly where it was.
  static func exchange(_ current: URL, _ staged: URL) throws {
    guard renamex_np(current.path, staged.path, UInt32(RENAME_SWAP)) == 0 else {
      throw UpdateError("Floppy could not replace this copy. Check write access to Applications.")
    }
  }
}
