import Core
import CryptoKit
import Darwin
import Foundation
import Security

enum DriveProvider: String, Codable, CaseIterable {
  case google = "Google Drive"
  case dropbox = "Dropbox"
  case microsoft = "OneDrive"
  case box = "Box"
  case nextcloud = "Nextcloud"
  case webDAV = "WebDAV"
  case folder = "Local or sync folder"
  var browserSignIn: Bool { self != .folder && backend != "webdav" }
  var backend: String {
    switch self {
    case .google: "drive"
    case .dropbox: "dropbox"
    case .microsoft: "onedrive"
    case .box: "box"
    case .webDAV, .nextcloud: "webdav"
    case .folder: "alias"
    }
  }
}

// Public identifiers only. The Box client secret stays on the exchange service.
struct DriveClients {
  var dropbox = "ze370m4twlq3qtx"
  var oneDrive = "60e30129-7a43-4aff-867e-de3c9f570789"
  var box = "0isltk2skiuz9pjaqynxnfhfzj7zv4q9"
  static let boxService = "https://floppy-box-auth.ox-ervice.workers.dev"
  static let registered = DriveClients()
}

struct DriveAccount: Identifiable, Codable, Equatable {
  var id = UUID()
  let name: String
  let provider: DriveProvider
  var source: URL?
  var identity: String?
  // Accounts saved by 0.8.0 used a per-account client key. A missing flag keeps that behavior.
  var sharedGoogleClient: Bool?
  // Only pre-service Box grants need a local developer key to refresh.
  var boxClientID: String?
  var hasKeychainEntry: Bool {
    provider.backend == "webdav" || (provider == .google && sharedGoogleClient != true)
  }
  static func suggestedName(_ text: String, accounts: [DriveAccount]) -> String {
    let cleaned = String(text.map { $0.isLetter || $0.isNumber || " -_".contains($0) ? $0 : " " })
      .split(separator: " ").joined(separator: " ")
    var base = ""
    for character in cleaned {
      if base.utf8.count + String(character).utf8.count > 54 { break }
      base.append(character)
    }
    base = base.trimmingCharacters(in: .whitespaces)
    if base.isEmpty { base = "Files" }
    var value = base
    var number = 2
    while accounts.contains(where: {
      $0.name.localizedCaseInsensitiveCompare(value) == .orderedSame
    }) {
      value = base + " " + String(number)
      number += 1
    }
    return value
  }
  var remote: String { "f" + id.uuidString.replacingOccurrences(of: "-", with: "").lowercased() }

  func validate(_ others: [DriveAccount]) throws {
    try check(
      !name.isEmpty && name.utf8.count <= 64 && name == name.trimmingCharacters(in: .whitespaces)
        && name.allSatisfy { $0.isLetter || $0.isNumber || " -_".contains($0) },
      "Use letters, numbers, spaces, hyphens or underscores for the folder name.")
    try check(
      !others.contains {
        $0.id == id || $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame
      },
      "Choose a different folder name for this account.")
  }
}

struct DriveKeyUnavailable: LocalizedError {
  var errorDescription: String? { "Allow Floppy to read its Cloud Drive key in Keychain, then try again." }
}

private enum DriveSecrets {
  static func query(_ account: String) -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "local.floppy.mac.CloudDrive", kSecAttrAccount as String: account,
    ]
  }
  static func read(_ account: String, create: Bool = false) throws -> String {
    var q = query(account)
    q[kSecReturnData as String] = true
    var result: CFTypeRef?
    let status = SecItemCopyMatching(q as CFDictionary, &result)
    if status == errSecItemNotFound && create {
      let key = UUID().uuidString + UUID().uuidString
      try add(account, key)
      return key
    }
    guard status == errSecSuccess, let data = result as? Data,
      let value = String(data: data, encoding: .utf8)
    else { throw DriveKeyUnavailable() }
    return value
  }
  static func add(_ account: String, _ value: String) throws {
    var q = query(account)
    q[kSecValueData as String] = Data(value.utf8)
    q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
    try check(
      SecItemAdd(q as CFDictionary, nil) == errSecSuccess, "Couldn’t store the Cloud Drive key.")
  }
  static func remove(_ account: String) throws {
    let result = SecItemDelete(query(account) as CFDictionary)
    try check(
      result == errSecSuccess || result == errSecItemNotFound,
      "Remove the saved credential in Keychain Access.")
  }
}

// The mount publishes a small atomic snapshot. A queue count never substitutes
// for the on-disk dirty-file check at eject, quit or disconnect.
struct DriveActivity: Decodable, Equatable {
  struct Space: Decodable, Equatable {
    let free: Int64?
    let total: Int64?
    var stale: Bool? = nil
  }
  struct Preload: Decodable, Equatable {
    let loaded, pending: Int
    let paused: Bool
  }
  var preload: Preload? = nil
  let pending, uploading, retrying: Int
  let space: [String: Space]
}

struct DriveOfflineCopy: Codable, Identifiable {
  let id: UUID, account: UUID, path: String, saved: Date, size: Int64

  func file(in folder: URL) -> URL {
    folder.child(id.uuidString).child("File").child((path as NSString).lastPathComponent)
  }
}

struct DriveCache {
  struct Entry: Identifiable, Equatable {
    let id: String, file: URL, date: Date, size: Int64
    let dirty: Bool
  }
  var pending = 0
  var bytesUsed: Int64 = 0
  var pendingBytes: Int64 = 0
  var recent = [Entry]()
  var unsent = [Entry]()
  private struct Metadata: Decodable {
    struct Span: Decodable { let Pos, Size: Int64 }
    let Dirty: Bool, Size: Int64, Rs: [Span]?
  }

  // Foundation omits ._ files on macOS. In the helper's metadata tree they
  // are real JSON records and can be the only evidence of an unsent save.
  static func names(in folder: URL) throws -> [String] {
    guard let handle = opendir(folder.path) else { throw Problem("Cache unavailable.") }
    defer { closedir(handle) }
    var names: [String] = []
    while true {
      errno = 0
      guard let next = readdir(handle) else {
        try check(errno == 0, "Couldn’t read the entire Cloud Drive folder.")
        return names
      }
      let name = withUnsafeBytes(of: &next.pointee.d_name) {
        String(validatingCString: $0.baseAddress!.assumingMemoryBound(to: CChar.self))
      }
      guard let name else { throw Problem("Couldn’t read a Cloud Drive filename.") }
      if name != "." && name != ".." { names.append(name) }
    }
  }

