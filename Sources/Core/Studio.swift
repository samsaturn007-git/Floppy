import CoreGraphics
import Darwin
import Foundation

public enum Recipe: String, Codable, CaseIterable {
  case image = "Edit images"
  case collage = "Collage"
  case redact = "Redact"
  case inspect = "Read text & QR"
  case portrait = "Form portrait"
  case signature = "Signature"
  case passport = "Passport photo"
  case sheet = "Print sheet"
  case cards = "ID on A4"
  case pdf = "Create PDF"
  case splitPDF = "Split PDF"
  case pages = "Page images"
  case text = "Extract text"
  case editable = "Editable RTF"
  case unlock = "Unlock PDF"
  case video = "Video"
  case audio = "Audio"
  case frame = "Still frame"
  case gif = "GIF"
  case proxy = "Proxy"
  case qr = "QR code"
  case invoice = "GST invoice"
  public var generates: Bool { [.qr, .invoice].contains(self) }
  public var media: Bool { [.video, .audio, .frame, .gif, .proxy].contains(self) }
  public var document: Bool { [.pdf, .splitPDF, .pages, .text, .editable, .unlock].contains(self) }
  public var example: Bool { [.portrait, .signature, .passport].contains(self) }
  public static let images = Set([
    "jpeg", "jpg", "png", "heic", "heif", "webp", "tif", "tiff", "gif",
  ])
  public static let documents = images.union([
    "pdf", "txt", "md", "csv", "html", "htm", "docx", "xlsx", "pptx",
  ])
  public static let movies = Set(["mp4", "mov", "m4v"])
  public static let sounds = Set(["wav", "m4a", "aif", "aiff", "flac", "mp3"])
  public static func available(_ items: [Item]) -> [Recipe] {
    let types = Set(items.map { $0.url.pathExtension.lowercased() })
    let n = items.count
    guard n > 0 && n <= 20 else { return n == 0 ? [.qr, .invoice] : [] }
    var result = [Recipe]()
    if types.isSubset(of: images) {
      result += [.image, .portrait, .signature, .passport]
      if n == 1 { result += [.redact, .inspect, .sheet] }
      if n == 2 { result.append(.cards) }
      if n > 1 { result.append(.collage) }
    }
    if types.isSubset(of: documents) {
      result += [.pdf, .pages, .text, .editable]
      if types == ["pdf"] {
        result += [.splitPDF]
        if n == 1 { result.append(.unlock) }
      }
    }
    if types.isSubset(of: movies) { result += [.video, .frame, .gif, .proxy] }
    if types.isSubset(of: movies.union(sounds)) { result += [.audio] }
    return result
  }
  public var warning: String {
    if media {
      return
        "Requires local FFmpeg and ffprobe. First video and audio tracks only. HDR, captions, extra tracks and metadata may be lost."
    }
    if document {
      return
        "Rebuilt pages flatten annotations and forms, invalidate signatures and can change layout. Drawings are visual marks. Office and HTML import text only, without macros or network loads. Use installed Office for full layout."
    }
    if self == .redact || self == .inspect {
      return
        "Detection can miss private details. Review every pixel. Only the first frame is used. Export flattens to white sRGB without source metadata."
    }
    if generates {
      return
        "Local example. Verify details and regional requirements before use. Anyone with the code can read its contents. No payment is started."
    }
    return
      "First frame only. Colors convert to sRGB. JPEG and print flatten transparency onto white. Source metadata is removed. Print at actual size."
  }
}

