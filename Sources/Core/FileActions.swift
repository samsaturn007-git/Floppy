import Darwin
import Foundation

/// Explicit local selections. Never open a remote placeholder to discover its kind.
public enum LocalSelection {
  public static func checkURL(_ url: URL, excluded: Set<String> = [], directory: Bool = false) throws {
    var s = stat()
    let path = url.standardizedFileURL
    let rule = ScanExclusions(excluded)
    try check(url.isFileURL && !url.isSync && !rule.covers(path.path)
      && lstat(url.path, &s) == 0 && s.st_flags & UInt32(SF_DATALESS) == 0
      && s.st_mode & S_IFMT == (directory ? S_IFDIR : S_IFREG)
      && (directory || (s.st_nlink == 1 && FolderJob.stableType(url) && !protectedCleanupName(url))),
      "Choose a complete local item outside protected folders, links and exclusions.")
    let resolved = url.resolvingSymlinksInPath()
    // Permit Darwin's /var and /tmp aliases, never an arbitrary redirected ancestor.
    func canonical(_ path: String) -> String {
      if ["/var/", "/tmp/"].contains(where: path.hasPrefix) { return "/private" + path }
      return path
    }
    try check(canonical(path.path) == canonical(resolved.standardizedFileURL.path),
              "Choose the original location outside symbolic links.")
    let values = try url.resourceValues(forKeys: [.volumeIsLocalKey, .isUbiquitousItemKey, .isAliasFileKey, .isPackageKey])
    let protected = ["photoslibrary", "photolibrary", "app", "floppykit", "fcpbundle", "xcodeproj", "xcworkspace", "vmwarevm"]
    try check(values.volumeIsLocal == true && values.isUbiquitousItem != true
      && values.isAliasFile != true && values.isPackage != true
      && !resolved.isSync && !resolved.inVault && !rule.covers(resolved.path)
      && !resolved.pathComponents.contains { part in
        [".Trash", ".Trashes", ".ssh", ".gnupg", "CloudStorage", "Mobile Documents"].contains(part)
          || protected.contains((part as NSString).pathExtension.lowercased())
      }, "Managed, online-only, packaged or excluded item. Choose an ordinary local item.")
  }

  public static func validate(_ file: Item, excluded: Set<String>) throws {
    try checkURL(file.url, excluded: excluded)
    try check(!file.linked && file.stamp.matches(file.url) && !["Developer", "Caches & logs"].contains(file.category),
              "File changed or managed by a tool. Review again.")
  }
}

/// A shelf entry confers no permission. A changed identity always needs a new explicit selection.
public struct ShelfEntry: Identifiable, Codable {
  public let id: UUID, url: URL, stamp: Stamp, parent: String
  public init(_ file: Item, id: UUID = UUID(), excluded: Set<String> = []) throws {
    try LocalSelection.validate(file, excluded: excluded)
    self.id = id
    url = file.url
    stamp = file.stamp
    parent = try Location.fingerprint(url.parent)
  }
  public func resolve(excluded: Set<String>) throws -> Item {
    try LocalSelection.checkURL(url, excluded: excluded)
    let file = try Item(url)
    try check(try file.stamp == stamp && Location.fingerprint(url.parent) == parent,
              "File changed or moved. Relink it on the shelf.")
    return file
  }
  static func follow(_ move: Receipt, db: Journal) throws {
    for entry in try db.load(Self.self) where entry.url == move.source && entry.stamp == move.before {
      let output = try Item(move.target)
      guard output.stamp == move.after else { continue }
      if let updated = try? Self(output, id: entry.id) { try db.save(updated) }
    }
  }
}

/// One ordered, immutable preview. Reserve names together even on case-insensitive volumes.
public struct FileActionPlan {
  public enum Operation: String, CaseIterable {
    case copy = "Copy", move = "Move", duplicate = "Duplicate", rename = "Rename", zip = "ZIP"
    public var moving: Bool { self == .move || self == .rename }
  }
  public struct Row: Identifiable {
    public let file: Item, target: URL
    public var id: URL { file.url }
    let parent: String, destination: String
  }
  public let operation: Operation, rows: [Row], excluded: Set<String>, scratch: Int64
  public let id = UUID()

