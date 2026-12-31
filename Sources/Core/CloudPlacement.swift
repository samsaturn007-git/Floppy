import CryptoKit
import Foundation

/// A remote read must bypass the Finder cache. Account credentials and provider
/// session URLs never enter this journal. A path is unique to a reviewed batch.
public protocol PlacementBackend {
  var accountID: UUID { get }
  var supportsSessions: Bool { get }
  func resume(_ item: CloudPlacement, automatic: Bool, progress: ProgressHandler) throws
  func acknowledged(_ item: CloudPlacement) -> Int64?
  func discardSession(_ item: CloudPlacement)
  func send(_ item: CloudPlacement, progress: ProgressHandler) throws
  func version(_ item: CloudPlacement) throws -> CloudPlacement.Version
  func readback(_ item: CloudPlacement, progress: ProgressHandler) throws -> String
  func finderURL(_ item: CloudPlacement, progress: ProgressHandler) throws -> URL
}

public extension PlacementBackend {
  var supportsSessions: Bool { false }
  func resume(_ item: CloudPlacement, automatic: Bool, progress: ProgressHandler) throws {
    throw Problem("This provider cannot resume the transfer.")
  }
  func acknowledged(_ item: CloudPlacement) -> Int64? { nil }
  func discardSession(_ item: CloudPlacement) {}
}

public struct CloudPlacement: Identifiable, Codable, Equatable {
  public enum Phase: String, Codable, CaseIterable {
    case queued, uploading, checking, verified, retiring, complete
  }
  public enum Issue: String, Codable {
    case cancelled, changed, account, uncertain, checkCopy, checkTrash
    case waiting, signIn, permission, quota, revision
  }
  public struct Version: Codable, Equatable {
    public let object: String?
    public let revision: String?
    public let size: Int64
    public init(object: String?, revision: String?, size: Int64) {
      self.object = object
      self.revision = revision
      self.size = size
    }
  }

  public let id, batch, account: UUID
  public let accountName, provider: String
  public let source, root: URL
  public let stamp: Stamp
  public let parentKey, rootKey: String
  public let requestedMove: Bool
  public let reviewPolicy: String?
  // Bind reviewed work to the exclusion set without copying unrelated paths into Activity.
  private static func policy(_ protected: [URL]) -> String {
    let paths = Set(protected.map { $0.standardizedFileURL.path }).sorted()
    return "v1-" + hex(SHA256.hash(data: Data(paths.joined(separator: "\0").utf8)))
  }
  public let reviewed: Date
  public private(set) var planningScope: String?
  public private(set) var phase = Phase.queued
  public private(set) var issue: Issue?
  public private(set) var retryCount: Int?
  public private(set) var sessionUpload: Bool?
  public private(set) var acknowledgedBytes: Int64?
  public var resumable: Bool { phase == .uploading && sessionUpload == true && issue != .revision }
  public private(set) var hash: String?
  public private(set) var version: Version?
  public private(set) var verifiedAt: Date?
  public private(set) var trashID: UUID?
  public private(set) var changed = Date()
  public var relative: String { "Floppy Archive/" + batch.uuidString + "/" + source.name }
  public var path: String { accountName + "/" + relative }
  public var finished: Bool { phase == .complete }
  public var mayHaveUploaded: Bool { phase != .queued }
  public func canRecheck(_ pauses: [ArchivePause], now: Date = Date()) -> Bool {
    guard !finished, mayHaveUploaded, issue == nil || issue == .waiting else { return false }
    return !pauses.contains { $0.account == account && $0.blocks(automatic: true, now: now) }
  }

  public init(file: Item, root: URL, batch: UUID, account: UUID, accountName: String, provider: String,
              move: Bool, protected: [URL], planningScope: String? = nil) throws {
    _ = try RemovalPart.files([file], root: root, knownSync: protected)
    try check(!accountName.isEmpty && !accountName.contains("/") && accountName != "." && accountName != ".."
              && file.size > 0, "Check the selected file and account.")
    self.id = UUID()
    self.batch = batch
    self.account = account
    self.accountName = accountName
    self.provider = provider
    self.source = file.url
    self.root = root
    self.stamp = file.stamp
    self.parentKey = try Stamp(file.url.parent, directory: true).key
    self.rootKey = try Stamp(root, directory: true).key
    self.requestedMove = move
    self.planningScope = planningScope
    self.reviewPolicy = Self.policy(protected)
    self.reviewed = Date()
  }

