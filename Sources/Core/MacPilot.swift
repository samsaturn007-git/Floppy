import Foundation

/// Safety holds are independent of trial data. A reset of the preview cannot clear an incident.
/// Applies only to new Floppy Archive placements, never to existing Finder saves or recovery.
public struct PlacementControl: Identifiable, Codable, Equatable {
  public enum Stage: String, Codable, CaseIterable, Comparable {
    case browse = "Browse only", copy = "Verified copy", move = "Reviewed move"
    public static func < (lhs: Self, rhs: Self) -> Bool {
      allCases.firstIndex(of: lhs)! < allCases.firstIndex(of: rhs)!
    }
  }
  private static let key = UUID(uuidString: "6925C020-1BD7-4EAC-841E-BA1944305B51")!
  public var id: UUID { Self.key }
  public var halted = false
  public var limits: [String: Stage] = [:]
  public init() {}

  // A distribution build requires a sealed allowlist. A missing or malformed list grants nothing.
  public static let ceiling: [String: Stage]? = {
    #if FLOPPY_DISTRIBUTION
    guard let url = Bundle.main.url(forResource: "PlacementStages", withExtension: "json"),
          let bytes = try? Data(contentsOf: url),
          let stages = try? JSONDecoder().decode([String: Stage].self, from: bytes) else { return [:] }
    return stages
    #else
    return nil
    #endif
  }()

  public func stage(_ provider: String, ceiling: [String: Stage]? = Self.ceiling) -> Stage {
    if halted { return .browse }
    return min(limits[provider] ?? .move, ceiling.map { $0[provider] ?? .browse } ?? .move)
  }
  public static func load(_ db: Journal) throws -> Self {
    try db.entry(Self.self, id: key) ?? Self()
  }
  public func replace(_ old: Self, in db: Journal) throws {
    try db.transaction {
      try check(try Self.load(db) == old, "Placement limits changed. Reopen the panel and review them.")
      try db.save(self)
    }
  }
  public static func require(_ provider: String, move: Bool, in db: Journal) throws {
    let current = try load(db)
    try check(!current.halted, "New placements are paused on this Mac. Check File → Release Pilot.")
    let stage = current.stage(provider)
    try check(stage >= (move ? .move : .copy), stage == .copy
      ? "Only Copy & Verify is enabled for this provider. Keep the original."
      : "New placements are disabled for this provider. Existing files and recovery remain available.")
  }
}

/// A local product exercise. Nothing outside the pilot uses this state for authorization.
/// The only reference is to the local receipt for a user-confirmed move. No account or device IDs.
public struct MacPilot: Identifiable, Codable, Equatable {
  public enum Offer: String, Codable, CaseIterable {
    case mac = "Mac", mixed = "Mac + Windows"
    public var seats: Int { self == .mac ? 2 : 3 }
    public var price: Int { self == .mac ? 19 : 29 }
  }
  public enum Device: String, Codable, CaseIterable {
    case here = "This Mac", laptop = "Test MacBook", desktop = "Test iMac", pc = "Test PC"
  }
  public enum Phase: String {
    case ready = "Ready", trial = "Trial active", grace = "Offline grace", expired = "Trial ended"
  }
  private static let key = UUID(uuidString: "AAB159A8-B765-4311-BF3C-433BCF211AB8")!
  public var id: UUID { Self.key }
  public private(set) var started: Date?
  public private(set) var ended = false
  public private(set) var reopened: UUID?
  public private(set) var offer: Offer?
  public private(set) var devices = [Device]()
  public init() {}

  public static func load(_ db: Journal) throws -> Self {
    try db.entry(Self.self, id: key) ?? Self()
  }
  public func replace(_ old: Self, in db: Journal) throws {
    try db.transaction {
      try check(try Self.load(db) == old, "The preview changed. Reopen Release Pilot.")
      if started == nil { try db.remove(id) } else { try db.save(self) }
    }
  }
  public var deadline: Date? { started?.addingTimeInterval(14 * 86400) }
  public func phase(at now: Date = Date(), offline: Bool) -> Phase {
    guard let start = started, let end = deadline else { return .ready }
    if ended || now < start { return .expired }
    if now < end { return .trial }
    return offline && now < end.addingTimeInterval(3 * 86400) ? .grace : .expired
  }
  public mutating func start(previewCount: Int, at now: Date = Date()) throws {
    try check(previewCount > 0 && started == nil, "Preview a nonempty folder first.")
    started = now
  }
  public mutating func end() { if started != nil { ended = true } }
  public func eligible(_ row: CloudPlacement) -> Bool {
    guard let started, let deadline, !ended, row.reviewed >= started, row.reviewed < deadline,
          row.finished, row.requestedMove, row.trashID != nil, row.hash != nil,
          row.version != nil, let verified = row.verifiedAt else { return false }
    return verified >= row.reviewed && verified < deadline
  }
  private func receipt(_ row: CloudPlacement, in db: Journal) throws -> TrashRecord {
    guard eligible(row), try db.entry(CloudPlacement.self, id: row.id) == row,
          let id = row.trashID, let record = try db.entry(TrashRecord.self, id: id),
          record.batch == row.batch, record.original == row.source, record.stamp == row.stamp,
          record.cloudPath == row.path, record.hasCloudShortcut else {
      throw Problem("Check the verified move and its original receipt in Activity.")
    }
    return record
  }
  /// Called only after the participant explicitly confirms opening the shortcut in Finder.
  public mutating func confirmReopen(_ row: CloudPlacement, target: URL, in db: Journal,
                                     now: Date = Date()) throws {
    let record = try receipt(row, in: db)
    try check(reopened == nil && phase(at: now, offline: false) == .trial &&
              record.presentInTrash && record.matchesShortcut(to: target),
              "Check the original shortcut before Put Back.")
    reopened = row.id
  }
  public func roundTrip(in db: Journal) throws -> Bool {
    guard let id = reopened, let row = try db.entry(CloudPlacement.self, id: id), eligible(row) else { return false }
    let record = try receipt(row, in: db)
    return record.restored != nil && record.restoredTo == row.source
  }
  public mutating func preview(_ plan: Offer, in db: Journal, now: Date = Date()) throws {
    try check(try phase(at: now, offline: false) == .trial && roundTrip(in: db) && !PlacementControl.load(db).halted,
              "Complete the verified move and Put Back first.")
    offer = plan
    devices = [.here]
  }
  /// Single-step reassignment. A failed activation never releases the old seat.
  public mutating func assign(_ device: Device, replacing old: Device? = nil, online: Bool, now: Date = Date()) throws {
    guard online, phase(at: now, offline: false) == .trial, let offer,
          (offer == .mixed || device != .pc), !devices.contains(device) else {
      throw Problem("Choose an unused device covered by the plan and reconnect to transfer.")
    }
    if let old {
      guard let index = devices.firstIndex(of: old) else { throw Problem("That seat changed.") }
      devices[index] = device
    } else {
      try check(devices.count < offer.seats, "Select a seat to transfer first.")
      devices.append(device)
    }
  }
}