  public init(_ operation: Operation, files: [Item], destination: URL? = nil,
              base: String = "", start: Int = 1, excluded: Set<String> = []) throws {
    try check((1...20).contains(files.count) && Set(files.map(\.stamp.key)).count == files.count,
              "Choose 1–20 distinct files.")
    self.operation = operation
    self.excluded = excluded
    if operation == .rename {
      try check(!base.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        && !base.hasPrefix(".") && !base.contains("/") && !base.contains(":")
        && !base.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        && (0...999_999).contains(start), "Enter a visible name and a starting number from 0 to 999999.")
    }
    if operation == .zip {
      try check(Set(files.map { $0.name.lowercased() }).count == files.count,
                "ZIP uses a flat list. Choose distinct filenames.")
    }
    var planned = [Row](), reserved = Set<String>(), total: Int64 = 0
    var archive: URL?
    for (i, f) in files.enumerated() {
      try LocalSelection.validate(f, excluded: excluded)
      let source = f.url
      let folder = operation == .zip ? (destination ?? files[0].url.parent)
        : operation == .rename || operation == .duplicate ? source.parent : destination
      guard let folder else { throw Problem("Choose a destination folder.") }
      try LocalSelection.checkURL(folder, excluded: excluded, directory: true)
      let suffix = source.pathExtension.isEmpty ? "" : "." + source.pathExtension
      var name = f.name
      switch operation {
      case .rename: name = base + " " + String(format: "%02d", start + i) + suffix
      case .duplicate: name = source.deletingPathExtension().name + " copy" + suffix
      case .zip: name = "Archive.zip"
      case .move:
        try check(try Location.fingerprint(source.parent) != Location.fingerprint(folder),
                  "Already in this folder. Choose another destination.")
      case .copy: break
      }
      if operation.moving {
        try check(try Stamp(folder, directory: true).device == f.stamp.device,
                  "Move on the same volume, or use a verified copy across disks.")
      } else {
        try check(f.size >= 0 && f.size <= (Int64.max / 4) - total, "Selection too large.")
        total += f.size
      }
      try check(name.utf8.count <= 255 && !name.hasPrefix("."), "Use a shorter visible name.")
      let proposed = folder.child(name)
      var target = archive ?? proposed
      if archive == nil {
        var number = 2
        while target.exists || reserved.contains(target.standardizedFileURL.path.lowercased()) {
          let ext = proposed.pathExtension.isEmpty ? "" : "." + proposed.pathExtension
          let next = proposed.deletingPathExtension().name + " (\(number))" + ext
          try check(next.utf8.count <= 255 && number < 10000, "No safe vacant name.")
          target = folder.child(next)
          number += 1
        }
        reserved.insert(target.standardizedFileURL.path.lowercased())
        if operation == .zip { archive = target }
      }
      try check(!ScanExclusions(excluded).covers(target.path) && !target.isSync, "Excluded destination.")
      planned.append(try Row(file: f, target: target, parent: Location.fingerprint(source.parent),
                             destination: Location.fingerprint(folder)))
    }
    try check(operation != .zip || total <= 1_000_000_000, "ZIP supports up to 1 GB per review.")
    scratch = operation == .zip ? 2 * total + 4_000_000 : total
    rows = planned
  }

  private func validate(_ row: Row) throws {
    try LocalSelection.validate(row.file, excluded: excluded)
    try LocalSelection.checkURL(row.target.parent, excluded: excluded, directory: true)
    try check(try Location.fingerprint(row.file.url.parent) == row.parent
      && Location.fingerprint(row.target.parent) == row.destination && !row.target.exists,
      "A folder changed or a name was taken. Review again.")
  }

  public func perform(_ db: Journal, progress: ProgressHandler) throws {
    for row in rows { try validate(row) }
    if !operation.moving {
      // Duplicates can span volumes. Only charge each destination for its own rows.
      let groups = try Dictionary(grouping: rows) { try Stamp($0.target.parent, directory: true).device }
      for group in groups.values {
        let required = operation == .zip ? scratch : group.reduce(Int64(0)) { $0 + $1.file.size }
        try check(group[0].target.parent.free > required, "Not enough reported space for this job.")
      }
    }
    if operation == .zip { try makeArchive(db, progress: progress); return }
    for row in rows {
      try progress(0, row.file.name)
      try validate(row)
      if operation.moving {
        _ = try MoveIntent.move(row.file, to: row.target, db: db, exact: true, batch: id) { count, phase in
          try progress(count, phase)
          if phase == "Moving" { try validate(row) }
        }
      } else {
        var copy = try copyVerified(row.file.url, to: row.target, stamp: row.file.stamp,
          kind: operation == .copy ? "Local copy" : "Duplicate file", exact: true) { count, phase in
            try progress(count, phase)
            if phase == "Publishing" { try validate(row) }
          }
        copy.batch = id
        try db.save(copy)
      }
    }
  }

