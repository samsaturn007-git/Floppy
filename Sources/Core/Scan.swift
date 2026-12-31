import Darwin
import Foundation
import UniformTypeIdentifiers

public struct Item: Identifiable, Hashable {
  public var url: URL, relative: String, stamp: Stamp, allocated: Int64, used: Date?, linked: Bool
  public var id: URL { url }
  public var name: String { url.name }
  public var size: Int64 { stamp.size }
  public var date: Date { used ?? stamp.date }
  public private(set) var category = ""
  public private(set) var screenCapture = false
  fileprivate var searchText = ""
  // Path rules always take priority. Only the extension lookup is shared
  // across a scan, so a file in Caches cannot reclassify other files.
  fileprivate struct Classifier {
    private var types: [String: String] = [:]
    private static let developmentPaths = [
      "node_modules", "DerivedData", "CoreSimulator", "Android/sdk", ".gradle", "DeviceSupport",
      "xcarchive", "Docker.raw", "avd/", "android/avd", "AndroidStudio", "Gradle", "SwiftPM",
      "PackageCache", "Caches/pip", "Virtual Machines", "OrbStack",
    ]

    mutating func category(path: String, ext: String) -> String {
      // These markers are fixed ASCII substrings. Avoid a Unicode search
      // and normalization pass for every marker on every file.
      let developer = path.withCString { value in
        Self.developmentPaths.contains { strstr(value, $0) != nil }
      }
      if developer { return "Developer" }
      if path.contains("/Caches/") || path.contains("/Logs/") || ext == "log" { return "Caches & logs" }
      if let category = types[ext] { return category }
      let category = Self.type(ext)
      types[ext] = category
      return category
    }

    private static func type(_ ext: String) -> String {
      if ["dmg", "pkg", "iso"].contains(ext.lowercased()) { return "Installers" }
      guard let t = UTType(filenameExtension: ext) else { return "Other" }
      if t.conforms(to: .image) { return "Images" }
      if t.conforms(to: .movie) { return "Videos" }
      if t.conforms(to: .audio) { return "Audio" }
      if t.conforms(to: .archive) { return "Archives" }
      if t.conforms(to: .text) || t.conforms(to: .pdf)
        || ["docx", "pptx", "xlsx"].contains(ext) { return "Documents" }
      return "Other"
    }
  }
  public var recommendation: String {
    if linked { return "Hard link · keep" }
    if ["Developer", "Caches & logs"].contains(category) { return "Manage in app" }
    if size >= 100_000_000 { return "Large file" }
    if date < Date().addingTimeInterval(-90 * 86400) {
      return used == nil ? "Older version" : "Unused 90+ days"
    }
    if category == "Installers" { return "Check installer" }
    return "Keep original"
  }
  public init(_ file: URL, relative: String? = nil) throws {
    var classifier = Classifier()
    try self.init(file, relative: relative, metadata: nil, classifier: &classifier)
  }

  fileprivate init(_ file: URL, relative: String?, metadata: stat?, classifier: inout Classifier) throws {
    let path = file.path
    var s = metadata ?? stat()
    guard (metadata != nil || lstat(path, &s) == 0), s.st_mode & S_IFMT == S_IFREG else {
      throw Problem("Not an accessible regular file: \(file.name)")
    }
    stamp = Stamp(metadata: s)
    url = file
    self.relative = relative ?? file.name
    linked = s.st_nlink > 1
    allocated = Int64(s.st_blocks) * 512
    used = try? file.resourceValues(forKeys: [.contentAccessDateKey]).contentAccessDate
    category = classifier.category(path: path, ext: file.pathExtension)
    // Finder preserves the system capture tag when a screenshot is renamed.
    if (category == "Images" || category == "Videos") && !file.isSync
      && s.st_flags & UInt32(SF_DATALESS) == 0 {
      screenCapture = getxattr(file.path, "com.apple.metadata:kMDItemIsScreenCapture",
                               nil, 0, 0, XATTR_NOFOLLOW) > 0
    }
    searchText = (url.path + " " + category + " " + date.formatted(date: .numeric, time: .omitted))
      .lowercased()
  }
  public func matches(_ query: String) -> Bool {
    FileQuery(query).matches(self)
  }
}
public struct FileQuery {
  private var words = [String]()
  private var minSize: Double?
  private var maxSize: Double?
  public init(_ input: String) {
    for part in input.lowercased().split(separator: " ") {
      if part.first == ">", let n = Double(part.dropFirst()) {
        minSize = n * 1e6
      } else if part.first == "<", let n = Double(part.dropFirst()) {
        maxSize = n * 1e6
      } else {
        words.append(String(part))
      }
    }
  }
  public func matches(_ f: Item) -> Bool {
    if let minSize, Double(f.size) <= minSize { return false }
    if let maxSize, Double(f.size) >= maxSize { return false }
    return words.allSatisfy { f.searchText.range(of: $0, options: .literal) != nil }
  }
}
// Directory enumerators and file pickers can use different spellings of
// the same path. Normalize once per exclusion without probing mounted drives.
public struct ScanExclusions {
  private let paths: Set<String>
  public init(_ paths: Set<String> = []) {
    self.paths = Set(paths.map(Self.key))
  }
  private static func key(_ path: String) -> String {
    let value = path.lowercased()
    if value.hasPrefix("/var/") || value.hasPrefix("/tmp/") || value.hasPrefix("/etc/")
        || value == "/var" || value == "/tmp" || value == "/etc" {
      return "/private" + value
    }
    return value
  }
  public func matches(_ path: String) -> Bool {
    !paths.isEmpty && paths.contains(Self.key(path))
  }
  public func covers(_ path: String) -> Bool {
    guard !paths.isEmpty else { return false }
    let value = Self.key(path)
    return paths.contains { $0 == "/" || value == $0 || value.hasPrefix($0 + "/") }
  }
  public static func overlaps(_ url: URL, _ excluded: [URL]) -> Bool {
    guard !excluded.isEmpty else { return false }
    let location = key(url.resolvingSymlinksInPath().standardizedFileURL.path)
    return excluded.contains {
      let path = key($0.resolvingSymlinksInPath().standardizedFileURL.path)
      return path == "/" || path == location || path.hasPrefix(location + "/") || location.hasPrefix(path + "/")
    }
  }
}

