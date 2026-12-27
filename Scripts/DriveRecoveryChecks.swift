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
      retry.interrupted(now: base)
      try check(retry.due == base.addingTimeInterval(delay)
        && !retry.ready(online: false, now: .distantFuture) && !retry.ready(online: true, now: base),
        "Incorrect retry cadence")
    }
    retry.expedite()
    try check(retry.ready(online: true), "Network recovery didn't advance retry")
    retry.mounted(now: base)
    retry.interrupted(now: base.addingTimeInterval(61))
    try check(retry.attempts == 1, "Long successful mount did not reset retries")

    _ = try disk.add(DriveAccount(name: "Test", provider: .folder, source: source))
    let hub = CloudHub(disk: disk, preferences: settings)
    func wait(_ reason: String, _ condition: () throws -> Bool) throws {
      let deadline = Date().addingTimeInterval(24)
      repeat {
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        if try condition() { return }
      } while Date() < deadline
      throw Problem(reason + " · " + (hub.error ?? hub.status))
    }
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
    hub.networkChanged(online: false)
    hub.networkChanged(online: true)
    hub.resume()
    try check(try hub.connected && pid() == initial && disk.ownerRunning, "Healthy helper restarted on wake")
    let payload = Data(repeating: 0x32, count: 131077)
    try payload.write(to: disk.mount.child("Test/resume.bin"))
    try check(try DriveCache(root: disk.cache).pending > 0 && kill(initial, SIGKILL) == 0,
              "Failed to interrupt fixture helper with pending data")
    let missing = root.child("Missing")
    try fm.moveItem(at: source, to: missing)
    try wait("No retry after failed remount") { hub.recovery.attempts >= 2 && hub.busy == nil }
    try fm.moveItem(at: missing, to: source)
    // No manual connect or path event. The timer must retry on its own.
    try wait("Timed recovery failed") { hub.connected && hub.busy == nil && hub.lastRecovery != nil }
    try wait("Pending save lost") {
      try (try? Data(contentsOf: source.child("resume.bin"))) == payload
        && DriveCache(root: disk.cache).pending == 0 && disk.activity()?.pending == 0
    }
    try check(try pid() != initial && disk.ownerRunning, "Expected a new helper")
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
  }
}
