import Core
import Darwin
import Foundation

final class SimulatedAccount: PlacementBackend {
  let accountID: UUID
  let remote: URL
  var fault = ""
  var supportsSessions: Bool { fault == "lost-final" }
  var resumed = 0
  func resume(_ item: CloudPlacement, automatic: Bool, progress: ProgressHandler) throws {
    resumed += 1
    throw Problem("Unexpected retry")
  }
  var sent = 0, probes = 0
  var response: ProviderFailure?
  init(_ directory: URL, accountID: UUID) {
    self.accountID = accountID
    remote = directory.child("online.bin")
  }
  func send(_ item: CloudPlacement, progress: ProgressHandler) throws {
    sent += 1
    if fault == "quota" { throw POSIXError(.ENOSPC) }
    if fault == "revoked" { throw POSIXError(.EACCES) }
    if fault == "unavailable" { throw Problem("503") }
    if fault == "limited" { throw Problem("429") }
    if fault == "offline" { throw URLError(.notConnectedToInternet) }
    try Data(contentsOf: item.source).write(to: remote, options: .withoutOverwriting)
    if let response { throw response }
    if fault == "lost" { _exit(73) }
    if fault == "lost-final" { throw URLError(.timedOut) }
    if fault == "timeout" { throw URLError(.timedOut) }
  }
  func version(_ item: CloudPlacement) throws -> CloudPlacement.Version {
    probes += 1
    if let response { throw response }
    let stamp = try Stamp(remote)
    let revision = fault == "competing" && probes >= 2 ? "edited" : "original"
    return .init(object: stamp.key, revision: revision, size: stamp.size)
  }
  func readback(_ item: CloudPlacement, progress: ProgressHandler) throws -> String {
    if fault == "edited" { try Data("A new local edit".utf8).write(to: item.source) }
    if fault == "corrupt" { return "mismatch" }
    return try digest(remote)
  }
  func finderURL(_ item: CloudPlacement, progress: ProgressHandler) throws -> URL {
    if fault == "finder-unavailable" { throw Problem("Verified file is not visible on the mount yet.") }
    if fault == "wrong-route" {
      let other = remote.parent.child("wrong.bin")
      try Data(repeating: 3, count: Int(item.stamp.size)).write(to: other)
      return other
    }
    return remote
  }
}

@main enum PlacementChecks {
  static let data = Data(repeating: 0x3f, count: 131_109)
  static func prepare(_ directory: URL, move: Bool) throws -> CloudPlacement {
    let input = directory.child("source.bin")
    try data.write(to: input, options: .withoutOverwriting)
    let row = try CloudPlacement(file: Item(input), root: directory, batch: UUID(), account: UUID(),
      accountName: "Test account", provider: "Simulator", move: move, protected: [])
    try Journal(directory.child("State")).save(row)
    return row
  }
  static func load(_ directory: URL) throws -> (Journal, CloudPlacement) {
    let db = try Journal(directory.child("State"))
    guard let row = try db.load(CloudPlacement.self).first else { throw Problem("Missing durable record") }
    return (db, row)
  }
  static func interrupt(_ directory: URL, phase: String) throws {
    let (db, saved) = try load(directory)
    if phase == "queued" { _exit(73) }
    let account = SimulatedAccount(directory, accountID: saved.account)
    account.fault = phase
    var row = saved
    try row.execute(in: db, backend: account, protected: [], notify: {
      if $0.phase.rawValue == phase { _exit(73) }
    })
    throw Problem("Missed interruption " + phase)
  }

