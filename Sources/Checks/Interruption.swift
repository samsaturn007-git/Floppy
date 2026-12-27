import Core
import Darwin
import Foundation

func transferChecks(_ base: URL, _ source: URL, _ dest: URL) throws {
  let state = base.child("Checkpoints")
  let d = try Location(dest)
  let db = try Journal(state)
  let item = try Item(source)
  var completed = 0
  for phase in ["Copying", "Publishing", "Reading final copy"] {
    let pending = try Pending(item, drive: d, batch: UUID())
    try db.save(pending)
    let child = Process()
    child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
    child.arguments = ["--interrupt", state.path, phase]
    try child.run()
    child.waitUntilExit()
    try check(child.terminationStatus == 71, "Expected process exit during " + phase)
    let reopened = try Journal(state)
    var job = try reopened.load(Pending.self)[0]
    var prefix = false
    let receipt = try job.perform(reopened) { _, label in
      if label == "Checking saved bytes" { prefix = true }
    }
    if phase == "Copying" { try check(prefix, "Partial bytes were not reused") }
    completed += 1
    try check(try reopened.load(Pending.self).isEmpty, "Unfinished job")
    try check(
      try reopened.load(Receipt.self).count == completed, "Incorrect number of committed copies")
    try check(
      receipt.target == pending.target && item.stamp.matches(source), "Wrong recovered identity")
  }
  var job = try Pending(item, drive: d, batch: UUID())
  try db.save(job)
  try mustFail { try job.perform(db) { _, _ in throw CancellationError() } }
  let h = try FileHandle(forWritingTo: job.stage)
  try h.write(contentsOf: Data([77]))
  try h.close()
  try mustFail { try job.perform(db) }
  try check(!job.target.exists && item.stamp.matches(source), "Corrupt partial published")
  print(
    "PASS recovery after process exit during copy, publication and readback, manipulated partial rejected"
  )
}
func interruptedWorker() throws {
  let db = try Journal(URL(fileURLWithPath: CommandLine.arguments[2]))
  var job = try db.load(Pending.self)[0]
  try job.perform(db) { _, phase in if phase == CommandLine.arguments[3] { _exit(71) } }
}
func diskTest(_ root: URL, source: URL, db: Journal) throws {
  let output = root.child(UUID().uuidString)
  try fm.createDirectory(at: output, withIntermediateDirectories: false)
  let d = try Location(output)
  var job = try Pending(Item(source), drive: d, batch: UUID())
  let receipt = try job.perform(db)
  try check(receipt.before.device != receipt.after.device, "Expected different volumes")
  let restored = try copyVerified(
    receipt.target, to: source, stamp: receipt.after, expected: receipt.hash)
  try check(
    try Data(contentsOf: source) == Data(contentsOf: restored.target), "Cross-volume verification")
  let saved = root.child("relocated")
  try fm.moveItem(at: output, to: saved)
  try fm.createDirectory(at: output, withIntermediateDirectories: false)
  try check(!d.connected, "Volume substitution undetected")
  try mustFail {
    var r = receipt
    try r.release()
  }
  try check(source.exists, "Source removed despite mismatched folder")
  let sparse = source.parent.child("sparse")
  let h = try createHandle(sparse)
  try h.truncate(atOffset: 300 * 1024 * 1024)
  try h.close()
  try mustFail { _ = try copyVerified(sparse, to: output.child("large"), stamp: Stamp(sparse)) }
  try check(!output.child("large").exists, "Disk full published")
  print("PASS APFS image transfer, verified restore, replaced directory, insufficient capacity")
  try volumeMetadataChecks(root, sourceDir: source.parent)
  if let image = ProcessInfo.processInfo.environment["FLOPPY_TEST_IMAGE"] {
    try exhaustTestImage(root, image: image, sourceDir: source.parent, db: db)
  }
}
func timedScan(_ base: URL) throws {
  let folder = base.child("Index")
  try fm.createDirectory(at: folder, withIntermediateDirectories: false)
  for i in 0..<100000 { try Data().write(to: folder.child("item-\(i).txt")) }
  var first: Double?
  let start = Date()
  let scan = try Scan.run([folder]) { _ in
    if first == nil { first = Date().timeIntervalSince(start) }
  }
  try check(scan.files.count == 100000, "Index count")
  var times = [Double]()
  for i in 0..<21 {
    let q = FileQuery("item-\(5000+i)")
    let begin = Date()
    let matches = scan.files.filter(q.matches)
    try check(!matches.isEmpty, "File query")
    if i > 0 { times.append(Date().timeIntervalSince(begin)) }
  }
  print(
    "100,000 files · first batch \(Int((first ?? 0)*1000)) ms · 20 warm metadata filters p95 \(Int(times.sorted()[18]*1000)) ms"
  )
}
func settingsChecks(_ base: URL) throws {
  let domain = "local.floppy.fixture." + UUID().uuidString
  let v = try Vault.create(base.child("Settings"), kit: Kit())
  var plan = try PreferencePlan(bundle: domain, vault: v.id)
  func write(_ value: Int) {
    CFPreferencesSetMultiple(
      ["fontSize": value, "accessToken": "ignore", "authCode": 1234] as CFDictionary, nil,
      domain as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    CFPreferencesSynchronize(domain as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
  }
  defer {
    CFPreferencesSetMultiple(
      nil, ["fontSize", "accessToken", "authCode"] as CFArray, domain as CFString,
      kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    CFPreferencesSynchronize(domain as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
  }
  write(12)
  try plan.backup(v)
  let snapshot = plan.versions(v)[0]
  try check(try plan.decode(snapshot, in: v).count == 1, "Preference filtering failed")
  write(18)
  try plan.apply(snapshot, in: v, expected: plan.values())
  try check(try plan.values()["fontSize"] as? Int == 12, "Settings apply")
  try plan.rollback(plan.rollbackVersions(v)[0], in: v)
  try check(try plan.values()["fontSize"] as? Int == 18, "Rollback")
  print("PASS authenticated range, settings filter, backup, apply, rollback")
}
func agentChecks(_ base: URL) throws {
  let state = base.child("AgentState")
  let db = try Journal(state)
  let root = base.child("Grant")
  try fm.createDirectory(at: root, withIntermediateDirectories: false)
  let source = root.child("Confidential.txt")
  try Data("Sensitive contents".utf8).write(to: source)
  let token = AgentGrant.token()
  let destination = base.child("AgentDestination")
  try fm.createDirectory(at: destination, withIntermediateDirectories: false)
  let drive = try Location(destination)
  let grant = try AgentGrant(name: "Fixture", root: root, destination: drive, token: token)
  try db.save(grant)
  let proc = Process()
  let input = Pipe()
  let output = Pipe()
  proc.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]).parent.child("floppy-agent")
  proc.arguments = ["--fixture", state.path]
  proc.environment = ["FLOPPY_GRANT": token]
  proc.standardInput = input
  proc.standardOutput = output
  try proc.run()
  defer {
    try? input.fileHandleForWriting.close()
    proc.waitUntilExit()
  }
  func request(_ method: String, _ name: String = "", _ arguments: [String: Any] = [:]) throws
    -> [String: Any]
  {
    let req: [String: Any] = [
      "id": 5, "jsonrpc": "2.0", "method": method,
      "params": ["name": name, "arguments": arguments] as [String: Any],
    ]
    try input.fileHandleForWriting.write(
      contentsOf: JSONSerialization.data(withJSONObject: req) + Data([10]))
    let reply = output.fileHandleForReading.availableData
    try check(
      !reply.isEmpty && !String(decoding: reply, as: UTF8.self).contains("Confidential"),
      "Agent name leak")
    return try JSONSerialization.jsonObject(with: reply) as! [String: Any]
  }
  try check(try request("initialize")["result"] != nil, "Agent initialization")
  try check(try request("tools/list")["result"] != nil, "Tool listing")
  try check(try request("tools/call", "list_guides")["result"] != nil
    && request("tools/call", "read_guide", ["id": "restore"])["result"] != nil
    && request("tools/call", "read_guide", ["id": "../test"])["error"] != nil,
    "Built-in help did not confine lookups to guide IDs")
  func scan() throws -> String {
    let scan = try request("tools/call", "scan")["result"] as! [String: Any]
    let text = (scan["content"] as! [[String: String]])[0]["text"]!
    let list = try JSONSerialization.jsonObject(with: Data(text.utf8)) as! [[String: Any]]
    return list[0]["id"] as! String
  }
  let moment = Date()
  for _ in 0..<50 {
    var expired = try AgentProposal(grant: grant, item: Item(source), action: "propose_organization")
    expired.created = moment.addingTimeInterval(-900)
    try check(!expired.awaitingApproval(at: moment), "Expired proposal still counted")
    try db.save(expired)
  }
  let first = try scan()
  try check(
    try request("tools/call", "scan", ["path": "/"])["error"] != nil, "Path argument accepted")
  _ = try request("tools/call", "propose_organization", ["id": first])
  try check(source.exists, "Agent applied without approval")
  let stale = try db.load(AgentProposal.self)[0]
  try check(stale.awaitingApproval(), "Expired requests blocked new proposals")
  print("PASS 50 expired requests did not block a new approval")
  try Data("New contents".utf8).write(to: source)
  try mustFail { try stale.approve(db, progress: { _, _ in }) }
  _ = try request("tools/call", "propose_organization", ["id": scan()])
  let proposal = try db.load(AgentProposal.self)[0]
  try proposal.approve(db, progress: { _, _ in })
  try mustFail { try proposal.approve(db, progress: { _, _ in }) }
  _ = try request("tools/call", "request_undo", ["id": proposal.id.uuidString])
  let undo = try db.load(AgentProposal.self)[0]
  try undo.approve(db, progress: { _, _ in })
  try check(source.exists, "Agent undo")
  let next = try scan()
  try check(try request("tools/call", "list_candidates")["result"] != nil, "Listing")
  _ = try request("tools/call", "propose_offload", ["id": next])
  let copy = try db.load(AgentProposal.self)[0]
  try check(!copy.target.exists, "Copy before approval")
  try copy.approve(db, progress: { _, _ in })
  try check(source.exists && (try digest(source)) == (try digest(copy.target)), "Agent copy")
  _ = try request("tools/call", "propose_trash", ["id": scan()])
  let trash = try db.load(AgentProposal.self)[0]
  try check(trash.action == "propose_trash" && source.exists, "Agent Trash lacked review")
  try trash.approve(db, progress: { _, _ in })
  try check(!source.exists, "Approved Trash did not run")
  _ = try request("tools/call", "request_undo", ["id": trash.id.uuidString])
  let putBack = try db.load(AgentProposal.self)[0]
  try check(putBack.action == "undo_trash" && !source.exists, "Agent restored without approval")
  try putBack.approve(db, progress: { _, _ in })
  try check(source.exists && (try digest(source)) == (try digest(copy.target)), "Agent Trash undo")
  let fixture = root.child("collision.txt")
  try Data("fixture".utf8).write(to: fixture)
  var locked = try Pending(Item(fixture), drive: drive, batch: UUID())
  locked.exactTarget = true
  try Data("occupied".utf8).write(to: locked.target)
  try mustFail { _ = try locked.perform(db) }
  try check(
    !locked.target.vacant().exists && locked.target.name == fixture.name, "Retargeted approval")
  try mustFail {
    _ = try MoveIntent.move(
      Item(fixture), to: locked.target, db: db, exact: true, progress: { _, _ in })
  }
  try check(fixture.exists, "Move retargeted")
  _ = try request("tools/call", "propose_organization", ["id": scan()])
  try db.transaction { try grant.revoke(db) }
  try check(try db.load(AgentProposal.self)[0].status == "Revoked", "Pending grant remained")
  try check(try request("tools/call", "list_candidates")["error"] != nil, "Revoked grant accepted")
  // A new opt-in session gets dates, types and match IDs without names.
  let detailed = try AgentGrant(name: "Details", root: root, destination: nil, token: token, cleanupDetails: true)
  try db.save(detailed)
  let original = root.child("Confidential-original.mov")
  let extra = root.child("Confidential-extra.mov")
  let protected = root.child("Confidential.pem")
  try Data(repeating: 1, count: 31).write(to: protected)
  let sample = Data(repeating: 43, count: 1_000_000)
  try sample.write(to: original)
  try sample.write(to: extra)
  try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-10)], ofItemAtPath: original.path)
  let listing = try request("tools/call", "scan")["result"] as! [String: Any]
  let body = (listing["content"] as! [[String: String]])[0]["text"]!
  let rows = try JSONSerialization.jsonObject(with: Data(body.utf8)) as! [[String: Any]]
  // The restored document can have additional Finder attributes. Pick the fresh
  // collision fixture by its known byte count, without granting filename access.
  let fixtureBytes = try Item(fixture).size
  guard let keep = rows.first(where: { $0["keep"] as? Bool == true })?["id"] as? String,
        let remove = rows.first(where: { $0["keep"] as? Bool == false })?["id"] as? String,
        let blocked = rows.first(where: { $0["bytes"] as? Int == 31 })?["id"] as? String,
        let single = rows.first(where: { $0["bytes"] as? Int64 == fixtureBytes })?["id"] as? String
  else { throw Problem("Missing agent duplicate details.") }
  try check(rows.count == 5 && rows.allSatisfy { $0["modified"] != nil && $0["kind"] != nil && $0["name"] == nil },
            "Metadata grant mismatch.")
  for invalid in [[single, blocked], [keep, remove], [remove, remove], [], (0...20).map { String($0) }] {
    try check(try request("tools/call", "propose_trash", ["ids": invalid])["error"] != nil,
              "Invalid batch accepted")
  }
  try check(try db.load(AgentProposal.self).allSatisfy { $0.client != detailed.id },
            "Part of a rejected batch was queued")
  try check(try request("tools/call", "propose_trash", ["ids": [single, remove]])["result"] != nil,
            "Batch failed after rejecting invalid IDs")
  let proposed = try db.load(AgentProposal.self).filter { $0.client == detailed.id }
  try check(proposed.count == 2 && proposed[0].batch != nil && proposed[0].batch == proposed[1].batch
        && proposed.allSatisfy { $0.source.exists }, "Batch was applied before approval")
  guard let duplicate = proposed.first(where: { $0.keeper != nil }) else { throw Problem("Missing keeper") }
  try Data("changed".utf8).write(to: original)
  try mustFail { try duplicate.approve(db) { _,_ in } }
  try check(extra.exists, "Stale agent keeper allowed removal")
  try db.transaction { try detailed.revoke(db) }
  print("PASS private metadata, exact matches, keeper recheck, 20-item limit and atomic batch proposals")
  let plugin = DesktopAgentSession()
  let pluginKey = AgentGrant.token()
  let pairing = try AgentGrant(name: "Plugin", root: root, destination: nil, token: pluginKey,
                               desktopPlugin: true)
  try db.save(pairing)
  try mustFail { _ = try AgentGrant.find(pluginKey, db: db) }
  try mustFail { _ = try plugin.access(db) { _ in false } }
  let now = Date()
  let approved = try plugin.access(db, now: now) { $0.id == pairing.id }
  try check(try plugin.access(db).id == approved.id && !approved.names, "Plugin permission")
  try mustFail { _ = try DesktopAgentSession().access(db) }
  try mustFail { _ = try plugin.access(db, now: now.addingTimeInterval(900)) }
  try db.transaction { try pairing.revoke(db) }
  try mustFail { _ = try plugin.access(db) }
  print("PASS desktop session denial, approval, isolation, timeout and revocation")
  print(
    "PASS MCP eight tools, static guides, approval collisions, metadata privacy, invalid path, stale and replayed approvals, undo, revocation"
  )
}

