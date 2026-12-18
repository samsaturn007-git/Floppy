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
    else { throw Problem("Allow Floppy to read its Cloud Drive key in Keychain, then try again.") }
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
  }
  let pending, uploading, retrying: Int
  let space: [String: Space]
}

struct DriveCache {
  struct Entry: Identifiable, Equatable {
    let id: String, file: URL, date: Date, size: Int64
    let dirty: Bool
  }
  var pending = 0
  var bytesUsed: Int64 = 0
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
      if item.Dirty && !finderMetadata { pending += 1 }
      let file = root.child("vfs/floppy").child(relative)
      var s = stat()
      guard lstat(file.path, &s) == 0, s.st_mode & S_IFMT == S_IFREG else {
        if beforeMount && item.Dirty && !finderMetadata {
          throw Problem(
            "A pending save is missing its cached data. Preserve the cache and check your backup before reconnecting."
          )
        }
        continue
      }
      bytesUsed += s.st_blocks * 512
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

// Cancellation is restricted to metadata reads. Never interrupt the write-back process.
final class DriveListing {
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
  func cancel() {
    lock.withLock {
      cancelled = true
      if let active, active.isRunning { active.terminate() }
    }
  }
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
  var mount: URL { root.child("Floppy") }
  var config: URL { root.child("connections.conf") }
  var cache: URL { root.child("Storage") }
  var accountsURL: URL { root.child("Accounts.json") }
  var report: URL { root.child("Live.json") }
  var refreshRequest: URL { root.child("Refresh") }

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
    process.arguments = [
      "--config", config.path, "--cache-dir", cache.path,
      "--contimeout", "12s", "--timeout", "1m", "--retries", "2", "--low-level-retries", "3",
    ]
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
    listing: DriveListing? = nil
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
    let expected = owner.socket.map { "<" + Self.socketURL($0).path + ">:/" } ?? "localhost:/"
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

  func start(limit: Int) throws -> Process {
    try detachStoppedMount()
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
    let p = try task(
      [
        "nfsmount", "floppy:", mount.path, "--addr", socket.path,
        "-o",
        "noexec,nosuid,nodev,locallocks,soft,timeo=50,retrans=4,noappledouble,noapplexattr,actimeo=1,nonegnamecache",
        "--vfs-cache-mode", "full", "--vfs-cache-max-size", "\(limit)Gi", "--vfs-cache-max-age",
        "168h",
        "--vfs-cache-min-free-space", "1Gi", "--vfs-cache-poll-interval", "1m",
        "--vfs-write-back", "2s", "--buffer-size", "0", "--vfs-fast-fingerprint",
        "--vfs-read-chunk-size", "1Mi", "--vfs-read-chunk-size-limit", "1Mi", "--vfs-read-ahead",
        "0",
        "--poll-interval", "5s", "--dir-cache-time", "10s", "--umask", "077",
      ], using: items)
    p.environment?["FLOPPY_STATUS_DIR"] = root.path
    p.environment?["FLOPPY_REMOTES"] = items.map(\.remote).joined(separator: " ")
    p.terminationHandler = { _ in Self.removeSocket(socketID) }
    try p.run()
    for _ in 0..<300 {
      if !p.isRunning { break }
      if let volume = mountedVolume {
        let owner = MountOwner(
          pid: p.processIdentifier, device: volume.f_fsid.val.0, kind: volume.f_fsid.val.1,
          socket: socketID)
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
    try read.run()
    defer { if read.isRunning { read.terminate() } }
    var hash = SHA256()
    var count: Int64 = 0
    while let chunk = try pipe.fileHandleForReading.read(upToCount: block), !chunk.isEmpty {
      count += Int64(chunk.count)
      try check(count <= file.size, "Remote size mismatch. Original kept.")
      hash.update(data: chunk)
      try progress(count, "Verifying cloud copy")
    }
    read.waitUntilExit()
    try check(
      read.terminationStatus == 0 && count == file.size && hex(hash.finalize()) == expected
        && file.stamp.matches(file.url), "Remote verification failed. Original kept.")
    return item.name + "/" + relative
  }

  struct Name: Decodable {
    let Path: String
    let Size: Int64
  }
  func listing(_ item: DriveAccount, operation: DriveListing? = nil) throws -> [Name] {
    let data = try run(
      [
        "lsjson", item.remote + ":", "-R", "--files-only", "--no-modtime", "--no-mimetype",
        "--exclude", "**/.*/**", "--exclude", "**/.*", "--exclude-if-present", Vault.header,
      ],
      using: [item], capture: true, timeout: 3600, listing: operation)
    return try JSONDecoder().decode([Name].self, from: data)
  }
}