public struct StudioOptions: Codable, Equatable {
  public var recipe: Recipe
  public var format = "JPEG", crop = "Original", background = "Keep"
  public var width = 0, height = 0, rotation = 0, kb = 0, quality = 85, dpi = 300
  public var shadow = false, deskew = false, clean = false
  public var annotation = "", watermark = ""
  public var masks = [CGRect]()
  public var order = "", twoUp = false, a4 = false, number = false, ocr = false, compress = false
  public var password = "", newPassword = "", field = "", value = "", dateMark = false, tick = false
  public var markPage = 1, markX = 10, markY = 80, drawing = [[CGPoint]]()
  public var start = 0.0, end = 0.0, split = 0.0, speed = 1.0
  public var mute = false, remux = false, join = false
  public var qrType = "Link", payload = "", wifiKey = "", recipient = "", amount = ""
  public var seller = "", buyer = "", gstin = "", reference = "", lines = "", interstate = false
  public var includeQR = false, invoiceDate = ""
  public init(_ recipe: Recipe) {
    self.recipe = recipe
    switch recipe {
    case .portrait:
      width = 200
      height = 230
      kb = 50
    case .signature:
      width = 140
      height = 60
      kb = 20
    case .passport, .sheet:
      width = 35
      height = 45
    case .video, .proxy: format = "MP4"
    case .audio: format = "M4A"
    case .image: width = 1600
    case .invoice: invoiceDate = Date.now.formatted(.iso8601.year().month().day())
    default: break
    }
  }
  public var limit: Int64 { Int64(kb) * 1000 }
}

public struct StudioRequest: Codable {
  public let options: StudioOptions, inputs: [String]
}
public struct StudioResult: Codable {
  public struct Output: Codable {
    public let name: String, detail: String, input: Int
    public init(_ name: String, _ detail: String, input: Int = 0) {
      self.name = name
      self.detail = detail
      self.input = input
    }
  }
  public var outputs = [Output](), masks = [CGRect]()
  public var text = "", note = "", failure = ""
  public init() {}
}

private final class StudioFolder {
  let url: URL, key: String
  init(_ destination: URL) throws {
    url = destination.child(".floppy-studio-\(UUID())")
    try fm.createDirectory(
      at: url, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    key = try Stamp(url, directory: true).key
  }
  deinit {
    if (try? Stamp(url, directory: true).key) == key { try? fm.removeItem(at: url) }
  }
}

public struct StudioPlan {
  public static let worker = Bundle.main.executableURL?.parent.child("floppy-studio")
  public static func installed(_ name: String) -> URL? {
    ["/opt/homebrew/bin/", "/usr/local/bin/"].map { URL(fileURLWithPath: $0 + name) }
      .first { fm.isExecutableFile(atPath: $0.path) }
  }
  public let options: StudioOptions, files: [Item], destination: URL, excluded: Set<String>
  public let scratch: Int64
  private let identity: String, parents: [String]
  public init(_ options: StudioOptions, files: [Item], destination: URL, excluded: Set<String> = [])
    throws
  {
    try check(
      Recipe.available(files).contains(options.recipe)
        && Set(files.map(\.stamp.key)).count == files.count,
      "Choose 1–20 distinct compatible local files, or clear the selection to create a QR or invoice."
    )
    self.options = options
    self.files = files
    self.destination = destination
    self.excluded = excluded
    let cap: Int64 = options.recipe.media ? 1_000_000_000 : 64 * 1024 * 1024
    try check(
      files.allSatisfy { $0.size > 0 && $0.size <= cap } && (0...1_000_000).contains(options.kb),
      "Check the size limit. Each input must be nonempty and at most \(bytes(cap)).")
    let total = files.reduce(Int64(0)) { $0 + $1.size }
    try check(total <= 1_000_000_000, "Choose up to 1 GB of source files.")
    scratch =
      total
      + (options.recipe.media ? 1_024_000_000 : options.recipe.generates ? 32_000_000 : 512_000_000)
    parents = try files.map { try Location.fingerprint($0.url.parent) }
    identity = try Location.fingerprint(destination)
    try validate()
  }
  fileprivate func validate() throws {
    try LocalSelection.checkURL(destination, excluded: excluded, directory: true)
    try check(
      try Location.fingerprint(destination) == identity, "The destination changed. Review again.")
    for (i, file) in files.enumerated() {
      try LocalSelection.validate(file, excluded: excluded)
      try check(try Location.fingerprint(file.url.parent) == parents[i], "Input folder changed.")
    }
  }