public struct Scan {
  public var files = [Item](), skipped = 0
  public init() {}
  public static func run(
    _ roots: [URL], inside: Bool = false, localOnly: Bool = false,
    excludedFolders: Set<String> = [], skipDependencies: Bool = false, progress: ([Item]) throws -> Void = { _ in }
  ) throws -> Scan {
    var result = Scan()
    var classifier = Item.Classifier()
    var batch = [Item]()
    var seen = Set<URL>()
    let keys: [URLResourceKey] = [
      .isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .isAliasFileKey, .isPackageKey,
      .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey, .contentAccessDateKey,
    ]
    let exclusions = ScanExclusions(excludedFolders)
    let resourceKeys = Set(keys)
    for root in roots {
      try Task.checkCancellation()
      if !excludedFolders.isEmpty && (exclusions.covers(root.standardizedFileURL.path)
        || exclusions.covers(root.resolvingSymlinksInPath().standardizedFileURL.path)) {
        result.skipped += 1
        continue
      }
      // A single file or a separately selected subtree must satisfy the same
      // local-only rules as an entry reached through a directory scan.
      if localOnly {
        var info = stat()
        let path = root.resolvingSymlinksInPath()
        guard lstat(root.path, &info) == 0, info.st_flags & UInt32(SF_DATALESS) == 0,
              info.st_mode & S_IFMT != S_IFLNK, !root.isSync, !path.isSync,
              !skipDependencies || !path.pathComponents.contains("node_modules"),
              let values = try? root.resourceValues(forKeys: [.volumeIsLocalKey, .isUbiquitousItemKey]),
              values.volumeIsLocal == true, values.isUbiquitousItem != true else {
          result.skipped += 1
          continue
        }
      }
      if root.pathExtension.lowercased() == "floppykit" || root.inVault
        || (try? root.resourceValues(forKeys: [.isPackageKey]).isPackage) == true
      {
        result.skipped += 1
        continue
      }
      if (try? Stamp(root)) != nil {
        let v = try root.resourceValues(forKeys: resourceKeys)
        if v.isAliasFile == true
          || (v.isUbiquitousItem == true && v.ubiquitousItemDownloadingStatus == .notDownloaded)
        {
          result.skipped += 1
          continue
        }
        if seen.insert(root).inserted {
          let f = try Item(root)
          batch.append(f)
          result.files.append(f)
        }
        continue
      }
      let device = try Stamp(root, directory: true).device
      guard !root.child(Vault.header).exists,
        let enumerator = fm.enumerator(
          at: root, includingPropertiesForKeys: keys,
          options: [.skipsHiddenFiles, .skipsPackageDescendants],
          errorHandler: { _, _ in
            result.skipped += 1
            return true
          })
      else {
        result.skipped += 1
        continue
      }
      for case let url as URL in enumerator {
        if Task.isCancelled { throw CancellationError() }
        do {
          let v = try url.resourceValues(forKeys: resourceKeys)
          var info = stat()
          if localOnly {
            if lstat(url.path, &info) != 0 || info.st_dev != device
              || info.st_flags & UInt32(SF_DATALESS) != 0 || url.isSync
              || (skipDependencies && url.name == "node_modules") {
              if v.isDirectory == true && v.isSymbolicLink != true { enumerator.skipDescendants() }
              result.skipped += 1
              continue
            }
          }
          if url.pathExtension.lowercased() == "floppykit" || v.isAliasFile == true
            || v.isSymbolicLink == true
            || v.isPackage == true || (localOnly && v.isUbiquitousItem == true)
            || (v.isUbiquitousItem == true && v.ubiquitousItemDownloadingStatus == .notDownloaded)
          {
            if v.isDirectory == true && v.isSymbolicLink != true { enumerator.skipDescendants() }
            result.skipped += 1
            continue
          }
          if !excludedFolders.isEmpty && exclusions.matches(url.standardizedFileURL.path) {
            if v.isDirectory == true { enumerator.skipDescendants() }
            result.skipped += 1
            continue
          }
          if v.isDirectory == true {
            if url.child(Vault.header).exists
              || ["MobileSync", "Mail", "Messages", "Containers", "Group Containers"].contains(
                url.name)
            {
              if v.isDirectory == true && v.isSymbolicLink != true { enumerator.skipDescendants() }
              result.skipped += 1
            }
            continue
          }
          guard v.isRegularFile == true, seen.insert(url).inserted else { continue }
          let relative = url.pathComponents.suffix(enumerator.level).joined(separator: "/")
          let item = try Item(url, relative: inside ? relative : root.name + "/" + relative,
                              metadata: localOnly ? info : nil, classifier: &classifier)
          result.files.append(item)
          batch.append(item)
        } catch {
          // An unreadable directory must never bypass the subtree exclusions.
          enumerator.skipDescendants()
          result.skipped += 1
        }
        if batch.count >= 128 {
          try progress(batch)
          batch.removeAll(keepingCapacity: true)
        }
      }
    }
    try progress(batch)
    return result
  }
  public static func duplicates(_ files: [Item], skipUnavailable: Bool = false, progress: ProgressHandler = { _, _ in }) throws
    -> [URL: Int]
  {
    var groups = [URL: Int]()
    var index = 0
    var seen = Set<String>()
    var total: Int64 = 0
    let unique = files.filter { !$0.linked && $0.size > 0 && seen.insert($0.stamp.key).inserted }
    for candidates in Dictionary(grouping: unique, by: { $0.size }).values
    where candidates.count > 1 {
      var hashes = [String: [Item]]()
      for f in candidates {
        try Task.checkCancellation()
        guard f.stamp.matches(f.url) else { continue }
        let h: String
        do { h = try digest(f.url) { n, _ in try progress(total + n, "Comparing") } }
        catch is CancellationError { throw CancellationError() }
        catch { if skipUnavailable { continue }; throw error }
        total += f.size
        if f.stamp.matches(f.url) { hashes[h, default: []].append(f) }
      }
      for set in hashes.values where set.count > 1 {
        let keeper = set[0]
        index += 1
        for file in set.dropFirst()
        where fm.contentsEqual(atPath: keeper.url.path, andPath: file.url.path)
          && keeper.stamp.matches(keeper.url) && file.stamp.matches(file.url)
        {
          groups[keeper.url] = index
          groups[file.url] = index
        }
      }
    }
    return groups
  }
}
public func relocate(
  _ item: Item, to url: URL, kind: String = "Organize", progress: ProgressHandler = { _, _ in }
) throws -> Receipt {
  try check(!url.parent.inVault, "Choose a folder outside the vault.")
  let source = item.url
  let h = try digest(source, progress: progress)
  try check(
    item.stamp.matches(source) && !item.linked, "File changed or linked. Rescan before moving.")
  let dest = url.vacant()
  try publish(source, dest)
  return Receipt(
    source: source, target: dest, before: item.stamp, after: try Stamp(dest), hash: h, kind: kind)
}

// The app and the stdio helper consult the same persisted folder exclusions.
public struct ScanOptions: Codable, Identifiable {
  public var id = UUID()
  public var compareLocal: Bool
  public var minimumMB: Int?
  public var excluded: Set<String>
  public init(compareLocal: Bool = false, minimumMB: Int? = nil, excluded: Set<String> = []) {
    self.compareLocal = compareLocal
    self.minimumMB = minimumMB
    self.excluded = excluded
  }
  public var minimumBytes: Int64 { Int64(min(100, max(0, minimumMB ?? 0))) * 1_000_000 }
  public func excludes(_ url: URL) -> Bool {
    ScanExclusions(excluded).covers(url.standardizedFileURL.path)
  }
}
