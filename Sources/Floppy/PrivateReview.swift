import AppKit
import Core

enum LocalIntegration {
  /// The arguments are fixed by the caller. Discard diagnostics, including Apple event details.
  static func run(_ process: Process, timeout: TimeInterval, output: Pipe? = nil) throws -> (Int32, Data) {
    process.standardOutput = output ?? FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    process.qualityOfService = .background
    try Task.checkCancellation()
    try process.run()
    let end = ProcessInfo.processInfo.systemUptime + timeout
    while process.isRunning {
      if Task.isCancelled || ProcessInfo.processInfo.systemUptime >= end {
        process.terminate()
        Thread.sleep(forTimeInterval: 0.15)
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        process.waitUntilExit()
        throw Problem("Stopped or timed out. Check the other app before trying again.")
      }
      Thread.sleep(forTimeInterval: 0.05)
    }
    guard process.terminationReason == .exit else { throw Problem("The tool stopped. Result unknown.") }
    return (process.terminationStatus, try output?.fileHandleForReading.read(upToCount: 4096) ?? Data())
  }
}

enum DesktopRequest: CaseIterable {
  case mail, attachments, previous, play, next, track, mute
  var script: String {
    switch self {
    case .mail, .attachments:
      let count = self == .attachments
        ? """
          repeat with a in mail attachments of m
            set n to n + 1
            set total to total + (file size of a)
          end repeat
          """
        : """
          set n to n + 1
          set total to total + (message size of m)
          """
      return """
        with timeout of 12 seconds
          tell application id "com.apple.mail"
            set picked to selection
            if (count of picked) < 1 or (count of picked) > 50 then return "selection"
            set n to 0
            set total to 0
            repeat with m in picked
              \(count)
            end repeat
            return (n as text) & "|" & (total as text)
          end tell
        end timeout
        """
    case .mute: return """
      set wasMuted to output muted of (get volume settings)
      set volume output muted (not wasMuted)
      return output muted of (get volume settings)
      """
    default:
      let action: String
      switch self {
      case .previous: action = "previous track"
      case .next: action = "next track"
      case .track: action = "return (name of current track) & \" — \" & (artist of current track)"
      default: action = "playpause"
      }
      return """
        with timeout of 6 seconds
          tell application id "com.apple.Music"
            \(action)
            return player state as text
          end tell
        end timeout
        """
    }
  }
  func parse(_ result: (Int32, Data)) throws -> String {
    let mail = self == .mail || self == .attachments
    guard result.0 == 0, let value = String(data: result.1, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
          !value.isEmpty else {
      throw Problem(self == .mute ? "Output unavailable. Check Sound settings." :
        "No result. Check the selection and Privacy & Security → Automation for \(mail ? "Mail" : "Music").")
    }
    if mail {
      let parts = value.split(separator: "|", omittingEmptySubsequences: false)
      guard parts.count == 2, let count = Int(parts[0]), count >= 0, let size = Int64(parts[1]), size >= 0 else {
        throw Problem("Select 1–50 messages in Mail. Some sizes may be unavailable.")
      }
      return "\(count) \(self == .mail ? "messages" : "attachments") · about \(bytes(size)) reported by Mail."
    }
    if self == .mute {
      guard ["true", "false"].contains(value) else { throw Problem("Check Sound settings.") }
      return value == "true" ? "Output muted." : "Output unmuted."
    }
    return String(value.prefix(160))
  }
  func perform() throws -> String {
    let mail = self == .mail || self == .attachments
    guard self == .mute || !NSRunningApplication.runningApplications(
      withBundleIdentifier: mail ? "com.apple.mail" : "com.apple.Music").isEmpty else {
      throw Problem(mail ? "Open Mail and select 1–50 messages first." : "Open Music and choose a track first.")
    }
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
    process.arguments = ["-e", script]
    process.standardInput = FileHandle.nullDevice
    guard DesktopSafety.active else { throw Problem("Session unavailable.") }
    return try parse(LocalIntegration.run(process, timeout: 25, output: Pipe()))
  }
}

/// A single opt-in, read-only handoff. There is deliberately no remediation command.
struct PartnerReview {
  enum Outcome: String {
    case completed = "Engine returned no alert. Coverage unknown. This does not establish safety."
    case alert = "Engine flagged this input or exceeded a limit. Leave it closed and review with your security provider."
    case unknown = "Unknown. Check ClamAV and recent official definitions with your security provider."
  }

