// Test executable only. No shutdown API, no production-account fallback.
// The observer must supply separate evidence of the physical power cut.
import Core
import CryptoKit
import Darwin
import Security
import SwiftUI

typealias Local<Value> = SwiftUI.State<Value>
func reveal(_ url: URL) {}

private enum Target: String, Codable {
  case local, google, onedrive, dropbox, box, nextcloud, webdav, loopback
  case existingGoogle, loopbackNextcloud
  var simulatedServer: Bool { self == .loopback || self == .loopbackNextcloud }
  var needsKey: Bool { self != .local && !simulatedServer && self != .existingGoogle }
  var provider: DriveProvider {
    switch self {
    case .local: .folder
    case .google, .existingGoogle: .google
    case .onedrive: .microsoft
    case .dropbox: .dropbox
    case .box: .box
    case .nextcloud, .loopbackNextcloud: .nextcloud
    case .webdav, .loopback: .webDAV
    }
  }
}

private enum Event: String, Codable, CaseIterable {
  case queued, uploading, partial, lostReply, checking, verified, retiring, complete, finderSave, competingCreate
  var finder: Bool { self == .finderSave || self == .competingCreate }
  var phase: CloudPlacement.Phase {
    switch self {
    case .partial, .lostReply: .uploading
    case .finderSave, .competingCreate: .queued
    default: CloudPlacement.Phase(rawValue: rawValue)!
    }
  }
}

private struct Profile: Codable {
  let id: UUID
  let target: Target
  let account: UUID
  let helperDigest: String
  var scope: String?
}

private struct Observation: Identifiable, Codable {
  let id: UUID
  let job: UUID
  let boot: UUID
  let event: Event
  let physical: Bool
  let digest: String
  var armed = false
  var expired = false
  var result: String?
  var elapsed: Double?
  var recoveredBoot: UUID?

  func canVerify(on currentBoot: UUID) -> Bool {
    armed && !expired && result == nil && (!physical || currentBoot != boot)
  }
}

private func bootSession() throws -> UUID {
  var buffer = [CChar](repeating: 0, count: 64)
  var count = buffer.count
  guard sysctlbyname("kern.bootsessionuuid", &buffer, &count, nil, 0) == 0,
        let id = UUID(uuidString: String(cString: buffer)) else {
    throw Problem("The boot session cannot be verified.")
  }
  return id
}