  // Only read rclone's metadata. A sparse file's apparent length is never evidence of a complete copy.
  init(root: URL, beforeMount: Bool = false) throws {
    let meta = root.child("vfsMeta/floppy")
    for folder in [root.child("vfsMeta"), meta, root.child("vfs"), root.child("vfs/floppy")] {
      var s = stat()
      if lstat(folder.path, &s) != 0 {
        try check(errno == ENOENT, "Cloud Drive cache is inaccessible.")
      } else {
        try check(s.st_mode & S_IFMT == S_IFDIR, "Cloud Drive cache needs a regular folder.")
      }
    }
    guard meta.exists else { return }
    var paths = try Self.names(in: meta)
    while let relative = paths.popLast() {
      let record = meta.child(relative)
      if (try? Stamp(record, directory: true)) != nil {
        paths += try Self.names(in: record).map { relative + "/" + $0 }
        continue
      }
      guard let stamp = try? Stamp(record),
        let item = try? JSONDecoder().decode(Metadata.self, from: Data(contentsOf: record))
      else {
        if record.exists || beforeMount {
          throw Problem(
            "Cloud Drive couldn’t verify the cache. Keep it intact and retry after saves finish.")
        }
        continue
      }
      // Older builds allowed Finder to save window metadata at the virtual root.
      // Files inside an account, including its .DS_Store, still gate eject.
      let finderMetadata = relative == ".DS_Store" || relative == "._.DS_Store"
      let pendingSave = item.Dirty && !finderMetadata
      if pendingSave { pending += 1 }
      let file = root.child("vfs/floppy").child(relative)
      var s = stat()
      guard lstat(file.path, &s) == 0, s.st_mode & S_IFMT == S_IFREG else {
        if beforeMount && pendingSave {
          throw Problem(
            "A pending save is missing its cached data. Preserve the cache and check your backup before reconnecting."
          )
        }
        continue
      }
      let allocated = s.st_blocks * 512
      bytesUsed += allocated
      if pendingSave { pendingBytes += allocated }
      guard s.st_size == item.Size,
        item.Size == 0
          || (item.Rs?.count == 1 && item.Rs?.first?.Pos == 0
            && item.Rs?.first?.Size == item.Size),
        !relative.split(separator: "/").contains(where: { $0.first == "." })
      else { continue }
      let entry = Entry(
        id: relative, file: file, date: stamp.date, size: item.Size, dirty: item.Dirty)
      if item.Dirty { unsent.append(entry) } else { recent.append(entry) }
    }
    recent.sort { $0.date > $1.date }
    unsent.sort { $0.date > $1.date }
  }
}

/// Quick Look must never open the helper's mutable cache directly. Use an
/// independent local copy, even if the volume has already been ejected.
final class CachedPreview: Identifiable {
  let file: URL
  init(_ entry: DriveCache.Entry, disk: CloudDisk) throws {
    let folder = fm.temporaryDirectory.child("Floppy-Preview-" + UUID().uuidString)
    try fm.createDirectory(at: folder, withIntermediateDirectories: false,
                           attributes: [.posixPermissions: 0o700])
    file = folder.child(entry.file.name)
    do {
      try disk.saveCopy(entry, to: file)
      try fm.setAttributes([.posixPermissions: 0o400], ofItemAtPath: file.path)
    } catch {
      try? fm.removeItem(at: folder)
      throw error
    }
  }
  deinit { try? fm.removeItem(at: file.parent) }
}

// Cancellation is restricted to independent reads. Never interrupt the write-back process.
final class DriveRead {
  private let lock = NSLock()
  private var active: Process?
  private var cancelled = false
  func start(_ process: Process) throws {
    try lock.withLock {
      if cancelled { throw CancellationError() }
      try process.run()
      active = process
    }
  }
  func finish() throws {
    try lock.withLock {
      active = nil
      if cancelled { throw CancellationError() }
    }
  }
  func checkCancellation() throws {
    try lock.withLock { if cancelled { throw CancellationError() } }
  }
  func cancel() {
    lock.withLock {
      cancelled = true
      if let active, active.isRunning { active.terminate() }
    }
  }
}

struct FinderVolume: Equatable {
  let name: String
  static let standard = FinderVolume()
  private init() { name = "Floppy" }

  init(_ input: String) throws {
    let value = input.trimmingCharacters(in: .whitespaces).precomposedStringWithCanonicalMapping
    try check(!value.isEmpty && value.utf8.count <= 64 &&
      value.allSatisfy { $0.isLetter || $0.isNumber || " -_".contains($0) } &&
      value.contains { $0.isLetter || $0.isNumber },
      "Use letters, numbers, spaces, hyphens or underscores. Include a letter or number and keep the name within 64 bytes.")
    name = value
  }

  var export: String { "/" + name }
}

struct CloudDisk {
  let root: URL
  let binary: URL
  // Isolated tests use a one-time configuration key. Provider credentials are independent.
  var testKey: String?
  var testCA: URL?
  var clients = DriveClients.registered
  var boxSecret: @Sendable (String) throws -> String = { id in
    do { return try DriveSecrets.read("Box-" + id) } catch {
      throw Problem(
        "This older Box connection needs its original Keychain entry. Allow access or add a new Box connection."
      )
    }
  }
  // URL.appendingPathComponent(_:) can synchronously stat the target to
  // infer whether it is a directory. The mount may be asleep or disconnected.
  var mount: URL { root.appendingPathComponent("Floppy", isDirectory: true) }
  var config: URL { root.child("connections.conf") }
  var cache: URL { root.child("Storage") }
  var accountsURL: URL { root.child("Accounts.json") }
  var report: URL { root.child("Live.json") }
  var refreshRequest: URL { root.child("Refresh") }
  var offlineFolder: URL { root.child("Offline") }

  func recoverOfflineCopies() throws -> [DriveOfflineCopy] {
    if offlineFolder.exists {
      // Another app instance may be downloading. Leave its staging data alone.
      try? withOfflineLock {}
    }
    return try offlineCopies()
  }