  /// Plain file data only. The worker sees numbered snapshots and gets secrets via stdin.
  public func prepare(worker: URL? = worker, progress: ProgressHandler = { _, _ in }) throws
    -> StudioReview
  {
    try validate()
    guard let worker, fm.isExecutableFile(atPath: worker.path) else {
      throw Problem("Rebuild Floppy with the local media worker.")
    }
    try check(
      destination.free > scratch, "Not enough local space. Allow \(bytes(scratch)) for staging.")
    let folder = try StudioFolder(destination)
    var inputs = [String]()
    for (i, file) in files.enumerated() {
      let name = "source\(i)." + file.url.pathExtension.lowercased()
      let source = try readHandle(file.url)
      let copy = try createHandle(folder.url.child(name))
      defer {
        try? source.close()
        try? copy.close()
      }
      var size: Int64 = 0
      while size < file.size {
        try progress(size, "Preparing \(i+1) of \(files.count)")
        guard let chunk = try source.read(upToCount: min(block, Int(file.size - size))),
          !chunk.isEmpty
        else { throw Problem("The source changed.") }
        try copy.write(contentsOf: chunk)
        size += Int64(chunk.count)
      }
      try copy.close()
      inputs.append(name)
    }
    try validate()
    let body = try JSONEncoder().encode(StudioRequest(options: options, inputs: inputs))
    try check(body.count < 256_000, "Shorten the text or signature.")
    let task = Process()
    let input = Pipe()
    let output = Pipe()
    // Foundation shortens /private/tmp and /private/var on Darwin. Sandbox rules need kernel paths.
    func physical(_ url: URL) throws -> String {
      guard let p = realpath(url.path, nil) else { throw Problem("Local path unavailable.") }
      defer { free(p) }
      return String(cString: p)
    }
    let stage = try physical(folder.url)
    let executable = try physical(worker)
    // Vision reads the enclosing bundle directory to discover its execution environment.
    // Allow listing that directory only, never the contents of sibling files.
    let bin = (executable as NSString).deletingLastPathComponent
    let app = URL(fileURLWithPath: bin).parent.parent
    let bundle = app.pathExtension == "app" ? try physical(app) : bin
    task.currentDirectoryURL = folder.url
    task.qualityOfService = .background
    task.environment = ["LC_ALL": "en_US.UTF-8", "HOME": stage, "TMPDIR": stage]
    task.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
    let policy = """
      (version 1)
      (allow default)
      (deny network*)
      (deny file-read-data)
      (deny file-write*)
      (allow file-read-data (literal "/") (literal (param "WORKER")) (literal (param "BIN")) (literal (param "BUNDLE")) (subpath "/System") (subpath "/usr")
        (subpath "/bin") (subpath "/Library") (subpath "/opt/homebrew") (subpath "/private/etc")
        (subpath "/private/var/db") (subpath "/dev"))
      (allow file-read-data file-write* (subpath (param "STAGE")) (literal "/dev/null"))
      """
    task.arguments = [
      "-D", "STAGE=" + stage, "-D",
      "WORKER=" + executable, "-D", "BIN=" + bin, "-D", "BUNDLE=" + bundle,
      "-p", policy, worker.path,
    ]
    task.standardInput = input
    task.standardOutput = output
    task.standardError = FileHandle.nullDevice
    try progress(0, "Rendering offline")
    _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
    try task.run()
    let deadline = Date().addingTimeInterval(600)
    DispatchQueue.global(qos: .background).async {
      try? input.fileHandleForWriting.write(contentsOf: body)
      try? input.fileHandleForWriting.close()
    }
    // Drain before waiting, including large recognition results.
    final class Reply: @unchecked Sendable { var data = Data() }
    let buffer = Reply()
    let reader = DispatchGroup()
    reader.enter()
    DispatchQueue.global(qos: .background).async {
      defer { reader.leave() }
      if let data = try? output.fileHandleForReading.readToEnd() { buffer.data = data }
    }
    do {
      while task.isRunning {
        try progress(0, "Rendering offline")
        try check(Date() < deadline, "Conversion timed out.")
        let list = try fm.contentsOfDirectory(at: folder.url, includingPropertiesForKeys: nil)
        let used = list.reduce(Int64(0)) { $0 + ((try? Stamp($1).size) ?? 0) }
        try check(
          used <= scratch && destination.free > 1_000_000,
          "Local scratch limit reached. Try fewer or smaller inputs.")
        Thread.sleep(forTimeInterval: 0.08)
      }
    } catch {
      let pid = task.processIdentifier
      if task.isRunning {
        if getpgid(pid) == pid { killpg(pid, SIGKILL) } else { kill(pid, SIGKILL) }
      }
      task.waitUntilExit()
      throw error
    }
    reader.wait()
    guard task.terminationStatus == 0,
      let result = try? JSONDecoder().decode(StudioResult.self, from: buffer.data)
    else {
      throw Problem(
        "Offline worker stopped. Check the input, installed tools and available disk space.")
    }
    try check(result.failure.isEmpty, result.failure)
    try validate()
    for name in inputs { try fm.removeItem(at: folder.url.child(name)) }
    return try StudioReview(self, folder: folder, result: result, progress: progress)
  }
}

public final class StudioReview {
  public struct Row {
    public let staged: URL, target: URL, detail: String, size: Int64, hash: String
    fileprivate let input: Int, stamp: Stamp
  }
  public let plan: StudioPlan, result: StudioResult, rows: [Row]
  private let folder: StudioFolder
  fileprivate init(
    _ plan: StudioPlan, folder: StudioFolder, result: StudioResult, progress: ProgressHandler
  ) throws {
    self.plan = plan
    self.folder = folder
    self.result = result
    var rows = [Row]()
    try check(result.outputs.count <= 96, "Too many outputs.")
    for (i, item) in result.outputs.enumerated() {
      try progress(0, "Checking exports")
      try check(
        item.input >= 0 && item.input < max(1, plan.files.count)
          && !item.name.contains("/") && !item.name.hasPrefix("."), "Unexpected worker response.")
      let url = try folder.url.safeChild(item.name)
      let stamp = try Stamp(url)
      try check(
        url.parent.standardizedFileURL.path == folder.url.standardizedFileURL.path && stamp.size > 0
          && (plan.options.limit == 0 || stamp.size <= plan.options.limit),
        "Invalid output or size over limit.")
      let name = plan.options.recipe.rawValue
      let stem =
        plan.files.isEmpty || plan.options.recipe == .redact
        ? ""
        : String(
          plan.files[min(item.input, plan.files.count - 1)].url.deletingPathExtension().name.prefix(
            32)) + " - "
      let suffix = result.outputs.count > 1 ? " \(i+1)" : ""
      let target = plan.destination.child(stem + name + suffix + "." + url.pathExtension).vacant()
      try check(!ScanExclusions(plan.excluded).covers(target.path), "Excluded output path.")
      rows.append(
        try Row(
          staged: url, target: target, detail: item.detail, size: stamp.size,
          hash: digest(url, progress: progress), input: item.input, stamp: stamp))
    }
    self.rows = rows
  }
  public func save(_ journal: Journal, approved: Bool, progress: ProgressHandler = { _, _ in })
    throws -> [Receipt]
  {
    try check(
      approved && !rows.isEmpty && plan.options.recipe != .inspect,
      "Review the exported result first.")
    try plan.validate()
    let batch = UUID()
    var receipts = [Receipt]()
    for row in rows {
      try progress(0, "Saving \(receipts.count+1) of \(rows.count)")
      try check(
        try row.stamp.matches(row.staged) && digest(row.staged, progress: progress) == row.hash,
        "The staged export changed. Review again.")
      try plan.validate()
      try check(
        try Stamp(folder.url, directory: true).key == folder.key && !row.target.exists,
        "Name taken or staging changed. Review again.")
      try publish(row.staged, row.target)
      let after = try Stamp(row.target)
      try check(
        try after.key == row.stamp.key && digest(row.target) == row.hash
          && after.matches(row.target),
        "Published file changed. Check the destination.")
      let source = plan.files.isEmpty ? nil : plan.files[row.input]
      var r = Receipt(
        source: source?.url ?? row.target, target: row.target, before: source?.stamp ?? after,
        after: after, hash: row.hash, kind: "Export · " + plan.options.recipe.rawValue)
      r.batch = batch
      if plan.files.count != 1 { r.archiveInputs = plan.files.map(\.url) }
      try journal.save(r)
      receipts.append(r)
    }
    return receipts
  }
}
