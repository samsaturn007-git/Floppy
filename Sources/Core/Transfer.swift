import CryptoKit
import Darwin
import Foundation

/// A persisted user-approved ordinary copy. Never store a vault path or key here.
public struct Pending: Codable, Identifiable {
  public var id = UUID()
  public var source: URL
  public var target: URL
  public var stamp: Stamp
  public var drive: Location
  public var message = "Waiting to copy"
  public var relative: String?
  public var stageID: String?
  public var copied: Int64?
  public var hash: String?
  public var batch: UUID?
  public var exactTarget: Bool?
  public var stage: URL { target.parent.child(".floppy-\(id.uuidString).part") }

  public init(_ file: Item, drive: Location, batch: UUID) throws {
    try check(!drive.vault && drive.connected, "Choose a connected ordinary drive.")
    self.source = file.url
    self.stamp = file.stamp
    self.drive = drive
    self.batch = batch
    relative = file.relative
    target = try drive.url.safeChild(file.relative, makeParents: true).vacant()
  }

  private func validate() throws {
    guard let relative else {
      throw Problem("Legacy job. Review the source and create a new copy.")
    }
    try check(drive.connected && !drive.vault, "Reconnect the original folder.")
    let approved = try drive.url.safeChild(relative)
    try check(
      approved.parent.standardizedFileURL.path == target.parent.standardizedFileURL.path
        && !target.parent.inVault, "Destination folder changed.")
    try check(stamp.matches(source), "Source changed. Review the new version before copying.")
  }

  private func checkStage(_ file: URL) throws -> Stamp {
    let s = try Stamp(file)
    var info = stat()
    try check(
      s.key == stageID && lstat(file.path, &info) == 0 && info.st_nlink == 1
        && info.st_uid == getuid(),
      "Staging file was replaced, linked or is no longer yours. Review it in Finder.")
    return s
  }

  public func discard(_ db: Journal) throws {
    if stage.exists {
      try check(drive.connected && stage.parent.within(drive.url), "Reconnect the destination.")
      _ = try checkStage(stage)
      var trash: NSURL?
      try fm.trashItem(at: stage, resultingItemURL: &trash)
    }
    try db.remove(id)
  }

  // Compare every retained byte with the approved source before opening the stage for appending.
  private mutating func fill(_ db: Journal, progress: ProgressHandler) throws {
    let temp = stage
    let input = try readHandle(source)
    defer { try? input.close() }
    var sha = SHA256()
    var n: Int64 = 0
    let out: FileHandle
    if temp.exists {
      let initial = try checkStage(temp)
      try check(initial.size <= stamp.size, "Staging length exceeds the source.")
      let existing = try readHandle(temp)
      defer { try? existing.close() }
      while n < initial.size {
        let length = Int(min(Int64(block), initial.size - n))
        guard let a = try input.read(upToCount: length), a.count == length,
          let b = try existing.read(upToCount: length), a == b
        else { throw Problem("Staging data differs. Discard this partial copy before retrying.") }
        sha.update(data: a)
        n += Int64(length)
        try progress(n, "Checking saved bytes")
      }
      try check(initial.matches(temp), "Staging data changed while resuming.")
      let fd = open(temp.path, O_WRONLY | O_APPEND | O_NOFOLLOW | O_NONBLOCK)
      guard fd >= 0 else { throw Problem("Unable to reopen the partial copy.") }
      out = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
      var info = stat()
      try check(
        fstat(fd, &info) == 0 && info.st_ino == initial.inode && info.st_dev == initial.device
          && info.st_nlink == 1, "Staging file changed.")
    } else {
      try check(
        stageID == nil, "Partial copy is missing. Review the destination before restarting.")
      out = try createHandle(temp)
      stageID = try Stamp(temp).key
      message = "Copy interrupted · resume in Activity"
      try db.save(self)
    }
    defer { try? out.close() }
    let free = temp.parent.free
    try check(
      free < 0 || free > stamp.size - n, "Insufficient free space. Resume after freeing space.")
    while n < stamp.size {
      let length = Int(min(Int64(block), stamp.size - n))
      guard let data = try input.read(upToCount: length), data.count == length else {
        throw Problem("Source ended early. Original kept.")
      }
      try out.write(contentsOf: data)
      sha.update(data: data)
      n += Int64(length)
      if n - (copied ?? 0) >= 16 * Int64(block) {
        try out.synchronize()
        copied = n
        try db.save(self)
      }
      try progress(n, "Copying")
    }
    try validate()
    try check(try checkStage(temp).size == n, "Partial copy changed.")
    guard
      fcopyfile(
        input.fileDescriptor, out.fileDescriptor, nil,
        copyfile_flags_t(COPYFILE_XATTR | COPYFILE_STAT)) == 0
    else { throw Problem("Cannot preserve metadata on this drive.") }
    try out.synchronize()
    try out.close()
    hash = hex(sha.finalize())
    copied = n
    message = "Ready to publish · verification pending"
    try db.save(self)
  }

  @discardableResult public mutating func perform(
    _ db: Journal, progress: ProgressHandler = { _, _ in }
  ) throws -> Receipt {
    do {
      try validate()
      if hash == nil {
        if target.exists && stageID == nil {
          try check(exactTarget != true, "Approved destination occupied. Request a new review.")
          target = target.vacant()
          try db.save(self)
        }
        try fill(db, progress: progress)
      }
      guard let expected = hash else { throw Problem("Missing digest.") }
      if stage.exists {
        let saved = try checkStage(stage)
        try check(
          try digest(stage, progress: progress) == expected,
          "Staging verification failed. Original kept.")
        try progress(stamp.size, "Publishing")
        try validate()
        try check(saved.matches(stage), "Partial copy changed.")
        try publish(stage, target)
      }
      // A crash after exclusive rename leaves only the final path. Bind recovery to the inode.
      let final = try checkStage(target)
      try progress(0, "Reading final copy")
      try check(
        try digest(target, progress: progress) == expected,
        "Published file differs. Keep the original.")
      try validate()
      try check(final.matches(target), "Destination changed before commit.")
      var receipt = Receipt(
        source: source, target: target, before: stamp, after: final, hash: expected, kind: "Copy",
        location: drive)
      receipt.id = id
      receipt.batch = batch
      try db.save(receipt)
      return receipt
    } catch {
      if let current = try? checkStage(stage) { copied = current.size }
      message =
        error is CancellationError
        ? "Stopped · resume or discard the partial copy" : error.localizedDescription
      try? db.save(self)
      throw error
    }
  }
}