// Only run on the small disposable disk image mounted by Scripts/volume-test.sh.
// The source, journal and all user data remain on a separate volume.
private func exhaustTestImage(_ root: URL, image: String, sourceDir: URL, db: Journal) throws {
  let volume = try root.resourceValues(forKeys: [
    .volumeTotalCapacityKey, .volumeNameKey,
  ])
  let capacity = volume.volumeTotalCapacity ?? 0
  let mount = root.resolvingSymlinksInPath()
  try check(
    try root.name == "mount" && root.parent.child("fixture.sparseimage").path == image
      && fm.fileExists(atPath: image) && root.parent.child("attached").exists
      && Stamp(mount, directory: true).device != Stamp(mount.parent, directory: true).device
      && volume.volumeName == "FloppyFixture" && capacity > 64 * block && capacity <= 160 * block
      && Stamp(mount, directory: true).device != Stamp(sourceDir, directory: true).device,
    "Disk-pressure check requires the disposable 160 MiB image.")
  let source = sourceDir.child("Volume-pressure.bin")
  let input = try createHandle(source)
  let chunk = Data(repeating: 73, count: block)
  for _ in 0..<48 { try input.write(contentsOf: chunk) }
  try input.close()
  let location = try Location(root)
  let sourceHash = try digest(source)
  var pending = try Pending(Item(source), drive: location, batch: UUID())
  let filler = root.child(UUID().uuidString)
  var pressure = false
  do {
    try pending.perform(db) { n, stage in
      if !pressure && stage == "Copying" && n >= 16 * block {
        let space = try createHandle(filler)
        defer { try? space.close() }
        // URL resource values can be cached. Sample the mounted image after the first 16 MiB.
        var fs = statfs()
        try check(fstatfs(space.fileDescriptor, &fs) == 0, "Could not check the image")
        let count = max(0, min(130, Int(fs.f_bavail) * Int(fs.f_bsize) / block - 16))
        for _ in 0..<count { try space.write(contentsOf: chunk) }
        try space.synchronize()
        pressure = true
      }
    }
    throw Problem("Expected disk-full interruption during an active write")
  } catch {
    let failure = error as NSError
    let detail = failure.userInfo[NSUnderlyingErrorKey] as? NSError
    let noSpace = [failure, detail].compactMap { $0 }.contains {
      ($0.domain == NSCocoaErrorDomain && $0.code == NSFileWriteOutOfSpaceError)
        || ($0.domain == NSPOSIXErrorDomain && $0.code == ENOSPC)
    }
    if !noSpace || !pressure {
      print(
        "Disk interruption details", failure.domain, failure.code, detail?.code ?? 0, pressure,
        root.free)
      throw error
    }
  }
  let retained = try Stamp(pending.stage).size
  try check(
    try !pending.target.exists && retained >= 16 * block && retained < pending.stamp.size
      && digest(source) == sourceHash,
    "Partial file published or source modified during disk exhaustion")
  try fm.removeItem(at: filler)
  guard var resumed = try db.load(Pending.self).first(where: { $0.id == pending.id }) else {
    throw Problem("Missing journal checkpoint after disk exhaustion")
  }
  var verified: Int64 = 0
  let restored = try resumed.perform(db) { n, stage in
    if stage == "Checking saved bytes" { verified = n }
  }
  try check(
    try verified == retained && digest(restored.target) == sourceHash && !pending.stage.exists,
    "Disk-full restart mismatch")
  print(
    "PASS APFS disk full during active write, no early publication, rechecked \(retained) retained bytes and restored 48 MiB with matching SHA-256"
  )
}

