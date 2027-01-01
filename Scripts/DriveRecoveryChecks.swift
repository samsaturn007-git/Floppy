import AppKit
import Core

// Run as a separate layout-check process. Never call Model.shared or use the
// real app's preferences, account files, Desktop or Keychain.
@MainActor
enum DriveRecoveryChecks {
  static func run(helper: URL) throws {
    _ = NSApplication.shared
    let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true).child(".build/Floppy-Recovery-" + UUID().uuidString)
    let disk = CloudDisk(root: root.child("Private"), binary: helper, testKey: UUID().uuidString)
    let source = root.child("Local")
    let desktop = root.child("Desktop")
    let suite = "local.floppy.recovery." + UUID().uuidString
    let settings = UserDefaults(suiteName: suite)!
    try fm.createDirectory(at: source, withIntermediateDirectories: true)
    try fm.createDirectory(at: desktop, withIntermediateDirectories: false)
    defer {
      settings.removePersistentDomain(forName: suite)
      try? disk.detachStoppedMount()
      try? disk.eject()
      if !disk.mounted { try? fm.removeItem(at: root) }
    }

    let base = Date()
    var retry = DriveRetry()
    for delay: TimeInterval in [2, 5, 10, 20, 40, 60, 120, 120] {
      retry.mounted(now: base)
      retry.interrupted(now: base, jitter: 1)
      try check(retry.due == base.addingTimeInterval(delay)
        && !retry.ready(online: false, now: .distantFuture) && !retry.ready(online: true, now: base),
        "Incorrect retry cadence")
    }
    retry.expedite()
    try check(retry.ready(online: true), "Network recovery didn't advance retry")
    retry.mounted(now: base)
    retry.interrupted(now: base.addingTimeInterval(61))
    try check(retry.attempts == 1, "Long successful mount did not reset retries")

    let account = try disk.add(DriveAccount(name: "Test", provider: .folder, source: source))[0]
    let db = try Journal(root.child("Journal"))
    var pilot = MacPilot()
    try pilot.start(previewCount: 1, at: Date().addingTimeInterval(-18 * 86400))
    try pilot.replace(MacPilot(), in: db)
    try check(try MacPilot.load(db).phase(offline: true) == .expired, "Expected a lapsed trial.")
    let hub = CloudHub(disk: disk, preferences: settings)
    func wait(_ reason: String, _ condition: () throws -> Bool) throws {
      let deadline = Date().addingTimeInterval(24)
      repeat {
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        if try condition() { return }
      } while Date() < deadline
      throw Problem(reason + " · " + (hub.error ?? hub.status))
    }
    try check(!hub.restoreOnLaunch, "A new installation must not auto-mount")
    hub.restoreOnLaunch = true
    hub.launch(allowRestore: false)
    try check(!hub.connected && hub.busy == nil, "Setup started a cloud connection")
    hub.launch()
    try wait("Initial connection failed") { hub.connected && hub.busy == nil }
    let links = DriveLinks(disk: disk, desktop: desktop, name: "Fixture")
    let alias = desktop.child("Fixture Drive")
    try links.updateDesktop(show: true)
    try links.updateDesktop(show: true)
    try check(try URL(resolvingAliasFileAt: alias, options: [.withoutUI, .withoutMounting]).path == disk.mount.path,
              "Desktop alias should resolve to the live mount")
    try links.updateDesktop(show: false)
    try check(!alias.exists, "Desktop alias remained after eject")
    try links.updateDesktop(show: true)
    try fm.removeItem(at: alias)
    let unrelated = Data("unrelated file".utf8)
    try unrelated.write(to: alias)
    try links.updateDesktop(show: false)
    try check(try (try? links.updateDesktop(show: true)) == nil && Data(contentsOf: alias) == unrelated,
              "Existing Desktop item replaced")
    print("PASS Desktop alias readback, idempotence, removal and collision protection")
    if ProcessInfo.processInfo.environment["FLOPPY_CHECK_FAVORITE"] == "1" {
      defer { try? links.updateSidebar(show: false) }
      try links.updateSidebar(show: true)
      try links.updateSidebar(show: true)
      try links.updateSidebar(show: false)
      print("PASS named Finder favorite inserted, read back and removed")
    }

