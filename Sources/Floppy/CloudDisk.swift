import Core
import CryptoKit
import Darwin
import Foundation
import Security
import LocalAuthentication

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
  var label: String?
  var source: URL?
  var identity: String?
  // Sign-in can rotate the encrypted helper section without changing the
  // permanent account ID used by jobs, shortcuts, conflicts or offline data.
  var credentialID: UUID?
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
      $0.name.localizedCaseInsensitiveCompare(value) == .orderedSame || $0.displayName.localizedCaseInsensitiveCompare(value) == .orderedSame
    }) {
      value = base + " " + String(number)
      number += 1
    }
    return value
  }
  var remote: String { "f" + (credentialID ?? id).uuidString.replacingOccurrences(of: "-", with: "").lowercased() }

  func validate(_ others: [DriveAccount]) throws {
    try check(
      !name.isEmpty && name.utf8.count <= 64 && name == name.trimmingCharacters(in: .whitespaces)
        && name.allSatisfy { $0.isLetter || $0.isNumber || " -_".contains($0) },
      "Use letters, numbers, spaces, hyphens or underscores for the folder name.")
    try check(
      !others.contains {
        $0.id == id || $0.remote == remote || $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame
          || $0.displayName.localizedCaseInsensitiveCompare(name) == .orderedSame
      },
      "Choose a different folder name for this account.")
  }
}

struct DriveKeyUnavailable: LocalizedError {
  var errorDescription: String? { "Cloud Drive is locked. Choose Mount in Finder to allow Keychain access. Your saved accounts are unchanged." }
}

// The configuration helper and the mount both need the same credentials.
// Reuse each key only within one synchronous operation, never between mounts.
private final class DriveKeyRequest: @unchecked Sendable {
  @TaskLocal static var current: DriveKeyRequest?
  let interactive: Bool
  private let lock = NSLock()
  private var values = [String: String]()

  init(interactive: Bool) { self.interactive = interactive }

  func read(_ account: String, load: () throws -> String) rethrows -> String {
    try lock.withLock {
      if let value = values[account] { return value }
      let value = try load()
      values[account] = value
      return value
    }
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
    guard let request = DriveKeyRequest.current else {
      return try load(account, create: create, interactive: true)
    }
    return try request.read(account) {
      try load(account, create: create, interactive: request.interactive)
    }
  }

  private static func load(_ account: String, create: Bool, interactive: Bool) throws -> String {
    var q = query(account)
    if !interactive {
      let context = LAContext()
      context.interactionNotAllowed = true
      q[kSecUseAuthenticationContext as String] = context
    }
    q[kSecReturnData as String] = true
    var result: CFTypeRef?
    let status = SecItemCopyMatching(q as CFDictionary, &result)
    if status == errSecItemNotFound && create && interactive {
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
    var checked: Int64? = nil
    var measured: Date? { checked.map { Date(timeIntervalSince1970: Double($0) / 1000) } }
  }
  struct Preload: Decodable, Equatable {
    let loaded, pending: Int
    let paused: Bool
  }
  var preload: Preload? = nil
  var issues: [String: Int]? = nil
  var stale: [String: Int64]? = nil
  var denied: [String: Bool]? = nil
  var ranges: [String: Bool]? = nil
  var listing: Int? = nil
  let pending, uploading, retrying: Int
  let space: [String: Space]
}

struct DriveOfflineCopy: Codable, Identifiable, Equatable {
  let id: UUID, account: UUID, path: String, saved: Date, size: Int64
  var digest: String? = nil

  func file(in folder: URL) -> URL {
    folder.child(id.uuidString).child("File").child((path as NSString).lastPathComponent)
  }
}

struct DriveConflict: Codable, Identifiable, Equatable {
  let original: String
  let copy: String
  let account: UUID
  var id: String { hex(SHA256.hash(data: Data((account.uuidString + "/" + copy).utf8))) }
  var name: String { (copy as NSString).lastPathComponent }

  func matches(_ item: DriveAccount) -> Bool {
    account == item.id && copy.hasPrefix(item.name + "/")
  }

