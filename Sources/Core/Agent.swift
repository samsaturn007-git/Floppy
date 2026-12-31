import CryptoKit
import Foundation

public struct AgentGrant: Codable, Identifiable {
  public var id = UUID()
  public let name: String, root: Location, destination: Location?, digest: String, names: Bool
  public let desktopPlugin: Bool?
  public let cleanupDetails: Bool?
  public let expires: Date?
  public var active: Bool { expires.map { Date() < $0 } ?? true }
  public static func excluded(_ db: Journal) throws -> Set<String> {
    let managed = try db.load(Location.self).filter { $0.sync || $0.vault }.map(\.url.path)
    return try (db.load(ScanOptions.self).first?.excluded ?? []).union(managed)
  }
  public func validate(_ db: Journal) throws {
    try check(try active && root.connected && (db.entry(Self.self, id: id))?.digest == digest,
              "Access revoked or expired.")
    try LocalSelection.checkURL(root.url, excluded: Self.excluded(db), directory: true)
  }
  public init(
    name: String, root: URL, destination: Location?, token: String, names: Bool = false,
    desktopPlugin: Bool = false, cleanupDetails: Bool = false, expires: Date? = nil
  )
    throws
  {
    try check(
      !root.inVault && !root.isSync && token.count >= 40 && !name.isEmpty,
      "Choose an ordinary folder and client name.")
    try check(
      destination?.vault != true && destination?.sync != true,
      "Agent copy destinations must be ordinary folders.")
    try LocalSelection.checkURL(root, directory: true)
    self.expires = expires
    self.root = try Location(root)
    self.destination = destination
    self.name = name
    self.names = names
    self.desktopPlugin = desktopPlugin
    self.cleanupDetails = cleanupDetails
    digest = hex(SHA256.hash(data: Data(token.utf8)))
  }
  public static func token() -> String {
    SymmetricKey(size: .bits256).withUnsafeBytes { Data($0).base64EncodedString() }
  }
  public static func find(_ secret: String, db: Journal) throws -> AgentGrant {
    let value = hex(SHA256.hash(data: Data(secret.utf8)))
    guard
      let g = try db.load(AgentGrant.self).first(where: {
        $0.digest == value && $0.desktopPlugin != true
      }),
      g.root.connected
    else { throw Problem("Access revoked or unavailable.") }
    try g.validate(db)
    return g
  }
  public func revoke(_ db: Journal) throws {
    // Call inside a transaction so an active client cannot enqueue after revocation.
    try db.remove(id)
    for var p in try db.load(AgentProposal.self) where p.client == id && p.status == "Pending" {
      p.status = "Revoked"
      try db.save(p)
    }
  }
  public func allows(_ item: Item) throws {
    try check(
      active && root.connected && !root.url.inVault && !item.url.inVault && !item.url.isSync
        && item.url.within(root.url) && item.stamp.matches(item.url) && !item.linked,
      "Outside grant or stale item.")
    let u = try root.url.safeChild(item.relative)
    try check(
      item.stamp.matches(u)
        && u.resolvingSymlinksInPath().path == item.url.resolvingSymlinksInPath().path,
      "File identity changed.")
  }
}