  static func accountFailures(_ directory: URL) throws {
    let start = Date()
    var row = try prepare(directory, move: true)
    let (db, _) = try load(directory)
    let backend = SimulatedAccount(directory, accountID: row.account)
    let serverTime = Int64(start.addingTimeInterval(90).timeIntervalSince1970 * 1000)
    backend.response = ProviderFailure(status: 429, until: serverTime)
    do {
      try row.execute(in: db, backend: backend, protected: [])
      throw Problem("Throttled upload completed")
    } catch is ProviderFailure {}
    let (fresh, saved) = try load(directory)
    let pauses = try fresh.load(ArchivePause.self)
    let due = Date(timeIntervalSince1970: Double(serverTime) / 1000)
    try check(saved.issue == .waiting && saved.retryCount == 1 && pauses.count == 1
      && pauses[0].until == due && !saved.canRecheck(pauses, now: start)
      && saved.canRecheck(pauses, now: due), "Retry-After was not respected after restart")
    try ArchivePause.check(UUID(), in: fresh)
    var blocked = false
    do { try row.execute(in: fresh, backend: backend, protected: [], recovering: true) }
    catch is Problem { blocked = true }
    try check(try blocked && backend.probes == 0 && fresh.entry(CloudPlacement.self, id: row.id) == saved,
              "A manual retry ignored Retry-After")
    try fresh.remove(pauses[0].id) // advance past the simulated deadline
    for attempt in 2...5 {
      backend.response = ProviderFailure(status: 503)
      do {
        try row.execute(in: fresh, backend: backend, protected: [], recovering: true, automatic: true)
        throw Problem("Unexpected server recovery")
      } catch is ProviderFailure {}
      guard let hold = try fresh.load(ArchivePause.self).first, let until = hold.until else {
        throw Problem("Missing backoff")
      }
      let delay = until.timeIntervalSinceNow
      let expected = 3 * pow(2.0, Double(attempt - 1))
      try check(delay >= expected * 0.9 - 1 && delay <= expected * 1.1 + 1
        && row.retryCount == attempt && row.issue == (attempt == 5 ? .checkCopy : .waiting),
        "Retry schedule exceeded the budget")
      try fresh.remove(hold.id)
    }
    try check(!row.canRecheck([]), "Automatic checks exceeded the retry budget")
    for (code, issue) in [(401, CloudPlacement.Issue.signIn), (403, .permission), (507, .quota),
                          (409, .revision), (412, .revision)] {
      backend.response = ProviderFailure(status: code)
      do {
        try row.execute(in: fresh, backend: backend, protected: [], recovering: true)
        throw Problem("Unexpected access")
      } catch is ProviderFailure {}
      let holds = try fresh.load(ArchivePause.self)
      try check(row.issue == issue && !row.canRecheck(holds) && holds.count <= 1,
                "Non-retryable response was scheduled")
      if issue == .signIn {
        try CloudPlacement.signedIn(account: UUID(), in: fresh)
        try check(try fresh.load(ArchivePause.self) == holds && fresh.load(CloudPlacement.self).first?.issue == .signIn,
                  "Renewing a different account released a grant hold")
        try CloudPlacement.signedIn(account: row.account, in: fresh)
        let recovered = try fresh.load(CloudPlacement.self)[0]
        try check(try fresh.load(ArchivePause.self).isEmpty && recovered.issue == nil
                  && recovered.phase == row.phase, "Renewal lost the transfer or kept the hold")
        row = recovered
      }
      if issue != .revision {
        try check(holds.first?.blocks(automatic: true) == true && holds.first?.blocks(automatic: false) == false,
                  "Account hold needs a manual check")
      }
    }
    backend.response = nil
    try row.execute(in: fresh, backend: backend, protected: [], recovering: true)
    try check(try row.finished && row.trashID == nil && backend.sent == 1 && fresh.load(ArchivePause.self).isEmpty
      && Data(contentsOf: row.source) == data, "Recovery modified the original or replayed the upload")
    print("PASS durable per-account delay, server deadline, capped retries, access and quota holds, read-only recovery")
  }

