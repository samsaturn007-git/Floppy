import CryptoKit
import Darwin
import Foundation

public struct AppArchive: Identifiable, Codable {
  public var id = UUID()
  public let original: URL, archive: URL, hash: String
  public let created: Date
  public var trashed: Date?
  private struct Member: Codable {
    let name: String, mode: UInt16, content: String, attributes: [String: String]
    init(_ url: URL, _ relative: String, _ value: String) throws {
      name = relative
      content = value
      var st = stat()
      try check(lstat(url.path, &st) == 0, "Missing app metadata.")
      mode = st.st_mode
      if mode & S_IFMT == S_IFREG {
        try check(st.st_nlink == 1, "App has linked files. Use its installer.")
      }
      if let acl = acl_get_link_np(url.path, ACL_TYPE_EXTENDED) {
        acl_free(UnsafeMutableRawPointer(acl))
        throw Problem("An app member has a custom access list. Use the installer.")
      }
      let n = listxattr(url.path, nil, 0, XATTR_NOFOLLOW)
      try check(n >= 0 && n <= 65536, "Cannot verify app attributes.")
      var names = [UInt8](repeating: 0, count: n)
      var map = [String: String]()
      if n > 0 {
        try check(listxattr(url.path, &names, n, XATTR_NOFOLLOW) == n, "App metadata changed.")
        for raw in names.split(separator: 0) {
          guard let key = String(bytes: raw, encoding: .utf8) else {
            throw Problem("Unsupported app attribute.")
          }
          if key == "com.apple.provenance" { continue }
          let length = getxattr(url.path, key, nil, 0, 0, XATTR_NOFOLLOW)
          try check(length >= 0 && length <= 16 * block, "Unsupported app attribute size.")
          var data = Data(count: length)
          let read = data.withUnsafeMutableBytes {
            getxattr(url.path, key, $0.baseAddress, length, 0, XATTR_NOFOLLOW)
          }
          try check(read == length, "App attributes changed during verification.")
          map[key] = hex(SHA256.hash(data: data))
        }
      }
      attributes = map
    }
  }
  public static func assess(_ app: URL, system: Bool = false) throws {
    let checkSignature = Process()
    checkSignature.executableURL = URL(
      fileURLWithPath: system ? "/usr/sbin/spctl" : "/usr/bin/codesign")
    checkSignature.arguments =
      system
      ? ["--assess", "--type", "execute", app.path] : ["--verify", "--strict", "--deep", app.path]
    checkSignature.standardError = FileHandle.nullDevice
    checkSignature.standardOutput = FileHandle.nullDevice
    try checkSignature.run()
    checkSignature.waitUntilExit()
    try check(
      checkSignature.terminationStatus == 0,
      system
        ? "macOS policy did not approve this build. Use the vendor installer."
        : "App signature check failed. Keep the original.")
  }
  public static func fingerprint(_ app: URL, progress: ProgressHandler) throws -> String {
    _ = try Stamp(app, directory: true)
    var failed = false
    guard
      let entries = fm.enumerator(
        at: app, includingPropertiesForKeys: nil,
        errorHandler: { _, _ in
          failed = true
          return false
        })
    else { throw Problem("Cannot inspect the complete app.") }
    var list = [try Member(app, ".", "")]
    var total: Int64 = 0
    for case let file as URL in entries {
      let relative = file.pathComponents.suffix(entries.level).joined(separator: "/")
      var s = stat()
      try check(lstat(file.path, &s) == 0, "An app member disappeared.")
      var value = ""
      switch s.st_mode & S_IFMT {
      case S_IFDIR: break
      case S_IFREG:
        value = try digest(file) { n, _ in try progress(total + n, "Checking app") }
        total += s.st_size
      case S_IFLNK:
        value = try fm.destinationOfSymbolicLink(atPath: file.path)
        try check(!value.hasPrefix("/") && file.within(app), "External app links are unsupported.")
      default: throw Problem("Unsupported app member.")
      }
      list.append(try Member(file, relative, value))
    }
    try check(!failed && !list.isEmpty, "Incomplete directory read.")
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    return hex(SHA256.hash(data: try encoder.encode(list.sorted { $0.name < $1.name })))
  }
  private static func copy(
    _ source: URL, to folder: URL, expected: String, progress: ProgressHandler
  ) throws -> URL {
    try check(
      !folder.inVault && !folder.isSync && !folder.within(source),
      "Select an ordinary local disk outside the app.")
    let target = folder.child(source.name).vacant()
    let stage = folder.child(".floppy-\(UUID()).app")
    try fm.copyItem(at: source, to: stage)
    try assess(stage)
    try check(
      try fingerprint(stage, progress: progress) == expected, "App copy differs from the original.")
    try publish(stage, target)
    try assess(target)
    try check(
      try fingerprint(target, progress: progress) == expected,
      "Final app changed during verification.")
    return target
  }
  public static func create(_ source: URL, to folder: URL, progress: ProgressHandler) throws
    -> AppArchive
  {
    try check(
      source.pathExtension == "app" && !folder.within(source) && !folder.inVault && !folder.isSync,
      "Choose a local app and a separate storage folder.")
    try assess(source)
    let hash = try fingerprint(source, progress: progress)
    let dest = folder.child("Floppy Archive " + UUID().uuidString)
    try fm.createDirectory(
      at: dest, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    let archived = try copy(source, to: dest, expected: hash, progress: progress)
    try check(
      try fingerprint(source, progress: progress) == hash, "Source app changed. Keep both copies.")
    return AppArchive(original: source, archive: archived, hash: hash, created: Date())
  }
  public func restore(to folder: URL, progress: ProgressHandler) throws -> URL {
    try Self.assess(archive)
    try check(
      try Self.fingerprint(archive, progress: progress) == hash,
      "Archive changed. Use the vendor installer.")
    return try Self.copy(archive, to: folder, expected: hash, progress: progress)
  }
}
