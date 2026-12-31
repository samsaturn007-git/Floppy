import Core
import Foundation

extension CloudChecks {
  static func conflictChecks(_ disk: CloudDisk) async throws {
    try check(disk.testKey != nil && !disk.accountsURL.exists, "Expected isolated conflict fixture")
    let root = disk.root.parent
    let remote = root.child("Provider")
    try fm.createDirectory(at: remote, withIntermediateDirectories: true)
    let incoming = "Décembre 2026.txt"
    let source = Data("From provider".utf8)
    try source.write(to: remote.child(incoming))
    _ = try disk.add(DriveAccount(name: "Test", provider: .folder, source: remote))
    let worker = try disk.start(limit: 1)
    defer { try? disk.eject() }
    let folder = disk.mount.child("Test")
    let draft = folder.child("Atomic – save.txt")
    let prior = Data("alpha".utf8)
    let edited = Data("bravo".utf8)
    try check(try Data(contentsOf: folder.child(incoming)) == source, "Missing original from provider")
    try edited.write(to: folder.child(incoming), options: .atomic)
    try await drain(disk)
    try check(try Data(contentsOf: remote.child(incoming)) == edited
      && DriveCache(root: disk.cache).conflicts.isEmpty, "Incoming atomic replacement made a false conflict")
    print("PASS atomic replacement of a pre-existing accented filename")
    try prior.write(to: draft, options: .atomic)
    try await drain(disk)
    try check(try Data(contentsOf: remote.child(draft.name)) == prior, "Atomic creation failed")
    try edited.write(to: draft, options: .atomic)
    try await drain(disk)
    try check(try Data(contentsOf: remote.child(draft.name)) == edited
      && DriveCache(root: disk.cache).conflicts.isEmpty, "Atomic replacement made a false conflict")
    print("PASS atomic editor replacement of the known destination")
    let ours = Data("a complete document created offline".utf8)
    let theirs = Data("a version from another editor".utf8)
    let name = "Vacation – notes.txt"
    try ours.write(to: folder.child(name))
    let pending = try DriveCache(root: disk.cache)
    try check(pending.pending > 0 && pending.unsent.contains { $0.id == "Test/" + name },
              "Local save was not durable · \(pending.pending) pending · \(pending.unsent.count) complete")
    try check(kill(worker.processIdentifier, SIGKILL) == 0, "Could not interrupt helper")
    worker.waitUntilExit()
    try disk.detachStoppedMount()
    try theirs.write(to: remote.child(name))
    let restarted = try disk.start(limit: 1)
    try await drain(disk)
    let siblings = try DriveCache.names(in: remote).filter { $0.contains("Floppy conflict") }
    try check(try siblings.count == 1 && Data(contentsOf: remote.child(siblings[0])) == ours
      && Data(contentsOf: remote.child(name)) == theirs, "Concurrent create lost data")
    let events = disk.cache.child("FloppyConflicts")
    try check(try DriveCache.names(in: events).count == 1, "Missing conflict record")
    try disk.eject()
    restarted.waitUntilExit()
    let fresh = try disk.start(limit: 1)
    try await drain(disk)
    try check(try Data(contentsOf: folder.child(name)) == theirs
      && Data(contentsOf: folder.child(siblings[0])) == ours
      && DriveCache.names(in: remote).filter { $0.contains("Floppy conflict") }.count == 1,
      "Restart replayed conflict or masked current version")
    print("PASS interrupted Finder create, changed peer, durable conflict record, both copies after remount")
    let edit = "Existing.txt"
    let baseline = Data("initial".utf8)
    try baseline.write(to: folder.child(edit))
    try await drain(disk)
    try check(try Data(contentsOf: folder.child(edit)) == baseline, "Missing baseline")
    try ours.write(to: folder.child(edit))
    try theirs.write(to: remote.child(edit))
    try await drain(disk)
    let conflicts = try DriveCache.names(in: remote).filter { $0.hasPrefix("Existing (Floppy conflict ") }
    try check(try conflicts.count == 1 && Data(contentsOf: remote.child(conflicts[0])) == ours
      && Data(contentsOf: remote.child(edit)) == theirs
      && DriveCache.names(in: events).count == 2, "Concurrent edits lost data")
    let history = try DriveCache(root: disk.cache).conflicts
    let account = try disk.accounts()[0]
    let replacement = DriveAccount(name: "Test", provider: .folder, source: remote)
    try check(history.count == 2 && history.allSatisfy { $0.matches(account) && !$0.matches(replacement) },
              "Account-specific conflict history lost")
    try disk.acknowledge(history[0])
    try check(try DriveCache(root: disk.cache).conflicts.count == 1
      && Data(contentsOf: remote.child(conflicts[0])) == ours && Data(contentsOf: remote.child(edit)) == theirs,
      "Acknowledging conflict changed files")
    print("PASS second writer during a pending edit, stable sibling, account-bound history and safe dismissal")
    try disk.eject()
    fresh.waitUntilExit()
  }