  func offlineCopies() throws -> [DriveOfflineCopy] {
    guard offlineFolder.exists else { return [] }
    _ = try Stamp(offlineFolder, directory: true)
    return try DriveCache.names(in: offlineFolder).compactMap { name in
      guard let id = UUID(uuidString: name), id.uuidString == name else { return nil }
      let folder = offlineFolder.child(name)
      _ = try Stamp(folder, directory: true)
      let manifest = folder.child("Copy.json")
      try check(try Stamp(manifest).size <= 1 << 20, "An offline copy record is invalid.")
      let copy = try JSONDecoder().decode(DriveOfflineCopy.self, from: Data(contentsOf: manifest))
      try check(copy.id == id && DriveFile.allowed(copy.path) && copy.size >= 0,
                "An offline copy record is invalid.")
      return copy
    }.sorted { $0.saved > $1.saved }
  }

  private func withOfflineLock(_ work: () throws -> Void) throws {
    try fm.createDirectory(at: offlineFolder, withIntermediateDirectories: true,
                           attributes: [.posixPermissions: 0o700])
    try Self.secureDirectory(offlineFolder)
    let fd = open(offlineFolder.child(".lock").path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
    try check(fd >= 0, "Couldn’t open offline storage.")
    defer { close(fd) }
    try check(flock(fd, LOCK_EX | LOCK_NB) == 0, "An offline copy is already being updated.")
    // Incomplete downloads are unpublished and never count as offline files.
    for name in try DriveCache.names(in: offlineFolder) where name.hasPrefix(".download-") {
      guard UUID(uuidString: String(name.dropFirst(".download-".count))) != nil else { continue }
      try fm.removeItem(at: offlineFolder.child(name))
    }
    try work()
  }

  func removeOfflineCopy(_ copy: DriveOfflineCopy) throws {
    try withOfflineLock {
      guard try offlineCopies().contains(where: { $0.id == copy.id }) else { return }
      let staged = offlineFolder.child(".download-" + copy.id.uuidString)
      try publish(offlineFolder.child(copy.id.uuidString), staged)
      try fm.removeItem(at: staged)
    }
  }

  func offlineFile(_ copy: DriveOfflineCopy) throws -> URL {
    let url = copy.file(in: offlineFolder)
    try check(try Stamp(url).size == copy.size, "This offline copy changed or is missing.")
    return url
  }

  private struct OfflineSource: Decodable, Equatable {
    let Size: Int64
    let IsDir: Bool
    let ID, ModTime: String?
    let Hashes: [String: String]?
  }

  func keepOffline(_ url: URL, limit: Int64, operation: DriveRead) throws {
    try check(mounted, "Mount Cloud Drive to download an offline copy.")
    let path = url.standardizedFileURL.pathComponents
    let base = mount.standardizedFileURL.pathComponents
    let components = path.dropFirst(base.count)
    guard path.starts(with: base), components.count >= 2, let name = components.first,
      let account = try accounts().first(where: { $0.name == name && $0.provider != .folder })
    else { throw Problem("Choose a file inside a connected cloud account.") }
    let relative = components.dropFirst().joined(separator: "/")
    try check(DriveFile.allowed(relative), "Choose an ordinary cloud file.")
    let remote = account.remote + ":" + relative
    try withOfflineLock {
      let existing = try offlineCopies()
      try check(!existing.contains { $0.account == account.id && $0.path == relative },
                "An offline copy already exists. Remove it to download a newer version.")
      let source = try offlineSource(remote, account: account, operation: operation)
      let remaining = existing.reduce(limit) { max(0, $0 - $1.size) }
      let reserve: Int64 = 1 << 30
      try check(!source.IsDir && source.Size >= 0 && source.Size <= remaining,
                "This file exceeds the remaining offline copy budget.")
      let available = offlineFolder.free
      try check(available >= reserve && available - reserve >= source.Size,
                "Make space on this Mac before keeping this file offline.")
      let id = UUID()
      let stage = offlineFolder.child(".download-" + id.uuidString)
      let files = stage.child("File")
      try fm.createDirectory(at: files, withIntermediateDirectories: true,
                             attributes: [.posixPermissions: 0o700])
      defer { try? fm.removeItem(at: stage) }
      let file = files.child(url.name)
      let output = try createHandle(file)
      defer { try? output.close() }
      let read = try task(["cat", remote, "--buffer-size", "0", "--retries", "1"],
                          using: [account])
      let pipe = Pipe()
      read.standardOutput = pipe
      try operation.start(read)
      defer {
        try? pipe.fileHandleForReading.close()
        if read.isRunning { read.terminate() }
        read.waitUntilExit()
        try? operation.finish()
      }
      var count: Int64 = 0
      var nextSpaceCheck: Int64 = 0
      var digest = SHA256()
      while try autoreleasepool(invoking: {
        guard let data = try pipe.fileHandleForReading.read(upToCount: block), !data.isEmpty
        else { return false }
        count += Int64(data.count)
        try check(count <= source.Size, "The cloud file grew during download.")
        if count >= nextSpaceCheck {
          try check(offlineFolder.free >= reserve, "The Mac ran low on disk space.")
          nextSpaceCheck = count + (64 << 20)
        }
        try output.write(contentsOf: data)
        digest.update(data: data)
        try operation.checkCancellation()
        return true
      }) {}
      read.waitUntilExit()
      try operation.finish()
      let expected = source.Hashes?.first { $0.key.lowercased() == "sha256" }?.value
      try check(read.terminationStatus == 0 && count == source.Size
                && (expected == nil || hex(digest.finalize()) == expected?.lowercased()),
                "The cloud download couldn’t be verified.")
      try check(try offlineSource(remote, account: account, operation: operation) == source,
                "The cloud file changed while downloading. Try again.")
      try check(offlineFolder.free >= reserve, "The Mac ran low on disk space.")
      try output.synchronize()
      try output.close()
      try fm.setAttributes([.posixPermissions: 0o400], ofItemAtPath: file.path)
      let copy = DriveOfflineCopy(id: id, account: account.id, path: relative,
                                  saved: Date(), size: count)
      try JSONEncoder().encode(copy).write(to: stage.child("Copy.json"), options: .atomic)
      try operation.checkCancellation()
      try publish(stage, offlineFolder.child(id.uuidString))
    }
  }

  private func offlineSource(_ remote: String, account: DriveAccount, operation: DriveRead) throws
    -> OfflineSource
  {
    var args = ["lsjson", remote, "--stat", "--no-mimetype"]
    if account.provider == .google { args += ["--hash-type", "sha256"] }
    let data = try run(args, using: [account], capture: true, listing: operation)
    return try JSONDecoder().decode(OfflineSource.self, from: data)
  }

  func activity(now: Date = Date()) -> DriveActivity? {
    guard let stamp = try? Stamp(report), stamp.size <= 1 << 20,
      abs(stamp.date.timeIntervalSince(now)) < 40,
      let data = try? Data(contentsOf: report)
    else { return nil }
    return try? JSONDecoder().decode(DriveActivity.self, from: data)
  }

  func refresh() throws {
    // After sleep the last report can be older than the normal heartbeat.
    try check(mounted && report.exists, "Reconnect Cloud Drive to refresh the Finder volume.")
    try Data().write(to: refreshRequest, options: .atomic)
  }

  func saveCopy(_ entry: DriveCache.Entry, to url: URL) throws {
    let snapshot = try DriveCache(root: cache)
    let copies = entry.dirty ? snapshot.unsent : snapshot.recent
    guard !url.within(root), !url.inVault, copies.contains(entry),
      entry.file.within(cache.child("vfs/floppy"))
    else {
      throw Problem("Choose a local destination and check the cached copy is still available.")
    }
    let stamp = try Stamp(entry.file)
    let temp = url.parent.child(".floppy-" + UUID().uuidString)
    defer { try? fm.removeItem(at: temp) }
    try fm.copyItem(at: entry.file, to: temp)
    try check(
      stamp.matches(entry.file) && (try Stamp(temp).size == entry.size), "Cached file changed.")
    try publish(temp, url)
  }
  static let standard = CloudDisk(
    root: fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].child(
      "Floppy/Cloud Drive"),
    binary: Bundle.main.executableURL!.parent.child("rclone"))

