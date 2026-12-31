import Core
import CryptoKit
import SwiftUI

@MainActor enum M7Checks {
  static func run(_ root: URL) throws {
    try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    let state = root.child("Journal")
    let db = try Journal(state)
    func file(_ path: String, _ data: String) throws -> URL {
      let url = root.child(path)
      try fm.createDirectory(at: url.parent, withIntermediateDirectories: true)
      try Data(data.utf8).write(to: url)
      return url
    }

    let model = try file(".ollama/models/blobs/offline", "local weights")
    let chat = try file(".codex/sessions/test.jsonl", "api_key=fixture-marker-1234567\nuser@example.invalid\nhello")
    let mail = try file("Library/Mail/Outbox/Draft.emlx", "outgoing")
    let backup = try file("Library/Application Support/MobileSync/Backup/Phone/Manifest.db", "last backup")
    let secret = try file("Library/Group Containers/team.acme/Store.sqlite", "shared")
    let possible = try file("Library/Preferences/com.acme.Former.plist", "old")
    let first = Installed(id: root.child("Editor.app"), bundle: "com.acme.Editor", support: [], used: nil)
    let second = Installed(id: root.child("Player.app"), bundle: "com.acme.Player", support: [], used: nil)
    var branded = first
    branded.teamID = "TESTTEAM"
    let suite = Installed(id: root.child("Other.app"), bundle: "org.example.Second", support: [], used: nil, teamID: "TESTTEAM")
    try check(AppCare.sibling(branded, in: [branded, suite])?.id == suite.id, "Shared signing team missed")
    let rows = try AppCare.leftovers(home: root, excluded: [], inventory: [first, second])
    try check(rows.contains { $0.id.path == secret.parent.path && $0.reason.contains("Shared") }
              && rows.contains { $0.id.path == possible.path && $0.reason.contains("Editor") }, "Shared or leftover app data · " + rows.map(\.reason).joined(separator: ", "))
    let prefs = try file("Library/Preferences/com.acme.Editor.plist", "prefs")
    let settings = try RemovalPart(prefs, "Preferences", directory: false, size: 5)
    let library = root.child("Library")
    try check(AppCare.blocked(first, part: settings, inventory: [first, second], library: library,
                              excluded: [], reset: true)?.contains("Player") == true &&
      AppCare.blocked(first, part: settings, inventory: [first], library: library, excluded: [], reset: true) == nil &&
      AppCare.blocked(first, part: settings, inventory: [first], library: library, excluded: [prefs], reset: true) != nil,
      "Sibling vendor or excluded reset")
    _ = try file("Library/LaunchAgents/com.acme.Editor.plist", "unverified")
    try check(AppCare.blocked(first, part: settings, inventory: [first], library: library,
                              excluded: [], reset: true)?.contains("vendor") == true, "Service did not defer to vendor")
    print("PASS M7 shared container, same-vendor app, scoped reset, exclusions, login agent and uncertain orphan")
    let history = try file("Library/Application Support/Google/Chrome/Default/History", "never read")
    let cookies = try file("Library/Application Support/Google/Chrome/Default/Cookies", "private")
    let profile = history.parent.child("Preferences")
    try Data(#"{"profile":{"exit_type":"Crashed"}}"#.utf8).write(to: profile)
    let cache = try file("Library/Caches/Google/Chrome/Default/data", "cache")
    let browser = Installed(id: root.child("Chrome.app"), bundle: "com.google.Chrome", support: [], used: nil)
    let dirty = try MaintenanceEntry.scan(.apps, home: root, apps: [browser], files: [], excluded: [])
    try check(dirty.count == 1 && dirty[0].protection?.contains("unclean") == true &&
      !CacheReviewLevel.advanced.allows(dirty[0]) && (try? dirty[0].removal(home: root, excluded: [])) == nil, "Dirty browser")
    let profiles = try SystemFinding.inventory(.browser, home: root, excluded: [])
    try check(profiles.count == 2 && profiles.allSatisfy { $0.reason.contains("Unclean") }, "Browser scope")
    try Data(#"{"profile":{"exit_type":"Normal"}}"#.utf8).write(to: profile)
    let clean = try MaintenanceEntry.scan(.apps, home: root, apps: [browser], files: [], excluded: [])
    try check(clean.count == 1 && CacheReviewLevel.advanced.allows(clean[0]), "Clean cache unavailable")
    _ = try file("Library/Application Support/Google/Chrome/SingletonLock", "active")
    try check((try? clean[0].removal(home: root, excluded: [])) == nil, "Late launch passed")
    let info = try SystemFinding.inventory(.library, home: root, excluded: [])
    try check(info.contains { $0.reason.contains("Drafts") } && info.contains { $0.reason.contains("Unverified backup") },
              "Backup or draft reason missing")
    print("PASS M7 unclean browser, late profile lock, individual cookies and history, unsent mail and unverified backup")

    let item = try SystemFinding.explain(model, home: root, excluded: [], running: [])
    let project = try file("Dev/Project/node_modules/demo/index.js", "source")
    let active = try SystemFinding.explain(project, home: root, excluded: [], running: ["node"])
    let unknown = try SystemFinding.explain(project, home: root, excluded: [], running: nil)
    let missing = try SystemFinding.explain(project, home: root, excluded: [], running: [])
    let sharedStore = try file("Library/pnpm/store/cache", "shared")
    let store = try SystemFinding.explain(sharedStore, home: root, excluded: [], running: [])
    try check(item.reason.contains("offline") && item.size != nil && item.date != nil
      && active.reason.contains("Active build") && unknown.reason.contains("Can’t verify")
      && missing.reason.contains("Missing npm lockfile") && store.reason.contains("Shared"), "Owner or rebuild evidence")
    try check([model, chat, mail, backup, secret].allSatisfy { protectedCleanupName($0) && !eligibleForTrash($0) },
              "Protected data eligible for routine cleanup")
    try check((try? HistoryAudit.audit(chat, consent: false, excluded: [])) == nil &&
              (try? HistoryAudit.audit(chat, consent: true, excluded: [chat.parent])) == nil, "Audit scope bypass")
    let audit = try HistoryAudit.audit(chat, consent: true, excluded: [])
    try check(audit.warnings == 2 && (try? audit.export(root, reviewed: false, excluded: [])) == nil, "Consent or audit")
    let masked = try audit.export(root, reviewed: true, excluded: [])
    let text = try String(contentsOf: masked, encoding: .utf8)
    try check(try text.contains("[masked]") && !text.contains("fixture-marker") && !text.contains("example.invalid") &&
      !text.contains("hello") && db.load(SystemReceipt.self).isEmpty, "Leaked conversation")
    let link = root.child("linked.txt")
    try fm.createSymbolicLink(at: link, withDestinationURL: chat)
    try check((try? HistoryAudit.audit(link, consent: true, excluded: [])) == nil, "Linked audit")
    print("PASS M7 offline model, active build, missing lockfile, unknown process state, shared store and private history export")

    try schedules(root, db: db)
    try tools(state, db: db)
    try check([mail, backup, model, chat, history, cookies, cache, secret, possible, prefs, project, sharedStore].allSatisfy(\.exists),
              "Protected target moved")
    var pressure = PressureWatch()
    try check(!pressure.observe(cpu: 0.98, now: 1) && !pressure.observe(cpu: 0.92, now: 20)
              && pressure.observe(cpu: 0.99, now: 21), "Sustained pressure")
    pressure.snooze(21)
    try check(!pressure.observe(cpu: 1, now: 800) && !pressure.observe(cpu: nil, now: 921)
              && LiveStatus.sensorStatus.contains("Unavailable"), "Pressure snooze or unsupported sensor")
    let readings = try ProcessReading.sample { _, _ in
      " 42 Mon Dec 28 06:46:31 2026  25.5  32 /Applications/Fixture App\n"
    }
    try check(readings.count == 1 && readings[0].name == "Fixture App" && readings[0].resident == 32768
              && readings[0].cpu == 25.5, "Process parsing")
    try check(try ProcessReading.sample().contains { $0.pid == getpid() }, "Real process sampling unavailable")
    let health = HealthReading.inspect { _, _ in throw Problem("unavailable") }
    try check(health.first?.value == "Unknown", "Missing health results shown as healthy")
    print("PASS M7 unavailable sensor and health state, sustained pressure, snooze and process samples")
  }

  static func schedules(_ root: URL, db: Journal) throws {
    let now = Date(), later = now.addingTimeInterval(8 * 86400)
    var legacy = CacheSchedule()
    legacy.activate([.pip], frequency: .weekly, now: now, home: root)
    legacy.approval = nil
    legacy.permanent = true
    let legacyFolder = root.child("Legacy")
    try Journal(legacyFolder).save(legacy)
    let migrated = Model(state: legacyFolder)
    try check(!migrated.cacheSchedule.enabled && migrated.cacheSchedule.tools == [.pip]
      && !Model(state: legacyFolder).cacheSchedule.enabled, "Legacy approval reused or selections lost")
    var rule = CacheSchedule()
    rule.activate([.go], frequency: .low, now: now, home: root, dryRun: false, thresholdGB: 10, exclusions: ["test"])
    try check(rule.approved(["test"]) && !rule.approved([]) && rule.due(at: later, free: 9, capacity: 20) &&
      !rule.due(at: later, free: 10_000_000_000, capacity: 20_000_000_000), "Threshold or scope")
    let roundTrip = try JSONDecoder().decode(CacheSchedule.self, from: JSONEncoder().encode(rule))
    try check(roundTrip.approved(["test"]), "Approval lost on restart")
    rule.thresholdGB = 20
    try check(!rule.approved(["test"]), "Rule mutation retained approval")
    rule.activate([.npm], frequency: .weekly, now: now, home: root, dryRun: false)
    try check(!rule.enabled, "Shared store enrolled in automatic action")
    try check(!CacheConditions(idle: 1000, externalPower: true, reviewing: true).ready
      && !CacheConditions(idle: 300, externalPower: false, reviewing: false).ready
      && !CacheConditions(idle: 299, externalPower: true, reviewing: false).ready &&
      CacheConditions(idle: 300, externalPower: true, reviewing: false).ready, "Power, idle or manual review")
    let go = root.child(CacheTool.go.rawValue)
    let data = Data("!<arch>\n__.PKGDEF       0           0     0     644     9         \u{60}\ngo object".utf8)
    let hash = hex(SHA256.hash(data: data))
    let folder = go.child(String(hash.prefix(2)))
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    let package = folder.child(hash + "-d")
    try data.write(to: package)
    let privateFile = folder.child("personal.txt")
    try Data("private".utf8).write(to: privateFile)
    let altered = folder.child(String(hash.prefix(2)) + String(repeating: "1", count: 62) + "-d")
    try data.write(to: altered)
    func fire(_ dry: Bool, _ allowed: Bool, _ tools: Set<String>, _ excluded: [URL]) -> String {
      CacheSchedule.execute([.go], home: root, excluded: excluded, now: later, batch: UUID(),
        control: Control(), db: db, dryRun: dry, eligible: { allowed }, processes: { tools })
    }
    let preview = fire(true, true, [], [])
    try check(preview.hasPrefix("Dry run · 1") && package.exists, "Preview mismatch: " + preview)
    _ = fire(false, false, [], [])
    _ = fire(false, true, ["go"], [])
    _ = fire(false, true, [], [go])
    try check(package.exists, "Schedule skipped a guard")
    let moved = fire(false, true, [], [])
    guard !package.exists, privateFile.exists, altered.exists, let record = try db.load(TrashRecord.self).first else {
      throw Problem("Generated-only rule failed: " + moved)
    }
    try record.restore(db)
    try check(try Data(contentsOf: package) == data, "Scheduled output did not restore")
    print("PASS M7 schedule preview, AC, idle, manual review, rule mutation, threshold, exclusion, generated-only Trash and Put Back")
  }

  static func tools(_ state: URL, db: Journal) throws {
    let id = String(repeating: "a", count: 64)
    var removed = false, started = false, mutations = 0
    let docker: SystemCommand.Invoke = { tool, args in
      try check(tool == .docker && args.prefix(2) == ["--host", "unix:///fixture.sock"], "Wrong Docker host")
      switch Array(args.dropFirst(2).prefix(2)) {
      case ["system", "df"]: return "Build Cache\t6GB\n"
      case ["volume", "ls"]: return "database\n"
      case ["container", "ls"]: return removed || started ? "" : id + "\tstopped\t1MB\n"
      case ["image", "ls"]: return "sha256:" + id + "\timage:latest\t2GB\n"
      case ["container", "rm"]:
        try check(Array(args.suffix(3)) == ["container", "rm", id], "Docker scope")
        removed = true; mutations += 1; return ""
      default: throw Problem("Unexpected Docker call")
      }
    }
    let review = try DockerReview.inspect(socket: "unix:///fixture.sock", invoke: docker)
    try check(review.items.count == 4 && review.items.filter { $0.command != nil }.count == 2, "Docker groups")
    guard let stopped = review.items.first(where: { $0.kind == .stopped }),
          let volume = review.items.first(where: { $0.kind == .volume }) else { throw Problem("Missing Docker objects") }
    try check((try? review.remove(volume, approved: true, invoke: docker)) == nil &&
              (try? review.remove(stopped, approved: false, invoke: docker)) == nil, "Unsafe Docker command")
    started = true
    try check((try? review.remove(stopped, approved: true, invoke: docker)) == nil && mutations == 0, "Stale container")
    started = false
    try review.remove(stopped, approved: true, invoke: docker)
    try check(mutations == 1, "Repeated Docker removal")
    let json = #"{"formulae":[{"name":"sample","installed_versions":["1"],"current_version":"2"},{"name":"--all","installed_versions":["1"],"current_version":"2"}],"casks":[{"name":"sample-app","installed_versions":["2"],"current_version":"3"}]}"#
    var failure = true
    let brew: SystemCommand.Invoke = { tool, args in
      try check(tool == .brew, "Wrong update source")
      if args == ["outdated", "--json=v2"] { return json }
      if args == ["list", "--versions", "--formula", "sample"] { return "sample 2" }
      try check(args == ["upgrade", "--formula", "sample"], "Unscoped update")
      if failure { throw Problem("Offline") }
      return ""
    }
    let list = try BrewUpdate.list(brew)
    try check(list.count == 2 && list[1].cask, "Formula, cask or invalid token")
    do {
      try SystemReceipt.perform("Homebrew · sample", db: db) { try list[0].apply(brew) }
      throw Problem("Accepted failed update")
    } catch { try check(error.localizedDescription.contains("Offline"), "Missing update failure reason") }
    failure = false
    try SystemReceipt.perform("Homebrew · sample", db: db) { try list[0].apply(brew) }
    let restarted = try SystemReceipt.history(Journal(state))
    try check(restarted.contains { $0.state == .failed && $0.detail.contains("Offline") } &&
      restarted.contains { $0.state == .tool } && restarted.contains { $0.state == .restored } &&
      !SystemReceipt.exportText(restarted).contains("sample"), "Receipt scope after restart")
    print("PASS M7 simulated Docker inventory, protected volumes, late start, exact removal, failed update, retry and redacted receipts")
  }
}
