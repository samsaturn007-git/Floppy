import CoreServices
import CryptoKit
import Foundation

/// Single-object transport. Small packages retain v1 compatibility. V2 encrypts a
/// padded basename and each chunk separately, binding the length and block index.
public final class FileShare: Sendable {
  public static let limit = 4 * 1024 * block
  private static let header = Data("Floppy.Share.v2\n".utf8)
  private static let overhead = header.count + 8 + 256 + 28
  static let packageLimit = limit + overhead + (limit / block) * 28
  public let code: String
  public let object: String
  let url: URL
  let stamp: Stamp
  let checksum: String

  public static func validate(_ file: URL) throws {
    try check(
      !file.inVault && file.pathExtension.lowercased() != "floppykit",
      "Choose a regular file outside a vault. Never share a recovery kit.")
    try EncryptedShare.validateName(file.name)
    try check(try Stamp(file).size <= limit, "Choose a file up to 4 GiB.")
  }
  private static func context(_ size: Int64, _ index: Int) -> Data {
    header + Data("\(size):\(index)".utf8)
  }

  public init(
    file: URL, stagingIn folder: URL = fm.temporaryDirectory,
    progress: @escaping CloudProgress = { _, _, _ in }
  ) throws {
    try Self.validate(file)
    let source = try Stamp(file)
    _ = try Stamp(folder, directory: true)
    try check(!folder.inVault, "Choose a folder outside the vault.")
    let capacity = folder.free
    let overhead = Self.overhead + 28 * ((Int(source.size) + block - 1) / block)
    try check(
      capacity < 0 || capacity > source.size + Int64(overhead),
      "Not enough space to stage the encrypted file.")
    try Task.checkCancellation()
    object = UUID().uuidString + ".floppyshare"
    let temp = folder.child(".floppy-\(UUID()).part")
    let out = try createHandle(temp)
    var complete = false
    defer {
      try? out.close()
      if !complete { _ = unlink(temp.path) }
    }
    var hash = SHA256()
    func write(_ data: Data) throws {
      try out.write(contentsOf: data)
      hash.update(data: data)
    }
    if source.size <= EncryptedShare.limit {
      let share = try EncryptedShare(file: file)
      code = share.code
      try write(share.package)
    } else {
      let key = SymmetricKey(size: .bits256)
      code = key.withUnsafeBytes { Data($0).base64EncodedString() }
      let input = try readHandle(file)
      defer { try? input.close() }
      try write(Self.header)
      try write(withUnsafeBytes(of: source.size.bigEndian) { Data($0) })
      func seal(_ data: Data, _ index: Int) throws -> Data {
        try AES.GCM.seal(data, using: key, authenticating: Self.context(source.size, index))
          .combined!
      }
      let name = Data(file.name.utf8)
      try write(seal(name + Data(count: 256 - name.count), -1))
      var pos: Int64 = 0
      while pos < source.size {
        try Task.checkCancellation()
        let length = min(block, Int(source.size - pos))
        try autoreleasepool {
          let data = try Self.read(input, length)
          try write(seal(data, Int(pos) / block))
        }
        pos += Int64(length)
        progress("Encrypting", pos, source.size)
      }
    }
    try out.synchronize()
    try out.close()
    let expected = hex(hash.finalize())
    try check(source.matches(file), "File changed while encrypting.")
    let info = try Stamp(temp)
    try Self.verify(temp, checksum: expected, progress: progress)
    try check(info.matches(temp), "Staged share changed.")
    url = temp
    stamp = info
    checksum = expected
    complete = true
  }
  deinit { if stamp.matches(url) { _ = unlink(url.path) } }

  public func save() throws -> URL {
    try Task.checkCancellation()
    try check(stamp.matches(url), "Staged share changed.")
    let target = url.parent.child(object).vacant()
    try publish(url, target)
    return target
  }

