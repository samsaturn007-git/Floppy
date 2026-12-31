import Core
import Foundation

// Compile this same driver against the original and current Core in separate executables.
@main enum Rollback {
  static func main() {
    do { try run() }
    catch {
      print("FAIL rollback fixture", error.localizedDescription)
      exit(1)
    }
  }
  static func run() throws {
    let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    try check(root.name.hasPrefix("M9-rollback.") && root.parent.resolvingSymlinksInPath() ==
      fm.temporaryDirectory.resolvingSymlinksInPath(), "Use a temporary rollback profile.")
    let db = try Journal(root.child("Journal"))
    let source = root.child("pending.bin"), copy = root.child("Backup")
    let shortcut = root.child("M9-" + root.name + ".txt"), target = root.child("Target.txt")
    let data = Data(repeating: 73, count: 5_242_883)
    let message = Data("Rollback fixture".utf8)
    let kitURL = root.child("Existing.floppykit"), vaultURL = root.child("ExistingVault")
    let action = CommandLine.arguments[2]
    if action == "seed" {
      let kit = Kit()
      try kit.save(kitURL)
      let vault = try Vault.create(vaultURL, kit: kit)
      try vault.record(message, path: "Legacy.txt")
      try fm.createDirectory(at: copy, withIntermediateDirectories: false)
      try data.write(to: source, options: .withoutOverwriting)
      var job = try Pending(Item(source), drive: Location(copy), batch: UUID())
      try db.save(job)
      do {
        try job.perform(db) { _, _ in throw CancellationError() }
        throw Problem("Expected a partial copy.")
      } catch is CancellationError {}
      try check(job.stage.exists, "Missing staged copy.")
      try message.write(to: shortcut, options: .withoutOverwriting)
      try message.write(to: target, options: .withoutOverwriting)
      let part = try RemovalPart.files([Item(shortcut)], root: root, knownSync: [])[0]
      try TrashRecord.move(part, title: "Fixture", batch: UUID(), db: db, cloudPath: "Test/Target.txt", shortcutTo: target)
      print("PASS build 35 created a verified shortcut, Trash record and interrupted copy")
      return
    }
    guard let record = try db.load(TrashRecord.self).first else { throw Problem("Missing original record.") }
    if action == "cleanup" {
      if record.restored == nil { try record.restore(db) }
      return
    }
    try check(try Data(contentsOf: shortcut) == message && Data(contentsOf: target) == message &&
      Data(contentsOf: source) == data, "Original content changed.")
    let vault = try Vault(vaultURL, kit: Kit(file: kitURL))
    func verifyExports(_ expected: [String: Data]) throws {
      let output = root.child("Export-" + action)
      try fm.createDirectory(at: output, withIntermediateDirectories: false)
      try check(vault.entries.count == expected.count, "Wrong version count on rollback.")
      for item in vault.entries {
        let file = try vault.export(item, to: output)
        try check(try Data(contentsOf: file) == expected[item.path], "Export changed across builds.")
      }
      print("PASS existing kit and verified vault export on", action)
    }
    #if PREVIOUS
    try verifyExports(["Legacy.txt": message, "Updated.bin": data])
    try check(try action == "rollback" && record.restored == nil && db.load(Pending.self).isEmpty &&
      Data(contentsOf: copy.child(source.name)) == data, "Rollback lost copy.")
    try record.restore(db)
    print("PASS build 35 read the upgraded journal and restored the original over its unchanged shortcut")
    #else
    if action == "upgrade" {
      guard var job = try db.load(Pending.self).first else { throw Problem("Missing pending copy.") }
      try check(record.matchesShortcut(to: target) && (job.copied ?? 0) > 0, "Missing legacy state.")
      var trial = MacPilot()
      try trial.start(previewCount: 1)
      trial.end()
      try trial.replace(MacPilot(), in: db)
      var safety = PlacementControl()
      safety.halted = true
      try safety.replace(PlacementControl(), in: db)
      try verifyExports(["Legacy.txt": message])
      try vault.store(source, path: "Updated.bin", stamp: Stamp(source))
      try job.perform(db)
      print("PASS current build validated the shortcut and resumed the build 35 copy after expiry")
    } else {
      try verifyExports(["Legacy.txt": message, "Updated.bin": data])
      try check(try action == "verify" && record.restored != nil && MacPilot.load(db).ended &&
        PlacementControl.load(db).halted && Data(contentsOf: copy.child(source.name)) == data &&
        db.load(Receipt.self).count == 1 && db.load(Pending.self).isEmpty, "Round trip mismatch.")
      print("PASS re-upgrade retained the pause, expired trial, restored original and one copy receipt")
    }
    #endif
  }
}
