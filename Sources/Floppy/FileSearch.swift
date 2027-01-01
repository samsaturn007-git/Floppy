import Core
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct SearchHit: Identifiable {
  let file: Item?
  let remote: DriveFile?
  let name: String, source: String, kind: String, text: String, size: Int64, date: Date?
  var id: String { remote?.id ?? file?.url.path ?? "Sample/" + name }

  init(sample name: String, source: String, text: String, date: Date, size: Int64) {
    file = nil
    remote = nil
    self.name = name
    self.source = source
    self.text = text
    self.date = date
    self.size = size
    kind = Self.kind(name)
  }

  init(_ file: Item, text: String = "", source: String? = nil) {
    self.file = file
    remote = nil
    name = file.name
    self.source = source ?? Self.origin(file.url)
    kind = Self.kind(name, capture: file.screenCapture)
    self.text = text
    size = file.size
    date = file.stamp.date
  }

  init(_ remote: DriveFile, account: String) {
    file = nil
    self.remote = remote
    name = remote.name
    source = "Cloud · " + account
    kind = Self.kind(remote.name)
    size = remote.size
    date = nil
    text = ""
  }

  static func kind(_ name: String, capture: Bool = false) -> String {
    let ext = (name as NSString).pathExtension.lowercased()
    if ext == "pdf" { return "PDF" }
    if let type = UTType(filenameExtension: ext) {
      if type.conforms(to: .image) { return capture || name.lowercased().hasPrefix("screenshot") ? "Screenshot" : "Image" }
      if type.conforms(to: .movie) { return "Video" }
      if type.conforms(to: .audio) { return "Audio" }
      if type.conforms(to: .text) { return "Text" }
      if type.conforms(to: .archive) { return "Archive" }
    }
    return "Other"
  }

  // Use the first download URL only. Never surface its path, query, referrer or a sender.
  static func origin(_ file: URL) -> String {
    let key = "com.apple.metadata:kMDItemWhereFroms"
    let count = getxattr(file.path, key, nil, 0, 0, XATTR_NOFOLLOW)
    guard (1...32768).contains(count) else { return "Unknown" }
    var data = Data(count: count)
    guard data.withUnsafeMutableBytes({ getxattr(file.path, key, $0.baseAddress, count, 0, XATTR_NOFOLLOW) }) == count,
          let fields = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String],
          let first = fields.first, let url = URL(string: first),
          ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
          let host = url.host?.lowercased(), !host.isEmpty else { return "Unknown" }
    for (domain, name) in [("whatsapp.com", "WhatsApp"), ("whatsapp.net", "WhatsApp"),
      ("mail.google.com", "Gmail"), ("drive.google.com", "Google Drive"), ("dropbox.com", "Dropbox")] {
      if host == domain || host.hasSuffix("." + domain) { return name }
    }
    return host
  }
}

/// Inferred filters are ordinary editable state. A literal search never interprets a token.
struct SearchFilters: Equatable {
  var words = "", kind = "", source = ""
  var from: Date?, through: Date?
  var minimum = "", maximum = ""
  static let kinds = ["PDF", "Screenshot", "Image", "Video", "Audio", "Archive", "Text", "Other"]

  static func parse(_ query: String, now: Date = Date(), calendar: Calendar = .current) -> Self {
    var result = Self()
    var tokens = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
    func take(_ phrases: [String]) -> Bool {
      for phrase in phrases {
        let group = phrase.components(separatedBy: " ")
        if let i = tokens.indices.first(where: { tokens[$0...].starts(with: group) }) {
          tokens.removeSubrange(i..<(i + group.count))
          return true
        }
      }
      return false
    }
    let today = calendar.startOfDay(for: now)
    if take(["last week", "pichle hafte", "pichhle hafte", "pichle week", "pichhli week", "pichhle week", "pichle saptah"]),
       let thisWeek = calendar.dateInterval(of: .weekOfYear, for: now)?.start {
      result.from = calendar.date(byAdding: .day, value: -7, to: thisWeek)
      result.through = calendar.date(byAdding: .day, value: -1, to: thisWeek)
    } else if take(["yesterday", "kal"]) {
      result.from = calendar.date(byAdding: .day, value: -1, to: today)
      result.through = result.from
    } else if take(["today", "aaj"]) {
      result.from = today
      result.through = today
    } else if take(["last 7 days", "pichle 7 din"]) {
      result.from = calendar.date(byAdding: .day, value: -6, to: today)
      result.through = today
    }
    for name in ["WhatsApp", "Gmail", "Google Drive", "Dropbox", "Unknown"] where take([name.lowercased()]) {
      result.source = name
      break
    }
    for kind in kinds {
      let simple = kind.lowercased()
      if take([simple, simple + "s"] + (kind == "Image" ? ["photos", "photo"] : [])) {
        result.kind = kind
        break
      }
    }
    if !result.source.isEmpty || result.from != nil || !result.kind.isEmpty {
      tokens.removeAll { ["ka", "ki", "ke", "se", "wale", "wali", "mein", "from", "dikhao", "bheje", "hue"].contains($0) }
    }
    tokens.removeAll { word in
      guard let op = word.first, op == ">" || op == "<" else { return false }
      var n = String(word.dropFirst())
      if n.hasSuffix("mb") { n.removeLast(2) }
      guard let value = Double(n), value.isFinite, value >= 0 else { return false }
      if op == ">" { result.minimum = n } else { result.maximum = n }
      return true
    }
    result.words = tokens.joined(separator: " ")
    return result
  }