  func accounts() throws -> [DriveAccount] {
    guard accountsURL.exists else { return [] }
    let items = try JSONDecoder().decode([DriveAccount].self, from: Data(contentsOf: accountsURL))
    for (i, item) in items.enumerated() { try item.validate(Array(items.prefix(i))) }
    return items
  }
  func prepare() throws {
    for dir in [root, cache, mount] {
      try fm.createDirectory(
        at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
      _ = try Stamp(dir, directory: true)
      try Self.secureDirectory(dir)
    }
    try check(
      fm.isExecutableFile(atPath: binary.path),
      "Rebuild Floppy with Scripts/build.sh to include its cloud helper.")
    if !config.exists {
      _ = try testKey ?? DriveSecrets.read("Configuration", create: true)
      try createHandle(config).close()
      do { _ = try run(["config", "encryption", "set"]) } catch {
        try? fm.removeItem(at: config)
        throw error
      }
    }
    _ = try Stamp(config)
  }

  private func task(_ args: [String], using accounts: [DriveAccount]) throws -> Process {
    let process = Process()
    process.executableURL = binary
    // On a mounted Drive, Finder may save a document and several sidecars
    // together. Keep low-level retries short so the durable write-back queue
    // can take over instead of filling Google's shared backoff window.
    let driveMount = args.first == "nfsmount" && accounts.contains { $0.provider == .google }
    process.arguments = [
      "--config", config.path, "--cache-dir", cache.path,
      "--contimeout", "12s", "--timeout", "1m", "--retries", "2", "--low-level-retries", driveMount ? "2" : "3",
    ]
    if driveMount { process.arguments?.append(contentsOf: ["--transfers", "2"]) }
    if testKey != nil, let testCA {
      process.arguments?.append(contentsOf: ["--ca-cert", testCA.path])
    }
    process.arguments?.append(contentsOf: args)
    var env = [
      "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": fm.homeDirectoryForCurrentUser.path,
      "TMPDIR": fm.temporaryDirectory.path,
      "RCLONE_PASSWORD_COMMAND": "/usr/bin/printenv FLOPPY_KEY",
      "FLOPPY_KEY": try testKey ?? DriveSecrets.read("Configuration"),
    ]
    for item in accounts where item.provider.backend == "webdav" {
      env["RCLONE_CONFIG_" + item.remote.uppercased() + "_PASS"] =
        try DriveSecrets.read(item.remote)
    }
    for item in accounts where item.provider == .google && item.hasKeychainEntry {
      env["RCLONE_CONFIG_" + item.remote.uppercased() + "_CLIENT_SECRET"] =
        try testKey == nil ? DriveSecrets.read(item.remote) : GoogleOAuth.bundled().clientSecret
    }
    for item in accounts where item.provider == .box {
      guard let id = item.boxClientID else { continue }
      let secret = try boxSecret(id)
      try check(!secret.isEmpty, "Box sign-in needs its developer key on this Mac.")
      env["RCLONE_CONFIG_" + item.remote.uppercased() + "_CLIENT_SECRET"] = secret
    }
    process.environment = env
    process.standardError = FileHandle.nullDevice
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    return process
  }

  @discardableResult private func run(
    _ args: [String], using accounts: [DriveAccount] = [],
    input: String? = nil, capture: Bool = false, timeout: TimeInterval = 90,
    listing: DriveRead? = nil
  ) throws -> Data {
    let p = try task(args, using: accounts)
    let output = Pipe()
    let stdin = Pipe()
    if capture { p.standardOutput = output }
    if input != nil { p.standardInput = stdin }
    if let listing { try listing.start(p) } else { try p.run() }
    let limit = DispatchWorkItem { if p.isRunning { p.terminate() } }
    DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: limit)
    defer { limit.cancel() }
    if let input {
      try stdin.fileHandleForWriting.write(contentsOf: Data(input.utf8))
      try stdin.fileHandleForWriting.close()
    }
    let data = capture ? output.fileHandleForReading.readDataToEndOfFile() : Data()
    p.waitUntilExit()
    try listing?.finish()
    try check(
      p.terminationStatus == 0,
      "Cloud Drive couldn’t finish. Check the account, network and permissions, then try again.")
    return data
  }