  // Keep the interrupted save on a separate filesystem. Only the disposable
  // image made by volume-test.sh is eligible for the bounded filler write.
  private static func fullDiskExport(_ disk: CloudDisk, image: URL) throws {
    try fm.createDirectory(at: disk.root.parent, withIntermediateDirectories: true)
    let mount = image.parent.child("mount").resolvingSymlinksInPath()
    let info = try mount.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeNameKey])
    let capacity = info.volumeTotalCapacity ?? 0
    let volume = try Stamp(mount, directory: true)
    try check(try disk.testKey != nil && image.name == "fixture.sparseimage" && image.exists
              && image.parent.child("attached").exists && info.volumeName == "FloppyFixture"
              && capacity > 64 * block && capacity <= 160 * block
              && volume.device != Stamp(mount.parent, directory: true).device
              && volume.device != Stamp(disk.root.parent, directory: true).device, "Expected the disposable APFS image")
    let offline = CloudDisk(root: disk.root.parent.child("Disconnected"), binary: disk.binary, testKey: disk.testKey)
    let original = offline.cache.child("vfs/floppy/Test/draft.bin")
    let metadata = offline.cache.child("vfsMeta/floppy/Test/draft.bin")
    for dir in [original.parent, metadata.parent] { try fm.createDirectory(at: dir, withIntermediateDirectories: true) }
    let count = 24 * block
    try Data(repeating: 89, count: count).write(to: original)
    let data: [String: Any] = ["Size": count, "Dirty": true, "Rs": [["Pos": 0, "Size": count]]]
    try JSONSerialization.data(withJSONObject: data).write(to: metadata)
    let expected = try digest(original)
    guard let pending = try DriveCache(root: offline.cache).unsent.first else { throw Problem("Missing dirty file") }
    let output = mount.child(UUID().uuidString)
    let ballast = mount.child(UUID().uuidString)
    let handle = try createHandle(ballast)
    var fs = statfs()
    try check(try fstatfs(handle.fileDescriptor, &fs) == 0 && Stamp(ballast).device == volume.device,
              "Disk fixture changed")
    let chunk = Data(repeating: 46, count: block)
    for _ in 0..<max(0, min(145, Int(fs.f_bavail) * Int(fs.f_bsize) / block - 10)) {
      try handle.write(contentsOf: chunk)
    }
    try handle.synchronize()
    try handle.close()
    do {
      try offline.saveCopy(pending, to: output)
      throw Problem("Unexpected successful export to full image")
    } catch {
      let reason = error as NSError
      let causes = [reason, reason.userInfo[NSUnderlyingErrorKey] as? NSError].compactMap { $0 }
      if !causes.contains(where: {
        ($0.domain == NSCocoaErrorDomain && $0.code == NSFileWriteOutOfSpaceError)
          || ($0.domain == NSPOSIXErrorDomain && $0.code == ENOSPC)
      }) { throw error }
    }
    try check(try !output.exists && digest(original) == expected && DriveCache(root: offline.cache).unsent == [pending]
              && !DriveCache.names(in: mount).contains { $0.hasPrefix(".floppy-") }, "Disk pressure lost the pending save")
    try fm.removeItem(at: ballast)
    try offline.saveCopy(pending, to: output)
    try check(try digest(output) == expected && DriveCache(root: offline.cache).unsent == [pending],
              "Offline export recovery changed the file or dropped the queue")
    print("PASS APFS full during offline export, no partial publication, dirty queue intact, 24 MiB verified after retry")
  }

  // The alias remains a local folder in the encrypted helper configuration.
  // Only this disposable account's app-facing descriptor simulates a hosted drive.
  static func archiveChecks(_ disk: CloudDisk) throws {
    try check(disk.testKey != nil && !disk.accountsURL.exists, "Expected an isolated drive")
    let root = disk.root.parent
    if let path = ProcessInfo.processInfo.environment["FLOPPY_TEST_IMAGE"] {
      try fullDiskExport(disk, image: URL(fileURLWithPath: path))
    }
    let local = root.child("Local")
    let remote = root.child("Provider")
    for dir in [local, remote] { try fm.createDirectory(at: dir, withIntermediateDirectories: true) }
    let id = UUID()
    let account = DriveAccount(id: id, name: "Test", provider: .dropbox)
    _ = try disk.add(DriveAccount(id: id, name: "Test", provider: .folder, source: remote))
    try JSONEncoder().encode([account]).write(to: disk.accountsURL, options: .atomic)
    let process = try disk.start(limit: 1)
    defer { try? disk.eject() }
    _ = try checkPrivateMount(disk, process)
    let db = try Journal(root.child("Journal"))
    let file = local.child("Holiday 📷.bin")
    let data = Data(repeating: 0x43, count: 8 * 1024 * 1024 + 791) + Data("tail".utf8)
    try data.write(to: file)
    func queued() throws -> CloudPlacement {
      let row = try CloudPlacement(file: Item(file), root: local, batch: UUID(), account: id,
        accountName: account.name, provider: account.provider.rawValue, move: false, protected: [])
      try db.save(row)
      return row
    }
    var row = try queued()
    try disk.withArchiveLock(account: account) { backend in
      try check((try? disk.withArchiveLock(account: account) { _ in true }) == nil, "Allowed two writers")
      try row.execute(in: db, backend: backend, protected: [])
      try check(try row.finished && row.verifiedAt != nil && Data(contentsOf: remote.child(row.relative)) == data
        && Data(contentsOf: file) == data && Data(contentsOf: disk.mount.child(row.path)) == data,
        "Wrong archived file")
      let restored = try backend.restore(row, into: local, protected: []) { _, _ in }
      try check(try restored.target != file && restored.target.name.contains("(2)")
        && Data(contentsOf: restored.target) == data && Data(contentsOf: file) == data, "Restore collision")
      try check((try? backend.restore(row, into: local, protected: [local]) { _, _ in }) == nil,
                "Accepted protected restore path")
      let before = try DriveCache.names(in: local).sorted()
      do {
        _ = try backend.restore(row, into: local, protected: []) { n, _ in
          if n > 0 { throw CancellationError() }
        }
        throw Problem("Cancelled restore published")
      } catch is CancellationError {}
      try check(try DriveCache.names(in: local).sorted() == before, "Restore left a partial file")
      print("PASS verified restore with a numbered name, protected folder and cancellation")
      var conflict = try queued()
      let destination = remote.child(conflict.relative)
      let other = Data("another writer".utf8)
      try fm.createDirectory(at: destination.parent, withIntermediateDirectories: true)
      try other.write(to: destination)
      do {
        try conflict.execute(in: db, backend: backend, protected: [])
        throw Problem("Replaced another writer’s file")
      } catch where conflict.issue == .uncertain || conflict.issue == .checkCopy {}
      try check(try Data(contentsOf: destination) == other && Data(contentsOf: file) == data, "Conflict lost")
      var blocked = try queued()
      do {
        try blocked.execute(in: db, backend: backend, protected: [], preflight: { throw Problem("Quota changed") })
        throw Problem("Stale quota accepted")
      } catch where blocked.phase == .queued && blocked.issue == .account {}
      try check(!remote.child(blocked.relative).exists, "Sent a file before preflight")
      try blocked.execute(in: db, backend: backend, protected: [], recovering: true)
      try check(blocked.finished && blocked.trashID == nil, "Reviewed copy failed")
    }
    print("PASS isolated helper upload, independent digest, Finder reopen, writer lock, create conflict and quota recheck")
    let url = disk.mount.child(row.path)
    let freshQuota = try disk.freshSpace(account, progress: { _, _ in })
    try check(freshQuota.space[account.remote]?.measured != nil, "No dated quota report")
    var downloads = try disk.cleanDownloads()
    for _ in 0..<40 where !downloads.contains(where: { $0.id == row.path && $0.complete }) {
      Thread.sleep(forTimeInterval: 0.15)
      downloads = try disk.cleanDownloads()
    }
    guard let cached = downloads.first(where: { $0.id == row.path && $0.complete }) else {
      let state = try DriveCache(root: disk.cache, planning: true)
      print("Expected", row.path, "Entries", state.recent.map(\.id), "clean", state.clean.map(\.id),
            "total", state.bytesUsed, "pending", state.pending)
      throw Problem("Expected clean cached archive after a full Finder read.")
    }
    let unrelated = disk.mount.child(account.name + "/pending.txt")
    try Data("draft".utf8).write(to: unrelated)
    try check((try? disk.releaseDownloads([cached], accounts: [account])) == nil,
              "Release ran during pending write")
    for _ in 0..<100 {
      if try DriveCache(root: disk.cache).pending == 0 && disk.activity()?.pending == 0 { break }
      Thread.sleep(forTimeInterval: 0.15)
    }
    guard let ready = try disk.cleanDownloads().first(where: { $0.id == row.path }) else {
      throw Problem("Missing clean archive")
    }
    try disk.releaseDownloads([ready], accounts: [account])
    try check(try !disk.cache.child("vfs/floppy").child(row.path).exists
      && Data(contentsOf: remote.child(row.relative)) == data && Data(contentsOf: url) == data
      && Data(contentsOf: remote.child("pending.txt")) == Data("draft".utf8), "Wrong eviction or stale reopen")
    print("PASS fresh quota, pending save exclusion, mounted clean eviction, direct provider bytes and reopen")
    let limit = Int64(data.count)
    func partial() throws -> CloudDisk.Download {
      let operation = DriveRead()
      do {
        try disk.keepOffline(url, limit: limit, operation: operation) { job in
          if job.offset != 0 { operation.cancel() }
        }
        throw Problem("Cancelled file published")
      } catch is CancellationError {}
      let fresh = CloudDisk(root: disk.root, binary: disk.binary, testKey: disk.testKey)
      let records = try fresh.downloads()
      try check(try fresh.recoverOfflineCopies().isEmpty && records.count == 1
        && records[0].offset >= 4 << 20 && records[0].offset < limit, "Interrupted pin not resumable")
      return records[0]
    }
    let first = try partial()
    let stage = disk.offlineFolder.child(first.folder).child("File").child(first.filename)
    let tail = try FileHandle(forWritingTo: stage)
    try tail.seekToEnd()
    try tail.write(contentsOf: Data("not synchronized".utf8))
    try tail.close()
    try check((try? disk.resumeDownload(first, limit: limit - 1, operation: DriveRead())) == nil,
              "Exceeded offline budget")
    try disk.resumeDownload(first, limit: limit, operation: DriveRead())
    let saved = try disk.offlineCopies()
    try check(try saved.count == 1 && disk.downloads().isEmpty
              && Data(contentsOf: disk.offlineFile(saved[0])) == data, "Offline file mismatch")
    try check(try !disk.cleanDownloads().contains { $0.id == row.path }, "Admitted a pinned cache entry")
    let pinned = try disk.offlineFile(saved[0])
    try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: pinned.path)
    let changed = try FileHandle(forWritingTo: pinned)
    try changed.write(contentsOf: Data("edit".utf8))
    try changed.close()
    try check((try? disk.removeOfflineCopy(saved[0])) == nil && pinned.exists, "Removed a changed snapshot")
    try data.write(to: pinned)
    let reading = try FileHandle(forReadingFrom: pinned)
    try check((try? disk.removeOfflineCopy(saved[0])) == nil && pinned.exists, "Removed open snapshot")
    try reading.close()
    var legacy = saved[0]
    legacy.digest = nil
    try JSONEncoder().encode(legacy).write(to: disk.offlineFolder.child(legacy.id.uuidString).child("Copy.json"), options: .atomic)
    try disk.removeOfflineCopy(legacy)
    try check(!pinned.exists, "Could not verify and remove legacy snapshot")
    print("PASS interrupted download, durable checkpoint, tail truncation, range resume, readback, budget and removal")
    let second = try partial()
    let part = disk.offlineFolder.child(second.folder).child("File").child(second.filename)
    let handle = try FileHandle(forWritingTo: part)
    try handle.write(contentsOf: Data("damaged".utf8))
    try handle.close()
    try check((try? disk.resumeDownload(second, limit: limit, operation: DriveRead())) == nil,
              "Resumed a corrupted prefix")
    try disk.discardDownload(second)
    let third = try partial()
    try Data("new revision".utf8).write(to: remote.child(row.relative))
    try check((try? disk.resumeDownload(third, limit: limit, operation: DriveRead())) == nil,
              "Mixed cloud revisions")
    try disk.withArchiveLock(account: account) { backend in
      try check((try? backend.restore(row, into: local, protected: []) { _, _ in }) == nil, "Restored a new revision")
    }
    try disk.discardDownload(third)
    try check(try disk.downloads().isEmpty && disk.offlineCopies().isEmpty && Data(contentsOf: file) == data,
              "Partial download published or original lost")
    print("PASS damaged prefix, changed cloud revision and discard isolation")
    // Repeat with a real shortcut, a generated file and the mounted helper. No hosted service.
    var pilot = MacPilot()
    try pilot.start(previewCount: 1)
    try pilot.replace(MacPilot(), in: db)
    let input = local.child("Trial-" + UUID().uuidString + ".bin")
    try data.write(to: input, options: .withoutOverwriting)
    var move = try CloudPlacement(file: Item(input), root: local, batch: UUID(), account: id,
      accountName: account.name, provider: account.provider.rawValue, move: true, protected: [])
    try db.save(move)
    try disk.withArchiveLock(account: account) {
      try move.execute(in: db, backend: $0, protected: [])
    }
    guard let receiptID = move.trashID, let trash = try db.entry(TrashRecord.self, id: receiptID) else {
      throw Problem("Missing trial move receipt")
    }
    defer { if trash.presentInTrash { try? trash.restore(db) } }
    try check(try Data(contentsOf: input) == data && trash.presentInTrash, "Trial shortcut readback failed")
    let before = pilot
    try pilot.confirmReopen(move, target: disk.mount.child(move.path), in: db)
    try pilot.replace(before, in: db)
    var lapsed = pilot
    lapsed.end()
    try lapsed.replace(pilot, in: db)
    let restarted = try Journal(root.child("Journal"))
    try trash.restore(restarted)
    try disk.withArchiveLock(account: account) {
      let extra = try $0.restore(move, into: local, protected: []) { _, _ in }
      try check(try MacPilot.load(restarted).ended && extra.target != input &&
                Data(contentsOf: extra.target) == data && Data(contentsOf: input) == data &&
                Data(contentsOf: remote.child(move.relative)) == data, "Trial expiry damaged a recovery path")
    }
    print("PASS mounted trial move and reopen, expiry before Put Back, restart, restore to numbered copy and intact provider file")
  }
}

