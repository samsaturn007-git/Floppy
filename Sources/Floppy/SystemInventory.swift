import Core
import AppKit

enum BrowserScope {
  static let profiles = [
    "com.google.chrome": "Google/Chrome", "com.google.chrome.beta": "Google/Chrome Beta",
    "com.microsoft.edgemac": "Microsoft Edge", "org.mozilla.firefox": "Firefox/Profiles",
    "com.brave.browser": "BraveSoftware/Brave-Browser", "com.vivaldi.vivaldi": "Vivaldi",
    "org.chromium.chromium": "Chromium", "com.google.chrome.canary": "Google/Chrome Canary"
  ]
  static func check(_ bundle: String, home: URL) throws {
    guard let relative = profiles[bundle.lowercased()] else { return }
    let root = try home.safeChild("Library/Application Support/" + relative)
    _ = try Stamp(root, directory: true)
    let firefox = bundle.lowercased() == "org.mozilla.firefox"
    let dirs = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [])
    let markers = ["SingletonLock", "SingletonCookie", "SingletonSocket", ".parentlock", "parent.lock", "lock",
                   "History-journal", "History-wal", "Cookies-wal", "Network/Cookies-wal", "places.sqlite-wal",
                   "cookies.sqlite-wal", "Current Session", "Current Tabs"]
    for dir in [root] + dirs.filter({ firefox || $0.name == "Default" || $0.name.hasPrefix("Profile ") }) {
      _ = try Stamp(dir, directory: true)
      try checkClean(dir, markers)
      let preferences = dir.child("Preferences")
      if !firefox && dir != root {
        let data = try LocalReview.read(preferences, limit: 8_388_608)
        let prefs = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let profile = prefs?["profile"] as? [String: Any]
        try Core.check(profile?["exit_type"] as? String == "Normal" && profile?["exited_cleanly"] as? Bool != false,
                       "Browser profile has an unclean or unknown exit. Reopen and quit normally.")
      }
    }
  }
  private static func checkClean(_ dir: URL, _ markers: [String]) throws {
    for marker in markers {
      var info = stat()
      try Core.check(lstat(dir.child(marker).path, &info) != 0 && errno == ENOENT,
                     "Open or unsaved browser session. Quit normally and refresh.")
    }
  }
}

enum LocalReview {
  static func validate(_ url: URL, excluded: [URL]) throws {
    let path = url.standardizedFileURL
    var info = stat()
    try check(url.isFileURL && path.path == path.resolvingSymlinksInPath().path &&
      !path.isSync && !ScanExclusions.overlaps(path, excluded) && !path.inVault &&
      lstat(path.path, &info) == 0 && info.st_flags & UInt32(SF_DATALESS) == 0 &&
      [S_IFREG, S_IFDIR].contains(info.st_mode & S_IFMT), "Missing, linked, online-only or protected location. Keep it.")
    let values = try path.resourceValues(forKeys: [.volumeIsLocalKey, .isUbiquitousItemKey, .isAliasFileKey])
    try check(values.volumeIsLocal == true && values.isUbiquitousItem != true && values.isAliasFile != true,
              "Choose a local file or folder outside managed storage.")
  }

  static func read(_ file: URL, limit: Int, excluded: [URL] = []) throws -> Data {
    try validate(file, excluded: excluded)
    let stamp = try Stamp(file)
    var info = stat()
    try check(lstat(file.path, &info) == 0 && info.st_uid == getuid() && info.st_nlink == 1 &&
              (1...Int64(limit)).contains(stamp.size) && !protectedCleanupName(file, includePersonal: false),
              "Select a single local text file within the size limit.")
    let input = try readHandle(file)
    defer { try? input.close() }
    guard let data = try input.read(upToCount: limit + 1), data.count == stamp.size, stamp.matches(file)
    else { throw Problem("The selected file changed. Review again.") }
    return data
  }

  static func save(_ text: String, folder: URL, name: String, excluded: [URL]) throws -> URL {
    try validate(folder, excluded: excluded)
    let target = folder.child(name).vacant()
    let tmp = folder.child(".floppy-report-" + UUID().uuidString)
    let output = try createHandle(tmp)
    defer { try? output.close(); try? fm.removeItem(at: tmp) }
    try output.write(contentsOf: Data(text.utf8))
    try output.synchronize()
    try output.close()
    try publish(tmp, target)
    return target
  }
}