  static var installed: URL? {
    for prefix in ["/opt/homebrew", "/usr/local"] {
      let tool = URL(fileURLWithPath: prefix + "/bin/clamscan").resolvingSymlinksInPath()
      let base = prefix + "/Cellar/clamav/"
      if tool.path.hasPrefix(base), tool.path.hasSuffix("/bin/clamscan"),
         fm.isExecutableFile(atPath: tool.path), (try? Stamp(tool)) != nil { return tool }
    }
    return nil
  }
  let file: Item
  let tool: URL
  let identity: Stamp
  init(_ url: URL, excluded: Set<String>) throws {
    guard let tool = Self.installed else { throw Problem("Homebrew ClamAV unavailable. No file shared.") }
    self.tool = tool
    identity = try Stamp(tool)
    try LocalSelection.checkURL(url, excluded: excluded)
    file = try Item(url)
    try LocalSelection.validate(file, excluded: excluded)
    try check((1...32 * 1024 * 1024).contains(file.size), "Choose one nonempty local file up to 32 MiB.")
  }

  static let policy = """
    (version 1)
    (allow default)
    (deny network*)
    (deny process-fork)
    (deny process-exec)
    (allow process-exec (literal (param "TOOL")))
    (deny file-read-data)
    (deny file-write*)
    (allow file-read-data (literal "/") (literal (param "TOOL")) (subpath "/System")
      (subpath "/usr/lib") (subpath "/private/etc") (subpath "/private/var/db")
      (subpath (param "CERTS")) (subpath (param "CELLAR")) (subpath (param "DB")) (subpath "/dev"))
    (allow file-read-data file-write* (subpath (param "STAGE")) (literal "/dev/null"))
    """
  func run(excluded: Set<String>, confirmed: Bool) throws -> Outcome {
    try inspect(excluded: excluded, confirmed: confirmed, fixture: nil)
  }
  #if M8_CHECKS
  func test(excluded: Set<String>, database: URL) throws -> Outcome {
    try inspect(excluded: excluded, confirmed: true, fixture: database)
  }
  #endif
  private func inspect(excluded: Set<String>, confirmed: Bool, fixture: URL?) throws -> Outcome {
    try check(confirmed && Self.installed == tool && identity.matches(tool), "Review the engine before proceeding.")
    try LocalSelection.validate(file, excluded: excluded)
    let input = try readHandle(file.url)
    defer { try? input.close() }
    var info = stat()
    try check(fstat(input.fileDescriptor, &info) == 0 && info.st_dev == file.stamp.device
      && info.st_ino == file.stamp.inode && info.st_nlink == 1 && file.stamp.matches(file.url),
      "File changed. Review it again.")
    let stage = fm.temporaryDirectory.resolvingSymlinksInPath().child("Floppy-Review-\(UUID())")
    try fm.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? fm.removeItem(at: stage) }
    // Seatbelt matches the physical /private/var path. Foundation can shorten it to /var.
    func physical(_ url: URL) -> String {
      let path = url.resolvingSymlinksInPath().path
      return path.hasPrefix("/var/") || path.hasPrefix("/tmp/") ? "/private" + path : path
    }
    let cellar = tool.parent.parent.parent.parent
    let database = fixture ?? cellar.parent.child("var/lib/clamav")
    var options = ["--official-db-only=yes", "--fail-if-cvd-older-than=3"]
    #if M8_CHECKS
    if fixture?.pathExtension == "ndb" { options = [] }
    #endif
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
    process.currentDirectoryURL = stage
    process.environment = ["HOME": stage.path, "TMPDIR": stage.path, "LC_ALL": "C"]
    process.arguments = ["-D", "TOOL=" + tool.path, "-D", "CELLAR=" + cellar.path, "-D", "DB=" + physical(database),
      "-D", "CERTS=" + cellar.parent.child("etc/clamav/certs").path,
      "-D", "STAGE=" + physical(stage), "-p", Self.policy, tool.path, "--database=" + database.path,
      "--tempdir=" + stage.path, "--no-summary", "--alert-exceeds-max=yes", "--max-filesize=32M",
      "--max-scansize=64M", "--max-scantime=15000"] + options + ["-"]
    process.standardInput = input
    let status = try LocalIntegration.run(process, timeout: 45).0
    try LocalSelection.validate(file, excluded: excluded)
    guard identity.matches(tool) else { return .unknown }
    switch status {
    case 0: return .completed
    case 1: return .alert
    default: return .unknown
    }
  }
}