// Exercise actual filesystem name equivalence instead of comparing Swift strings.
private func volumeMetadataChecks(_ root: URL, sourceDir: URL) throws {
  let file = sourceDir.child("Metadata-\(UUID()).txt")
  let data = Data("Metadata and collision fixture".utf8)
  try data.write(to: file, options: .withoutOverwriting)
  let attribute = "local.floppy.test.marker"
  try check(
    setxattr(file.path, attribute, "data", 4, 0, XATTR_NOFOLLOW) == 0, "Cannot set fixture marker")
  let date = Date(timeIntervalSince1970: 1_600_000_000)
  try fm.setAttributes(
    [.posixPermissions: 0o640, .modificationDate: date], ofItemAtPath: file.path)
  let stamp = try Stamp(file)
  var nested = root.child(UUID().uuidString)
  for i in 1...3 { nested = nested.child(String(i) + String(repeating: "n", count: 150)) }
  try fm.createDirectory(at: nested, withIntermediateDirectories: true)
  let long = String(repeating: "a", count: 233) + ".txt"
  let existing = Data("Preserve the original".utf8)
  var collisions = 0
  for (occupied, proposed) in [
    ("FILE.txt", "file.txt"), ("café.txt", "cafe\u{301}.txt"), (long, long),
  ] {
    let old = nested.child(occupied)
    try existing.write(to: old, options: .withoutOverwriting)
    let desired = nested.child(proposed)
    let occupiedOnVolume = desired.exists
    let result = try copyVerified(file, to: desired, stamp: stamp)
    try check(
      try Data(contentsOf: old) == existing && Data(contentsOf: result.target) == data
        && result.after.key != Stamp(old).key, "Collision damaged an existing file.")
    if occupiedOnVolume {
      collisions += 1
      try check(result.target.name.contains("(2)"), "Expected a numbered filename")
    }
    let attributes = try fm.attributesOfItem(atPath: result.target.path)
    var marker = [UInt8](repeating: 0, count: 4)
    let length = marker.withUnsafeMutableBytes {
      getxattr(result.target.path, attribute, $0.baseAddress, 4, 0, XATTR_NOFOLLOW)
    }
    try check(
      length == 4 && marker == Array("data".utf8) && result.after.date == date
        && (attributes[.posixPermissions] as? NSNumber)?.intValue == 0o640,
      "Metadata round trip failed")
  }
  print(
    "PASS APFS case and Unicode equivalence, 237-byte name under three long path components, \(collisions) collisions numbered, permissions, mtime and custom attribute matched"
  )
}