struct HistoryAudit {
  let sanitized: String
  let warnings: Int
  static func audit(_ file: URL, consent: Bool, excluded: [URL]) throws -> Self {
    try check(consent && ["jsonl", "json", "txt", "log", "md"].contains(file.pathExtension.lowercased()),
              "Choose a conversation text file and approve a local audit.")
    let data = try LocalReview.read(file, limit: 4_194_304, excluded: excluded)
    guard let input = String(data: data, encoding: .utf8), !input.contains("\0") else {
      throw Problem("This audit supports UTF-8 text only.")
    }
    // Never interpolate any user-provided content. Even a missed secret,
    // a multi-line key or a private prompt stays out of the export.
    let patterns = [
      ("possible credential", #"(?i)password|passwd|bearer|api[_ -]?key|token|secret|private key|sk-[a-z0-9_-]{8}|gh[pousr]_|AKIA[A-Z0-9]{16}"#),
      ("possible email", #"[^@\s]{1,128}@[^@\s]{1,128}"#),
      ("local path", #"/Users/|/home/"#),
      ("long identifier", #"[a-zA-Z0-9_/-]{32}"#)
    ]
    let lines = input.split(whereSeparator: \.isNewline)
    try check(lines.count <= 50000, "Choose a shorter history with up to 50,000 lines.")
    var warnings = 0
    var result = "Local history review · all message text withheld\n"
    for (i, line) in lines.enumerated() {
      try Task.checkCancellation()
      let text = String(line)
      let reasons = patterns.compactMap { text.range(of: $0.1, options: .regularExpression) == nil ? nil : $0.0 }
      if !reasons.isEmpty { warnings += 1 }
      result += "Entry \(i + 1) · [masked]" + (reasons.isEmpty ? "" : " · " + reasons.joined(separator: ", ")) + "\n"
    }
    return Self(sanitized: result, warnings: warnings)
  }
  func export(_ folder: URL, reviewed: Bool, excluded: [URL]) throws -> URL {
    try check(reviewed, "Review the masked copy first.")
    return try LocalReview.save(sanitized, folder: folder, name: "Masked history.txt", excluded: excluded)
  }
}

struct SystemLocation: Identifiable {
  enum Group: String, CaseIterable {
    case developer = "Developer", ai = "AI & models", browser = "Profiles", library = "Library", apps = "App data"
  }
  let group: Group
  let owner, relative, reason: String
  var id: String { relative }
  static let known: [Self] = [
    .init(group: .ai, owner: "Ollama models", relative: ".ollama/models", reason: "Weights may be needed offline. Keep them until you can download or restore each model."),
    .init(group: .ai, owner: "LM Studio models", relative: ".lmstudio/models", reason: "Offline model weights. A replacement can require another large download."),
    .init(group: .ai, owner: "Hugging Face", relative: ".cache/huggingface/hub", reason: "Shared model snapshots may be the only offline copy. Review in the owning tool."),
    .init(group: .developer, owner: "Codex worktrees", relative: ".codex/worktrees", reason: "Worktrees may contain uncommitted source. Inspect them in Git."),
    .init(group: .developer, owner: "Swift toolchains", relative: "Library/Developer/Toolchains", reason: "Projects can depend on specific compilers. Select an alternative in Xcode before changing versions."),
    .init(group: .ai, owner: "Codex CLI", relative: ".codex/sessions", reason: "Private conversations and tool results. Audit a chosen text file separately."),
    .init(group: .ai, owner: "Codex history", relative: ".codex/history.jsonl", reason: "Private command history. Clear only through your own review."),
    .init(group: .ai, owner: "Claude Code", relative: ".claude/projects", reason: "Local conversations may contain work and credentials. Keep private."),
    .init(group: .ai, owner: "Gemini CLI", relative: ".gemini/tmp", reason: "Sessions and project state may contain private prompts."),
    .init(group: .ai, owner: "Ollama CLI", relative: ".ollama/history", reason: "Prompt history is personal data. No automatic cleanup."),
    .init(group: .developer, owner: "Docker Desktop", relative: "Library/Containers/com.docker.docker", reason: "Backing disk contains volumes and live data. Never remove it. Inspect Docker objects separately."),
    .init(group: .developer, owner: "Xcode simulator", relative: "Library/Developer/CoreSimulator/Devices", reason: "May contain application state. Use Xcode to manage simulators."),
    .init(group: .developer, owner: "Xcode builds", relative: "Library/Developer/Xcode/DerivedData", reason: "Build products and package checkouts can coexist. Inspect in Xcode."),
    .init(group: .developer, owner: "Xcode archives", relative: "Library/Developer/Xcode/Archives", reason: "Distribution builds and symbols can be irreplaceable."),
    .init(group: .developer, owner: "Android SDK", relative: "Library/Android/sdk", reason: "Shared runtimes and SDKs. Manage versions in Android Studio."),
    .init(group: .developer, owner: "Visual Studio Code", relative: "Library/Application Support/Code/User", reason: "Editor preferences, history and workspace state can be unique."),
    .init(group: .developer, owner: "JetBrains", relative: "Library/Caches/JetBrains", reason: "Shared IDE indexes and local history. Use the IDE’s repair controls."),
    .init(group: .developer, owner: "Gradle", relative: ".gradle/caches", reason: "Shared dependencies. Builds may fail offline. No rebuild recommendation."),
    .init(group: .developer, owner: "pnpm", relative: "Library/pnpm/store", reason: "Shared dependencies can serve multiple projects. Manage in pnpm."),
    .init(group: .library, owner: "Device backups", relative: "Library/Application Support/MobileSync/Backup", reason: "Unverified backup. Check a recent restore before managing in Finder."),
    .init(group: .library, owner: "Mail downloads", relative: "Library/Containers/com.apple.mail/Data/Library/Mail Downloads", reason: "Attachments may include unsent edits. Review each in Mail."),
    .init(group: .library, owner: "Mail", relative: "Library/Mail", reason: "Drafts, outbox and attachments may exist only here. Use Mail."),
    .init(group: .library, owner: "App logs", relative: "Library/Logs", reason: "Diagnostic records can contain private data. Review with the owning app."),
    .init(group: .library, owner: "Temporary files", relative: "Library/Caches/TemporaryItems", reason: "Temporary work may still be open. Quit the owner first."),
    .init(group: .library, owner: "Offline media", relative: "Music/Music/Media", reason: "Downloads and originals can coexist. Use Music to remove individual downloads."),
    .init(group: .library, owner: "Photos", relative: "Pictures/Photos Library.photoslibrary", reason: "Managed library. Check originals and sync status in Photos.")
  ] + CacheTool.allCases.map {
    .init(group: .developer, owner: $0.title, relative: $0.rawValue,
          reason: $0 == .go ? "Compiled output. Rebuild with Go. Only verified archives qualify for scheduling."
            : "Shared downloads or dependencies. Removing them can interrupt offline builds. Manual cache review only.")
  }
}

struct SystemFinding: Identifiable {
  let id: URL
  let owner, evidence, reason: String
  let size: Int64?
  let date: Date?

  static func measure(_ url: URL, owner: String, evidence: String, reason: String, excluded: [URL]) throws -> Self {
    try LocalReview.validate(url, excluded: excluded)
    let stamp = (try? Stamp(url)) ?? (try? Stamp(url, directory: true))
    let size = try AppInventory.allocated(url)
    return Self(id: url, owner: owner, evidence: evidence, reason: reason, size: size, date: stamp?.date)
  }

  static func explain(_ url: URL, home: URL, excluded: [URL], running: Set<String>?) throws -> Self {
    try LocalReview.validate(url, excluded: excluded)
    let components = url.pathComponents
    var owner = "Unknown owner", evidence = "A name alone cannot establish ownership."
    var reason = "Keep this item. Recovery and replacement cost are unknown."
    if let known = SystemLocation.known.first(where: { components.starts(with: home.child($0.relative).pathComponents) }) {
      owner = known.owner
      evidence = "Likely · matches ~/" + known.relative
      reason = known.reason
    } else if !components.contains("node_modules"), url.child("package.json").exists,
              (try? Stamp(url.child("node_modules"), directory: true)) != nil {
      let install = try explain(url.child("node_modules"), home: home, excluded: excluded, running: running)
      owner = "npm project"
      evidence = install.evidence
      reason = "Keep project sources. " + install.reason
    } else if let index = components.firstIndex(of: "node_modules") {
      let modules = URL(fileURLWithPath: NSString.path(withComponents: Array(components.prefix(index + 1))), isDirectory: true)
      owner = "npm installation"
      evidence = "Possible · dependency path"
      do {
        guard let running else { throw Problem("Can’t verify running build tools.") }
        try check(!ProjectCleanup.active(running), "Active build or package tool. Quit first.")
        _ = try ProjectCleanup.inspect(modules, home: home, excluded: excluded, now: Date())
        evidence = "Clean Git root, tracked npm lockfile and matching package versions. Idle 30 days."
        reason = "Review the whole installation in Developer → Advanced. npm ci can download and run scripts. Put Back preserves local changes."
      } catch { reason = "Keep this installation. " + error.localizedDescription }
    } else if components.contains(".git") || url.child(".git").exists {
      owner = "Git worktree"
      evidence = "Repository metadata found"
      reason = "Keep source and local changes. Inspect status and linked worktrees in Git."
      if url.child(".git").exists {
        do {
          let changes = try SystemCommand.run(.git, ["-C", url.path, "status", "--porcelain=v1", "-z", "--untracked-files=normal"])
          if !changes.isEmpty { reason = "Uncommitted changes or untracked files. Keep this worktree." }
        } catch { reason = "Git status unavailable. Keep this worktree and inspect it in Git." }
      }
    } else if ["gguf", "safetensors", "mlmodel", "mlpackage"].contains(url.pathExtension.lowercased()) {
      owner = "Possible local model"
      evidence = "Model file extension. Owner unverified."
      reason = "Keep for offline use. A matching replacement may be unavailable."
    } else if let name = components.last(where: { $0.hasSuffix(".app") }) {
      owner = name
      evidence = "Application bundle path"
      reason = "Use Applications to verify the bundle, archive it or review removal. Individual edits can invalidate the signature."
    }
    return try measure(url, owner: owner, evidence: evidence, reason: reason, excluded: excluded)
  }
}