extension CloudChecks {
  static func credentialChecks(_ original: CloudDisk) async throws {
    var disk = original
    let env = ProcessInfo.processInfo.environment
    guard disk.testKey != nil, let ca = env["FLOPPY_DRIVE_CA"], let port = env["FLOPPY_DAV"],
      let user = env["FLOPPY_TEST_ID"], let secret = env["FLOPPY_TEST_PASSWORD"],
      let replacement = env["FLOPPY_TEST_REPLACEMENT"], Int(port) != nil else {
      throw Problem("Use the disposable WebDAV repair server.")
    }
    disk.testCA = URL(fileURLWithPath: ca)
    let root = URL(fileURLWithPath: ca).parent
    try check(root.name.hasPrefix("FloppyLive-") && root.child("rotated").exists,
              "Invalid local server fixture")
    let url = "https://127.0.0.1:" + port + "/dav/"
    let account = DriveAccount(name: "Server", provider: .webDAV)
    _ = try disk.add(account, endpoint: url, user: user, password: secret)
    defer {
      try? disk.eject()
      if !disk.mounted, let current = try? disk.accounts().first { _ = try? disk.remove(current) }
    }
    let worker = try disk.start(limit: 1)
    let target = disk.mount.child("Server/Unsent.txt")
    let bytes = Data("kept during sign-in".utf8)
    let source = disk.root.parent.child("Record.txt")
    try bytes.write(to: source)
    let journal = try Journal(disk.root.parent.child("History"))
    var row = try CloudPlacement(file: Item(source), root: source.parent, batch: UUID(),
      account: account.id, accountName: account.name, provider: account.provider.rawValue,
      move: true, protected: [])
    try journal.save(row)
    try bytes.write(to: target)
    // Revoke the only grant while Finder has a pending write.
    let beforeRevocation = try Data(contentsOf: root.child("users"))
    try Data(contentsOf: root.child("rotated")).write(to: root.child("users"), options: .atomic)
    try await eventually("Expected a queued write after revocation") {
      try DriveCache(root: disk.cache).unsent.contains { $0.id == "Server/Unsent.txt" }
    }
    do {
      try disk.withArchiveLock(account: account) {
        try row.execute(in: journal, backend: $0, protected: [])
      }
      throw Problem("Revoked credentials still allowed upload")
    } catch let error as ProviderFailure where error.status == 401 {}
    try check(try row.issue == .signIn && !row.canRecheck(journal.load(ArchivePause.self))
              && Data(contentsOf: source) == bytes, "Lost local original on revocation")
    try await eventually("Missing Finder sign-in status", seconds: 22) {
      disk.activity()?.issues?[account.id.uuidString] == 401
    }
    try check((try? disk.eject()) == nil && disk.mounted, "Normal eject bypassed pending save")
    try await eventually("The repair could not suspend a durable queue") {
      try disk.suspendForSignIn(account)
      return !disk.mounted
    }
    worker.waitUntilExit()
    try check(try DriveCache(root: disk.cache).pending > 0, "Sign-in suspension lost the pending file")
    print("PASS revoked HTTPS grant, automatic retry hold, normal eject guard and pending save suspension")
    let cancelled = BrowserLogin(open: { _ in false })
    cancelled.cancel()
    try check((try? disk.renew(account, endpoint: url, user: user, password: replacement, login: cancelled)) == nil,
              "Cancelled sign-in succeeded")
    try check((try? disk.renew(account, endpoint: url, user: user, password: secret)) == nil,
              "Expired credentials replaced the original")
    var wrong = false
    do { _ = try disk.renew(account, endpoint: url, user: user+"peer", password: replacement) }
    catch { wrong = error.localizedDescription.contains("different account") }
    try check(try wrong && disk.accounts() == [account] && DriveCache(root: disk.cache).pending > 0,
              "A different valid account replaced the original")
    print("PASS cancelled, invalid and valid-but-different grants retained the original identity and cache")
    // Make the old key usable again to prove a restart alone cannot unlock it.
    try beforeRevocation.write(to: root.child("users"), options: .atomic)
    let restarted = try disk.start(limit: 1)
    try await eventually("Sign-in pause was not restored across restart") {
      disk.activity()?.issues?[account.id.uuidString] == 401
    }
    try await Task.sleep(nanoseconds: 3_500_000_000)
    try check(try DriveCache(root: disk.cache).unsent.contains { $0.id == "Server/Unsent.txt" },
              "The mount retried the old grant without a new sign-in")
    try disk.suspendForSignIn(account)
    restarted.waitUntilExit()
    try Data(contentsOf: root.child("rotated")).write(to: root.child("users"), options: .atomic)
    print("PASS Finder sign-in pause survived cancelled sign-in and helper restart")
    guard let updated = try disk.renew(account, endpoint: url, user: user, password: replacement).first else {
      throw Problem("Missing recovered account")
    }
    try check(updated.id == account.id && updated.name == account.name && updated.remote != account.remote,
              "Account change broke the existing path or reused the old secret")
    try CloudPlacement.signedIn(account: updated.id, in: journal)
    guard var saved = try journal.entry(CloudPlacement.self, id: row.id) else { throw Problem("Missing job") }
    try check(try saved.canRecheck(journal.load(ArchivePause.self)), "Valid sign-in did not release hold")
    let fresh = try disk.start(limit: 1)
    try await drain(disk)
    // Lose Finder access after the direct provider check. Verification must
    // remain pending even if the server can still return every byte.
    var disconnected = false
    do {
      try disk.withArchiveLock(account: updated) { backend in
        try saved.execute(in: journal, backend: backend, protected: [], recovering: true, notify: { item in
          if !disconnected && item.phase == .checking && item.version != nil {
            try disk.eject()
            fresh.waitUntilExit()
            disconnected = true
          }
        })
      }
      throw Problem("Verified a shortcut on a disconnected volume")
    } catch let error as Problem where disconnected && error.localizedDescription.contains("Mount Cloud Drive") {}
    guard let current = try journal.entry(CloudPlacement.self, id: row.id) else { throw Problem("Missing retry") }
    try check(try !disk.mounted && current.phase == .checking && current.issue == .checkCopy
      && current.verifiedAt == nil && current.trashID == nil && Data(contentsOf: source) == bytes,
      "Missing Finder route did not preserve the reviewed local file")
    saved = current
    let reconnected = try disk.start(limit: 1)
    try disk.withArchiveLock(account: updated) {
      try saved.execute(in: journal, backend: $0, protected: [], recovering: true)
    }
    try check(try saved.finished && saved.trashID == nil && Data(contentsOf: target) == bytes
              && Data(contentsOf: source) == bytes && Data(contentsOf: disk.mount.child(saved.path)) == bytes,
              "Recovery lost the original, changed the Finder route or repeated retirement")
    try disk.eject()
    reconnected.waitUntilExit()
    print("PASS mount lost during verification, original preserved, remounted and rechecked existing copy")
    print("PASS replacement key, stable account ID, verified unsent replay and interrupted archive recovery")
  }
}

