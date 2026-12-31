import Foundation

public struct FolderJob: Identifiable, Codable {
  public var id = UUID()
  public var location: Location
  public var pin: Bool
  public var ext: String
  public var keyword: String
  public var folder: String
  public var prefix: String
  public var automatic: Bool
  public var paused = false
  public var last: Date?
  public var result = "Waiting for two stable observations"
  public var parent: UUID?
  // nil keeps existing rules and pins backward compatible. Remember file identities,
  // never document text, so relaunches don't turn old downloads into new arrivals.
  private var existingIDs: Set<String>?
  public var reviewsDownloads: Bool { existingIDs != nil }
  public init(
    root: URL, parent: UUID? = nil, pin: Bool, ext: String = "", keyword: String = "",
    folder: String = "", prefix: String = "", automatic: Bool = false, reviewNewFiles: Bool = false
  ) throws {
    location = try Location(root)
    try check(
      !root.inVault && !root.isSync && !location.sync,
      "Choose an ordinary folder outside vault and sync storage.")
    self.pin = pin
    self.ext = ext
    self.keyword = keyword
    self.folder = folder
    self.prefix = prefix
    self.automatic = automatic
    self.parent = parent
    if reviewNewFiles {
      try check(
        !pin && !automatic && ext.isEmpty && keyword.isEmpty && folder.isEmpty && prefix.isEmpty
          && (try location.url.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal) == true,
        "Downloads review requires an ordinary local folder and manual approval.")
      existingIDs = Set(try candidates().map { $0.stamp.key })
    } else if !pin {
      try check(
        !folder.isEmpty && !folder.hasPrefix(".") && !folder.contains("/") && !prefix.contains("/")
          && !prefix.hasPrefix("."), "Use a visible subfolder name and a safe prefix.")
      try check(!ext.isEmpty || !keyword.isEmpty, "Choose an extension or filename condition.")
    }
  }
  public func destination(_ f: Item) throws -> URL {
    try check(
      !pin && !reviewsDownloads && location.connected
        && f.url.parent.resolvingSymlinksInPath().path
          == location.url.resolvingSymlinksInPath().path,
      "Rule source changed.")
    let dest = try location.url.safeChild(folder + "/" + prefix + f.name, makeParents: true)
    try check(
      !dest.isSync && !dest.parent.inVault && !dest.parent.name.hasPrefix(".")
        && (try Stamp(dest.parent, directory: true)).device == f.stamp.device,
      "Rule target must stay on the approved local volume.")
    return dest
  }
  public func candidates() throws -> [Item] {
    try check(location.connected && !location.url.inVault, "Waiting for the original folder")
    if pin {
      return try Scan.run([location.url], inside: true).files.filter { Self.stableType($0.url) }
    }
    let urls = try fm.contentsOfDirectory(
      at: location.url, includingPropertiesForKeys: [.isAliasFileKey], options: [.skipsHiddenFiles])
    return urls.compactMap { u in
      guard Self.stableType(u), !u.isSync,
        (try? u.resourceValues(forKeys: [.isAliasFileKey]).isAliasFile) == false,
        ext.isEmpty || u.pathExtension.lowercased() == ext.lowercased(),
        keyword.isEmpty || u.name.localizedCaseInsensitiveContains(keyword),
        let f = try? Item(u), !f.linked, !["Developer", "Caches & logs"].contains(f.category),
        existingIDs?.contains(f.stamp.key) != true
      else { return nil }
      return f
    }
  }
  public mutating func ignoreDownload(_ file: Item) throws {
    try check(
      reviewsDownloads && location.connected && file.stamp.matches(file.url)
        && file.url.parent.resolvingSymlinksInPath().path == location.url.path,
      "This download changed. Check the folder again.")
    existingIDs?.insert(file.stamp.key)
  }
  public static func stableType(_ url: URL) -> Bool {
    !["download", "crdownload", "part", "tmp", "partial", "floppykit", "icloud", "swp"].contains(
      url.pathExtension.lowercased()) && !url.name.hasPrefix("~") && !url.name.hasSuffix("~")
  }
  public func preview(_ files: [Item], previous: [URL: Stamp], receipts: [Receipt]) -> [Item] {
    let ignored = Set(
      receipts.filter { $0.kind == "Undo" || $0.kind == "Organize" }.map { $0.after.key })
    return files.filter { previous[$0.url] == $0.stamp && (pin || !ignored.contains($0.stamp.key)) }
  }
  public func reconcile(_ files: [Item], into base: URL, db: Journal, progress: ProgressHandler)
    throws -> String
  {
    try check(
      pin && location.connected && !base.within(location.url) && !location.url.within(base),
      "The pin would copy itself or its drive was removed.")
    let folder = base.child(id.uuidString)
    try fm.createDirectory(
      at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    try check(folder.within(base), "Offline folder moved outside app storage.")
    _ = try Stamp(folder, directory: true)
    let old = try db.load(Receipt.self).filter { $0.kind == "Offline" && $0.batch == id }
    let grouped = Dictionary(grouping: old, by: { $0.source })
    var waiting = [Item]()
    var conflicts = 0
    for f in files {
      if let prior = grouped[f.url]?.first {
        if !prior.after.matches(prior.target) {
          conflicts += 1
          continue
        }
        if prior.before == f.stamp { continue }
      }
      waiting.append(f)
    }
    let free = folder.free
    try check(
      free < 0 || free > waiting.reduce(Int64(0)) { $0 + $1.size },
      "Not enough local space to finish this pin.")
    for f in waiting {
      try progress(0, "Keeping offline")
      let dest = try folder.safeChild(f.relative, makeParents: true)
      var r = try copyVerified(f.url, to: dest, stamp: f.stamp, kind: "Offline", progress: progress)
      r.batch = id
      try db.save(r)
    }
    return "\(waiting.count) saved · \(conflicts) local changes or missing copies"
  }
}

public struct MoveIntent: Identifiable, Codable {
  public var id = UUID()
  public let source: URL, target: URL, stamp: Stamp, hash: String, kind: String
  private var originalParent: String?
  private var batch: UUID?
  private func commit(_ r: Receipt, db: Journal) throws {
    var result = r
    result.originalParent = originalParent
    result.batch = batch
    try db.transaction {
      try db.save(result)
      try ShelfEntry.follow(result, db: db)
    }
  }
  public func reconcile(_ db: Journal) throws {
    if stamp.matches(source) && !target.exists {
      try db.remove(id)
      return
    }
    let next = try Stamp(target)
    try check(
      !source.exists && next.key == stamp.key && next.size == stamp.size,
      "Review interrupted move in Finder.")
    try check(
      try digest(target) == hash && next.matches(target),
      "Moved file changed. Review both locations.")
    var r = Receipt(
      source: source, target: target, before: stamp, after: next, hash: hash, kind: kind)
    r.id = id
    try commit(r, db: db)
  }
  public static func move(
    _ f: Item, to dest: URL, db: Journal, kind: String = "Organize", exact: Bool = false, batch: UUID? = nil,
    progress: ProgressHandler
  ) throws -> Receipt {
    let target = exact ? dest : dest.vacant()
    try check(!target.exists, "Approved destination occupied. Review again.")
    try check(
      !f.linked && !target.parent.inVault && f.stamp.matches(f.url),
      "File linked, changed or target inside a vault.")
    let original = try Location.fingerprint(f.url.parent)
    let destination = try Location.fingerprint(target.parent)
    let h = try digest(f.url, progress: progress)
    var job = MoveIntent(source: f.url, target: target, stamp: f.stamp, hash: h, kind: kind)
    job.originalParent = original
    job.batch = batch
    try db.save(job)
    try progress(f.size, "Moving")
    try check(try f.stamp.matches(f.url) && Location.fingerprint(f.url.parent) == original && Location.fingerprint(target.parent) == destination, "Changed during move. Review the file.")
    try publish(f.url, target)
    let final = try Stamp(target)
    try check(final.key == f.stamp.key, "Moved item changed before commit.")
    var r = Receipt(
      source: f.url, target: target, before: f.stamp, after: final, hash: h, kind: kind)
    r.id = job.id
    r.originalParent = original
    r.batch = batch
    try job.commit(r, db: db)
    return r
  }
}

/// A deliberately narrow grammar. Never interpret the source as a filesystem path.
public struct MoveRule {
  public let ext: String, keyword: String, folder: String
  public init(_ text: String, root: URL) throws {
    let parts = text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    let words = parts.map { $0.lowercased() }
    guard let to = words.lastIndex(of: "to"), to > 1, to + 1 < parts.count,
      words.first == "move"
    else {
      throw Problem("Use Move, an extension, an optional name and a destination after to.")
    }
    let stop = words.firstIndex(of: "from") ?? to
    try check(stop >= 2 && stop <= to, "Check the source and destination.")
    if stop < to {
      let source = parts[(stop + 1)..<to].joined(separator: " ")
      try check(
        root.name.caseInsensitiveCompare(source) == .orderedSame,
        "Choose the named source folder first. This rule cannot change folder access.")
    }
    ext = words[1].trimmingCharacters(in: CharacterSet(charactersIn: "."))
    let term = parts[2..<stop].joined(separator: " ")
    keyword = term.lowercased() == "invoices" ? "invoice" : term
    folder = parts[(to + 1)...].joined(separator: " ")
    try check(
      !ext.isEmpty && ext.allSatisfy({ $0.isLetter || $0.isNumber }) && !folder.hasPrefix(".")
        && !folder.contains("/") && !folder.contains(":"),
      "Use a simple extension and a visible subfolder name.")
  }
}