  func add(
    _ proposed: DriveAccount, endpoint: String = "", user: String = "", password: String = "",
    login: BrowserLogin = BrowserLogin(open: { _ in false }),
    verifying: @Sendable () -> Void = {}
  ) throws -> [DriveAccount] {
    try login.checkCancellation()
    try check(!mounted, "Eject Cloud Drive before changing accounts.")
    let desktop = proposed.provider == .google ? try GoogleOAuth.bundled() : nil
    try prepare()
    let old = try accounts()
    var item = proposed
    try item.validate(old)
    var params = ["config", "create", item.remote, item.provider.backend, "--no-output", "--"]
    if item.provider.browserSignIn {
      params += ["config_is_local", "true", "config_auth_no_browser", "true"]
    }
    switch item.provider {
    case .folder:
      guard let raw = item.source else { throw Problem("Choose a folder.") }
      let source = raw.resolvingSymlinksInPath().standardizedFileURL
      try check(
        !source.within(root) && !root.within(source) && !source.inVault,
        "Choose a folder outside Floppy storage and private vaults.")
      item.identity = try Location.fingerprint(source)
      item.source = source
      params += ["remote", source.path]
    case .webDAV, .nextcloud:
      let url = try NextcloudLogin.address(endpoint)
      guard !user.isEmpty, !user.contains(where: { $0.isNewline || $0 == "\0" }),
        !password.isEmpty,
        password.utf8.count <= 4096, !password.contains(where: { $0.isNewline })
      else { throw Problem("Enter the full HTTPS WebDAV endpoint, username and app password.") }
      let obscured = try run(["obscure", "-"], input: password, capture: true)
      try DriveSecrets.add(
        item.remote,
        String(decoding: obscured, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
      params += [
        "url", url.absoluteString, "vendor", item.provider == .nextcloud ? "nextcloud" : "other",
        "user", user,
      ]
    case .google:
      item.source = nil
      guard let desktop else { throw Problem("Google sign-in is unavailable in this build.") }
      item.sharedGoogleClient = false
      params += ["scope", "drive", "client_id", desktop.clientID]
      if testKey == nil { try DriveSecrets.add(item.remote, desktop.clientSecret) }
    case .dropbox:
      try check(!clients.dropbox.isEmpty, "Dropbox sign-in is unavailable in this build.")
      params += ["client_id", clients.dropbox]
    case .microsoft:
      try check(UUID(uuidString: clients.oneDrive) != nil, "Invalid OneDrive registration.")
      params += [
        "client_id", clients.oneDrive, "access_scopes", "Files.ReadWrite offline_access",
        "config_type", "onedrive",
      ]
    case .box:
      try check(
        clients.box.range(of: #"^[a-zA-Z0-9_-]{1,128}$"#, options: .regularExpression) != nil,
        "Invalid Box registration.")
      item.boxClientID = nil
      params += [
        "client_id", clients.box, "auth_url", DriveClients.boxService + "/authorize",
        "token_url", DriveClients.boxService + "/token",
      ]
    }
    do {
      let provider = item.provider.rawValue
      try login.run(
        task(params, using: [item]), provider: provider, browser: item.provider.browserSignIn)
      try login.checkCancellation()
      verifying()
      try login.run(
        task(["lsf", item.remote + ":", "--max-depth", "1"], using: [item]),
        provider: provider, browser: false, timeout: 90)
      try login.checkCancellation()
      try JSONEncoder().encode(old + [item]).write(to: accountsURL, options: .atomic)
      return old + [item]
    } catch {
      _ = try? run(["config", "delete", item.remote])
      if item.hasKeychainEntry && !(testKey != nil && item.provider == .google) {
        try? DriveSecrets.remove(item.remote)
      }
      throw error
    }
  }

  func remove(_ item: DriveAccount) throws -> [DriveAccount] {
    let old = try accounts()
    try check(!mounted && old.contains(item), "Eject and reload Cloud Drive first.")
    try check(
      try DriveCache(root: cache).pending == 0,
      "Reconnect to finish pending uploads before removing an account.")
    let updated = old.filter { $0.id != item.id }
    try run(["config", "delete", item.remote])
    if item.hasKeychainEntry {
      try DriveSecrets.remove(item.remote)
    }
    for dir in ["vfs", "vfsMeta"] {
      let path = cache.child(dir + "/floppy").child(item.name)
      if path.exists { try fm.removeItem(at: path) }
    }
    try JSONEncoder().encode(updated).write(to: accountsURL, options: .atomic)
    return updated
  }

  // Avoid stat() on a busy or disconnected network volume.
  var mounted: Bool { mountedVolume != nil }
  var showsRawServer: Bool {
    guard let volume = mountedVolume else { return false }
    return volume.f_flags & UInt32(MNT_DONTBROWSE) == 0
  }
  var legacyMount: Bool {
    guard var volume = mountedVolume else { return false }
    return withUnsafeBytes(of: &volume.f_mntfromname) {
      String(cString: $0.baseAddress!.assumingMemoryBound(to: CChar.self)) == "localhost:/"
    }
  }

  private var mountedVolume: statfs? {
    guard let pathBuffer = realpath(root.path, nil) else { return nil }
    defer { free(pathBuffer) }
    let target = String(cString: pathBuffer) + "/Floppy"
    var list: UnsafeMutablePointer<statfs>?
    let count = getmntinfo_r_np(&list, MNT_NOWAIT)
    guard let list else { return nil }
    defer { free(list) }
    for i in 0..<Int(count) {
      var entry = list[i]
      let path = withUnsafeBytes(of: &entry.f_mntonname) {
        String(cString: $0.baseAddress!.assumingMemoryBound(to: CChar.self))
      }
      if path == target { return entry }
    }
    return nil
  }

  private static func secureDirectory(_ dir: URL) throws {
    let fd = open(dir.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    guard fd >= 0 else { throw Problem("Couldn’t open the private Cloud Drive folder.") }
    defer { close(fd) }
    var info = stat()
    try check(
      fstat(fd, &info) == 0 && info.st_uid == geteuid()
        && (info.st_mode & 0o777 == 0o700 || fchmod(fd, 0o700) == 0)
        && fstat(fd, &info) == 0 && info.st_mode & 0o777 == 0o700,
      "Cloud Drive requires folders owned by your Mac account with private permissions.")
  }

  private struct MountOwner: Codable {
    let pid: Int32
    let device: Int32
    let kind: Int32
    var socket: UUID?
    var volumeName: String?
  }

  // Keep the address short enough for sockaddr_un. Use a new private directory
  // for each mount. Never reuse a pathname after a crash or accept a path from disk.
  static func socketURL(_ id: UUID) -> URL {
    URL(fileURLWithPath: "/private/tmp").child("Floppy-" + id.uuidString).child("drive.sock")
  }

  private static func removeSocket(_ id: UUID) {
    let socket = socketURL(id)
    var info = stat()
    guard lstat(socket.parent.path, &info) == 0, info.st_uid == geteuid(),
      info.st_mode & S_IFMT == S_IFDIR, info.st_mode & 0o777 == 0o700 else { return }
    if lstat(socket.path, &info) == 0, info.st_uid == geteuid(), info.st_mode & S_IFMT == S_IFSOCK {
      unlink(socket.path)
    }
    rmdir(socket.parent.path)
  }

  private func clearOwner() {
    if let data = try? Data(contentsOf: ownerFile),
      let owner = try? JSONDecoder().decode(MountOwner.self, from: data), let id = owner.socket {
      Self.removeSocket(id)
    }
    try? fm.removeItem(at: ownerFile)
  }

  private var ownerFile: URL { root.child("MountOwner.json") }

  var ownerRunning: Bool {
    guard let data = try? Data(contentsOf: ownerFile),
      let owner = try? JSONDecoder().decode(MountOwner.self, from: data),
      owner.pid > 1, let id = owner.socket else { return false }
    var info = stat()
    return lstat(Self.socketURL(id).path, &info) == 0 && info.st_mode & S_IFMT == S_IFSOCK
      && (kill(owner.pid, 0) == 0 || errno == EPERM)
  }

  // A killed NFS process can leave a mount that cannot reply to normal eject.
  // Never infer death from a slow provider, an old heartbeat or a network outage.
  var stoppedMount: Bool {
    guard let data = try? Data(contentsOf: ownerFile),
      let owner = try? JSONDecoder().decode(MountOwner.self, from: data),
      owner.pid > 1, kill(owner.pid, 0) == -1, errno == ESRCH,
      var volume = mountedVolume,
      volume.f_fsid.val.0 == owner.device, volume.f_fsid.val.1 == owner.kind,
      volume.f_owner == getuid()
    else { return false }
    let source = withUnsafeBytes(of: &volume.f_mntfromname) {
      String(cString: $0.baseAddress!.assumingMemoryBound(to: CChar.self))
    }
    let type = withUnsafeBytes(of: &volume.f_fstypename) {
      String(cString: $0.baseAddress!.assumingMemoryBound(to: CChar.self))
    }
    // Older private mounts exported "/" without a label.
    let expected = owner.socket.map {
      "<" + Self.socketURL($0).path + ">:/" + (owner.volumeName ?? "")
    } ?? "localhost:/"
    return type == "nfs" && source == expected
  }

  func detachStoppedMount() throws {
    guard stoppedMount else { return }
    // The helper is gone. Keep all bytes and dirty metadata for the next start.
    try check(
      unmount(mount.path, MNT_FORCE) == 0 && !mounted,
      "The Cloud Drive helper stopped. Close its files, eject the volume in Finder and reconnect.")
    clearOwner()
  }

  // A dedicated, read-only export scoped to one explicitly trusted game folder.
  // It has no VFS file cache, upload queue or access to the other accounts.
  var gameDisk: CloudDisk { CloudDisk(root: root.child("Game Stream"), binary: binary) }

  // Launch Services can deliver a folder to a game as a document. A mount
  // root is a volume instead, so expose exactly one ordinary child directory.
  var streamedFolder: URL { gameDisk.mount.appendingPathComponent("Game", isDirectory: true) }

  func streamGame(_ game: CloudWorkspace) throws -> (Process, URL) {
    let drive = gameDisk
    try drive.detachStoppedMount()
    try check(!drive.mounted, "End the current game stream first.")
    let account = try game.provider(self)
    _ = try game.application(in: game.resolve(self))
    try check(try DriveCache(root: cache).pending == 0 && activity()?.pending == 0,
              "Wait for all Cloud Drive uploads to finish before playing.")
    for directory in [drive.root, drive.mount] {
      try fm.createDirectory(at: directory, withIntermediateDirectories: true,
                             attributes: [.posixPermissions: 0o700])
      try Self.secureDirectory(directory)
    }
    try check(try DriveCache.names(in: drive.mount).isEmpty, "The private game mount is occupied.")
    let socketID = UUID()
    let socket = Self.socketURL(socketID)
    try check(mkdir(socket.parent.path, 0o700) == 0, "Couldn’t create a private game connection.")
    var started = false
    defer { if !started { Self.removeSocket(socketID) } }
    // combine takes a space-delimited CSV list. Quote one mapping, including
    // any spaces and literal quotes in the remote folder name.
    try check(!game.folder.contains(where: { $0.isNewline }), "Rename this game folder without line breaks.")
    let mapping = "Game=" + account.remote + ":" + game.folder
    let upstream = "\"" + mapping.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    let process = try task([
      "nfsmount", ":combine:", drive.mount.path, "--addr", socket.path, "--combine-upstreams", upstream,
      "-o", "ro,nobrowse,nosuid,nodev,locallocks,soft,timeo=50,retrans=4,noappledouble,noapplexattr,actimeo=1,nonegnamecache,rsize=1048576",
      "--read-only", "--file-perms", "0500", "--dir-perms", "0500", "--umask", "077",
      "--vfs-cache-mode", "off", "--vfs-read-wait", "0", "--buffer-size", "0", "--vfs-read-chunk-size", "1Mi",
      "--vfs-read-chunk-size-limit", "1Mi", "--vfs-read-ahead", "0"
    ], using: [account])
    process.environment?["FLOPPY_RANGE_READS"] = "1"
    process.environment?["FLOPPY_GAME_STREAM"] = "1"
    process.terminationHandler = { _ in Self.removeSocket(socketID) }
    try process.run()
    for _ in 0..<300 {
      if !process.isRunning { break }
      if let volume = drive.mountedVolume {
        started = true
        do {
          let flags = UInt32(MNT_RDONLY | MNT_NOSUID | MNT_NODEV)
          try check(volume.f_flags & flags == flags && volume.f_flags & UInt32(MNT_NOEXEC) == 0,
                    "The Mac can’t run games from this cloud folder.")
          let owner = MountOwner(pid: process.processIdentifier, device: volume.f_fsid.val.0,
                                 kind: volume.f_fsid.val.1, socket: socketID)
          try JSONEncoder().encode(owner).write(to: drive.ownerFile, options: .atomic)
          return (process, try game.application(in: streamedFolder))
        } catch {
          try? drive.eject()
          throw error
        }
      }
      Thread.sleep(forTimeInterval: 0.1)
    }
    if process.isRunning { process.terminate() }
    process.waitUntilExit()
    throw Problem("Couldn’t stream this game. Check the connection and game folder.")
  }

  static let cacheDurations = [1, 3, 7, 14, 30]

  func start(limit: Int, streamReads: Bool = false, volume: FinderVolume = .standard,
             cacheDays: Int = 7, readOnly: Bool = false, preload: Bool? = nil) throws -> Process {
    try check(Self.cacheDurations.contains(cacheDays), "Choose a supported cache duration.")
    try detachStoppedMount()
    try check(!ownerRunning, "Waiting for the previous storage helper to finish.")
    try check(!mounted, "Cloud Drive is already mounted. Eject it in Finder before reconnecting.")
    try prepare()
    // rclone removes corrupt entries on reload. Stop before a damaged
    // metadata record can cost someone their only copy of an unsent edit.
    _ = try DriveCache(root: cache, beforeMount: true)
    for path in [report, refreshRequest] where path.exists {
      _ = try Stamp(path)
      try fm.removeItem(at: path)
    }
    let items = try accounts()
    try check(!items.isEmpty, "Add at least one account.")
    for item in items where item.provider == .folder {
      guard let source = item.source, (try? Location.fingerprint(source)) == item.identity else {
        throw Problem("Reconnect the original folder for \(item.name).")
      }
    }
    try check(
      try DriveCache.names(in: mount).isEmpty,
      "The mount folder contains local files. Move them out before connecting.")
    let upstreams = items.map { "\"\($0.name)=\($0.remote):\"" }.joined(separator: " ")
    // Keep the same VFS name across restarts so dirty cache blocks are replayed.
    try run(["config", "create", "floppy", "combine", "upstreams", upstreams, "--no-output"])
    let socketID = UUID()
    let socket = Self.socketURL(socketID)
    try check(mkdir(socket.parent.path, 0o700) == 0, "Couldn’t create a private Finder connection.")
    var started = false
    defer { if !started { Self.removeSocket(socketID) } }
    try Self.secureDirectory(socket.parent)
    // Finder would otherwise group the volume under the raw "<" socket server.
    // The export name supplies the volume label without changing the mount path.
    var mountOptions =
      "nobrowse,noexec,nosuid,nodev,locallocks,soft,timeo=50,retrans=4,noappledouble,noapplexattr,actimeo=1,nonegnamecache"
    // Batch directory attributes for Finder. Keep file reads bounded for
    // thumbnail probes while allowing larger reads in streaming mode.
    mountOptions += ",rdirplus,dsize=131072,rsize=" + (streamReads ? "1048576" : "131072")
    if readOnly { mountOptions += ",ro" }
    let p = try task(
      [
        "nfsmount", "floppy:", mount.path, "--addr", socket.path,
        "--nfs-mount-path", volume.export, "-o", mountOptions,
        "--vfs-cache-mode", streamReads ? "writes" : "full",
        "--vfs-cache-max-size", "\(limit)Gi", "--vfs-cache-max-age",
        "\(cacheDays * 24)h",
        "--vfs-cache-min-free-space", "1Gi", "--vfs-cache-poll-interval", "10s",
        "--vfs-write-back", "2s", "--buffer-size", "0", "--vfs-fast-fingerprint",
        "--vfs-read-chunk-size", "1Mi", "--vfs-read-chunk-size-limit", "1Mi", "--vfs-read-ahead",
        "0",
        "--poll-interval", "5s", "--dir-cache-time", "10s", "--umask", "077",
      ] + (readOnly ? ["--read-only"] : []), using: items)
    if streamReads { p.environment?["FLOPPY_RANGE_READS"] = "1" }
    if let google = items.first(where: { $0.provider == .google }) {
      p.environment?["FLOPPY_FIRST_FOLDER"] = google.name
      if preload ?? (testKey == nil && UserDefaults.standard.object(forKey: "prefetchDriveFolders") as? Bool != false) {
        let folders = items.filter { $0.provider == .google }.map(\.name)
        p.environment?["FLOPPY_GOOGLE_FOLDERS"] = String(decoding: try JSONEncoder().encode(folders), as: UTF8.self)
        p.environment?["FLOPPY_WARM_CHILDREN"] = "1"
      }
    }
    p.environment?["FLOPPY_EXPORT"] = volume.export
    p.environment?["FLOPPY_STATUS_DIR"] = root.path
    p.environment?["FLOPPY_REMOTES"] = items.map(\.remote).joined(separator: " ")
    p.terminationHandler = { _ in Self.removeSocket(socketID) }
    try p.run()
    for _ in 0..<300 {
      if !p.isRunning { break }
      if let mounted = mountedVolume {
        let owner = MountOwner(
          pid: p.processIdentifier, device: mounted.f_fsid.val.0, kind: mounted.f_fsid.val.1,
          socket: socketID, volumeName: volume.name)
        started = true
        // Recording a recovery hint must never interrupt a newly mounted writer.
        try? JSONEncoder().encode(owner).write(to: ownerFile, options: .atomic)
        return p
      }
      Thread.sleep(forTimeInterval: 0.1)
    }
    if p.isRunning { p.terminate() }
    p.waitUntilExit()
    throw Problem("Finder couldn’t mount Floppy. Check the network and your account access.")
  }

  func eject() throws {
    guard let initial = mountedVolume else { return }
    // AVFoundation can briefly hold the last descriptor after a movie window closes.
    // Retry a normal eject only on this same volume. Recheck the write queue every time.
    for delay in [0.0, 0.15, 0.35, 0.65, 1.0] {
      if delay > 0 { Thread.sleep(forTimeInterval: delay) }
      guard let current = mountedVolume else { return }
      try check(current.f_fsid.val.0 == initial.f_fsid.val.0 &&
        current.f_fsid.val.1 == initial.f_fsid.val.1, "The drive reconnected. Check it before ejecting.")
      try check(
        try DriveCache(root: cache).pending == 0 && (activity()?.pending ?? 0) == 0,
        "Uploads are still pending. Keep Cloud Drive connected and retry after they finish.")
      let p = Process()
      p.executableURL = URL(fileURLWithPath: "/sbin/umount")
      p.arguments = [mount.path]
      p.standardError = FileHandle.nullDevice
      try p.run()
      p.waitUntilExit()
      if !mounted {
        clearOwner()
        return
      }
    }
    throw Problem("Close open files and windows on Cloud Drive and try ejecting again.")
  }

  // Read back through a separate provider connection, bypassing the mounted VFS cache.
  func upload(_ file: Item, to item: DriveAccount, batch: UUID, progress: ProgressHandler) throws
    -> String
  {
    try verifiedUpload(file, to: item, batch: batch, progress: progress).path
  }

  func verifiedUpload(_ file: Item, to item: DriveAccount, batch: UUID, progress: ProgressHandler,
                      operation: DriveRead? = nil) throws -> (path: String, hash: String) {
    try check(
      try accounts().contains(item) && item.provider != .folder && file.stamp.matches(file.url),
      "Check the original file and account.")
    let folder = "Floppy Archive/" + batch.uuidString
    let relative = folder + "/" + file.name
    let remote = item.remote + ":" + relative
    let expected = try digest(file.url, progress: progress)
    let upload = try task(
      ["copyto", file.url.path, remote, "--immutable", "--no-traverse"], using: [item])
    try upload.run()
    do {
      while upload.isRunning {
        try progress(0, "Uploading " + file.name)
        Thread.sleep(forTimeInterval: 0.25)
      }
    } catch {
      if upload.isRunning { upload.terminate() }
      throw error
    }
    try check(
      upload.terminationStatus == 0 && file.stamp.matches(file.url),
      "Upload incomplete or source changed. The original was kept.")
    let read = try task(["cat", remote, "--retries", "1"], using: [item])
    let pipe = Pipe()
    read.standardOutput = pipe
    if let operation { try operation.start(read) } else { try read.run() }
    defer {
      try? pipe.fileHandleForReading.close()
      if read.isRunning { read.terminate() }
      read.waitUntilExit()
      try? operation?.finish()
    }
    var hash = SHA256()
    var count: Int64 = 0
    while try autoreleasepool(invoking: {
      guard let chunk = try pipe.fileHandleForReading.read(upToCount: block), !chunk.isEmpty
      else { return false }
      count += Int64(chunk.count)
      try check(count <= file.size, "Remote size mismatch. Original kept.")
      hash.update(data: chunk)
      try progress(count, "Verifying cloud copy")
      return true
    }) {}
    read.waitUntilExit()
    try operation?.checkCancellation()
    try check(
      read.terminationStatus == 0 && count == file.size && hex(hash.finalize()) == expected
        && file.stamp.matches(file.url), "Remote verification failed. Original kept.")
    return (item.name + "/" + relative, expected)
  }

  func downloadWorkspace(_ snapshot: WorkspaceBackup, to target: URL, job: WorkspaceJob) throws {
    guard let account = try accounts().first(where: { $0.id == snapshot.account && $0.provider != .folder })
    else { throw Problem("This backup account is disconnected. Download its archive directly from the provider.") }
    try check(!target.exists && snapshot.filename == URL(fileURLWithPath: snapshot.filename).name,
              "Invalid workspace backup.")
    job.report("Downloading from " + account.name)
    let remote = account.remote + ":" + snapshot.path
    let process = try task(["copyto", remote, target.path, "--immutable", "--no-traverse"], using: [account])
    try job.operation.start(process)
    process.waitUntilExit()
    try job.operation.finish()
    try check(process.terminationStatus == 0 && (try Stamp(target)).size == snapshot.archiveSize
              && (try digest(target, progress: job.progress)) == snapshot.archiveHash,
              "Couldn’t verify the downloaded backup. Check the account and original archive.")
  }

  func shortcutTarget(_ path: String, size: Int64, progress: ProgressHandler) throws -> URL {
    try check(mounted, "Mount Cloud Drive to create the Finder shortcut.")
    let target = mount.child(path)
    // An independent upload can finish while the mount still has a cached directory listing.
    try? refresh()
    let deadline = Date().addingTimeInterval(15)
    repeat {
      try progress(0, "Locating the cloud file in Finder")
      if (try? Stamp(target).size) == size { return target }
      Thread.sleep(forTimeInterval: 0.25)
    } while Date() < deadline && mounted
    throw Problem("Finder couldn’t open the verified cloud file. The original was kept.")
  }

  struct Name: Decodable {
    let Path: String
    let Size: Int64
  }
  func listing(_ item: DriveAccount, operation: DriveRead? = nil) throws -> [Name] {
    let data = try run(
      [
        "lsjson", item.remote + ":", "-R", "--files-only", "--no-modtime", "--no-mimetype",
        "--exclude", "**/.*/**", "--exclude", "**/.*", "--exclude-if-present", Vault.header,
      ],
      using: [item], capture: true, timeout: 3600, listing: operation)
    return try JSONDecoder().decode([Name].self, from: data)
  }
}

// A bounded, metadata-only sample of the current Finder mount. Return timings,
// never the names used to navigate, and never follow a symbolic link.
struct DriveSpeed {
  var root: Double
  var branches = [Double]()
  var nested = [Double]()
  var repeats = [Double]()

  static func median(_ values: [Double]) -> Double? {
    let sorted = values.sorted(), n = values.count
    guard n > 0 else { return nil }
    return (sorted[(n - 1) / 2] + sorted[n / 2]) / 2
  }

  static func measure(_ disk: CloudDisk, account: DriveAccount) throws -> Self {
    try account.validate([])
    try check(try account.provider == .google && disk.mounted && disk.accounts().contains(account),
              "Reconnect this Google account and try again.")
    func read(_ folder: URL, limit: Int = 0) throws -> (Double, [URL]) {
      try Task.checkCancellation()
      let start = DispatchTime.now().uptimeNanoseconds
      let names = try DriveCache.names(in: folder)
      let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
      var children = [URL]()
      for name in names.prefix(50) {
        if children.count == limit { break }
        try Task.checkCancellation()
        guard !name.hasPrefix(".") else { continue }
        let path = folder.appendingPathComponent(name, isDirectory: false)
        var info = stat()
        if lstat(path.path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR {
          children.append(path)
        }
      }
      return (ms, children)
    }
    let (root, branches) = try read(disk.mount.appendingPathComponent(account.name, isDirectory: true), limit: 4)
    var result = Self(root: root)
    for branch in branches {
      let (time, folders) = try read(branch, limit: 2)
      result.branches.append(time)
      for folder in folders {
        result.nested.append(try read(folder).0)
        result.repeats.append(try read(folder).0)
      }
    }
    try check(disk.mounted, "The drive disconnected during the check.")
    return result
  }
}