extension CloudChecks {
  static func oauthRotation(_ disk: CloudDisk) throws {
    try check(disk.testKey != nil && disk.binary.parent.name.hasPrefix("fixture."),
              "Use the disposable sign-in helper")
    func approval(_ code: String) -> BrowserLogin {
      BrowserLogin { url in
        guard url.scheme == "http", url.host == "127.0.0.1", url.port == 53682, url.path == "/auth",
              var callback = URLComponents(url: url, resolvingAgainstBaseURL: false),
              callback.queryItems?.first?.name == "state" else { return false }
        callback.path = "/"
        callback.queryItems?.append(URLQueryItem(name: "code", value: code))
        guard let address = callback.url else { return false }
        let browser = Process()
        browser.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
        browser.arguments = ["-q", "--noproxy", "*", "--max-time", "5", "-fs", "-o", "/dev/null",
                             address.absoluteString]
        do { try browser.run() } catch { return false }
        browser.waitUntilExit()
        return browser.terminationStatus == 0
      }
    }
    for provider in [DriveProvider.google, .microsoft, .dropbox, .box] {
      let item = DriveAccount(name: provider.rawValue, provider: provider)
      print("Checking local OAuth exchange for", item.name)
      let original = try disk.add(item, login: approval("initial"))[0]
      // The first grant has a one-second lifetime. The replacement from
      // automatic refresh ages into the ten-second OAuth refresh window.
      let file = disk.root.parent.child("Original.txt")
      let bytes = Data("preserve the reviewed version".utf8)
      try bytes.write(to: file)
      let row = try CloudPlacement(file: Item(file), root: file.parent, batch: UUID(), account: item.id,
        accountName: item.name, provider: provider.rawValue, move: false, protected: [])
      Thread.sleep(forTimeInterval: 7)
      do {
        _ = try CloudDisk.Archive(drive: disk, account: original).version(row)
        throw Problem("Revoked grant allowed readback")
      } catch let error as ProviderFailure where error.status == 401 {}
      try check(try disk.accounts() == [original] && Data(contentsOf: file) == bytes,
                "Revoked refresh changed the original account or document")
      print("PASS automatic refresh followed by revoked grant and sign-in required", item.name)
      do {
        _ = try disk.renew(original, login: approval("unrelated"))
        throw Problem("Accepted swapped identity for " + item.name)
      } catch let error as Problem where error.localizedDescription.contains("different account") {}
      try check(try disk.accounts() == [original], "Account changed after identity mismatch for " + item.name)
      let result = try disk.renew(original, login: approval("replacement"))[0]
      try check(try result.id == original.id && result.name == original.name
        && result.remote != original.remote && disk.accounts() == [result]
        && !String(decoding: Data(contentsOf: disk.config), as: UTF8.self).contains("fake-access"),
        "Credential renewal changed the account or saved tokens in the clear")
      _ = try disk.remove(result)
      print("PASS browser callback, subject mismatch rollback, encrypted renewal and stable ID", item.name)
    }
  }
}