  /// Resume only jobs explicitly held for authentication. Recovered jobs
  /// cannot retire the original. Preserve unrelated holds and user stops.
  public static func signedIn(account: UUID, in db: Journal) throws {
    try db.transaction {
      for hold in try db.load(ArchivePause.self) where hold.account == account && hold.reason == .signIn {
        try db.remove(hold.id)
      }
      for var item in try db.load(Self.self) where item.account == account && item.issue == .signIn && !item.finished {
        item.issue = nil
        item.changed = Date()
        try db.save(item)
      }
    }
  }

  private func current(_ protected: [URL]) throws -> RemovalPart {
    try check(try stamp.matches(source) && Stamp(source.parent, directory: true).key == parentKey
              && Stamp(root, directory: true).key == rootKey, "The original or its folder changed. Review it again.")
    let part = try RemovalPart.files([Item(source)], root: root, knownSync: protected)[0]
    try check(part.stamp == stamp && part.parentKey == parentKey, "The source changed. Review it again.")
    return part
  }

  // A stale worker may not resume an already-advanced row. The caller also holds
  // the account lock for the entire provider operation, across process boundaries.
  private mutating func persist(_ next: Phase, in db: Journal, issue newIssue: Issue? = nil,
                                pause: ArchivePause? = nil,
                                notify: (Self) throws -> Void) throws {
    var nextRow = self
    nextRow.phase = next
    nextRow.issue = newIssue
    if pause?.reason.temporary == true { nextRow.retryCount = min(5, (retryCount ?? 0) + 1) }
    nextRow.changed = Date()
    try db.transaction {
      guard let row = try db.entry(Self.self, id: id), row.phase == phase, row.changed == changed else {
        throw Problem("This transfer has already changed. Refresh Activity.")
      }
      // A local-only Trash reconciliation says nothing about the service.
      if pause != nil || (next == .verified && newIssue == nil) {
        try ArchivePause.replace(account, in: db, with: pause)
      }
      try db.save(nextRow)
    }
    self = nextRow
    try notify(self)
  }