  var valid: Bool {
    [minimum, maximum].allSatisfy { $0.isEmpty || (Double($0).map { $0.isFinite && $0 >= 0 } ?? false) }
      && (Double(minimum) ?? -1) < (Double(maximum) ?? .infinity)
      && (from ?? .distantPast) <= (through ?? .distantFuture)
  }
  func matches(_ hit: SearchHit, calendar: Calendar = .current) -> Bool {
    guard valid, source.isEmpty || hit.source == source,
          kind.isEmpty || kind == hit.kind || (kind == "Image" && hit.kind == "Screenshot") else { return false }
    if let min = Double(minimum), Double(hit.size) <= min * 1e6 { return false }
    if let max = Double(maximum), Double(hit.size) >= max * 1e6 { return false }
    if let from, hit.date == nil || hit.date! < calendar.startOfDay(for: from) { return false }
    if let through, hit.date == nil || calendar.compare(hit.date!, to: through, toGranularity: .day) == .orderedDescending { return false }
    let searchable = hit.name + " " + (hit.remote?.relative ?? "") + " " + hit.text
    return words.split(whereSeparator: \.isWhitespace).allSatisfy { searchable.localizedCaseInsensitiveContains(String($0)) }
  }
}

struct SearchLibrary {
  var hits = [SearchHit]()
  var skipped = 0, read = 0, unreadable = 0
  static func load(_ folder: URL, contents: Bool, excluded: Set<String>,
                   meter: ScanMeter? = nil, checked: (Int, Int) -> Void = { _, _ in },
                   progress: (Int) -> Void = { _ in }) throws -> Self {
    try LocalSelection.checkURL(folder, excluded: excluded, directory: true)
    let location = try Location(folder)
    let scan = try Scan.run([location.url], inside: true, localOnly: true, excludedFolders: excluded,
                            skipDependencies: true, meter: meter)
    var library = Self()
    library.skipped = scan.skipped
    let sorted = scan.files.sorted { $0.stamp.date > $1.stamp.date }
    let protected = ScanExclusions(excluded)
    var last = Date.distantPast
    for (index, file) in sorted.enumerated() {
      if Date().timeIntervalSince(last) > 0.2 { checked(index, sorted.count); last = Date() }
      try Task.checkCancellation()
      guard !file.linked, !protectedCleanupName(file.url), FolderJob.stableType(file.url),
            !protected.covers(file.url.path) else { library.skipped += 1; continue }
      var text = ""
      if contents && Excerpts.supports(file.url) {
        do {
          try check(library.read + library.unreadable < 200 && location.connected, "Text limit reached.")
          try LocalSelection.validate(file, excluded: excluded)
          text = try autoreleasepool { try excerpt(file) }
          try check(file.stamp.matches(file.url) && !text.isEmpty, "No text available.")
          library.read += 1
          progress(library.read)
        } catch is CancellationError { throw CancellationError() }
        catch { library.unreadable += 1; text = "" }
      }
      if file.stamp.matches(file.url) { library.hits.append(SearchHit(file, text: text)) }
    }
    try Task.checkCancellation()
    try check(location.connected, "Folder changed. Choose it again.")
    return library
  }
  static func excerpt(_ file: Item) throws -> String {
    try check(file.size > 0 && file.size <= 32 * 1024 * 1024, "Text extraction limit.")
    switch file.url.pathExtension.lowercased() {
    case "txt", "md", "csv":
      let handle = try readHandle(file.url)
      defer { try? handle.close() }
      let bytes = try handle.read(upToCount: 65536) ?? Data()
      guard !bytes.contains(0) else { return "" }
      return String(decoding: bytes, as: UTF8.self)
    case "pdf":
      let handle = try readHandle(file.url)
      defer { try? handle.close() }
      try check(try handle.read(upToCount: 5) == Data("%PDF-".utf8), "Unsupported PDF.")
    default:
      guard let source = CGImageSourceCreateWithURL(file.url as CFURL, nil),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let w = properties[kCGImagePropertyPixelWidth] as? Int,
            let h = properties[kCGImagePropertyPixelHeight] as? Int,
            h > 0, w > 0, w <= 48_000_000 / h else { throw Problem("Unsupported image.") }
    }
    return try Excerpts.read(file.url, limit: 16384)
  }
}
