import Foundation
import CryptoKit

// Compile with Sources/Floppy/UpdateFeed.swift. All replacements are confined to a disposable sibling.
@main enum UpdateChecks {
  static func main() async throws {
    let fileManager = FileManager.default
    let directory = fileManager.temporaryDirectory.appendingPathComponent("Floppy-Update-Tests-\(UUID().uuidString)")
    try fileManager.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? fileManager.removeItem(at: directory) }
    let current = directory.appendingPathComponent("Floppy.app")
    try fileManager.createDirectory(at: current, withIntermediateDirectories: false)
    try Data("original".utf8).write(to: current.appendingPathComponent("test"))
    let tag = "v1.5.0-mac-rc.10"
    let bytes = Data("untrusted bytes".utf8)
    func release(_ tag: String, draft: Bool = false, size: Int = bytes.count) -> MacUpdate.Release {
      .init(tag_name: tag, draft: draft, assets: [MacUpdate.archive, MacUpdate.manifest].map {
        .init(name: $0, state: "uploaded", size: size)
      })
    }
    let key = Curve25519.Signing.PrivateKey()
    func signature(_ build: Int) throws -> Data {
      let item = MacUpdate(platform: "mac", tag: tag, asset: MacUpdate.archive, sha256: String(repeating: "0", count: 64),
                           build: build, bytes: bytes.count)
      let data = try JSONEncoder().encode(item)
      return try JSONEncoder().encode(["payload": data, "signature": key.signature(for: data)])
    }
    func check(_ ok: Bool) throws { if !ok { throw UpdateError("Update check failed.") } }
    let older = "v1.5.0-mac-rc.9"
    let releases = [release("v1.6.0-mac", draft: true), release("v9.9.9-windows"), release(older),
                    release(tag), MacUpdate.Release(tag_name: "v3.0.0-mac", draft: false, assets: [])]
    try check(MacUpdate.select(releases, after: older)?.tag_name == tag)
    try check(MacUpdate.select(releases, after: tag) == nil)
    try check(MacUpdate.select(releases + [release("v1.5.0-mac")], after: tag)?.tag_name == "v1.5.0-mac")
    let signed = try signature(41)
    let pub = key.publicKey.rawRepresentation
    let update = try MacUpdate.verified(signed, for: release(tag), after: 40, key: pub)
    try check((try? MacUpdate.verified(signed, for: release(tag), after: 41, key: pub)) == nil)
    try check((try? MacUpdate.verified(signed, for: release(older), after: 39, key: pub)) == nil)
    try check((try? MacUpdate.verified(signed, for: release(tag), after: 39, key: Curve25519.Signing.PrivateKey().publicKey.rawRepresentation)) == nil)
    let fake = directory.appendingPathComponent("fake.zip")
    try bytes.write(to: fake)
    try check((try? update.stage(fake, beside: current)) == nil)
    try check((try? MacUpdate.exchange(current, directory.appendingPathComponent("missing"))) == nil)
    try check(Data(contentsOf: current.appendingPathComponent("test")) == Data("original".utf8))
    print("PASS release ordering, draft and platform filtering, signature, downgrade and damaged archive rejection")
    guard CommandLine.arguments.count > 1 else { return }
    let root = URL(fileURLWithPath: CommandLine.arguments[1])
    let info = try Data(contentsOf: root.appendingPathComponent("Floppy.app/Contents/Info.plist"))
    let dict = try PropertyListSerialization.propertyList(from: info, format: nil) as! [String: Any]
    let packagedTag = dict["FloppyReleaseTag"] as! String
    let publicKey = Data(base64Encoded: try String(contentsOf: root.appendingPathComponent("Floppy.app/Contents/Resources/UpdateKey.txt"),
                                                   encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines))!
    let zip = root.appendingPathComponent(MacUpdate.archive)
    let size = try zip.resourceValues(forKeys: [.fileSizeKey]).fileSize!
    let actual = try MacUpdate.verified(Data(contentsOf: root.appendingPathComponent(MacUpdate.manifest)),
                                        for: release(packagedTag, size: size), after: 38, key: publicKey)
    let staged: URL
    if CommandLine.arguments.contains("--github") {
      guard let live = try await MacUpdate.latest(current: "v1.5.0-mac-rc.2", build: 38, key: publicKey),
            live.sha256 == actual.sha256, live.tag == actual.tag else { throw UpdateError("GitHub update missing.") }
      staged = try await live.download(for: current)
      print("PASS public updater discovery and verified download")
    } else {
      staged = try actual.stage(zip, beside: current)
    }
    try MacUpdate.exchange(current, staged)
    try actual.validateBundle(current)
    try MacUpdate.exchange(current, staged)
    try check(Data(contentsOf: current.appendingPathComponent("test")) == Data("original".utf8))
    print("PASS packaged \(packagedTag) verification, atomic installation and rollback in disposable folder")
  }
}