  static func read(_ cache: URL) throws -> [Self] {
    let directory = cache.child("FloppyConflicts")
    guard directory.exists else { return [] }
    _ = try Stamp(directory, directory: true)
    return try DriveCache.names(in: directory).sorted().compactMap { filename in
      guard filename.hasSuffix(".json") else { return nil }
      let file = directory.child(filename)
      guard let stamp = try? Stamp(file), stamp.size <= 65536,
        let data = try? Data(contentsOf: file), let event = try? JSONDecoder().decode(Self.self, from: data),
        filename == event.id + ".json", event.original != event.copy,
        DriveFile.allowed(event.original), DriveFile.allowed(event.copy),
        (event.original as NSString).deletingLastPathComponent == (event.copy as NSString).deletingLastPathComponent
      else { return nil }
      return event
    }
  }
}

struct DriveCache {
  struct Entry: Identifiable, Equatable {
    let id: String, file: URL, date: Date, size: Int64
    let dirty: Bool
  }
  struct Download: Identifiable, Equatable {
    let id: String, metadata: String, stamp: Stamp, lastUse: Date, allocated: Int64, complete: Bool
  }
  var clean = [Download]()
  var pending = 0
  var bytesUsed: Int64 = 0
  var pendingBytes: Int64 = 0
  private(set) var completePending = 0
  var recent = [Entry]()
  var unsent = [Entry]()
  var conflicts = [DriveConflict]()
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
  init(root: URL, beforeMount: Bool = false, planning: Bool = false) throws {
    conflicts = (try? DriveConflict.read(root)) ?? []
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
        let data = try? Data(contentsOf: record),
        let item = try? JSONDecoder().decode(Metadata.self, from: data)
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
      let complete = s.st_size == item.Size && (item.Size == 0
        || (item.Rs?.count == 1 && item.Rs?.first?.Pos == 0 && item.Rs?.first?.Size == item.Size))
      if planning, !item.Dirty, allocated > 0, s.st_nlink == 1, DriveFile.allowed(relative),
         let fileStamp = try? Stamp(file), fileStamp.device == stamp.device {
        let privateBytes = RoomSource.reclaimable(file, allocated: allocated)
        if privateBytes > 0 {
          clean.append(Download(id: relative, metadata: hex(SHA256.hash(data: data)), stamp: fileStamp,
            lastUse: Date(timeIntervalSince1970: Double(s.st_atimespec.tv_sec)), allocated: privateBytes,
            complete: complete))
        }
      }
      guard complete else { continue }
      if pendingSave { completePending += 1 }
      guard !relative.split(separator: "/").contains(where: { $0.first == "." })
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
  var simulatedAlias = false
  #if M2_FIELD
    var fieldGoogleID: String?
  #endif
  var clients = DriveClients.registered
  var boxSecret: @Sendable (String) throws -> String = { id in
    do { return try DriveSecrets.read("Box-" + id) } catch {
      if DriveKeyRequest.current?.interactive == false { throw DriveKeyUnavailable() }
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
    // Earlier versions did not store a digest. Only unpin those snapshots
    // after an explicit online comparison against the original account.
    if copy.digest == nil {
      try withAccountLock(copy.account) {
        guard let account = try accounts().first(where: { $0.id == copy.account }) else {
          throw Problem("Reconnect the original account to verify this older copy.")
        }
        let remote = account.remote + ":" + copy.path
        let operation = DriveRead()
        let before = try offlineSource(remote, account: account, operation: operation)
        try check(before.Size == copy.size && !before.IsDir, "Cloud file changed. Keep the older snapshot.")
        let expected = try readDigest(remote, size: copy.size, account: account, progress: { _, _ in }, operation: operation)
        try check(try offlineSource(remote, account: account, operation: operation) == before,
                  "Cloud file changed. Keep the older snapshot.")
        try unpin(copy, expected: expected)
      }
    } else if let expected = copy.digest {
      try unpin(copy, expected: expected)
    }
  }

  private func unpin(_ copy: DriveOfflineCopy, expected: String) throws {
    try withOfflineLock {
      guard try offlineCopies().contains(copy) else { throw Problem("The offline record changed.") }
      let file = try offlineFile(copy)
      let stamp = try Stamp(file)
      try check(try RoomSource.closed(file) && Core.digest(file) == expected
        && stamp.matches(file), "Open or changed snapshot. Keep this copy and check it in Finder.")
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

  struct OfflineSource: Codable, Equatable {
    let Size: Int64
    let IsDir: Bool
    let ID, ModTime: String?
    let Hashes: [String: String]?
  }

  struct Download: Codable, Identifiable, Equatable {
    let id: UUID
    let account: UUID
    let name: String
    let provider: DriveProvider
    let relative: String
    let source: OfflineSource
    var offset: Int64 = 0
    var prefixHash: String?
    var folder: String { ".pin-" + id.uuidString }
    var filename: String { (relative as NSString).lastPathComponent }
    func save(in stage: URL) throws {
      let record = stage.child("Pending.json")
      try JSONEncoder().encode(self).write(to: record, options: .atomic)
      let handle = try readHandle(record)
      defer { try? handle.close() }
      try handle.synchronize()
    }
  }

  // Only published UUID directories are openable copies. An interrupted pin
  // keeps its own private stage and the last fully synchronized prefix.
  func downloads() throws -> [Download] {
    guard offlineFolder.exists else { return [] }
    _ = try Stamp(offlineFolder, directory: true)
    return try DriveCache.names(in: offlineFolder).sorted().compactMap { name in
      guard name.hasPrefix(".pin-") else { return nil }
      let folder = offlineFolder.child(name)
      _ = try Stamp(folder, directory: true)
      let record = folder.child("Pending.json")
      try check(try Stamp(record).size <= 1 << 20, "Invalid download record.")
      let job = try JSONDecoder().decode(Download.self, from: Data(contentsOf: record))
      try check(job.folder == name && DriveFile.allowed(job.relative) && !job.source.IsDir
                && job.offset >= 0 && job.offset <= job.source.Size, "Invalid download record.")
      return job
    }
  }

  func discardDownload(_ job: Download) throws {
    try withOfflineLock {
      try check(try downloads().contains(job), "This download changed. Check Offline copies again.")
      let abandoned = offlineFolder.child(".download-" + job.id.uuidString)
      try publish(offlineFolder.child(job.folder), abandoned)
      try fm.removeItem(at: abandoned)
    }
  }

  private func checkBudget(_ job: Download, limit: Int64) throws {
    let existing = try offlineCopies()
    let queued = try downloads().filter { $0.id != job.id }
    try check(!existing.contains { $0.account == job.account && $0.path == job.relative }
              && !queued.contains { $0.account == job.account && $0.relative == job.relative },
              "A download already exists. Check Offline copies.")
    let remaining = queued.reduce(existing.reduce(max(0, limit)) { max(0, $0 - $1.size) }) {
      max(0, $0 - $1.source.Size)
    }
    try check(!job.source.IsDir && job.source.Size >= 0 && job.source.Size <= remaining,
              "This file exceeds the remaining offline copy budget.")
    let available = offlineFolder.free
    let reserve: Int64 = 1 << 30
    try check(available >= reserve && available - reserve >= job.source.Size - job.offset,
              "Make space on this Mac before keeping this file offline.")
  }

  func keepOffline(_ url: URL, limit: Int64, operation: DriveRead,
                   checkpoint: (Download) throws -> Void = { _ in }) throws {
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
    try withAccountLock(account.id) {
      try check(try accounts().contains(account), "Reconnect the original account.")
      try withOfflineLock {
        let source = try offlineSource(remote, account: account, operation: operation)
        let job = Download(id: UUID(), account: account.id, name: name, provider: account.provider,
                           relative: relative, source: source)
        try checkBudget(job, limit: limit)
        let staging = offlineFolder.child(".download-" + job.id.uuidString)
        let files = staging.child("File")
        try fm.createDirectory(at: files, withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        try createHandle(files.child(job.filename)).close()
        try job.save(in: staging)
        try publish(staging, offlineFolder.child(job.folder))
        try checkpoint(job)
        try receive(job, account: account, operation: operation, checkpoint: checkpoint)
      }
    }
  }

  func resumeDownload(_ job: Download, limit: Int64, operation: DriveRead,
                      checkpoint: (Download) throws -> Void = { _ in }) throws {
    try withAccountLock(job.account) {
      try withOfflineLock {
        guard mounted, let account = try accounts().first(where: {
          $0.id == job.account && $0.name == job.name && $0.provider == job.provider && $0.provider != .folder
        }) else { throw Problem("Reconnect the original account to resume this download.") }
        try check(try downloads().contains(job), "The download changed. Refresh Offline copies.")
        try checkBudget(job, limit: limit)
        try check(try offlineSource(account.remote + ":" + job.relative, account: account,
                                    operation: operation) == job.source,
                  "The cloud version changed. Discard the partial download and review the new version.")
        try receive(job, account: account, operation: operation, checkpoint: checkpoint)
      }
    }
  }

  private func receive(_ recorded: Download, account: DriveAccount, operation: DriveRead,
                       checkpoint: (Download) throws -> Void) throws {
    var job = recorded
    let remote = account.remote + ":" + job.relative
    let stage = offlineFolder.child(job.folder)
    let files = stage.child("File")
    _ = try Stamp(files, directory: true)
    let file = files.child(job.filename)
    let initial = try Stamp(file)
    var digest = SHA256()
    var count: Int64 = 0
    try check(initial.size >= job.offset, "Incomplete download record. Discard the partial download.")
    if job.offset > 0 {
      let input = try readHandle(file)
      defer { try? input.close() }
      while count < job.offset {
        try operation.checkCancellation()
        try autoreleasepool {
          guard let data = try input.read(upToCount: Int(min(Int64(block), job.offset - count))),
                !data.isEmpty else { throw Problem("Unreadable download. Discard the partial download.") }
          digest.update(data: data)
          count += Int64(data.count)
        }
      }
      try check(hex(digest.finalize()) == job.prefixHash && initial.matches(file),
                "The partial download changed. Discard it and start again.")
    }
    if count < job.source.Size {
      let fd = open(file.path, O_WRONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
      try check(fd >= 0, "Couldn’t reopen the partial download.")
      let output = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
      defer { try? output.close() }
      var info = stat()
      try check(fstat(fd, &info) == 0 && info.st_nlink == 1 && info.st_dev == initial.device
                && info.st_ino == initial.inode && info.st_mode & S_IFMT == S_IFREG,
                "The partial download was replaced.")
      try output.truncate(atOffset: UInt64(count))
      try output.seek(toOffset: UInt64(count))
      var args = ["cat", remote, "--buffer-size", "0", "--retries", "1"]
      if count > 0 { args += ["--offset", String(count)] }
      let read = try task(args, using: [account])
      let pipe = Pipe()
      read.standardOutput = pipe
      try operation.start(read)
      defer {
        try? pipe.fileHandleForReading.close()
        if read.isRunning { read.terminate() }
        read.waitUntilExit()
        try? operation.finish()
      }
      while try autoreleasepool(invoking: {
        try operation.checkCancellation()
        guard let data = try pipe.fileHandleForReading.read(upToCount: block), !data.isEmpty
        else { return false }
        count += Int64(data.count)
        try check(count <= job.source.Size, "The cloud file grew during download.")
        try output.write(contentsOf: data)
        digest.update(data: data)
        if count == job.source.Size || count - job.offset >= (job.offset == 0 ? 4 : 16) << 20 {
          try check(offlineFolder.free >= 1 << 30, "The Mac ran low on disk space.")
          try output.synchronize()
          job.offset = count
          job.prefixHash = hex(digest.finalize())
          try job.save(in: stage)
          try checkpoint(job)
        }
        return true
      }) {}
      read.waitUntilExit()
      try operation.finish()
      try check(read.terminationStatus == 0 && count == job.source.Size, "Incomplete download. Resume in Offline copies.")
    }
    try operation.checkCancellation()
    let expected = job.source.Hashes?.first { $0.key.lowercased() == "sha256" }?.value
    let reference: String
    if let expected, !expected.isEmpty { reference = expected.lowercased() }
    else {
      reference = try readDigest(remote, size: job.source.Size, account: account,
        progress: { _, _ in try operation.checkCancellation() }, operation: operation)
    }
    let hash = hex(digest.finalize())
    let sealed = try Stamp(file)
    try check(try sealed.key == initial.key && sealed.size == count && hash == reference
              && Core.digest(file, progress: { _, _ in try operation.checkCancellation() }) == reference,
              "The cloud download couldn’t be verified. Discard the partial download and try again.")
    try check(try offlineSource(remote, account: account, operation: operation) == job.source
              && sealed.matches(file), "The cloud file changed while downloading. Check both versions.")
    try check(offlineFolder.free >= 1 << 30, "The Mac ran low on disk space.")
    try fm.setAttributes([.posixPermissions: 0o400], ofItemAtPath: file.path)
    let copy = DriveOfflineCopy(id: job.id, account: account.id, path: job.relative,
                                saved: Date(), size: count, digest: reference)
    let manifest = stage.child("Copy.json")
    try JSONEncoder().encode(copy).write(to: manifest, options: .atomic)
    let receipt = try readHandle(manifest)
    try receipt.synchronize()
    try receipt.close()
    try operation.checkCancellation()
    try publish(stage, offlineFolder.child(job.id.uuidString))
  }

  private func offlineSource(_ remote: String, account: DriveAccount, operation: DriveRead,
                             transfer: Bool = false) throws
    -> OfflineSource
  {
    var args = ["lsjson", remote, "--stat", "--no-mimetype"]
    if account.provider == .google { args += ["--hash-type", "sha256"] }
    if transfer { args += ["--retries", "1"] }
    let data = try run(args, using: [account], capture: true, listing: operation, transfer: transfer)
    return try JSONDecoder().decode(OfflineSource.self, from: data)
  }

  func activity(now: Date = Date()) -> DriveActivity? {
    guard let stamp = try? Stamp(report), stamp.size <= 1 << 20,
      abs(stamp.date.timeIntervalSince(now)) < 40,
      let data = try? Data(contentsOf: report)
    else { return nil }
    return try? JSONDecoder().decode(DriveActivity.self, from: data)
  }

  private var retryRequest: URL { root.child("RetryAccount") }

  func retrySaves(_ item: DriveAccount) throws {
    try check(try mounted && accounts().contains(item), "Reconnect the account before retrying.")
    try Data(item.id.uuidString.utf8).write(to: retryRequest, options: .atomic)
    try refresh()
  }

  func refresh() throws {
    // After sleep the last report can be older than the normal heartbeat.
    try check(mounted && report.exists, "Reconnect Cloud Drive to refresh the Finder volume.")
    try Data().write(to: refreshRequest, options: .atomic)
  }

  // The heartbeat and a quota sample have different lifetimes. A request
  // consumed by the mount is not evidence that the provider has answered.
  func freshSpace(_ account: DriveAccount, progress: ProgressHandler) throws -> DriveActivity {
    let start = Date()
    let deadline = start.addingTimeInterval(26)
    var next = start
    repeat {
      try Task.checkCancellation()
      try progress(0, "Checking available space in " + account.name)
      if Date() >= next {
        try refresh()
        next = Date().addingTimeInterval(5)
      }
      if let report = activity(), let space = report.space[account.remote],
         let date = space.measured, date >= start, date <= Date(), space.stale != true { return report }
      Thread.sleep(forTimeInterval: 0.2)
    } while mounted && Date() < deadline
    throw Problem("No fresh quota confirmation. Reconnect Cloud Drive, then review the same account.")
  }

  private var releaseRequest: URL { root.child("ReleaseDownloads") }

  func cleanDownloads() throws -> [DriveCache.Download] {
    let inventory = try DriveCache(root: cache, planning: true)
    let connections = try accounts().filter { $0.provider != .folder }
    let pins = try offlineCopies()
    let conflicts = Set(inventory.conflicts.flatMap { [$0.original, $0.copy] })
    return inventory.clean.filter { entry in
      guard let account = connections.first(where: { entry.id.hasPrefix($0.name + "/") }),
            !conflicts.contains(entry.id) else { return false }
      return !pins.contains { $0.account == account.id && account.name + "/" + $0.path == entry.id }
    }.sorted { $0.lastUse == $1.lastUse ? $0.id < $1.id : $0.lastUse < $1.lastUse }
  }

  func releaseDownloads(_ entries: [DriveCache.Download], accounts reviewed: [DriveAccount]) throws {
    struct Request: Encodable {
      struct Entry: Encodable { let path, metadata: String }
      let until: Int64
      let entries: [Entry]
    }
    try check(try mounted && activity()?.pending == 0 && accounts() == reviewed && !entries.isEmpty
      && entries.count <= 1000, "Reconnect the same accounts and wait for saves. Select up to 1,000 downloads.")
    let available = try cleanDownloads()
    try check(try DriveCache(root: cache).pending == 0 && entries.allSatisfy(available.contains),
              "A download changed or has an unsent edit. Check again.")
    let request = Request(until: Int64(Date().timeIntervalSince1970) + 20,
      entries: entries.map { .init(path: $0.id, metadata: $0.metadata) })
    let payload = try JSONEncoder().encode(request)
    try check(payload.count <= 1 << 20, "Review fewer downloads at once.")
    let temp = root.child(".release-" + UUID().uuidString)
    try payload.write(to: temp, options: .withoutOverwriting)
    defer { _ = unlink(temp.path) }
    try publish(temp, releaseRequest)
    let deadline = Date().addingTimeInterval(24)
    while releaseRequest.exists, mounted, Date() < deadline { Thread.sleep(forTimeInterval: 0.2) }
    try check(!releaseRequest.exists, "Release unconfirmed. Reconnect and check local space again.")
    let remaining = try DriveCache(root: cache, planning: true)
    let paths = Set(remaining.clean.map(\.id) + remaining.unsent.map(\.id))
    try check(!entries.contains { paths.contains($0.id) || cache.child("vfs/floppy").child($0.id).exists },
              "Some downloads were open or changed. Close them and check again. Online files were kept.")
  }

  func compareOnline(_ a: DriveFile, _ b: DriveFile, account: DriveAccount, operation: DriveRead) throws -> Bool {
    try check(a.account == account.id && b.account == account.id && a.relative != b.relative
      && a.size == b.size && a.size > 0 && DriveFile.allowed(a.relative) && DriveFile.allowed(b.relative),
      "Choose two different same-size files in one account.")
    return try withAccountLock(account.id) {
      try check(try accounts().contains(account) && activity()?.pending == 0 && DriveCache(root: cache).pending == 0,
                "Wait for saves and check this account again.")
      let paths = [a, b].map { account.remote + ":" + $0.relative }
      func versions() throws -> [OfflineSource] {
        try paths.map { try offlineSource($0, account: account, operation: operation) }
      }
      let before = try versions()
      try check(before.allSatisfy { !$0.IsDir && $0.Size == a.size }, "A cloud file changed.")
      let hashes = try paths.map {
        try readDigest($0, size: a.size, account: account, progress: { _, _ in }, operation: operation)
      }
      try check(try versions() == before, "A revision changed while checking. Keep both copies.")
      return hashes[0] == hashes[1]
    }
  }

  struct RemovalReview: Decodable, Equatable {
    let Fingerprint, Object, Action, Ownership: String
    let Size: Int64
  }

  // No deletefile fallback. The typed helper checks ownership, version and
  // provider-specific conditional mutation support for the exact same file.
  func reviewRemoval(_ file: DriveFile, account: DriveAccount, approved: RemovalReview? = nil,
                     operation: DriveRead? = nil) throws -> RemovalReview {
    let path = account.name + "/" + file.relative
    try check(try file.account == account.id && account.provider != .folder && accounts().contains(account)
      && DriveFile.allowed(file.relative) && file.relative.split(separator: "/").first?.lowercased() != "floppy archive"
      && !offlineCopies().contains { $0.account == account.id && $0.path == file.relative }
      && !downloads().contains { $0.account == account.id && $0.relative == file.relative },
      "Keep archives, pins and partial downloads. Check the original account.")
    let state = try DriveCache(root: cache, beforeMount: true)
    try check(try state.pending == 0 && !DriveConflict.read(cache).contains { $0.copy == path || $0.original == path },
              "Resolve saves and conflicts before reviewing online removal.")
    if let approved {
      try check(!mounted && !ownerRunning && !gameDisk.mounted && approved.Size == file.size
        && ["trash", "delete"].contains(approved.Action) && approved.Fingerprint.count == 64,
        "Eject the drive and verify the same version before removing this item.")
    }
    return try removalMetadata(file, account: account, approved: approved, operation: operation)
  }

  private func removalMetadata(_ file: DriveFile, account: DriveAccount, approved: RemovalReview? = nil,
                               operation: DriveRead? = nil) throws -> RemovalReview {
    try check(file.account == account.id && DriveFile.allowed(file.relative), "Check the selected account and file.")
    let data = try JSONEncoder().encode(["Path": file.relative, "Action": approved?.Action ?? "review",
                                         "Fingerprint": approved?.Fingerprint ?? ""])
    let response = try run(["floppy-cleanup", account.remote + ":", "--retries", "1", "--low-level-retries", "1"],
      using: [account], input: String(decoding: data, as: UTF8.self), capture: true, listing: operation)
    let result = try JSONDecoder().decode(RemovalReview.self, from: response)
    try check(result.Size == file.size && (approved == nil || approved == result), "Cloud version changed. Check again.")
    return result
  }

  struct KeeperProof {
    let file: DriveFile
    fileprivate let candidate, keeper: RemovalReview
  }

  func verifyKeeper(_ keeper: DriveFile, for file: DriveFile, account: DriveAccount,
                    approval: RemovalReview, operation: DriveRead) throws -> KeeperProof {
    let before = try removalMetadata(keeper, account: account, operation: operation)
    try check(!before.Action.isEmpty && before.Object != approval.Object
              && keeper.relative.localizedCaseInsensitiveCompare(file.relative) != .orderedSame,
              "Choose a distinct keeper with a verifiable version and ownership.")
    try check(try compareOnline(file, keeper, account: account, operation: operation),
              "Different contents. Keep both versions.")
    try check(try reviewRemoval(file, account: account, operation: operation) == approval
      && removalMetadata(keeper, account: account, operation: operation) == before,
      "A version changed. Compare both files again.")
    return KeeperProof(file: keeper, candidate: approval, keeper: before)
  }

  func removeReviewed(_ file: DriveFile, account: DriveAccount, approval: RemovalReview, journal: Journal,
                      keeper: KeeperProof? = nil) throws {
    try withMountLock {
      try withAccountLock(account.id) {
        try check(try !mounted && !ownerRunning && !gameDisk.mounted && accounts().contains(account)
          && !journal.load(CloudPlacement.self).contains { $0.account == account.id && $0.relative == file.relative },
          "Eject Cloud Drive first. Verified archives must be kept.")
        try ArchivePause.check(account.id, in: journal, automatic: true)
        try check(try previousSubject(account) == subject(account), "The account changed. Check your sign-in.")
        try check(try reviewRemoval(file, account: account) == approval && !approval.Action.isEmpty,
                  "The version or ownership changed. Refresh Cloud space.")
        if let keeper {
          try check(try keeper.candidate == approval && keeper.file.relative != file.relative
            && removalMetadata(keeper.file, account: account) == keeper.keeper,
            "The verified keeper changed. Keep both files and compare again.")
        }
        var row = CloudRemoval(account: account.id, path: file.relative, accountName: account.name,
                               action: approval.Action, size: file.size)
        try journal.save(row)
        do {
          _ = try reviewRemoval(file, account: account, approved: approval)
          row.confirmed = true
          try journal.save(row)
        } catch {
          throw Problem("Removal unconfirmed. Check the provider before trying again. See Activity.")
        }
      }
    }
  }

  func acknowledge(_ conflict: DriveConflict) throws {
    try check(try DriveConflict.read(cache).contains(conflict), "Refresh Cloud Drive and try again.")
    try fm.removeItem(at: cache.child("FloppyConflicts").child(conflict.id + ".json"))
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
    try check(try stamp.matches(entry.file) && Stamp(temp).size == entry.size
              && digest(temp) == digest(entry.file) && stamp.matches(entry.file),
              "Cached file changed. Try saving the latest copy again.")
    let final = try DriveCache(root: cache)
    try check((entry.dirty ? final.unsent : final.recent).contains(entry) && !url.parent.inVault,
              "The cache or destination changed. Check the latest version.")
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
    #if M2_FIELD
      if let fieldGoogleID {
        process.arguments?.append(contentsOf: ["--drive-root-folder-id", fieldGoogleID])
      }
    #endif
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

  // One private, short-lived result channel per command. The helper never
  // writes response bodies, headers or credentials into this directory.
  private struct TransferReply {
    let directory: URL
    init(_ process: Process, in root: URL) throws {
      directory = root.child(".transfer-" + UUID().uuidString)
      try fm.createDirectory(at: directory, withIntermediateDirectories: false,
                             attributes: [.posixPermissions: 0o700])
      process.environment?["FLOPPY_TRANSFER_REPLY"] = directory.path
      process.arguments?.append(contentsOf: ["--low-level-retries", "1"])
    }
    func checkFailure(_ process: Process) throws {
      guard process.terminationStatus != 0 else { return }
      let file = directory.child("reply.json")
      guard let stamp = try? Stamp(file), stamp.size <= 256,
            let bytes = try? Data(contentsOf: file),
            let signal = try? JSONDecoder().decode(ProviderFailure.self, from: bytes),
            signal.reason != nil || signal.status == 409 || signal.status == 412 else { return }
      throw signal
    }
    func clean() { try? fm.removeItem(at: directory) }
  }

  @discardableResult private func run(
    _ args: [String], using accounts: [DriveAccount] = [],
    input: String? = nil, capture: Bool = false, timeout: TimeInterval = 90,
    listing: DriveRead? = nil, transfer: Bool = false
  ) throws -> Data {
    let p = try task(args, using: accounts)
    let reply = try transfer ? TransferReply(p, in: root) : nil
    defer { reply?.clean() }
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
    try reply?.checkFailure(p)
    try check(
      p.terminationStatus == 0,
      "Cloud Drive couldn’t finish. Check the account, network and permissions, then try again.")
    return data
  }

  private func subjectURL(_ item: DriveAccount) -> URL {
    root.child(".subject-" + item.id.uuidString)
  }

  // The helper returns only a digest of the provider's stable subject. For
  // WebDAV this is the normalized HTTPS root and exact configured username.
  private func subject(_ item: DriveAccount) throws -> Data {
    let raw = try run(["floppy-identity", item.remote + ":", "--retries", "1"],
                      using: [item], capture: true, timeout: 30)
    try check(raw.count == 64 && raw.allSatisfy { (48...57).contains($0) || (97...102).contains($0) },
              "The provider didn’t identify this account. Keep the existing connection.")
    return raw
  }

  private func previousSubject(_ item: DriveAccount) throws -> Data {
    let url = subjectURL(item)
    if url.exists {
      try check(try Stamp(url).size == 64, "The saved account identity is invalid.")
      return try Data(contentsOf: url)
    }
    // For pre-upgrade connections only trust a response from the ORIGINAL
    // configuration. Never establish an old identity from a new browser grant.
    guard let value = try? subject(item) else {
      throw Problem("Floppy can’t verify this older account. Keep the connection and export unsent files before troubleshooting.")
    }
    try value.write(to: url, options: .withoutOverwriting)
    return value
  }

  static func withoutKeychainPrompts<T>(_ operation: () throws -> T) rethrows -> T {
    try DriveKeyRequest.$current.withValue(DriveKeyRequest(interactive: false), operation: operation)
  }

  func rememberSubjects(_ items: [DriveAccount]) {
    Self.withoutKeychainPrompts { rememberMissingSubjects(items) }
  }

  private func rememberMissingSubjects(_ items: [DriveAccount]) {
    for item in items where item.provider != .folder && !subjectURL(item).exists {
      try? withAccountLock(item.id) {
        if try accounts().contains(item) { _ = try previousSubject(item) }
      }
    }
  }

  func renew(_ original: DriveAccount, endpoint: String = "", user: String = "", password: String = "",
             login: BrowserLogin = BrowserLogin(open: { _ in false }),
             verifying: @Sendable () -> Void = {}) throws -> [DriveAccount] {
    try withMountLock {
      try withAccountLock(original.id) {
        try check(try !mounted && !ownerRunning && !gameDisk.mounted && original.provider != .folder
                  && accounts().contains(original), "Wait for the original drive to disconnect and try again.")
        let expected = try previousSubject(original)
        var candidate = original
        candidate.credentialID = UUID()
        return try configure(candidate, replacing: original, subject: expected,
                             endpoint: endpoint, user: user, password: password, login: login, verifying: verifying)
      }
    }
  }

  func add(
    _ proposed: DriveAccount, endpoint: String = "", user: String = "", password: String = "",
    login: BrowserLogin = BrowserLogin(open: { _ in false }),
    verifying: @Sendable () -> Void = {}
  ) throws -> [DriveAccount] {
    try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    return try withMountLock {
      try configure(proposed, replacing: nil, subject: nil, endpoint: endpoint, user: user,
                    password: password, login: login, verifying: verifying)
    }
  }

  private func configure(
    _ proposed: DriveAccount, replacing original: DriveAccount?, subject expected: Data?, endpoint: String = "", user: String = "", password: String = "",
    login: BrowserLogin = BrowserLogin(open: { _ in false }),
    verifying: @Sendable () -> Void = {}
  ) throws -> [DriveAccount] {
    try login.checkCancellation()
    try check(!mounted, "Eject Cloud Drive before changing accounts.")
    let desktop = proposed.provider == .google ? try GoogleOAuth.bundled() : nil
    try prepare()
    let old = try accounts()
    var item = proposed
    try item.validate(old.filter { $0.id != original?.id })
    try check(!old.contains { $0.remote == item.remote }, "This connection already exists.")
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
      try check(!old.contains { $0.provider == .folder && $0.identity == item.identity },
                "This folder already has a Finder connection.")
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
      if item.provider != .folder {
        let actual = try subject(item)
        if let expected {
          try check(expected == actual,
                    "This is a different account or server folder. Sign in to the original account. Your pending files are unchanged.")
        } else {
          for existing in old where existing.provider == item.provider {
            let known = try previousSubject(existing)
            try check(known != actual, "This account already has a Finder connection. Use Sign In Again.")
          }
          try actual.write(to: subjectURL(item), options: .withoutOverwriting)
        }
      }
      try login.checkCancellation()
      try check(try !mounted && accounts() == old, "Accounts changed during sign-in. Try again.")
      let updated = original == nil ? old + [item] : old.map { $0.id == item.id ? item : $0 }
      try JSONEncoder().encode(updated).write(to: accountsURL, options: .atomic)
      if let original {
        // Switch one pointer atomically before retiring the superseded grant.
        _ = try? run(["config", "delete", original.remote])
        if original.hasKeychainEntry { try? DriveSecrets.remove(original.remote) }
      }
      return updated
    } catch {
      if original == nil && !old.contains(where: { $0.id == item.id }) {
        _ = unlink(subjectURL(item).path)
      }
      _ = try? run(["config", "delete", item.remote])
      if item.hasKeychainEntry && !(testKey != nil && item.provider == .google) {
        try? DriveSecrets.remove(item.remote)
      }
      throw error
    }
  }

  func remove(_ item: DriveAccount) throws -> [DriveAccount] {
    try withMountLock {
      try withAccountLock(item.id) { try disconnect(item) }
    }
  }

  private func disconnect(_ item: DriveAccount) throws -> [DriveAccount] {
    try check(try !downloads().contains { $0.account == item.id },
              "Finish or discard this account’s incomplete downloads first.")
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
    _ = unlink(subjectURL(item).path)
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

  func withMountLock<T>(_ work: () throws -> T) throws -> T {
    try Self.secureDirectory(root)
    let fd = open(root.child(".mount-lock").path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
    try check(fd >= 0, "Cloud Drive lock unavailable.")
    defer { close(fd) }
    try check(flock(fd, LOCK_EX | LOCK_NB) == 0, "Another process is changing Cloud Drive.")
    return try work()
  }

  static let cacheDurations = [1, 3, 7, 14, 30]

  func start(limit: Int, streamReads: Bool = false, volume: FinderVolume = .standard,
             cacheDays: Int = 7, readOnly: Bool = false, preload: Bool? = nil,
             interactive: Bool = true) throws -> Process {
    try DriveKeyRequest.$current.withValue(DriveKeyRequest(interactive: interactive)) {
      try withMountLock {
        if !interactive && !config.exists { throw DriveKeyUnavailable() }
        return try startLocked(limit: limit, streamReads: streamReads, volume: volume, cacheDays: cacheDays,
                               readOnly: readOnly, preload: preload)
      }
    }
  }

  func startLocked(limit: Int, streamReads: Bool, volume: FinderVolume, cacheDays: Int,
                           readOnly: Bool, preload: Bool?) throws -> Process {
    try check(Self.cacheDurations.contains(cacheDays), "Choose a supported cache duration.")
    try detachStoppedMount()
    try check(!ownerRunning, "Waiting for the previous storage helper to finish.")
    try check(!mounted, "Cloud Drive is already mounted. Eject it in Finder before reconnecting.")
    try prepare()
    // rclone removes corrupt entries on reload. Stop before a damaged
    // metadata record can cost someone their only copy of an unsent edit.
    let existing = try DriveCache(root: cache, beforeMount: true)
    try check(!readOnly || existing.pending == 0, "Finish pending saves before a read-only mount.")
    for path in [report, refreshRequest, retryRequest, releaseRequest, cancelListingRequest] where path.exists {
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
    let mapping = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.id.uuidString) })
    p.environment?["FLOPPY_ACCOUNT_IDS"] = String(decoding: try JSONEncoder().encode(mapping), as: UTF8.self)
    let grants = Dictionary(uniqueKeysWithValues: items.map { ($0.id.uuidString, ($0.credentialID ?? $0.id).uuidString) })
    p.environment?["FLOPPY_ACCOUNT_GRANTS"] = String(decoding: try JSONEncoder().encode(grants), as: UTF8.self)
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

  func eject() throws { try unmountDrive(repairing: nil) }

  // A sign-in repair never discards the cache. Use a normal, non-forced
  // unmount only with complete durable writes, then replay the same namespace.
  func suspendForSignIn(_ item: DriveAccount) throws {
    try check(try accounts().contains(item) && item.provider != .folder && !gameDisk.mounted,
              "Reconnect the correct account first.")
    try unmountDrive(repairing: item)
  }

  private func unmountDrive(repairing item: DriveAccount?) throws {
    guard let initial = mountedVolume else { return }
    // AVFoundation can briefly hold the last descriptor after a movie window closes.
    // Retry a normal eject only on this same volume. Recheck the write queue every time.
    for delay in [0.0, 0.15, 0.35, 0.65, 1.0] {
      if delay > 0 { Thread.sleep(forTimeInterval: delay) }
      guard let current = mountedVolume else { return }
      try check(current.f_fsid.val.0 == initial.f_fsid.val.0 &&
        current.f_fsid.val.1 == initial.f_fsid.val.1, "The drive reconnected. Check it before ejecting.")
      let pending = try DriveCache(root: cache, beforeMount: item != nil)
      if item != nil {
        let live = activity()
        try check(pending.pending == pending.completePending && (live?.uploading ?? 0) == 0
          && (live?.pending ?? 0) <= pending.pending,
          "A save is still open or incomplete. Finish it before signing in again.")
      } else {
        try check(pending.pending == 0 && (activity()?.pending ?? 0) == 0,
          "Uploads are still pending. Keep Cloud Drive connected and retry after they finish.")
      }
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
    try sendFile(file, remote: remote, account: item, progress: progress)
    let result = try readDigest(remote, size: file.size, account: item, progress: progress, operation: operation)
    try check(result == expected && file.stamp.matches(file.url), "Remote verification failed. Original kept.")
    return (item.name + "/" + relative, expected)
  }

  private func sendFile(_ file: Item, remote: String, account item: DriveAccount,
                        progress: ProgressHandler) throws {
    try Task.checkCancellation()
    try check(file.stamp.matches(file.url), "Original changed before upload.")
    let upload = try task(
      ["copyto", file.url.path, remote, "--immutable", "--no-traverse", "--retries", "1"], using: [item])
    let reply = try TransferReply(upload, in: root)
    defer { reply.clean() }
    try upload.run()
    do {
      while upload.isRunning {
        try progress(0, "Uploading " + file.name)
        Thread.sleep(forTimeInterval: 0.25)
      }
    } catch {
      if upload.isRunning { upload.terminate() }
      upload.waitUntilExit()
      throw error
    }
    try Task.checkCancellation()
    try reply.checkFailure(upload)
    try check(
      upload.terminationStatus == 0 && file.stamp.matches(file.url),
      "Upload incomplete or source changed. The original was kept.")
  }

  private func readDigest(_ remote: String, size: Int64, account item: DriveAccount,
                          progress: ProgressHandler, operation: DriveRead? = nil,
                          output: FileHandle? = nil) throws -> String {
    try Task.checkCancellation()
    let read = try task(["cat", remote, "--retries", "1"], using: [item])
    let reply = try TransferReply(read, in: root)
    defer { reply.clean() }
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
      try check(count <= size, "Remote size mismatch. Original kept.")
      try output?.write(contentsOf: chunk)
      hash.update(data: chunk)
      try progress(count, "Verifying cloud copy")
      return true
    }) {}
    read.waitUntilExit()
    try operation?.checkCancellation()
    try Task.checkCancellation()
    try reply.checkFailure(read)
    try check(read.terminationStatus == 0 && count == size, "Incomplete verification. Original kept.")
    return hex(hash.finalize())
  }

  private var sessions: URL { root.child("UploadSessions") }
  private func checkpoint(_ row: CloudPlacement) -> URL {
    sessions.child(row.id.uuidString + ".session")
  }
  func forgetSession(_ row: CloudPlacement) {
    guard (try? Self.secureDirectory(sessions)) != nil else { return }
    _ = unlink(checkpoint(row).path)
  }

  struct Archive: PlacementBackend {
    let drive: CloudDisk
    let account: DriveAccount
    var accountID: UUID { account.id }
    private func destination(_ item: CloudPlacement) throws -> String {
      try check(try account.id == item.account && account.provider != .folder
                && account.name == item.accountName && account.provider.rawValue == item.provider
                && drive.accounts().contains(account) && DriveFile.allowed(item.relative),
                "Reconnect the original account and check the destination name.")
      return account.remote + ":" + item.relative
    }
    func send(_ item: CloudPlacement, progress: ProgressHandler) throws {
      let remote = try destination(item)
      let file = try Item(item.source)
      try check(file.stamp == item.stamp && drive.mounted, "File or drive changed before sending.")
      if !supportsSessions {
        try drive.sendFile(file, remote: remote, account: account, progress: progress)
        return
      }
      try resume(item, automatic: false, progress: progress)
    }
    var supportsSessions: Bool { !(drive.testKey != nil && drive.simulatedAlias) }
    func acknowledged(_ item: CloudPlacement) -> Int64? {
      // The counter is for display only. The helper authenticates the complete
      // checkpoint and queries the server before deciding what to send.
      guard item.account == account.id, let handle = try? readHandle(drive.checkpoint(item)) else { return nil }
      defer { try? handle.close() }
      guard let data = try? handle.read(upToCount: 8), data.count == 8 else { return nil }
      let count = data.reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
      return count <= UInt64(item.stamp.size) ? Int64(count) : nil
    }
    func discardSession(_ item: CloudPlacement) {
      if item.account == account.id { drive.forgetSession(item) }
    }
    func resume(_ item: CloudPlacement, automatic: Bool, progress: ProgressHandler) throws {
      _ = try destination(item)
      guard supportsSessions, item.phase == .uploading, let digest = item.hash,
            item.stamp.matches(item.source), drive.mounted else {
        throw Problem("Check the original file and reconnect the same drive.")
      }
      try fm.createDirectory(at: drive.sessions, withIntermediateDirectories: true,
                             attributes: [.posixPermissions: 0o700])
      try CloudDisk.secureDirectory(drive.sessions)
      let command = try drive.task(["floppy-upload", account.remote + ":", item.relative, item.source.path,
                                    "--retries", "1"], using: [account])
      let reply = try TransferReply(command, in: drive.root)
      defer { reply.clean() }
      command.environment?["FLOPPY_UPLOAD_STATE"] = drive.checkpoint(item).path
      command.environment?["FLOPPY_UPLOAD_BINDING"] = [account.id.uuidString, item.id.uuidString,
        item.provider, item.relative].joined(separator: "/")
      command.environment?["FLOPPY_UPLOAD_DIGEST"] = digest
      if automatic { command.environment?["FLOPPY_RESUME_ONLY"] = "1" }
      try Task.checkCancellation()
      try command.run()
      do {
        while command.isRunning {
          try Task.checkCancellation()
          let sent = acknowledged(item) ?? 0
          try progress(sent, sent == 0 ? "Checking upload · " + item.source.name :
            "Uploading " + item.source.name + " · " + bytes(sent) + " of " + bytes(item.stamp.size))
          Thread.sleep(forTimeInterval: 0.2)
        }
      } catch {
        if command.isRunning { command.terminate() }
        command.waitUntilExit()
        throw error
      }
      try Task.checkCancellation()
      try reply.checkFailure(command)
      try check(command.terminationStatus == 0 && item.stamp.matches(item.source),
                "Upload not confirmed. Your original was kept. Resume from Activity.")
      try progress(item.stamp.size, "Checking online copy")
    }
    func version(_ item: CloudPlacement) throws -> CloudPlacement.Version {
      let remote = try destination(item)
      let value = try drive.offlineSource(remote, account: account, operation: DriveRead(), transfer: true)
      try check(!value.IsDir && value.Size == item.stamp.size, "Check the uploaded file size.")
      if let sha = value.Hashes?.first(where: { $0.key.lowercased() == "sha256" })?.value, !sha.isEmpty {
        try check(sha.lowercased() == item.hash, "The provider reported different bytes.")
      }
      return .init(object: value.ID, revision: value.ModTime, size: value.Size)
    }
    func readback(_ item: CloudPlacement, progress: ProgressHandler) throws -> String {
      try drive.readDigest(destination(item), size: item.stamp.size, account: account, progress: progress)
    }
    // Read directly, even when the original and the Mac Trash copy are gone.
    // Never import unverified data or replace an existing file or shortcut.
    func restore(_ item: CloudPlacement, into folder: URL, protected: [URL],
                 progress: ProgressHandler) throws -> Receipt {
      let remote = try destination(item)
      guard item.finished, item.verifiedAt != nil, let hash = item.hash, let revision = item.version
      else { throw Problem("This transfer has no completed verification record.") }
      let parent = try Stamp(folder, directory: true)
      func checkFolder() throws {
        try check(try Stamp(folder, directory: true).key == parent.key && !folder.inVault && !folder.isSync
          && !folder.within(drive.root) && !protected.contains { folder.within($0) }
          && folder.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal == true,
          "Choose an available local folder outside Cloud Drive and protected locations.")
      }
      try checkFolder()
      try check(folder.free > item.stamp.size, "Make more room or choose another local disk.")
      let target = try folder.safeChild(item.source.name).vacant()
      let temp = folder.child(".floppy-restore-" + UUID().uuidString)
      try progress(0, "Checking online version")
      try check(try version(item) == revision, "The cloud file changed. Review the current version in Finder.")
      let output = try createHandle(temp)
      defer {
        try? output.close()
        if temp.exists { _ = unlink(temp.path) }
      }
      let result = try drive.readDigest(remote, size: item.stamp.size, account: account,
        progress: { n, _ in try progress(n, "Restoring " + item.source.name) }, output: output)
      try output.synchronize()
      try output.close()
      let copy = try Stamp(temp)
      try check(try result == hash && digest(temp, progress: progress) == hash && version(item) == revision,
                "The restored bytes or cloud version changed. No file was published.")
      try progress(item.stamp.size, "Finishing restore")
      try Task.checkCancellation()
      try checkFolder()
      try check(copy.matches(temp), "The restore changed before publication.")
      try publish(temp, target)
      let final = try Stamp(target)
      try check(final.key == copy.key && final.size == item.stamp.size, "Check the restored file in Finder.")
      return Receipt(source: item.source, target: target, before: item.stamp, after: final, hash: hash, kind: "Restore")
    }

    func finderURL(_ item: CloudPlacement, progress: ProgressHandler) throws -> URL {
      _ = try destination(item)
      return try drive.shortcutTarget(item.path, size: item.stamp.size, progress: progress)
    }
  }

  func withArchiveLock<T>(account: DriveAccount, _ work: (Archive) throws -> T) throws -> T {
    try withAccountLock(account.id) { try work(Archive(drive: self, account: account)) }
  }

  func withAccountLock<T>(_ id: UUID, _ work: () throws -> T) throws -> T {
    try Self.secureDirectory(root)
    let lock = root.child(".archive-" + id.uuidString)
    let fd = open(lock.path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
    try check(fd >= 0, "Cloud archive lock unavailable.")
    defer { close(fd) }
    try check(flock(fd, LOCK_EX | LOCK_NB) == 0, "Another transfer is using this account.")
    return try work()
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
      using: [item], capture: true, timeout: 3600, listing: operation, transfer: true)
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

#if M2_FIELD
  // Only the standalone field runner includes these methods. Create a single
  // generated marker in a fresh folder and confine subsequent helpers by ID.
  extension CloudDisk {
    mutating func startGoogleField(_ id: UUID, create: Bool) throws -> DriveAccount {
      let original = CloudDisk.standard
      let accounts = try original.accounts().filter { $0.provider == .google }
      try check(accounts.count == 1 && root != original.root && !config.exists && !accountsURL.exists,
                "Expected exactly one Google account and a new, isolated test profile.")
      let google = accounts[0]
      try fm.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
      _ = try Stamp(original.config)
      try fm.copyItem(at: original.config, to: config)
      try JSONEncoder().encode([google]).write(to: accountsURL, options: .withoutOverwriting)
      let marker = root.child("Field-" + id.uuidString + ".txt")
      try Data(("Floppy M2 generated verification file " + id.uuidString).utf8)
        .write(to: marker, options: .withoutOverwriting)
      let folder = "Floppy M2 " + id.uuidString
      if create {
        try sendFile(Item(marker), remote: google.remote + ":" + folder + "/" + marker.name,
                     account: google, progress: { _,_ in })
      }
      // A stat of an rclone filesystem root can return a synthetic directory
      // without an ID. Match a single direct child of the account instead.
      struct Child: Decodable { let Name: String; let ID: String? }
      let metadata = try run(["lsjson", google.remote + ":", "--dirs-only", "--max-depth", "1",
                              "--no-mimetype"], using: [google], capture: true)
      let matches = try JSONDecoder().decode([Child].self, from: metadata).filter { $0.Name == folder }
      guard matches.count == 1, let scope = matches[0].ID, !scope.isEmpty, scope != "root" else {
        throw Problem("The generated folder could not be identified.")
      }
      fieldGoogleID = scope
      try validateGoogleField(google, id: id)
      return google
    }

    func validateGoogleField(_ google: DriveAccount, id: UUID) throws {
      guard let fieldGoogleID, !fieldGoogleID.isEmpty, fieldGoogleID != "root",
            google.provider == .google && root != Self.standard.root else {
        throw Problem("Missing Google test folder restriction.")
      }
      let marker = root.child("Field-" + id.uuidString + ".txt")
      let expected = try digest(marker)
      let actual = try readDigest(google.remote + ":" + marker.name, size: Stamp(marker).size,
                                  account: google, progress: { _,_ in })
      try check(expected == actual, "Google test folder marker mismatch.")
    }

    // A second client creates a generated file while the test mount is
    // stopped. sendFile is immutable. Never replace an existing object.
    func fieldPeer(_ row: CloudPlacement, account: DriveAccount, profile: UUID, file: URL) throws {
      try check(row.account == account.id && !mounted && !ownerRunning
        && row.source.name == "M2-" + row.batch.uuidString + ".bin"
        && file == root.parent.child("Peer-" + row.batch.uuidString) && root != Self.standard.root,
        "Invalid generated peer upload.")
      if testKey == nil { try validateGoogleField(account, id: profile) }
      try sendFile(Item(file), remote: account.remote + ":" + row.relative,
                   account: account, progress: { _,_ in })
    }

    func fieldRead(_ path: String, account: DriveAccount, size: Int64) throws -> String {
      try check(root != Self.standard.root && DriveFile.allowed(path)
        && path.hasPrefix("Floppy Archive/") && (testKey != nil || fieldGoogleID != nil),
        "Unscoped field read.")
      return try readDigest(account.remote + ":" + path, size: size, account: account,
                            progress: { _,_ in })
    }
  }
#endif