  private func makeArchive(_ db: Journal, progress: ProgressHandler) throws {
    let first = rows[0], folder = first.target.parent.child(".floppy-\(UUID())")
    try fm.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    let identity = try Location.fingerprint(folder)
    defer { if (try? Location.fingerprint(folder)) == identity { try? fm.removeItem(at: folder) } }
    let stage = folder.child("inputs")
    try fm.createDirectory(at: stage, withIntermediateDirectories: false)
    for row in rows {
      try validate(row)
      _ = try copyVerified(row.file.url, to: stage.child(row.file.name), stamp: row.file.stamp,
                           exact: true, progress: progress)
    }
    let output = folder.child("result.zip")
    func run(_ executable: String, _ args: [String]) throws {
      let task = Process()
      task.executableURL = URL(fileURLWithPath: executable)
      task.currentDirectoryURL = stage
      task.environment = ["LC_ALL": "en_US.UTF-8"]
      task.arguments = args
      task.qualityOfService = .background
      task.standardInput = FileHandle.nullDevice
      task.standardOutput = FileHandle.nullDevice
      task.standardError = FileHandle.nullDevice
      try task.run()
      let deadline = Date().addingTimeInterval(180)
      do {
        while task.isRunning {
          try progress(0, "Checking ZIP")
          try check(Date() < deadline, "ZIP timed out.")
          Thread.sleep(forTimeInterval: 0.05)
        }
      } catch {
        if task.isRunning { task.terminate() }
        task.waitUntilExit()
        throw error
      }
      try check(task.terminationStatus == 0, "Could not create and verify this ZIP.")
    }
    // Literal relative argv, no shell or environment options. Archive data forks only.
    try run("/usr/bin/zip", ["-q", "-X", "-MM", output.path, "--"] + rows.map { "./" + $0.file.name })
    try run("/usr/bin/unzip", ["-tqq", output.path])
    let checksum = try digest(output, progress: progress)
    for row in rows { try validate(row) }
    try publish(output, first.target)
    let stamp = try Stamp(first.target)
    try check(try digest(first.target) == checksum && stamp.matches(first.target), "ZIP changed after publication.")
    var receipt = Receipt(source: first.file.url, target: first.target, before: first.file.stamp,
                          after: stamp, hash: checksum, kind: "ZIP")
    receipt.batch = id
    receipt.archiveInputs = rows.map(\.file.url)
    try db.save(receipt)
  }
}

extension Receipt {
  public var createdOutput: Bool { ["Local copy", "Duplicate file", "ZIP"].contains(kind) || kind.hasPrefix("Export · ") }

  public func undoOutput(_ db: Journal, excluded: Set<String>, progress: ProgressHandler) throws {
    guard createdOutput, let current = try db.entry(Self.self, id: id),
          current.target == target, current.hash == hash, current.after == after,
          current.outputUndone == nil else { throw Problem("Output already changed.") }
    try LocalSelection.checkURL(target, excluded: excluded)
    try check(try after.matches(target) && digest(target, progress: progress) == hash,
              "Output changed. Nothing removed.")
    let file = try Item(target)
    try check(file.stamp == after, "Output changed.")
    let parts = try RemovalPart.files([file], root: target.parent, knownSync: [], reviewedLocalMove: true)
    try TrashRecord.move(parts[0], title: file.name, batch: UUID(), db: db)
    var updated = current
    updated.outputUndone = Date()
    try db.save(updated)
  }

  public func undoMove(_ db: Journal, excluded: Set<String>, progress: ProgressHandler) throws {
    guard kind == "Organize", restored == nil, let current = try db.entry(Self.self, id: id),
          current.restored == nil, current.source == source, current.target == target,
          current.after == after, current.hash == hash else { throw Problem("Move already changed.") }
    func validate() throws {
      try LocalSelection.checkURL(target, excluded: excluded)
      try LocalSelection.checkURL(source.parent, excluded: excluded, directory: true)
      try check(try after.matches(target) && (originalParent == nil || Location.fingerprint(source.parent) == originalParent)
        && !ScanExclusions(excluded).covers(source.path), "Output or original folder changed. Kept both paths.")
    }
    try validate()
    try check(try digest(target, progress: progress) == hash, "Output edited. Kept both paths.")
    let back = try MoveIntent.move(Item(target), to: source, db: db, kind: "Undo") { count, phase in
      try progress(count, phase)
      if phase == "Moving" { try validate() }
    }
    var updated = current
    updated.restored = back.target
    try db.save(updated)
  }
}