private func directory(_ url: URL) throws {
  try fm.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
  var info = stat()
  try check(lstat(url.path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFDIR
    && info.st_uid == geteuid() && info.st_mode & 0o077 == 0, "Expected a private field directory.")
}

// Each disposable login has a distinct Keychain item. The local alias has
// no provider secrets and needs no access to Keychain.
private func fieldKey(_ id: UUID, create: Bool) throws -> String {
  var query: [String: Any] = [
    kSecClass as String: kSecClassGenericPassword,
    kSecAttrService as String: "local.floppy.m2field",
    kSecAttrAccount as String: id.uuidString,
  ]
  if create {
    let key = UUID().uuidString + UUID().uuidString
    query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
    query[kSecValueData as String] = Data(key.utf8)
    try check(SecItemAdd(query as CFDictionary, nil) == errSecSuccess, "Cannot store the test key.")
    return key
  }
  query[kSecReturnData as String] = true
  var result: CFTypeRef?
  guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
        let data = result as? Data, let key = String(data: data, encoding: .utf8) else {
    throw Problem("Unlock the test account's login Keychain.")
  }
  return key
}

private func discardFieldKey(_ id: UUID) throws {
  let query: [String: Any] = [
    kSecClass as String: kSecClassGenericPassword,
    kSecAttrService as String: "local.floppy.m2field",
    kSecAttrAccount as String: id.uuidString
  ]
  let status = SecItemDelete(query as CFDictionary)
  try check(status == errSecSuccess || status == errSecItemNotFound, "Could not retire the test key.")
}

private func davAccess(_ target: Target) throws -> (url: String, user: String, password: String) {
  guard target.provider.backend == "webdav" else { return ("", "", "") }
  if target.simulatedServer {
    let env = ProcessInfo.processInfo.environment
    guard let port = env["FLOPPY_DAV"].flatMap(UInt16.init), port > 0,
      let username = env["FLOPPY_TEST_ID"], let password = env["FLOPPY_TEST_PASSWORD"]
    else { throw Problem("Use the disposable Apache test server.") }
    let server = "https://127.0.0.1:" + String(port)
    if target == .loopbackNextcloud {
      try check(username == "fieldtest" && env["FLOPPY_TEST_SERVER"] == server,
                "Use the local Nextcloud fixture.")
      return (server + "/remote.php/dav/files/fieldtest/", username, password)
    }
    return (server + "/dav/", username, password)
  }
  try check(isatty(STDIN_FILENO) != 0, "Use a terminal for interactive server login.")
  print("Dedicated HTTPS WebDAV folder URL (including the user path)")
  guard let address = readLine() else { throw CancellationError() }
  let url = try NextcloudLogin.address(address)
  print("Test username")
  guard let user = readLine(), !user.isEmpty else { throw CancellationError() }
  var secret = [CChar](repeating: 0, count: 4098)
  guard readpassphrase("App password ", &secret, secret.count, RPP_REQUIRE_TTY) != nil else {
    throw CancellationError()
  }
  return (url.absoluteString, user, String(cString: secret))
}

private func fieldLogin() -> BrowserLogin {
  BrowserLogin { url in
    print("Use the provider's browser window to approve the dedicated test account.")
    fflush(stdout)
    return NSWorkspace.shared.open(url)
  }
}

// Cut after the provider returned success but before the caller can journal
// the response. No mock network or replacement write implementation.
private struct ObservedBackend: PlacementBackend {
  let archive: CloudDisk.Archive
  let sent: () throws -> Void
  var accountID: UUID { archive.accountID }
  var supportsSessions: Bool { archive.supportsSessions }
  func send(_ item: CloudPlacement, progress: ProgressHandler) throws {
    try archive.send(item, progress: progress)
    try sent()
  }
  func resume(_ item: CloudPlacement, automatic: Bool, progress: ProgressHandler) throws {
    try archive.resume(item, automatic: automatic, progress: progress)
  }
  func acknowledged(_ item: CloudPlacement) -> Int64? { archive.acknowledged(item) }
  func discardSession(_ item: CloudPlacement) { archive.discardSession(item) }
  func version(_ item: CloudPlacement) throws -> CloudPlacement.Version { try archive.version(item) }
  func readback(_ item: CloudPlacement, progress: ProgressHandler) throws -> String {
    try archive.readback(item, progress: progress)
  }
  func finderURL(_ item: CloudPlacement, progress: ProgressHandler) throws -> URL {
    try archive.finderURL(item, progress: progress)
  }
}

private struct Field {
  let root: URL
  let profile: Profile
  let disk: CloudDisk
  let db: Journal
  let account: DriveAccount
  static let helper = Bundle.main.executableURL!.parent.child("rclone")
  static var base: URL {
    fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].child("Floppy M2 Field")
  }

  static func drive(_ root: URL, target: Target, key: String) throws -> CloudDisk {
    var d = CloudDisk(root: root.child("Drive"), binary: helper, testKey: target == .existingGoogle ? nil : key, simulatedAlias: target == .local)
    if target.simulatedServer {
      guard let ca = ProcessInfo.processInfo.environment["FLOPPY_DRIVE_CA"] else {
        throw Problem("Missing local certificate.")
      }
      let url = URL(fileURLWithPath: ca)
      let prefix = target == .loopbackNextcloud ? "floppy-nc-" : "FloppyLive-"
      try check(url.name == "ca.crt" && url.parent.name.hasPrefix(prefix),
                "Use the isolated local fixture.")
      d.testCA = url
    }
    return d
  }

  static func create(_ target: Target, reconnect: UUID? = nil) throws -> UUID {
    let id = reconnect ?? UUID()
    try directory(base)
    let root = base.child(id.uuidString)
    try check(!root.exists, "Test directory collision.")
    try directory(root)
    var committed = false
    var hasKey = false
    defer {
      if !committed {
        if hasKey { try? discardFieldKey(id) }
        try? fm.removeItem(at: root)
      }
    }
    let key = try target.needsKey ? fieldKey(id, create: true) : id.uuidString
    hasKey = target.needsKey
    var disk = try drive(root, target: target, key: key)
    var a = DriveAccount(name: "M2 Test", provider: target.provider)
    if target == .existingGoogle {
      print("Checking generated Google test folder", id.uuidString)
      fflush(stdout)
      a = try disk.startGoogleField(id, create: reconnect == nil)
    } else if target == .local {
      let peer = root.child("Provider")
      try directory(peer)
      a.source = peer
      _ = try disk.add(a)
      // Same local-only alias adapter as the existing archive fixture.
      a = DriveAccount(id: a.id, name: a.name, provider: .dropbox)
      try JSONEncoder().encode([a]).write(to: disk.accountsURL, options: .atomic)
    } else {
      let access = try davAccess(target)
      a = try disk.add(a, endpoint: access.url, user: access.user, password: access.password,
                       login: fieldLogin())[0]
    }
    let profile = Profile(id: id, target: target, account: a.id, helperDigest: try digest(helper), scope: disk.fieldGoogleID)
    try JSONEncoder().encode(profile).write(to: root.child("Profile.json"), options: .atomic)
    committed = true
    return id
  }

  init(_ id: UUID) throws {
    root = Self.base.child(id.uuidString)
    try check(root.exists, "Unknown field profile.")
    try directory(Self.base)
    try directory(root)
    profile = try JSONDecoder().decode(Profile.self, from: Data(contentsOf: root.child("Profile.json")))
    try check(try profile.id == id && digest(Self.helper) == profile.helperDigest,
              "Profile or helper changed. Preserve the test files.")
    let local = profile.target == .local
    let key = try profile.target.needsKey ? fieldKey(id, create: false) : id.uuidString
    var prepared = try Self.drive(root, target: profile.target, key: key)
    if profile.target == .existingGoogle {
      try check(profile.scope != nil, "Missing Google test folder ID.")
      prepared.fieldGoogleID = profile.scope
    }
    disk = prepared
    let accounts = try disk.accounts()
    try check(accounts.count == 1 && accounts[0].id == profile.account
      && accounts[0].provider == (local ? .dropbox : profile.target.provider), "Test account changed.")
    account = accounts[0]
    db = try Journal(root.child("History"))
  }

  func exclusive(_ body: () throws -> Void) throws {
    let file = open(root.child(".runner").path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
    try check(file >= 0, "Cannot lock the test profile.")
    defer { Darwin.close(file) }
    try check(flock(file, LOCK_EX | LOCK_NB) == 0, "This field case is already running.")
    try body()
  }

  func mount() throws -> Process {
    if profile.target == .existingGoogle { try disk.validateGoogleField(account, id: profile.id) }
    let worker = try disk.start(limit: 1, volume: FinderVolume("M2 " + String(profile.id.uuidString.prefix(8))), preload: false)
    if profile.target == .existingGoogle {
      do {
        let marker = "Field-" + profile.id.uuidString + ".txt"
        let mounted = disk.mount.child(account.name).child(marker)
        try check(try digest(mounted) == digest(disk.root.child(marker)), "Finder test scope mismatch.")
      } catch {
        try? disk.eject()
        throw error
      }
    }
    return worker
  }

  func close(_ worker: Process) throws {
    try disk.eject()
    worker.waitUntilExit()
    try check(!disk.mounted, "Test volume still mounted.")
  }

  func run(_ event: Event, physical: Bool) throws {
    try check(!physical || profile.target != .existingGoogle,
              "Use a disposable account on a dedicated test Mac for physical checks.")
    try check(try db.load(Observation.self).allSatisfy { $0.result != nil },
              "Verify the previous case before starting another.")
    try check(try !disk.mounted && !disk.ownerRunning && DriveCache(root: disk.cache).pending == 0,
              "Check pending data and the test mount first.")
    if event == .partial {
      try check(!physical && profile.target != .local && account.provider != .webDAV,
                "Partial transfer requires a chunked upload and a separate process check.")
    }
    let batch = UUID()
    let folder = root.child("Sources").child(batch.uuidString)
    try directory(folder)
    let file = folder.child("M2-" + batch.uuidString + ".bin")
    let payload = Data(batch.uuidString.utf8) + Data(repeating: 0x6d, count: event == .partial ? 21 * 1024 * 1024 : 128 * 1024)
    let handle = try createHandle(file)
    try handle.write(contentsOf: payload)
    try handle.synchronize()
    try handle.close()
    let worker = try mount()
    defer { if disk.mounted { try? disk.eject() } }
    var row = try CloudPlacement(file: Item(file), root: folder, batch: batch, account: account.id,
      accountName: account.name, provider: account.provider.rawValue, move: event == .retiring, protected: [])
    var observation = Observation(id: UUID(), job: row.id, boot: try bootSession(), event: event,
                                  physical: physical, digest: try digest(file))
    try db.transaction {
      try db.save(row)
      try db.save(observation)
    }
    func interrupt() throws {
      observation.armed = true
      try db.save(observation)
      if physical {
        print("READY FOR EXTERNAL OBSERVATION", observation.id, profile.target.rawValue, event.rawValue)
        fflush(stdout)
        // An external operator controls the test machine. This executable
        // never requests a reboot or alters the host's power configuration.
        Thread.sleep(forTimeInterval: 120)
        observation.expired = true
        try db.save(observation)
        throw Problem("Observation window expired. No power-cycle result.")
      }
      try check(worker.isRunning && kill(worker.processIdentifier, SIGKILL) == 0,
                "Could not interrupt this test helper.")
      worker.waitUntilExit()
      print("INJECTED PROCESS EXIT", observation.id, profile.target.rawValue, event.rawValue)
      fflush(stdout)
      _exit(73)
    }
    if event.finder {
      let target = disk.mount.child(row.path)
      try fm.createDirectory(at: target.parent, withIntermediateDirectories: true)
      try payload.write(to: target, options: .withoutOverwriting)
      try check(try DriveCache(root: disk.cache).unsent.contains { $0.id == row.path },
                "Missed the complete pending Finder save.")
      if event == .competingCreate {
        do {
          try disk.eject()
          throw Problem("Ejected a volume with pending writes.")
        } catch let error as Problem {
          try check(error.localizedDescription.hasPrefix("Uploads are still pending") && disk.mounted,
                    "Busy eject did not preserve the pending save.")
        }
      }
      try interrupt()
    } else if event == .queued {
      try interrupt()
    } else {
      try disk.withArchiveLock(account: account) { archive in
        let observed = ObservedBackend(archive: archive) {
          if event == .lostReply { try interrupt() }
        }
        do {
          let total = row.stamp.size
          try row.execute(in: db, backend: observed, protected: [], progress: { n, label in
            if event == .partial && label.hasPrefix("Uploading ") && n > 0 && n < total {
              throw CancellationError()
            }
          }, notify: { current in
            if event != .lostReply && event != .partial && current.phase == event.phase { try interrupt() }
          })
        } catch is CancellationError where event == .partial {
          guard let offset = row.acknowledgedBytes, offset > 0 && offset < row.stamp.size else {
            throw Problem("Did not capture a confirmed partial upload.")
          }
          print("Durable server checkpoint", offset, "of", row.stamp.size, "bytes")
          try interrupt()
        }
      }
    }
    throw Problem("Requested interruption did not occur.")
  }

  func verify() throws {
    let openCases = try db.load(Observation.self).filter { $0.result == nil }
    guard openCases.count == 1, var test = openCases.first else {
      throw Problem("No single armed observation. Keep any remaining data for review.")
    }
    let boot = try bootSession()
    try check(test.canVerify(on: boot), "Unarmed or expired check, or no change in the boot session.")
    guard var row = try db.entry(CloudPlacement.self, id: test.job) else {
      throw Problem("The transfer record was lost.")
    }
    let path = row.path
    let source = root.child("Sources").child(row.batch.uuidString).child("M2-" + row.batch.uuidString + ".bin")
    try check(try row.phase == test.event.phase && row.account == account.id && row.source == source
      && row.stamp.matches(source) && digest(source) == test.digest && row.trashID == nil
      && db.load(TrashRecord.self).isEmpty, "Unexpected checkpoint, changed original or repeated retirement.")
    try disk.detachStoppedMount()
    try check(!disk.mounted && !disk.ownerRunning, "Wait for the test helper to exit.")
    let start = DispatchTime.now().uptimeNanoseconds
    let peer = root.child("Peer-" + row.batch.uuidString)
    if test.event.finder {
      guard let pending = try DriveCache(root: disk.cache).unsent.first(where: { $0.id == path }) else {
        throw Problem("Pending-save window missed or staged file lost. Investigate before counting this run.")
      }
      let copy = root.child("Export-" + test.id.uuidString)
      if !copy.exists { try disk.saveCopy(pending, to: copy) }
      try check(try digest(copy) == test.digest, "Offline export has different bytes.")
      if test.event == .competingCreate {
        let data = Data(row.batch.uuidString.utf8) + Data(repeating: 0x70, count: 128 * 1024)
        if !peer.exists { try data.write(to: peer, options: .withoutOverwriting) }
        try check(try Data(contentsOf: peer) == data, "Unexpected peer content.")
        try disk.fieldPeer(row, account: account, profile: profile.id, file: peer)
      }
    }
    let worker = try mount()
    defer { if disk.mounted { try? disk.eject() } }
    let localMissing = profile.target == .local && test.event == .uploading
    var result = "verified"
    try disk.withArchiveLock(account: account) { archive in
      if test.event.finder {
        let deadline = Date().addingTimeInterval(90)
        while Date() < deadline {
          if (try? DriveCache(root: disk.cache).pending) == 0 && disk.activity()?.pending == 0 { break }
          Thread.sleep(forTimeInterval: 0.25)
        }
        try check(try DriveCache(root: disk.cache).pending == 0 && disk.activity()?.pending == 0,
                  "The Finder save did not drain.")
      } else if test.event == .retiring || localMissing {
        do {
          try row.execute(in: db, backend: archive, protected: [], recovering: true)
          throw Problem("Unexpected automatic completion of an uncertain operation.")
        } catch {
          let expected: CloudPlacement.Issue = localMissing ? .checkCopy : .checkTrash
          try check(row.issue == expected && !row.finished, "Missing review action after interruption.")
        }
        result = localMissing ? "review-missing-copy" : "review-trash"
      } else if !row.finished {
        try row.execute(in: db, backend: archive, protected: [], recovering: true,
                        automatic: row.issue == .waiting)
        try check(row.finished && row.verifiedAt != nil && row.hash == test.digest, "No verified receipt.")
      }
      if localMissing {
        try check(!root.child("Provider").child(row.relative).exists, "An uncertain upload was replayed.")
      } else if test.event == .competingCreate {
        let conflicts = try DriveCache(root: disk.cache).conflicts.filter { $0.original == path }
        guard conflicts.count == 1, let event = conflicts.first, event.matches(account) else {
          throw Problem("Expected exactly one account-bound conflict.")
        }
        let sibling = String(event.copy.dropFirst(account.name.count + 1))
        let remote = try archive.readback(row, progress: { _,_ in })
        let saved = try disk.fieldRead(sibling, account: account, size: row.stamp.size)
        try check(try remote == digest(peer) && saved == test.digest && saved != remote,
                  "The provider did not retain both versions.")
        let first = disk.mount.child(path)
        let second = try disk.shortcutTarget(event.copy, size: row.stamp.size, progress: { _,_ in })
        try check(try digest(first) == remote && digest(second) == saved,
                  "Finder did not retain both versions.")
        let names = try DriveCache.names(in: first.parent).filter { !$0.hasPrefix(".") }
        try check(names.count == 2 && Set(names) == [first.name, second.name], "Duplicate conflict.")
        result = "verified-both"
      } else {
        let direct = try archive.readback(row, progress: { _,_ in })
        let finder = try archive.finderURL(row, progress: { _,_ in })
        try check(direct == test.digest, "Direct provider readback has different bytes.")
        var read: Int64 = 0
        let mounted = try digest(finder) { count, _ in read = count }
        try check(mounted == test.digest,
                  "Finder readback differs after \(read) of \(row.stamp.size) bytes. Direct provider digest matched.")
        let names = try DriveCache.names(in: finder.parent).filter { !$0.hasPrefix(".") }
        try check(names == [source.name], "Unexpected or duplicate file in the generated batch.")
      }
    }
    let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000
    try check(try digest(source) == test.digest && row.trashID == nil && db.load(TrashRecord.self).isEmpty,
              "Original changed during recovery.")
    try close(worker)
    test.result = result
    test.elapsed = elapsed
    test.recoveredBoot = boot
    try db.save(test)
    print(test.physical ? "NEW BOOT OBSERVED · external power evidence required" : "PASS process interruption",
          profile.target.rawValue, test.event.rawValue, result, String(format: "%.3f s", elapsed))
  }

  // Inspect only the generated fixture tree. Reconstruct each expected payload
  // from its batch ID, independently of both the journal and Finder cache.
  func audit() throws {
    try check(profile.target == .existingGoogle && !disk.mounted && !disk.ownerRunning,
              "Audit requires a stopped, scoped Google fixture.")
    try disk.validateGoogleField(account, id: profile.id)
    let listing = try disk.listing(account)
    let marker = "Field-" + profile.id.uuidString + ".txt"
    let files = listing.filter { $0.Path != marker }
    try check(listing.count == files.count + 1 && !files.isEmpty &&
      Set(files.map(\.Path)).count == files.count, "Missing marker or duplicate Google paths.")
    var originals = Set<String>(), peers = Set<String>(), copies = Set<String>()
    var bytes: Int64 = 0
    for file in files {
      let path = file.Path.split(separator: "/").map(String.init)
      guard path.count == 3, path[0] == "Floppy Archive",
            let batch = UUID(uuidString: path[1])?.uuidString, batch == path[1],
            [131108, 22020132].contains(file.Size) else {
        throw Problem("Unexpected test object. No changes made.")
      }
      let stem = "M2-" + batch
      let main = path[2] == stem + ".bin"
      try check(main || (path[2].hasPrefix(stem + " (Floppy conflict ") && path[2].hasSuffix(").bin")),
                "Unexpected test object name. No changes made.")
      func expected(_ byte: UInt8) -> String {
        let payload = Data(batch.utf8) + Data(repeating: byte, count: Int(file.Size) - batch.utf8.count)
        return hex(SHA256.hash(data: payload))
      }
      let actual = try disk.fieldRead(file.Path, account: account, size: file.Size)
      if main {
        originals.insert(batch)
        if actual != expected(0x6d) {
          try check(actual == expected(0x70), "Unexpected online content.")
          peers.insert(batch)
        }
      } else {
        try check(copies.insert(batch).inserted && actual == expected(0x6d), "Invalid conflict copy.")
      }
      bytes += file.Size
    }
    try check(peers == copies, "One of the competing versions is missing.")
    print("PASS fresh online audit", originals.count, "batches", copies.count, "conflicts",
          files.count, "generated data files", bytes, "bytes and one marker")
  }

  func report() throws {
    let rows = try db.load(Observation.self)
    print("Profile", profile.id, profile.target.rawValue, "helper SHA-256", profile.helperDigest)
    for hold in try db.load(ArchivePause.self) where hold.account == account.id {
      print("PAUSED", hold.reason.rawValue, "until", Int(ceil(hold.until?.timeIntervalSince1970 ?? 0)))
    }
    for item in rows {
      print(item.id, item.physical ? "external" : "process", item.event.rawValue,
            item.expired ? "expired" : item.result ?? (item.armed ? "awaiting-verification" : "not-armed"),
            item.elapsed.map { String(format: "%.3f s", $0) } ?? "")
    }
    for event in Event.allCases {
      let runs = rows.filter { !$0.physical && $0.event == event && $0.result != nil }
      let times = runs.filter { $0.result == "verified" || $0.result == "verified-both" }.compactMap(\.elapsed).sorted()
      let p95 = times.isEmpty ? "n/a" : String(format: "%.3f s", times[Int(ceil(Double(times.count) * 0.95)) - 1])
      print(event.rawValue, "process checks", runs.count, "verified", times.count, "elapsed p95", p95)
    }
  }
}

@main struct FieldRunner {
  static func main() {
    do {
      let args = Array(CommandLine.arguments.dropFirst())
      if args == ["check-boot"] {
        let boot = try bootSession()
        let other = UUID()
        var sample = Observation(id: UUID(), job: UUID(), boot: boot, event: .queued,
                                 physical: true, digest: "")
        try check(!sample.canVerify(on: other), "Accepted a check that was never armed.")
        sample.armed = true
        try check(!sample.canVerify(on: boot) && sample.canVerify(on: other),
                  "Failed to distinguish boot sessions.")
        sample.expired = true
        try check(!sample.canVerify(on: other), "Accepted an expired check.")
        sample.expired = false
        sample.result = "synthetic"
        try check(!sample.canVerify(on: other), "Accepted duplicate evidence.")
        print("PASS boot guard logic only. No power cycle performed.")
        return
      }
      if args.count == 2, args[0] == "new", let target = Target(rawValue: args[1]) {
        if target == .google { _ = try GoogleOAuth.bundled() }
        let id = try Field.create(target)
        print("PROFILE", id.uuidString, target.rawValue)
        return
      }
      if args.count == 2, args[0] == "reattach", let id = UUID(uuidString: args[1]) {
        let profile = try Field.create(.existingGoogle, reconnect: id)
        print("PROFILE", profile.uuidString, "existingGoogle")
        return
      }
      if args.count >= 2, let id = UUID(uuidString: args[1]) {
        let field = try Field(id)
        try field.exclusive {
          switch (args[0], args.count) {
          case ("verify", 2): try field.verify()
          case ("audit", 2): try field.audit()
          case ("report", 2): try field.report()
          case ("finish", 2), ("discard-fixture", 2):
            let fixture = args[0] == "discard-fixture"
            try check(!fixture || field.profile.target.simulatedServer || field.profile.target == .local,
                      "Only generated loopback and local fixtures may be discarded.")
            if fixture {
              try field.disk.detachStoppedMount()
              if field.disk.mounted { try field.disk.eject() }
            }
            try check(try (fixture || field.db.load(Observation.self).allSatisfy { $0.result != nil })
                      && !field.disk.ownerRunning && !field.disk.mounted
                      && DriveCache(root: field.disk.cache).pending == 0,
                      "Unfinished checks or pending edits must be preserved.")
            try field.report()
            if field.profile.target != .existingGoogle {
              _ = try field.disk.remove(field.account)
            }
            if field.profile.target.needsKey { try discardFieldKey(id) }
            try fm.removeItem(at: field.root)
            print(fixture ? "Discarded synthetic fixture without credit for unfinished checks."
                  : "PASS removed isolated local profile. Hosted test data is unchanged.")
          case ("renew", 2), ("renew-fixture", 2):
            if args[0] == "renew-fixture" {
              try check(try field.profile.target == .loopbackNextcloud && !field.disk.mounted
                && !field.disk.ownerRunning && DriveCache(root: field.disk.cache).pending == 0
                && field.db.load(Observation.self).allSatisfy { $0.result != nil },
                "Renew only between completed loopback Nextcloud observations.")
            } else {
              try check(field.profile.target.needsKey, "This profile cannot change a service grant.")
            }
            try field.disk.detachStoppedMount()
            let access = try davAccess(field.profile.target)
            let updated = try field.disk.renew(field.account, endpoint: access.url, user: access.user,
                                               password: access.password, login: fieldLogin())
            try check(updated.count == 1 && updated[0].id == field.profile.account,
                      "The replacement grant changed test account.")
            try CloudPlacement.signedIn(account: field.account.id, in: field.db)
            print("PASS renewed the original account")
          case ("process", 3), ("observe", 3):
            guard let event = Event(rawValue: args[2]) else { throw Problem("Unknown interruption state.") }
            try field.run(event, physical: args[0] == "observe")
          default: throw Problem("Unknown field operation.")
          }
        }
        return
      }
      throw Problem("Expected new PROVIDER, process|observe PROFILE STATE, or verify|report|renew|finish PROFILE.")
    } catch {
      if let problem = error as? Problem { print("FAIL", problem.localizedDescription) }
      else if let failure = error as? ProviderFailure { print("FAIL provider status", failure.status) }
      else { print("FAIL field check", (error as NSError).domain, (error as NSError).code) }
      exit(1)
    }
  }
}