  static func main() throws {
    if CommandLine.arguments.count == 4 && CommandLine.arguments[1] == "--cut" {
      try interrupt(URL(fileURLWithPath: CommandLine.arguments[2]), phase: CommandLine.arguments[3])
      return
    }
    let root = fm.temporaryDirectory.child("Floppy-Placement-\(UUID())")
    try fm.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: root) }
    func folder() throws -> URL {
      let directory = root.child(UUID().uuidString)
      try fm.createDirectory(at: directory, withIntermediateDirectories: false)
      return directory
    }
    let count = CommandLine.arguments.contains("--stress") ? 100 : 1
    if CommandLine.arguments.contains("--m9") { try pilotChecks(directory: folder) }
    try accountFailures(folder())
    do {
      let dir = try folder()
      var row = try prepare(dir, move: true)
      let (db, _) = try load(dir)
      let backend = SimulatedAccount(dir, accountID: row.account)
      backend.fault = "lost-final"
      do {
        try row.execute(in: db, backend: backend, protected: [])
        throw Problem("Expected a lost final reply")
      } catch is URLError {}
      try check(row.resumable, "Lost the session flag")
      try row.execute(in: db, backend: backend, protected: [], recovering: true,
                      preflight: { throw Problem("No additional space") })
      try check(try row.finished && row.trashID == nil && backend.resumed == 0
        && backend.sent == 1 && Data(contentsOf: row.source) == data, "Replayed a committed upload")
      print("PASS lost final reply with full account, independent verification without another write")
    }
    for cut in CloudPlacement.Phase.allCases.map(\.rawValue) + ["lost"] {
      for _ in 0..<count {
        let dir = try folder()
        let saved = try prepare(dir, move: cut != "complete")
        let child = Process()
        child.executableURL = Bundle.main.executableURL
        child.arguments = ["--cut", dir.path, cut]
        try child.run()
        child.waitUntilExit()
        try check(child.terminationStatus == 73, "Worker failed before checkpoint " + cut)
        let (db, current) = try load(dir)
        let backend = SimulatedAccount(dir, accountID: saved.account)
        var retry = current
        do {
          try retry.execute(in: db, backend: backend, protected: [], recovering: true)
        } catch {
          try check(cut == "uploading" || cut == "retiring", "Unexpected recovery error after " + cut)
        }
        try check(try saved.stamp.matches(saved.source) && Data(contentsOf: saved.source) == data
          && db.load(TrashRecord.self).isEmpty && backend.sent == (cut == "queued" ? 1 : 0),
          "Replayed an upload or retirement after " + cut)
        if cut == "uploading" {
          try check(!backend.remote.exists && !retry.finished && retry.issue != nil, "Uncertain write accepted")
        } else {
          try check(try Data(contentsOf: backend.remote) == data && (retry.finished || retry.issue == .checkTrash),
                    "Unrecoverable copy after " + cut)
        }
        try fm.removeItem(at: dir)
      }
      print("PASS \(count) independent process exits at " + cut)
    }

    for fault in ["quota", "offline", "limited", "unavailable", "policy", "revoked", "timeout", "competing", "corrupt", "wrong-route", "edited", "account", "protected", "cancel"] {
      let dir = try folder()
      var row = try prepare(dir, move: true)
      let (db, saved) = try load(dir)
      let backend = SimulatedAccount(dir, accountID: fault == "account" ? UUID() : row.account)
      backend.fault = fault
      let blocked = fault == "protected" ? [dir] : fault == "policy" ? [dir.child("Other")] : []
      var failed = false
      do {
        try row.execute(in: db, backend: backend, protected: blocked, progress: { _, label in
          if fault == "cancel" && label == "Verified online" { throw CancellationError() }
        })
      } catch { failed = true }
      let expected = fault == "edited" ? Data("A new local edit".utf8) : data
      try check(try failed && Data(contentsOf: saved.source) == expected && db.load(TrashRecord.self).isEmpty
                && db.entry(CloudPlacement.self, id: row.id)?.issue != nil, "Missed fault " + fault)
      if fault == "timeout" || fault == "cancel" {
        try row.execute(in: db, backend: backend, protected: [], recovering: true)
        try check(row.finished && row.trashID == nil && backend.sent == 1, "Replayed an uncertain create")
      }
    }
    print("PASS quota, offline, throttling, 503, exclusion change, revocation, lost reply, competing versions, corruption, route, source change, account, scope and cancellation")
    // The server can have the right bytes before Finder can reopen them.
    // Exercise two relaunches so a new attempt cannot rely on in-memory state.
    do {
      let dir = try folder()
      var row = try prepare(dir, move: true)
      let backend = SimulatedAccount(dir, accountID: row.account)
      backend.fault = "timeout"
      do { try row.execute(in: try Journal(dir.child("State")), backend: backend, protected: []) }
      catch let error as URLError where error.code == .timedOut {}
      let (journal, saved) = try load(dir)
      try check(!saved.finished && saved.phase == .uploading && backend.sent == 1,
                "Failed to simulate loss of a committed upload reply")
      var retry = saved
      backend.fault = "finder-unavailable"
      do { try retry.execute(in: journal, backend: backend, protected: [], recovering: true) }
      catch is Problem {}
      let (restored, pending) = try load(dir)
      try check(try pending.phase == .checking && pending.issue == .checkCopy && pending.verifiedAt == nil
        && pending.version != nil && Data(contentsOf: pending.source) == data
        && Data(contentsOf: backend.remote) == data && restored.load(TrashRecord.self).isEmpty,
        "Failed Finder reopen did not retain both copies for review")
      var review = pending
      backend.fault = ""
      try review.execute(in: restored, backend: backend, protected: [], recovering: true)
      try check(try review.finished && review.verifiedAt != nil && review.trashID == nil
        && backend.sent == 1 && backend.resumed == 0 && Data(contentsOf: review.source) == data
        && Data(contentsOf: backend.remote) == data && restored.load(TrashRecord.self).isEmpty,
        "Checking the recovered Finder route either wrote again or retired the original")
      print("PASS lost upload reply, failed Finder reopen, two relaunches, one write, verified retry and original intact")
    }
    for editDuringReview in [false, true] {
      let dir = try folder()
      var row = try prepare(dir, move: true)
      let (db, saved) = try load(dir)
      let backend = SimulatedAccount(dir, accountID: row.account)
      let edited = Data("Edit during Finder check".utf8)
      var asked = false, failed = false
      do {
        try row.execute(in: db, backend: backend, protected: [], beforeRetiring: { target in
          try check(try Data(contentsOf: target) == data && db.load(TrashRecord.self).isEmpty,
                    "Reopen review before verification or after retirement")
          asked = true
          if editDuringReview { try edited.write(to: saved.source) }
          return editDuringReview
        })
      } catch { failed = true }
      try check(try asked && failed == editDuringReview && row.finished != editDuringReview
        && db.load(TrashRecord.self).isEmpty && Data(contentsOf: saved.source) == (editDuringReview ? edited : data)
        && Data(contentsOf: backend.remote) == data, "Finder review lost the original")
    }
    print("PASS Keep Both at Finder review and source edit during review")
    let dir = try folder()
    var row = try prepare(dir, move: true)
    let (db, stale) = try load(dir)
    let account = SimulatedAccount(dir, accountID: row.account)
    var observed = [CloudPlacement.Phase]()
    var beforeExchange: CloudPlacement?
    try row.execute(in: db, backend: account, protected: [], notify: { checkpoint in
      try check(try db.entry(CloudPlacement.self, id: checkpoint.id) == checkpoint, "Uncommitted phase exposed")
      if checkpoint.phase == .retiring {
        beforeExchange = checkpoint
        try check(checkpoint.verifiedAt != nil && checkpoint.hash != nil && checkpoint.version != nil
          && checkpoint.source.exists, "Retirement before durable proof")
      }
      observed.append(checkpoint.phase)
    })
    let (after, final) = try load(dir)
    guard let id = final.trashID, let record = try after.entry(TrashRecord.self, id: id) else {
      throw Problem("Missing shortcut receipt")
    }
    defer { if record.presentInTrash { try? record.restore(after) } }
    try check(try final.finished && Data(contentsOf: row.source) == data && record.presentInTrash
              && observed.contains(.verified), "Finder route failed")
    var outdated = stale
    try check((try? outdated.execute(in: after, backend: account, protected: [])) == nil, "Stale worker ran")
    // Simulate losing the final completion commit after the durable Trash swap.
    guard var interrupted = beforeExchange else { throw Problem("Missing retirement checkpoint") }
    try after.save(interrupted)
    try interrupted.execute(in: after, backend: account, protected: [], recovering: true)
    try check(try interrupted.finished && interrupted.trashID == record.id && after.load(TrashRecord.self).count == 1,
              "Retirement was repeated after exchange")
    try record.restore(after)
    try check(try Data(contentsOf: row.source) == data && Data(contentsOf: account.remote) == data
              && account.sent == 1, "Put Back damaged cloud copy")
    print("PASS persisted verification, Finder route, stale worker rejection and Put Back after relaunch")
  }
}