  private static func read(_ file: FileHandle, _ n: Int) throws -> Data {
    guard let bytes = try file.read(upToCount: n), bytes.count == n else {
      throw Problem("Incomplete file. No output saved.")
    }
    return bytes
  }
  private static func verify(_ url: URL, checksum: String, progress: CloudProgress) throws {
    let size = try Stamp(url).size
    let actual = try digest(url) { count, _ in
      try Task.checkCancellation()
      progress("Checking local copy", count, size)
    }
    try check(actual == checksum, "Local file readback failed.")
  }
  static func quarantineDownload(_ temp: URL) throws {
    let attributes = [kLSQuarantineTypeKey as String: kLSQuarantineTypeOtherDownload as String]
    try (temp as NSURL).setResourceValue(attributes, forKey: .quarantinePropertiesKey)
  }
  static func finish(
    _ temp: URL, target: URL, checksum: String, quarantine: Bool, progress: CloudProgress
  ) throws {
    if quarantine { try quarantineDownload(temp) }
    let stamp = try Stamp(temp)
    try verify(temp, checksum: checksum, progress: progress)
    try Task.checkCancellation()
    try check(stamp.matches(temp) && !target.parent.inVault, "Destination changed.")
    try publish(temp, target)
  }

  public static func open(
    _ package: URL, code: String, into folder: URL,
    progress: @escaping CloudProgress = { _, _, _ in }
  ) throws -> URL {
    try Task.checkCancellation()
    let stamp = try Stamp(package)
    let input = try readHandle(package)
    defer { try? input.close() }
    let marker = try read(input, header.count)
    if marker == Data("Floppy.Share.v1\n".utf8) {
      return try EncryptedShare.open(EncryptedShare.readPackage(package), code: code, into: folder)
    }
    try check(marker == header, "Unknown share format.")
    let key = try SymmetricKey(data: EncryptedShare.validateCode(code))
    let size = try read(input, 8).withUnsafeBytes {
      Int64(bigEndian: $0.loadUnaligned(as: Int64.self))
    }
    try check(size > 0 && size <= limit, "Unsupported share size.")
    let blocks = (Int(size) + block - 1) / block
    try check(
      stamp.size == overhead + Int(size) + 28 * blocks, "Incomplete or extended share package.")
    func decrypt(_ length: Int, _ index: Int) throws -> Data {
      let box = try read(input, length + 28)
      do {
        return try AES.GCM.open(
          AES.GCM.SealedBox(combined: box), using: key, authenticating: context(size, index))
      } catch { throw Problem("Incorrect share key or damaged block. No output saved.") }
    }
    let nameBytes = try decrypt(256, -1)
    guard let split = nameBytes.firstIndex(of: 0), nameBytes[split...].allSatisfy({ $0 == 0 }),
      let name = String(data: nameBytes[..<split], encoding: .utf8)
    else { throw Problem("Invalid filename.") }
    try EncryptedShare.validateName(name)
    _ = try Stamp(folder, directory: true)
    try check(!folder.inVault, "Choose a folder outside the vault.")
    let capacity = folder.free
    try check(capacity < 0 || capacity > size, "Not enough space to save a readable copy.")
    let target = try folder.safeChild(name).vacant()
    let temp = folder.child(".floppy-\(UUID()).part")
    let output = try createHandle(temp)
    defer {
      try? output.close()
      _ = unlink(temp.path)
    }
    var hash = SHA256()
    for index in 0..<blocks {
      try Task.checkCancellation()
      try autoreleasepool {
        let data = try decrypt(min(block, Int(size) - index * block), index)
        try output.write(contentsOf: data)
        hash.update(data: data)
        progress("Decrypting", Int64(index * block + data.count), size)
      }
    }
    try output.synchronize()
    try output.close()
    try check(stamp.matches(package), "Package changed during recovery.")
    try finish(
      temp, target: target, checksum: hex(hash.finalize()), quarantine: true, progress: progress)
    return target
  }
}
