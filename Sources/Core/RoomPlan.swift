import CryptoKit
import Darwin
import Foundation

/// Private choices only. Never persist a scan inventory or infer ownership from an account name.
public struct RoomPolicy: Identifiable, Codable, Equatable {
  public static let key = UUID(uuidString: "3D8A4192-5725-42AB-9629-3BDC72B42971")!
  public var id: UUID { Self.key }
  public enum Owner: String, Codable, CaseIterable { case unknown, personal, work, blocked }
  public var owners = [UUID: Owner]()
  public var grants = [UUID: Set<String>]()
  public var preferred: UUID?
  public var preferredVolume: String?
  public var limits = [UUID: Int64]()
  public var targets = [String: Int64]()
  public var ignored = Set<String>()
  public init() {}

  public static func scope(_ root: URL) throws -> String {
    hex(SHA256.hash(data: Data(try Location.fingerprint(root).utf8)))
  }
  public static func token(_ url: URL) -> String {
    hex(SHA256.hash(data: Data(url.standardizedFileURL.path.utf8)))
  }
  public func permits(_ account: UUID, scope: String, manual: Bool = false) -> Bool {
    switch owners[account] ?? .unknown {
    case .unknown: return manual
    case .personal: return true
    case .work: return grants[account]?.contains(scope) == true
    case .blocked: return false
    }
  }
  public static func load(_ db: Journal) throws -> Self {
    try db.entry(Self.self, id: key) ?? Self()
  }
}

/// Decimal target, physical allocations and logical traffic are separate quantities.
/// Saturation is for display. Invalid or overflowing reservations can never fit.
public struct RoomEstimate: Equatable {
  public let free, target, clean, pending, upload: Int64
  public init(free: Int64, target: Int64, clean: Int64, pending: Int64, upload: Int64) {
    self.free = max(0, free)
    self.target = max(0, target)
    self.clean = max(0, clean)
    self.pending = max(0, pending)
    self.upload = max(0, upload)
  }
  public static func add(_ a: Int64, _ b: Int64) -> Int64 {
    guard a >= 0, b >= 0, a <= .max - b else { return .max }
    return a + b
  }
  public var afterDownloads: Int64 { Self.add(free, clean) }
  public var afterTrash: Int64 { Self.add(afterDownloads, pending) }
  public var shortfall: Int64 { max(0, target - afterTrash) }
  public var traffic: Int64 { Self.add(upload, upload) }
  public static func reserve(_ size: Int64) -> Int64 {
    max(1_000_000_000, size / 10 + (size % 10 > 0 ? 1 : 0))
  }
  public static func reserved(_ placements: [CloudPlacement], account: UUID,
                              excluding: Set<UUID> = []) -> Int64 {
    placements.lazy.filter {
      $0.account == account && !excluding.contains($0.id) && ($0.phase == .queued || $0.phase == .uploading)
    }.reduce(0) { add($0, $1.stamp.size) }
  }
  public static func fits(_ size: Int64, free: Int64, queued: Int64) -> Bool {
    size > 0 && queued >= 0 && free >= queued && free - queued >= size
      && free - queued - size >= reserve(size)
  }
}

public enum RoomSource {
  /// APFS reports private blocks separately from potentially cloned allocation.
  /// On a filesystem without that attribute, count no speculative savings on APFS.
  public static func reclaimable(_ url: URL, allocated: Int64) -> Int64 {
    guard allocated > 0 else { return 0 }
    var attributes = attrlist()
    attributes.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
    attributes.forkattr = UInt32(ATTR_CMNEXT_PRIVATESIZE)
    var result = [UInt32](repeating: 0, count: 3)
    if getattrlist(url.path, &attributes, &result, 12, UInt32(FSOPT_ATTR_CMN_EXTENDED | FSOPT_NOFOLLOW)) == 0,
       result[0] == 12 {
      let count = UInt64(result[1]) | UInt64(result[2]) << 32
      return min(allocated, Int64(clamping: count))
    }
    var volume = statfs()
    guard statfs(url.path, &volume) == 0 else { return 0 }
    let type = withUnsafeBytes(of: volume.f_fstypename) { String(cString: $0.baseAddress!.assumingMemoryBound(to: CChar.self)) }
    return ["exfat", "msdos", "hfs"].contains(type) ? allocated : 0
  }