/// Desktop plugins can be copied or synced. No credential travels in the package.
/// Approval covers one stdio process for at most 15 minutes and never applies a change.
public final class DesktopAgentSession {
  private var approved: UUID?
  private var expires = Date.distantPast
  public init() {}
  public func access(_ db: Journal, now: Date = Date(), confirm: ((AgentGrant) -> Bool)? = nil)
    throws -> AgentGrant
  {
    let choices = try db.load(AgentGrant.self).filter { $0.desktopPlugin == true }
    guard choices.count == 1, let grant = choices.first, grant.root.connected else {
      throw Problem("Set up one desktop plugin in Floppy → Agents.")
    }
    try grant.validate(db)
    if expires <= now || approved != grant.id {
      guard let confirm, confirm(grant) else { throw Problem("Desktop session not approved.") }
      approved = grant.id
      expires = now.addingTimeInterval(900)
      return try access(db, now: now)
    }
    return grant
  }
}
public struct AgentProposal: Codable, Identifiable {
  public var id = UUID()
  public let client: UUID, source: URL, relative: String, target: URL, stamp: Stamp, action: String
  public var receipt: UUID?
  public private(set) var batch: UUID?
  public private(set) var keeper: URL?
  private var keeperStamp: Stamp?
  public var created = Date(), status = "Pending"
  public func awaitingApproval(at now: Date = Date()) -> Bool {
    status == "Pending" && (0..<900).contains(now.timeIntervalSince(created))
  }
  public init(grant: AgentGrant, item: Item, action: String, keeper: Item? = nil, batch: UUID? = nil) throws {
    try grant.allows(item)
    client = grant.id
    source = item.url
    stamp = item.stamp
    relative = item.relative
    self.action = action
    if action == "propose_trash" {
      let parts = item.url.standardizedFileURL.pathComponents.map { $0.lowercased() }
      let blocked = ["library", "applications", "node_modules", "app data", "application support"]
      let databases = ["sqlite", "sqlite3", "db", "db3", "sqlite-wal", "sqlite-shm", "realm"]
      try check(!parts.contains(where: { blocked.contains($0) || $0.hasPrefix(".") }),
                "Protected folder.")
      try check(!databases.contains(item.url.pathExtension.lowercased()), "Protected database.")
      self.batch = batch
      if let keeper {
        try grant.allows(keeper)
        try check(keeper.stamp.key != item.stamp.key && keeper.size == item.size, "Keep a duplicate.")
        self.keeper = keeper.url
        keeperStamp = keeper.stamp
      }
      _ = try RemovalPart.files([item], root: grant.root.url, knownSync: [])
      target = fm.homeDirectoryForCurrentUser.child(".Trash")
      return
    }
    if action == "propose_organization" {
      try check(!["Developer", "Caches & logs"].contains(item.category), "Managed file.")
      target = grant.root.url.child(item.category).child(item.name)
    } else if action == "propose_offload", let d = grant.destination, d.connected {
      target = d.url.child(item.name)
    } else {
      throw Problem("Unsupported action or destination.")
    }
    try check(!target.exists && !target.parent.inVault, "Target unavailable.")
  }
  public init(undo previous: AgentProposal, removed: TrashRecord) throws {
    try check(
      previous.receipt == removed.id && previous.action == "propose_trash"
        && removed.original == previous.source && removed.stamp == previous.stamp
        && removed.restored == nil
        && !removed.directory && !removed.original.exists, "Trash undo unavailable.")
    client = previous.client
    action = "undo_trash"
    source = removed.destination
    relative = previous.relative
    target = removed.original
    stamp = try Stamp(source)
    self.receipt = removed.id
  }
  public init(undo previous: AgentProposal, receipt: Receipt) throws {
    try check(
      previous.receipt == receipt.id && previous.action == "propose_organization"
        && receipt.kind == "Organize" && receipt.restored == nil
        && receipt.after.matches(receipt.target) && !receipt.source.exists, "Undo unavailable.")
    client = previous.client
    action = "request_undo"
    source = receipt.target
    relative = previous.relative
    target = receipt.source
    stamp = receipt.after
    self.receipt = receipt.id
  }
  private func consume(_ db: Journal, _ result: String) throws -> AgentGrant {
    var found: AgentGrant?
    try db.transaction {
      guard let g = try db.load(AgentGrant.self).first(where: { $0.id == client }),
        var fresh = try db.load(AgentProposal.self).first(where: {
          $0.id == id && $0.status == "Pending" && $0.client == client && $0.target == target
            && $0.source == source && $0.stamp == stamp && $0.action == action
            && $0.relative == relative && $0.receipt == receipt && $0.created == created
            && $0.batch == batch && $0.keeper == keeper && $0.keeperStamp == keeperStamp
        })
      else { throw Problem("Already reviewed or revoked.") }
      if result != "Declined" { try g.validate(db) }
      fresh.status = result
      try db.save(fresh)
      found = g
    }
    return found!
  }
  public func reject(_ db: Journal) throws { _ = try consume(db, "Declined") }
  public func approve(_ db: Journal, progress: ProgressHandler) throws {
    let g = try consume(db, "Approval consumed")
    var done = self
    do {
      try check(
        awaitingApproval() && g.root.connected
          && (action == "propose_trash" || !target.exists)
          && !target.parent.inVault && stamp.matches(source),
        "Expired, edited or conflicting proposal.")
      let excluded = try AgentGrant.excluded(db)
      let paths = ScanExclusions(excluded)
      try check(!paths.covers(source.path) && !paths.covers(target.path), "Excluded path.")
      if action != "undo_trash" {
        try LocalSelection.validate(Item(source), excluded: excluded)
      }
      func recheck(_ bytes: Int64, _ phase: String) throws {
        try progress(bytes, phase)
        try g.validate(db)
        try check(try AgentGrant.excluded(db) == excluded, "Folder permissions changed.")
      }
      if action == "undo_trash" {
        guard
          let removed = try db.load(TrashRecord.self).first(where: {
            $0.id == receipt && $0.destination == source && $0.original == target
              && $0.bundle == nil && !$0.directory
          })
        else { throw Problem("The Trash record is no longer available for undo.") }
        let expected = try g.root.url.safeChild(relative)
        try check(
          try expected.name == target.name
            && Stamp(expected.parent, directory: true).key == removed.parentKey,
          "Original folder outside the approved scope.")
        try removed.restore(db)
      } else if action == "request_undo" {
        guard
          var old = try db.load(Receipt.self).first(where: {
            $0.id == receipt && $0.target == source && $0.source == target && $0.after == stamp
              && $0.restored == nil
          }), source.within(g.root.url), target.parent.within(g.root.url)
        else { throw Problem("Undo outside grant.") }
        let item = try Item(source)
        try check(item.stamp == stamp, "Undo source changed.")
        let moved = try MoveIntent.move(
          item, to: target, db: db, kind: "Undo", exact: true, progress: recheck)
        old.restored = moved.target
        try db.save(old)
        done.receipt = moved.id
      } else {
        let f = try Item(source, relative: relative)
        let checkPlan = try Self(grant: g, item: f, action: action)
        try check(checkPlan.target == target && checkPlan.stamp == stamp, "Proposal changed.")
        if action == "propose_trash" {
          try recheck(0, "Checking file")
          let parts = try RemovalPart.files([f], root: g.root.url, knownSync: [])
          if let keeper {
            try check(keeper.within(g.root.url) && keeperStamp?.matches(keeper) == true,
                      "The matching copy changed or disappeared. Request a new scan.")
            try LocalSelection.checkURL(keeper, excluded: excluded)
            _ = try verifyPair(f, keeper: Item(keeper), progress: recheck)
            try check(keeperStamp?.matches(keeper) == true, "Keeper changed.")
          }
          try recheck(0, "Checking approval")
          done.receipt = try TrashRecord.move(parts[0], title: f.name, batch: batch ?? id, db: db)
        } else if action == "propose_organization" {
          let dest = try g.root.url.safeChild(f.category + "/" + f.name, makeParents: true)
          let moved = try MoveIntent.move(f, to: dest, db: db, exact: true, progress: recheck)
          done.receipt = moved.id
        } else if let d = g.destination {
          try LocalSelection.checkURL(d.url, excluded: excluded, directory: true)
          var job = try Pending(Item(source), drive: d, batch: id)
          job.exactTarget = true
          try check(job.target == target && job.stamp == stamp, "File or destination changed.")
          try db.save(job)
          done.receipt = try job.perform(db, progress: recheck).id
        }
      }
      done.status = "Completed"
      try db.save(done)
    } catch {
      done.status = "Failed · request a new review"
      try? db.save(done)
      throw error
    }
  }
}
