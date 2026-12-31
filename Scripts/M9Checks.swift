import Core
import Foundation

extension PlacementChecks {
  static func pilotChecks(directory: () throws -> URL) throws {
    let root = try directory(), base = Date().addingTimeInterval(-1)
    let day: TimeInterval = 86_400
    let db = try Journal(root.child("State"))
    var trial = MacPilot()
    try check((try? trial.start(previewCount: 0)) == nil && trial.started == nil, "Empty preview activated")
    try trial.start(previewCount: 1, at: base)
    try trial.replace(MacPilot(), in: db)
    try check(try trial == MacPilot.load(db) && trial.phase(at: base, offline: true) == .trial
      && trial.phase(at: base.addingTimeInterval(day * 14), offline: false) == .expired
      && trial.phase(at: base.addingTimeInterval(day * 14), offline: true) == .grace
      && trial.phase(at: base.addingTimeInterval(day * 17), offline: true) == .expired
      && trial.phase(at: base.addingTimeInterval(-1), offline: true) == .expired
      && (try? trial.preview(.mixed, in: db)) == nil, "Eligibility, trial boundary or offline grace failed")
    print("PASS opt-in, no offer before outcome, clock rollback, day 14 and 17 boundaries")
    let key = Kit()
    try key.save(root.child("Key"))
    let vault = try Vault.create(root.child("Vault"), kit: key)
    let entry = try vault.record(data, path: "Existing.bin")
    var row = try prepare(root, move: true)
    let account = SimulatedAccount(root, accountID: row.account)
    try row.execute(in: db, backend: account, protected: [])
    guard let id = row.trashID, let trash = try db.entry(TrashRecord.self, id: id) else {
      throw Problem("Missing move.")
    }
    defer { if trash.presentInTrash { try? trash.restore(db) } }
    try check(try Data(contentsOf: row.source) == data &&
      (try? trial.confirmReopen(row, target: root.child("other"), in: db)) == nil,
      "Reopen accepted the wrong shortcut")
    let original = trial
    try trial.confirmReopen(row, target: account.remote, in: db)
    try trial.replace(original, in: db)
    try check(try !trial.roundTrip(in: db) && (try? trial.preview(.mac, in: db)) == nil,
              "Showed offer before Put Back")
    try trash.restore(db)
    let fresh = try Journal(root.child("State"))
    try check(try MacPilot.load(fresh).roundTrip(in: fresh) && Data(contentsOf: row.source) == data
      && Data(contentsOf: account.remote) == data, "Round trip did not survive restart")
    print("PASS generated move, matching shortcut reopen, durable Put Back and offer eligibility")
    let confirmed = trial
    let expired = base.addingTimeInterval(14 * day)
    try check((try? trial.preview(.mac, in: db, now: expired)) == nil && trial == confirmed,
              "Expired trial displayed a new offer")
    try trial.preview(.mac, in: db)
    try trial.assign(.laptop, online: true)
    let full = trial
    try check((try? trial.assign(.desktop, replacing: .here, online: true, now: expired)) == nil &&
      (try? trial.assign(.pc, replacing: .here, online: true)) == nil &&
      (try? trial.assign(.desktop, online: true)) == nil &&
      (try? trial.assign(.desktop, replacing: .here, online: false)) == nil &&
      (try? trial.assign(.desktop, replacing: .pc, online: true)) == nil && trial == full,
      "Rejected device change mutated seats")
    try trial.assign(.desktop, replacing: .laptop, online: true)
    try check(trial.devices == [.here, .desktop], "Transfer failed")
    try trial.preview(.mixed, in: db)
    try trial.assign(.laptop, online: true)
    try trial.assign(.pc, online: true)
    try trial.assign(.desktop, replacing: .here, online: true)
    try trial.replace(confirmed, in: db)
    try check(try MacPilot.load(fresh).devices == [.desktop, .laptop, .pc] &&
      (try? confirmed.replace(confirmed, in: fresh)) == nil, "Seat race or persistence failure")
    let json = String(decoding: try JSONEncoder().encode(trial), as: UTF8.self)
    for text in [row.path, row.source.path, row.account.uuidString, row.source.name, row.hash!] {
      try check(!json.contains(text), "Trial stored private data.")
    }
    print("PASS both seat caps, platform eligibility, offline denial, atomic transfer, stale session and local data minimization")
    let active = trial
    trial.end()
    try trial.replace(active, in: db)
    let restored = try Vault(root.child("Vault"), kit: Kit(file: root.child("Key")))
    let export = try restored.export(entry, to: root)
    try check(try MacPilot.load(fresh).phase(offline: true) == .expired &&
              Data(contentsOf: export) == data && fresh.entry(TrashRecord.self, id: id)?.restored != nil,
              "Expiry blocked key, vault or receipt")
    print("PASS lapsed preview, existing kit unlock, byte-for-byte vault export and recovery receipt")

    var stop = PlacementControl()
    stop.halted = true
    try stop.replace(PlacementControl(), in: fresh)
    try MacPilot().replace(trial, in: db)
    try check(try PlacementControl.load(db).halted && MacPilot.load(db).started == nil,
              "Pilot reset lifted incident hold")
    let limits = PlacementControl()
    try check(limits.stage("Unknown", ceiling: [:]) == .browse &&
              limits.stage("A", ceiling: ["A": .copy]) == .copy, "Signed limits ignored")
    for stage in PlacementControl.Stage.allCases {
      let path = try directory()
      var candidate = try prepare(path, move: true)
      let (state, _) = try load(path)
      var restriction = PlacementControl()
      restriction.limits[candidate.provider] = stage
      try restriction.replace(PlacementControl(), in: state)
      let remote = SimulatedAccount(path, accountID: candidate.account)
      if stage != .move {
        try check((try? candidate.execute(in: state, backend: remote, protected: [])) == nil
          && !candidate.mayHaveUploaded && remote.sent == 0, "Restricted move started")
        try check(((try? PlacementControl.require(candidate.provider, move: false, in: state)) != nil) == (stage == .copy),
                  "Copy limit missed")
        try PlacementControl.require("Other", move: true, in: state)
      } else {
        try candidate.execute(in: state, backend: remote, protected: [], notify: { progress in
          if progress.phase == .verified { try stop.replace(restriction, in: state) }
        })
        try check(try candidate.finished && candidate.trashID == nil && Data(contentsOf: candidate.source) == data
          && Data(contentsOf: remote.remote) == data, "Incident allowed retirement or lost the copy")
      }
    }
    let interrupted = try directory()
    var queued = try prepare(interrupted, move: true)
    let (journal, _) = try load(interrupted)
    let service = SimulatedAccount(interrupted, accountID: queued.account)
    service.fault = "timeout"
    do { try queued.execute(in: journal, backend: service, protected: []); throw Problem("Missing timeout") }
    catch is URLError {}
    try stop.replace(PlacementControl(), in: journal)
    try trial.replace(MacPilot(), in: journal)
    try queued.execute(in: journal, backend: service, protected: [], recovering: true)
    try check(try queued.finished && service.sent == 1 && queued.trashID == nil &&
      Data(contentsOf: queued.source) == data && Data(contentsOf: service.remote) == data,
      "Reconciliation was blocked or repeated a write")
    print("PASS global pause, signed limits, provider isolation, incident before retirement and interrupted-write recovery")
    for phase in [CloudPlacement.Phase.uploading, .retiring] {
      let path = try directory()
      var row = try prepare(path, move: true)
      let (state, _) = try load(path)
      let backend = SimulatedAccount(path, accountID: row.account)
      if phase == .uploading {
        backend.fault = "lost-final"
        do { try row.execute(in: state, backend: backend, protected: []); throw Problem("Missing lost reply") }
        catch is URLError {}
        try stop.replace(PlacementControl(), in: state)
        try row.execute(in: state, backend: backend, protected: [], recovering: true)
      } else {
        try row.execute(in: state, backend: backend, protected: [], notify: { update in
          if update.phase == .retiring { try stop.replace(PlacementControl(), in: state) }
        })
      }
      try check(try row.finished && row.trashID == nil && backend.sent == 1 && backend.resumed == 0
        && row.stamp.matches(row.source) && Data(contentsOf: backend.remote) == data,
        "A late hold allowed a write, retirement or loss of verification")
    }
    print("PASS a paused session reconciles without upload and a last-moment hold keeps the original")
  }
}
