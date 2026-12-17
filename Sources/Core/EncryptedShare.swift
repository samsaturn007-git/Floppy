import CoreServices
import CryptoKit
import Foundation

public struct EncryptedShare: Sendable {
  public static let limit = 32 * block
  public static let packageLimit = limit + 512
  private static let header = Data("Floppy.Share.v1\n".utf8)
  public let package: Data
  public let code: String
  public let object = UUID().uuidString + ".floppyshare"

  private static func read(_ file: URL, limit: Int) throws -> Data {
    let stamp = try Stamp(file)
    try check(stamp.size <= limit, "This file exceeds the encrypted sharing limit.")
    let input = try readHandle(file)
    defer { try? input.close() }
    let data = try input.read(upToCount: limit + 1) ?? Data()
    try check(data.count == stamp.size && stamp.matches(file), "File changed during the read.")
    return data
  }
  public static func validateSource(_ file: URL) throws {
    try check(
      !file.inVault && file.pathExtension.lowercased() != "floppykit",
      "Choose an ordinary file outside a vault. Never share a recovery kit.")
    try check(try Stamp(file).size <= limit, "Choose a file up to 32 MiB.")
    try validateName(file.name)
  }
  static func validateName(_ name: String) throws {
    try check(
      !name.isEmpty && name.utf8.count <= 255 && !name.hasPrefix(".")
        && name.rangeOfCharacter(from: .controlCharacters.union(CharacterSet(charactersIn: "/:\\")))
          == nil,
      "Unsupported shared filename.")
  }
  public init(file: URL) throws {
    try Self.validateSource(file)
    let key = SymmetricKey(size: .bits256)
    code = key.withUnsafeBytes { Data($0).base64EncodedString() }
    var message = Data(file.name.utf8)
    message.append(0)
    message.append(try Self.read(file, limit: Self.limit))
    let box = try AES.GCM.seal(message, using: key, authenticating: Self.header)
    package = Self.header + box.combined!
  }
  public static func readPackage(_ file: URL) throws -> Data {
    try read(file, limit: packageLimit)
  }
  public static func validateCode(_ code: String) throws -> Data {
    guard code.utf8.count == 44, let data = Data(base64Encoded: code), data.count == 32 else {
      throw Problem("Enter the complete 44-character share key.")
    }
    return data
  }
  public static func open(_ package: Data, code: String, into folder: URL) throws -> URL {
    let key = try validateCode(code)
    try check(
      package.count <= packageLimit && package.starts(with: header), "Unsupported share package.")
    let message: Data
    do {
      message = try AES.GCM.open(
        AES.GCM.SealedBox(combined: package.dropFirst(header.count)),
        using: SymmetricKey(data: key), authenticating: header)
    } catch { throw Problem("Incorrect share key or damaged file. No output saved.") }
    guard let split = message.firstIndex(of: 0),
      let name = String(data: message[..<split], encoding: .utf8)
    else { throw Problem("Invalid shared file.") }
    try validateName(name)
    let data = Data(message[(split + 1)...])
    try check(data.count <= limit, "Shared file too large.")
    return try save(data, named: name, into: folder, quarantine: true)
  }
  public func save(into folder: URL) throws -> URL {
    try Self.save(package, named: object, into: folder, quarantine: false)
  }
  static func save(_ data: Data, named name: String, into folder: URL, quarantine: Bool)
    throws -> URL
  {
    _ = try Stamp(folder, directory: true)
    try check(!folder.inVault, "Choose a folder outside the vault.")
    let target = try folder.safeChild(name).vacant()
    let temp = folder.child(".floppy-\(UUID()).part")
    try Task.checkCancellation()
    let handle = try createHandle(temp)
    defer {
      try? handle.close()
      _ = unlink(temp.path)
    }
    try handle.write(contentsOf: data)
    try handle.synchronize()
    try handle.close()
    if quarantine {
      let attributes = [kLSQuarantineTypeKey as String: kLSQuarantineTypeOtherDownload as String]
      try (temp as NSURL).setResourceValue(attributes, forKey: .quarantinePropertiesKey)
    }
    try check(try digest(temp) == hex(SHA256.hash(data: data)), "Share readback failed.")
    try Task.checkCancellation()
    try publish(temp, target)
    return target
  }
}