    struct Owner: Decodable { let pid: Int32 }
    func pid() throws -> Int32 {
      try JSONDecoder().decode(Owner.self, from: Data(contentsOf: disk.root.child("MountOwner.json"))).pid
    }
    let initial = try pid()
    let edit = disk.mount.child("Test/edit.bin")
    try Data().write(to: edit)
    let output = try FileHandle(forWritingTo: edit)
    defer { try? output.close() }
    var expected = Data()
    // Optional extended real-time soak keeps the same file open between writes.
    // These callbacks simulate reachability and wake, never system power changes.
    let duration = Double(ProcessInfo.processInfo.environment["FLOPPY_M9_EDIT_SECONDS"] ?? "0") ?? 0
    try check((0...259200).contains(duration), "Expected a duration of 0 to 72 hours")
    let start = ContinuousClock.now
    let rounds = max(20, Int(ceil(duration / 60)))
    for i in 0..<rounds {
      let chunk = Data(repeating: UInt8(truncatingIfNeeded: i), count: 4093)
      try output.write(contentsOf: chunk)
      try output.synchronize()
      expected.append(chunk)
      if duration > 0 {
        let due = start.advanced(by: .seconds(duration * Double(i+1) / Double(rounds)))
        while ContinuousClock.now < due {
          RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        }
      }
      hub.networkChanged(online: false)
      hub.networkChanged(online: true)
      hub.resume()
      try check(try hub.connected && pid() == initial && disk.ownerRunning,
                "Healthy helper restarted on simulated wake")
    }
    try output.close()
    try wait("Lost open-file edits") {
      try (try? Data(contentsOf: source.child("edit.bin"))) == expected && DriveCache(root: disk.cache).pending == 0
    }
    print("PASS", rounds, "simulated path changes and wakes during a byte-verified edit · elapsed", ContinuousClock.now - start)
    let payload = Data(repeating: 0x32, count: 131077)
    try payload.write(to: disk.mount.child("Test/resume.bin"))
    try check(try DriveCache(root: disk.cache).pending > 0 && kill(initial, SIGKILL) == 0,
              "Failed to interrupt fixture helper with pending data")
    guard let dirty = try DriveCache(root: disk.cache).unsent.first(where: { $0.id == "Test/resume.bin" })
    else { throw Problem("Stopped helper lost the complete dirty file") }
    let exported = root.child("Export.bin")
    try disk.saveCopy(dirty, to: exported)
    try check(try Data(contentsOf: exported) == payload && DriveCache(root: disk.cache).pending > 0
      && (try? disk.saveCopy(dirty, to: exported)) == nil, "Dirty export or overwrite protection failed")
    print("PASS offline export after helper kill, intact queue and destination collision")
    let missing = root.child("Missing")
    try fm.moveItem(at: source, to: missing)
    try wait("No retry after failed remount") { hub.recovery.attempts >= 2 && hub.busy == nil }
    try fm.moveItem(at: missing, to: source)
    let available = DispatchTime.now().uptimeNanoseconds
    // No manual connect or path event. The timer must retry on its own.
    try wait("Timed recovery failed") { hub.connected && hub.busy == nil && hub.lastRecovery != nil }
    let reconnected = DispatchTime.now().uptimeNanoseconds
    try wait("Pending save lost") {
      try (try? Data(contentsOf: source.child("resume.bin"))) == payload
        && DriveCache(root: disk.cache).pending == 0 && disk.activity()?.pending == 0
    }
    try check(try pid() != initial && disk.ownerRunning, "Expected a new helper")
    let drained = DispatchTime.now().uptimeNanoseconds
    print(String(format: "Local recovery · remounted %.3f s · verified and drained %.3f s",
                 Double(reconnected - available) / 1e9, Double(drained - available) / 1e9))
    print("PASS automatic remount after helper crash, failed retry and byte-verified queued upload")
    hub.eject()
    try wait("Eject failed") { !hub.connected && hub.busy == nil }
    hub.resume()
    try check(!disk.mounted && !hub.recovery.wanted && settings.bool(forKey: "cloudEjected"),
              "Intentional eject lost on wake")
    hub.connect(show: false)
    try wait("Couldn't manually remount") { hub.connected && hub.busy == nil }
    hub.willUnmount(disk.mount)
    try disk.eject()
    try wait("External eject was undone") { !hub.connected && hub.busy == nil }
    hub.resume()
    try check(!disk.mounted && !hub.recovery.wanted, "Manual eject started a new connection")
    print("PASS intentional eject from Floppy and Finder stays ejected across wake")
    try wait("Fixture helper still running") { !disk.ownerRunning }
    try check(try disk.remove(account).isEmpty && hub.prepareQuit() &&
              Data(contentsOf: source.child("edit.bin")) == expected && Data(contentsOf: exported) == payload,
              "Disconnect or quit changed an edit.")
    print("PASS lapsed trial, account add/remove, offline export, disconnect and quit")
  }
}
