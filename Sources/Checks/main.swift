import Core
import Foundation
import ReleaseRead
import SQLite3

func mustFail(_ action: () throws -> Void) throws {
  do { try action() } catch { return }
  throw Problem("Expected rejection")
}
func run() throws {
  if CommandLine.arguments.count == 2
    && ["--public-multi-gib", "--public-read-worker"].contains(CommandLine.arguments[1])
  {
    try publicLargeCheck(worker: CommandLine.arguments[1] == "--public-read-worker")
    return
  }
  #if DEBUG
    if CommandLine.arguments.count == 2
      && ["--stop-upload", "--stop-download"].contains(CommandLine.arguments[1])
    {
      try stopTransferWorker(downloading: CommandLine.arguments[1] == "--stop-download")
      return
    }
  #endif
  if CommandLine.arguments == [CommandLine.arguments[0], "--max-share"] {
    try maximumShareCheck()
    return
  }
  if CommandLine.arguments.count == 2
    && ["--public-cloud", "--local-cloud"].contains(CommandLine.arguments[1])
  {
    try cloudChecks(CommandLine.arguments[1] == "--local-cloud")
    return
  }
  if CommandLine.arguments.count == 4 && CommandLine.arguments[1] == "--interrupt" {
    try interruptedWorker()
    return
  }
  let base = fm.temporaryDirectory.child("FloppyChecks-\(UUID())")
  try fm.createDirectory(at: base, withIntermediateDirectories: false)
  defer { try? fm.removeItem(at: base) }
  let folder = base.child("Originals")
  let nested = folder.child("nested")
  let output = base.child("Out")
  for u in [nested, output] { try fm.createDirectory(at: u, withIntermediateDirectories: true) }
  let parsed = try MoveRule("Move PDF invoices from Originals to Accounts", root: folder)
  try check(
    parsed.ext == "pdf" && parsed.keyword == "invoice" && parsed.folder == "Accounts",
    "Rule grammar")
  try mustFail { _ = try MoveRule("Move PDF invoices from Downloads to Accounts", root: folder) }
  try mustFail { _ = try MoveRule("Move PDF to ../Accounts", root: folder) }
  let source = nested.child("चित्र 🪷.bin")
  let twin = folder.child("duplicate.bin")
  let data = Data(repeating: 42, count: 3 * block + 311)
  try data.write(to: source)
  try data.write(to: twin)
  try Data().write(to: folder.child("Empty"))
  try fm.createSymbolicLink(at: folder.child("escape"), withDestinationURL: base)
  try fm.linkItem(at: folder.child("Empty"), to: folder.child("hardlink"))
  let scan = try Scan.run([folder], inside: true)
  try check(scan.files.contains { $0.relative == "nested/" + source.name }, "Nested path")
  try check(
    scan.files.count == 4 && scan.skipped == 1,
    "Scan count \(scan.files.count), skipped \(scan.skipped)")
  try check(try Scan.duplicates(scan.files).count == 2, "Exact duplicates")
  print("PASS metadata scan, links, duplicate comparison")
  let guarded = base.child("Scoped")
  let sync = guarded.child("OneDrive-Fixture"), dependency = guarded.child("node_modules")
  for path in [sync, dependency] {
    try fm.createDirectory(at: path, withIntermediateDirectories: true)
    try Data("Fixture".utf8).write(to: path.child("Private.txt"))
  }
  let hidden = guarded.child("Excluded.txt")
  try Data("Ignored".utf8).write(to: hidden)
  let restricted = try Scan.run([guarded, sync, sync.child("Private.txt"), dependency, dependency.child("Private.txt")],
    localOnly: true, excludedFolders: [hidden.path], skipDependencies: true)
  try check(restricted.files.isEmpty && restricted.skipped >= 7, "Explicit root bypassed a local scan restriction")
  try check(try Scan.run([hidden, sync.child("Private.txt")]).files.count == 2, "Explicit ordinary file review blocked")
  print("PASS direct and nested local scan exclusions, sync files and dependency roots")
  let pair = try verifyPair(Item(source), keeper: Item(twin))
  try check(pair.before.key != pair.after.key, "Duplicate keeper")
  print("Fixture eligible for Trash:", eligibleForTrash(source))
  let loc = try Location(output)
  let stamp = try Stamp(source)
  let receipt = try copyVerified(source, to: output.child(source.name), stamp: stamp, location: loc)
  try check(!receipt.releasable, "Same-volume release")
  try receipt.checkRecovery()
  var damagedReceipt = receipt
  damagedReceipt.hash = "wrong"
  try mustFail { try damagedReceipt.checkRecovery() }
  try check(
    stamp.matches(source) && receipt.after.matches(receipt.target), "Recovery check changed files")
  print("PASS recovery check uses the actual backup and rejects a mismatched digest")
  let journal = try Journal(base.child("State"))
  var aliasReceipt = receipt
  try aliasReceipt.makeAlias(in: folder, progress: { _, _ in })
  try check(aliasReceipt.aliasResolves, "Alias resolution")
  let firstAlias = aliasReceipt.alias!
  try fm.moveItem(at: firstAlias, to: base.child("moved alias"))
  try check(!aliasReceipt.aliasResolves, "Missing alias")
  try aliasReceipt.makeAlias(in: folder, progress: { _, _ in })
  try check(aliasReceipt.aliasResolves, "Alias repair")
  print("PASS verified Finder alias, missing shortcut and repair")
  try journal.save(receipt)
  try check(try journal.load(Receipt.self).first?.hash == receipt.hash, "SQLite")
  let legacy = base.child("Legacy")
  try fm.createDirectory(at: legacy, withIntermediateDirectories: false)
  var oldDB: OpaquePointer?
  try check(
    sqlite3_open(legacy.child("history.sqlite").path, &oldDB) == SQLITE_OK, "Legacy fixture")
  try check(
    sqlite3_exec(
      oldDB, "CREATE TABLE journal(id TEXT PRIMARY KEY,type TEXT,data BLOB);PRAGMA user_version=1;",
      nil, nil, nil) == SQLITE_OK, "Legacy schema")
  sqlite3_close(oldDB)
  let upgraded = try Journal(legacy)
  try upgraded.save(receipt)
  try check(
    try fm.contentsOfDirectory(atPath: legacy.path).contains { $0.hasPrefix("before-v2-") }
      && upgraded.load(Receipt.self)[0].id == receipt.id, "Missing migration backup")
  print("PASS v1 journal migration, rollback snapshot and v2 receipt")
  let second = try copyVerified(source, to: receipt.target, stamp: stamp)
  try check(second.target != receipt.target, "Overwrite")
  try mustFail {
    _ = try copyVerified(source, to: output.child("bad"), stamp: stamp, expected: "bad")
  }
  let restored = try copyVerified(
    receipt.target, to: source, stamp: receipt.after, kind: "Restore", expected: receipt.hash)
  try check(try Data(contentsOf: restored.target) == data, "Restore mismatch")
  let move = try relocate(Item(twin), to: folder.child("new.bin"))
  _ = try relocate(Item(move.target), to: twin, kind: "Undo")
  try check(try Data(contentsOf: twin) == data, "Undo mismatch")
  print("PASS copy, restore, versioning, expected hash, undo, SQLite")
  for i in 0..<100 {
    let cancelAt = Int64.random(in: 1...Int64(data.count))
    try mustFail {
      _ = try copyVerified(source, to: output.child("cancel\(i)"), stamp: stamp) { n, _ in
        if n >= cancelAt { throw CancellationError() }
      }
    }
    try check(stamp.matches(source) && !output.child("cancel\(i)").exists, "Interrupted transfer")
  }
  print("PASS 100 randomized copy cancellations")
  try transferChecks(base, source, output)
  if CommandLine.arguments.contains("--benchmark") { try timedScan(base) }
  if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--disk" {
    try diskTest(URL(fileURLWithPath: CommandLine.arguments[2]), source: source, db: journal)
  }
  let root = base.child("Vault")
  let kitURL = base.child("kit")
  let kit = Kit()
  try kit.save(kitURL)
  let v = try Vault.create(root, kit: kit)
  let entry = try v.store(source, path: "nested/" + source.name, stamp: stamp)
  let empty = try v.store(folder.child("Empty"), path: "Empty", stamp: Stamp(folder.child("Empty")))
  try v.setDeleted(empty, true)
  try mustFail { try v.setDeleted(empty, false) }
  try v.setDeleted(v.entries[1], false)
  let reopened = try Vault(root, kit: Kit(file: kitURL))
  let dest = try reopened.export(entry, to: output)
  try check(try Data(contentsOf: dest) == data, "Recovered bytes")
  try reopened.verify(empty)
  let sampleRange = try reopened.read(entry, offset: Int64(block - 3), count: 80)
  try check(
    sampleRange == data.subdata(in: (block - 3)..<(block + 77)),
    "Authenticated range across two blocks")
  try streamChecks(v, entry, data)
  try shareChecks(source, output, data)
  try oauthChecks(base)
  try settingsChecks(base)
  try agentChecks(base)
  if CommandLine.arguments.contains("--app") {
    let built = URL(fileURLWithPath: ProcessInfo.processInfo.environment["FLOPPY_DIST"] ?? "dist")
      .child("Floppy.app")
    let archive = try AppArchive.create(built, to: base, progress: { _, _ in })
    let recovered = try archive.restore(to: output, progress: { _, _ in })
    try check(
      try AppArchive.fingerprint(recovered, progress: { _, _ in }) == archive.hash,
      "App restore mismatch")
    let tag = "local.floppy.fixture"
    let changed = archive.archive.child("Contents/Resources/FloppyBird.png")
    try check(setxattr(changed.path, tag, "test", 4, 0, XATTR_NOFOLLOW) == 0, "Attribute fixture")
    try mustFail { _ = try archive.restore(to: output, progress: { _, _ in }) }
    try check(removexattr(changed.path, tag, XATTR_NOFOLLOW) == 0, "Fixture cleanup")
    try Data("damaged".utf8).write(to: changed)
    try mustFail { _ = try archive.restore(to: output, progress: { _, _ in }) }
    print("PASS signed app archive, signature and content round trip, damaged resource rejected")
  }
  if !CommandLine.arguments.contains("--web") { _ = try largeShareChecks(base) }
  if CommandLine.arguments.contains("--web") {
    let node = Process()
    node.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    let share = try EncryptedShare(file: source)
    let big = try largeShareChecks(base)

    let input = Pipe()
    node.standardInput = input
    node.arguments = [
      "node", "Scripts/check-reader.mjs", root.path, kitURL.path, source.path,
      try share.save(into: base).path, big.file.path, big.package.path,
    ]
    try input.fileHandleForWriting.write(contentsOf: Data((share.code + "\n" + big.key).utf8))
    try input.fileHandleForWriting.close()
    try node.run()
    node.waitUntilExit()
    try check(node.terminationStatus == 0, "Web recovery interoperability")
  }
  let recovered = base.child("Batch")
  try fm.createDirectory(at: recovered, withIntermediateDirectories: false)
  try check(try reopened.exportBatch(reopened.entries, to: recovered) == 2, "First export")
  try check(try reopened.exportBatch(reopened.entries, to: recovered) == 0, "Checkpoint")
  try Data("edited".utf8).write(to: recovered.child("Empty"))
  try check(try reopened.exportBatch(reopened.entries, to: recovered) == 1, "Edited checkpoint")
  try check(
    try Data(contentsOf: recovered.child("Empty")) == Data("edited".utf8),
    "Existing output overwritten")
  if CommandLine.arguments.contains("--cli") {
    let cli = URL(fileURLWithPath: CommandLine.arguments[0]).parent.child("floppy-recover")
    let directory = base.child("CLI")
    for _ in 0..<2 {
      let process = Process()
      process.executableURL = cli
      process.arguments = [root.path, kitURL.path, directory.path]
      try process.run()
      process.waitUntilExit()
      try check(process.terminationStatus == 0, "CLI recovery")
    }
    try check(try Data(contentsOf: directory.child(entry.path)) == data, "CLI bytes")
    print("PASS standalone recovery, nested folder and resumed export")
  }
  try mustFail { _ = try Vault(root, kit: Kit()) }
  try mustFail { _ = try output.safeChild("../outside") }
  let payload = root.child(entry.id.uuidString)
  var corrupt = try Data(contentsOf: payload)
  corrupt[block + 80] ^= 1
  try corrupt.write(to: payload)
  try mustFail { _ = try reopened.export(entry, to: output) }
  try check(try Data(contentsOf: dest) == data, "Overwrite on tamper")
  try v.setDeleted(empty, true)
  try v.purge(v.entries[1])
  try check(v.entries.count == 1, "Purge")
  try Data([1]).write(to: source)
  try mustFail { _ = try copyVerified(source, to: output.child("stale"), stamp: stamp) }
  print(
    "PASS vault recovery, empty file, wrong kit, tamper rejection, stale revision, traversal, soft delete and purge"
  )
  if CommandLine.arguments.contains("--large") {
    let large = base.child("Large")
    try fm.createDirectory(at: large, withIntermediateDirectories: false)
    for i in 0..<10000 { try Data("fixture-\(i)".utf8).write(to: large.child("sample-\(i)")) }
    let result = try Scan.run([large])
    try check(result.files.count == 10000, "Large scan")
    for f in result.files { _ = try copyVerified(f.url, to: output.child(f.name), stamp: f.stamp) }
    print("PASS 10,000 file scan and verified copy")
  }
}
do { try run() } catch {
  print("FAIL", error.localizedDescription)
  exit(1)
}