  public static func closed(_ url: URL) -> Bool {
    var pid: pid_t = 0
    return proc_listpidspath(UInt32(PROC_ALL_PIDS), 0, url.path,
      UInt32(PROC_LISTPIDSPATH_EXCLUDE_EVTONLY), &pid, Int32(MemoryLayout.size(ofValue: pid))) == 0
  }

  public static func insideProject(_ url: URL) -> Bool {
    var folder = url.parent
    while folder.path != "/" && !folder.path.isEmpty {
      if [".git", ".hg", ".svn", "Package.swift", "project.pbxproj", "package.json"].contains(where: {
        folder.appendingPathComponent($0, isDirectory: false).exists
      }) { return true }
      let next = folder.parent
      if next == folder { break }
      folder = next
    }
    return false
  }

  public static func reason(_ file: Item, device: Int32, excluded: ScanExclusions, pinned: Set<URL>,
                            keepers: Set<URL>, ignored: Set<String>, now: Date = Date()) -> String? {
    let url = file.url
    if file.stamp.device != device { return "On a different volume" }
    if file.linked { return "Hard link" }
    if pinned.contains(url) { return "Pinned or already in a transfer" }
    if keepers.contains(url) { return "Review duplicate keepers first" }
    if !ignored.isEmpty && ignored.contains(RoomPolicy.token(url)) { return "Never suggest" }
    if excluded.covers(url.path) || url.isSync { return "Excluded, synced or active workspace" }
    let path = url.pathComponents.map { $0.lowercased() }
    if protectedCleanupName(url) || path.contains(where: { part in
      ["library", "mail", "proxies", "proxy media", "node_modules", "virtual machines"].contains(part)
        || part.hasPrefix(".") || ["fcpbundle", "imovielibrary", "photoslibrary", "logicx", "app",
          "bundle", "lrdata", "vmwarevm", "pvm", "sparsebundle", "xcarchive", "xcodeproj", "band",
          "framework", "playground", "xcworkspace", "photolibrary", "kdbx", "key", "pem"].contains((part as NSString).pathExtension)
    }) { return "Protected library, project or private file" }
    guard ["Audio", "Images", "Videos", "Archives"].contains(file.category),
          !["sparseimage", "vmdk", "vdi", "vhd", "qcow2"].contains(url.pathExtension.lowercased())
    else { return "Keep local · outside media and archives" }
    if file.size < 100_000_000 { return "Under 100 MB" }
    if now.timeIntervalSince(max(file.date, file.stamp.date)) < 90 * 86400 { return "Used or changed within 90 days" }
    if file.allocated <= 0 || !file.stamp.matches(url) { return "Changed or unavailable" }
    if !eligibleForTrash(url) || url.inVault || !fm.isReadableFile(atPath: url.path)
      || !fm.isWritableFile(atPath: url.parent.path) { return "Protected, managed or contains extra metadata" }
    guard let flags = try? url.resourceValues(forKeys: [.isAliasFileKey, .isUbiquitousItemKey, .volumeIsLocalKey]),
          flags.volumeIsLocal == true, flags.isAliasFile != true, flags.isUbiquitousItem != true
    else { return "Alias, remote or iCloud item" }
    if insideProject(url) { return "Inside a project workspace" }
    if !closed(url) { return "Open in an app or unable to check" }
    return nil
  }
}

/// A removal is never retried automatically, including after an interrupted reply.
public struct CloudRemoval: Codable, Identifiable {
  public let id: UUID, account: UUID, path: String, accountName: String, action: String, size: Int64, date: Date
  public var confirmed: Bool
  public init(account: UUID, path: String, accountName: String, action: String, size: Int64) {
    self.id = UUID()
    self.account = account
    self.accountName = accountName
    self.path = path
    self.action = action
    self.size = size
    date = Date()
    confirmed = false
  }
}