  /// Only the original foreground review may retire a source. After an
  /// interruption, reconcile an existing object or resume a bound session.
  /// A recovered upload always leaves both files in place.
  public mutating func execute(in db: Journal, backend: PlacementBackend, protected: [URL],
                               recovering: Bool = false, automatic: Bool = false,
                               preflight: () throws -> Void = {},
                               beforeRetiring: (URL) throws -> Bool = { _ in true },
                               progress: ProgressHandler = { _, _ in },
                               notify: (Self) throws -> Void = { _ in }) throws {
    try check(try db.entry(Self.self, id: id) == self, "The transfer record changed.")
    guard !finished else { return }
    try check(recovering || (phase == .queued && issue == nil), "Review the interrupted transfer first.")
    try check(!automatic || (recovering && canRecheck([])), "Review this transfer in Activity.")
    if phase == .queued {
      try PlacementControl.require(provider, move: requestedMove && !recovering, in: db)
    }
    if phase != .retiring { try ArchivePause.check(account, in: db, automatic: automatic) }
    var failure: Issue = .account
    do {
      try check(account == backend.accountID, "Reconnect the original account.")
      if phase == .retiring {
        failure = .checkTrash
        let records = try db.load(TrashRecord.self).filter { $0.batch == batch && $0.original == source }
        guard let record = records.first, records.count == 1, record.stamp == stamp, record.cloudPath == path,
              record.presentInTrash || record.restored != nil else {
          throw Problem("The move stopped during retirement. Check the original and Trash. Floppy won’t repeat the move.")
        }
        trashID = record.id
        try persist(.complete, in: db, notify: notify)
        return
      }
      failure = .changed
      try check(reviewPolicy == Self.policy(protected), "Exclusions changed. Review this file again.")
      _ = try current(protected)
      try Task.checkCancellation()
      if phase == .queued {
        try progress(0, "Preparing " + source.name)
        hash = try digest(source, progress: progress)
        _ = try current(protected)
        try Task.checkCancellation()
        failure = .account
        try preflight()
        failure = .changed
        _ = try current(protected)
        try Task.checkCancellation()
        failure = .uncertain
        try PlacementControl.require(provider, move: requestedMove && !recovering, in: db)
        sessionUpload = backend.supportsSessions
        try persist(.uploading, in: db, notify: notify)
        try backend.send(self, progress: progress)
      } else if recovering && resumable {
        try check(backend.supportsSessions && hash != nil, "Reconnect the original provider.")
        try progress(0, "Checking local version")
        try check(try digest(source, progress: progress) == hash, "The reviewed content changed.")
        _ = try current(protected)
        try Task.checkCancellation()
        failure = .account
        var mayWrite = true
        do {
          // A resume can create a new upload if the original session expired.
          // Under a hold only a read-only reconciliation may proceed.
          try PlacementControl.require(provider, move: false, in: db)
          try preflight()
          try PlacementControl.require(provider, move: false, in: db)
        }
        catch {
          // A lost final reply can leave too little free space for a second
          // upload. Allow readback of an existing object without any writes.
          guard let existing = try? backend.version(self), existing.size == stamp.size,
                version == nil || version == existing else { throw error }
          version = existing
          mayWrite = false
        }
        try Task.checkCancellation()
        if mayWrite {
          failure = .uncertain
          try persist(.uploading, in: db, notify: notify)
          try backend.resume(self, automatic: automatic, progress: progress)
        }
      }
      failure = .checkCopy
      if sessionUpload == true { acknowledgedBytes = stamp.size }
      try persist(.checking, in: db, notify: notify)
      try progress(0, "Checking online copy")
      let before = try backend.version(self)
      try check(before.size == stamp.size && (version == nil || version == before),
                "The online file changed. Check both copies.")
      version = before
      try persist(.checking, in: db, notify: notify)
      let remote = try backend.readback(self, progress: progress)
      try check(remote == hash, "The online copy differs. The original was kept.")
      let target = try backend.finderURL(self, progress: progress)
      try verifyRoute(target)
      try check(try backend.version(self) == before, "The online file changed during verification.")
      failure = .changed
      _ = try current(protected)
      verifiedAt = Date()
      try persist(.verified, in: db, notify: notify)
      backend.discardSession(self)
      try progress(stamp.size, "Verified online")
      try Task.checkCancellation()
      if requestedMove && !recovering, try PlacementControl.load(db).stage(provider) == .move,
         try beforeRetiring(target) {
        failure = .checkCopy
        try check(try backend.version(self) == before, "The online file changed. Original kept.")
        try verifyRoute(target)
        failure = .changed
        let part = try current(protected)
        try Task.checkCancellation()
        // The reopen prompt and the remote version check can outlive a policy change.
        if try PlacementControl.load(db).stage(provider) == .move {
          try persist(.retiring, in: db, notify: notify)
          try Task.checkCancellation()
          if try PlacementControl.load(db).stage(provider) == .move {
            failure = .checkTrash
            trashID = try TrashRecord.move(part, title: source.name, batch: batch, db: db,
                                           cloudPath: path, shortcutTo: target)
          }
        }
      }
      try persist(.complete, in: db, notify: notify)
    } catch {
      if !finished {
        if phase == .uploading, let n = backend.acknowledged(self), n >= 0 && n <= stamp.size {
          acknowledgedBytes = n
        }
        var reason = error is CancellationError ? Issue.cancelled : failure
        var pause: ArchivePause?
        if let response = error as? ProviderFailure, phase == .uploading || phase == .checking || phase == .verified {
          pause = ArchivePause(response, account: account, attempt: retryCount ?? 0)
          switch pause?.reason {
          case .throttled, .unavailable: reason = (retryCount ?? 0) < 4 ? .waiting : .checkCopy
          case .signIn: reason = .signIn
          case .permission: reason = .permission
          case .quota: reason = .quota
          case nil:
            if response.status == 409 || response.status == 412 { reason = .revision }
          }
        }
        try persist(phase, in: db, issue: reason, pause: pause, notify: { _ in })
      }
      throw error
    }
  }

  // Independent full readback above proves content. Also exercise Finder's
  // actual open and seek route before promising that a shortcut will work.
  private func verifyRoute(_ target: URL) throws {
    let first = try Stamp(target)
    try check(first.size == stamp.size && first.key != stamp.key, "Finder could not open a distinct copy.")
    let local = try readHandle(source)
    defer { try? local.close() }
    let cloud = try readHandle(target)
    defer { try? cloud.close() }
    for position in Set([Int64(0), max(0, stamp.size - 65536)]) {
      try Task.checkCancellation()
      let length = Int(min(65536, stamp.size - position))
      try local.seek(toOffset: UInt64(position))
      try cloud.seek(toOffset: UInt64(position))
      let a = try local.read(upToCount: length)
      let b = try cloud.read(upToCount: length)
      try check(a?.count == length && a == b, "Finder returned different bytes. The original was kept.")
    }
    try check(first.matches(target) && stamp.matches(source), "The file changed during the Finder check.")
  }
}
