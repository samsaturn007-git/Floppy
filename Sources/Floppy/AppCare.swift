import AppKit
import Core
import ServiceManagement

enum AppCare {
  static func vendor(_ id: String) -> String {
    id.lowercased().split(separator: ".").prefix(2).joined(separator: ".")
  }
  static func sibling(_ app: Installed, in inventory: [Installed]) -> Installed? {
    let team = inventory.first { $0.id.path == app.id.path }?.teamID ?? app.teamID
    return inventory.first {
      $0.id.path != app.id.path && (vendor($0.bundle) == vendor(app.bundle) || (team != nil && $0.teamID == team))
    }
  }
  static func service(_ app: Installed, library: URL) -> Bool {
    let managed = ["Contents/Library/SystemExtensions", "Contents/Library/LaunchDaemons",
                   "Contents/Library/LaunchAgents", "Contents/Library/LoginItems",
                   "Contents/Library/LaunchServices", "Contents/Frameworks/LaunchServices"]
    return managed.contains { app.id.child($0).exists } ||
      AppRemoval.agent(app, library: library) != nil ||
      library.child("LaunchAgents/" + app.bundle + ".plist").exists ||
      ["/Library/LaunchAgents/", "/Library/LaunchDaemons/", "/Library/PrivilegedHelperTools/"].contains {
        URL(fileURLWithPath: $0 + app.bundle + ($0.contains("Tools") ? "" : ".plist")).exists
      }
  }
  static func helpers(_ app: Installed) -> [String] {
    NSWorkspace.shared.runningApplications.compactMap { process in
      guard let executable = process.executableURL,
        executable.path.hasPrefix(app.id.path + "/") ||
        process.bundleIdentifier?.lowercased().hasPrefix(app.bundle.lowercased() + ".") == true
      else { return nil }
      return process.localizedName ?? executable.name
    }
  }
  static func channel(_ app: Installed) -> String {
    if app.id.child("Contents/_MASReceipt/receipt").exists { return "App Store" }
    if app.id.resolvingSymlinksInPath().pathComponents.contains("Caskroom") { return "Homebrew cask" }
    return "Vendor or package manager"
  }
  static func blocked(_ app: Installed, part: RemovalPart, inventory: [Installed], library: URL,
                      excluded: [URL], reset: Bool) -> String? {
    if ScanExclusions.overlaps(part.id, excluded) || protectedCleanupName(part.id) {
      return "Protected or excluded location."
    }
    if service(app, library: library) || part.label == "LaunchAgents" {
      return "Login item or service detected. Use the vendor’s uninstaller."
    }
    if part.isBundle { return reset ? "Reset keeps the application." : nil }
    if let other = sibling(app, in: inventory) {
      return "\(other.name) may share this vendor’s data. Keep it."
    }
    if part.byName { return "Name-only match. Ownership unverified." }
    if part.size == nil { return "Incomplete measurement. Inspect in Finder." }
    if BrowserScope.profiles[app.bundle.lowercased()] != nil {
      return "Use the browser to manage logins, offline data and profiles."
    }
    if reset && !["Preferences", "ByHost", "Caches", "Saved Application State"].contains(part.label) {
      return "Keep work, sign-ins and containers during reset."
    }
    return nil
  }

  static func validate(_ app: Installed, parts: [RemovalPart], folders: [URL], library: URL,
                       excluded: [URL], reset: Bool) throws {
    let apps = try AppInventory.discover(in: folders, library: library)
    try check(!parts.isEmpty && parts.filter(\.isBundle).count == (reset ? 0 : 1),
              "Review the operation and application again.")
    let current = try AppRemoval.review(app, library: library)
    for part in parts {
      guard let fresh = current.first(where: { $0.id.path == part.id.path }),
        fresh.stamp == part.stamp, fresh.label == part.label, fresh.isBundle == part.isBundle,
        fresh.byName == part.byName, fresh.size == part.size else {
        throw Problem("Application data changed. Refresh the review.")
      }
      if let reason = blocked(app, part: fresh, inventory: apps, library: library, excluded: excluded, reset: reset) {
        throw Problem(reason)
      }
    }
    try AppRemoval.authorize(app, parts: parts, folders: folders, library: library)
  }

  static func leftovers(home: URL, excluded: [URL], inventory: [Installed]) throws -> [SystemFinding] {
    let installed = Set(inventory.map { $0.bundle.lowercased() })
    var result = [SystemFinding]()
    for folder in ["Group Containers", "LaunchAgents", "Caches", "Preferences", "Application Support", "Containers"] {
      guard let root = try? home.safeChild("Library/" + folder),
            (try? LocalReview.validate(root, excluded: excluded)) != nil,
            let paths = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [], options: [.skipsHiddenFiles])
      else { continue }
      for url in paths {
        try Task.checkCancellation()
        let key = url.pathExtension == "plist" ? url.deletingPathExtension().name : url.name
        let shared = folder == "Group Containers", login = folder == "LaunchAgents"
        guard shared || login || (AppRemoval.validID(key) && !installed.contains(key.lowercased())) else { continue }
        let related = inventory.first { vendor($0.bundle) == vendor(key) }
        let reason = shared ? "Shared container. Removing it can affect several apps."
          : login ? "A launch agent may still be in use. Manage in Login Items or use the vendor."
          : related.map { "\($0.name) may still use this vendor’s data. Keep it." }
            ?? "No exact bundle ID in the scanned Applications folders. An external, renamed or hidden app may still need this."
        if let item = try? SystemFinding.measure(url, owner: shared ? "Shared container" : login ? "Login agent" : "Possible leftover",
          evidence: key, reason: reason, excluded: excluded) { result.append(item) }
      }
    }
    return result.sorted { ($0.size ?? 0) > ($1.size ?? 0) }
  }
}

extension SystemFinding {
  static func inventory(_ group: SystemLocation.Group, home: URL, excluded: [URL]) throws -> [Self] {
    if group == .apps {
      let apps = try AppInventory.discover(in: AppInventory.folders, library: home.child("Library"))
      return try AppCare.leftovers(home: home, excluded: excluded, inventory: apps)
    }
    var rows = [Self]()
    func add(_ url: URL, _ owner: String, _ evidence: String, _ reason: String) {
      guard !ScanExclusions.overlaps(url, excluded), url.exists else { return }
      let item = try? measure(url, owner: owner, evidence: evidence, reason: reason, excluded: excluded)
      rows.append(item ?? .init(id: url, owner: owner, evidence: evidence,
        reason: "Measurement unavailable. Keep this protected or inaccessible location.", size: nil, date: nil))
    }
    for item in SystemLocation.known where item.group == group {
      try Task.checkCancellation()
      if let url = try? home.safeChild(item.relative) {
        add(url, item.owner, "Known path · ~/" + item.relative, item.reason)
      }
    }
    if group == .library && home.path == fm.homeDirectoryForCurrentUser.path {
      add(fm.temporaryDirectory.resolvingSymlinksInPath(), "Temporary files", "Current user’s temporary directory",
          "Open applications can use these files. Never clear the entire directory.")
    }
    if group == .browser {
      for (bundle, relative) in BrowserScope.profiles {
        guard let root = try? home.safeChild("Library/Application Support/" + relative),
              (try? LocalReview.validate(root, excluded: excluded)) != nil,
              let dirs = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [], options: [.skipsHiddenFiles])
        else { continue }
        let status = (try? BrowserScope.check(bundle, home: home)) == nil ? "Unclean or unknown exit. Keep session data." : "Manage in the browser."
        for profile in dirs where bundle == "org.mozilla.firefox" || profile.name == "Default" || profile.name.hasPrefix("Profile ") {
          try Task.checkCancellation()
          guard (try? Stamp(profile, directory: true)) != nil else { continue }
          for (name, category) in [("History", "History"), ("places.sqlite", "History & bookmarks"),
            ("Cookies", "Cookies"), ("Network/Cookies", "Cookies"), ("cookies.sqlite", "Cookies"),
            ("Login Data", "Logins"), ("logins.json", "Logins"), ("Service Worker", "Offline sites"),
            ("storage", "Offline sites")] {
            if let url = try? profile.safeChild(name) {
              add(url, category + " · " + profile.name, bundle, status + " " + category + " stay outside cleanup.")
            }
          }
        }
      }
      for (path, title) in [("Library/Safari/History.db", "Safari history"), ("Library/Cookies/Cookies.binarycookies", "Safari cookies")] {
        if let url = try? home.safeChild(path) { add(url, title, "Safari", "Review profiles and individual sites in Safari.") }
      }
    }
    return rows.sorted { ($0.size ?? 0) > ($1.size ?? 0) }
  }
}

struct HealthReading: Identifiable {
  let id, value, detail: String
  static func inspect(_ invoke: SystemCommand.Invoke = SystemCommand.run) -> [Self] {
    func read(_ tool: SystemCommand.Tool, _ option: String, _ enabled: String, _ disabled: String) -> String {
      guard let result = try? invoke(tool, [option]).trimmingCharacters(in: .whitespacesAndNewlines) else { return "Unknown" }
      return result == enabled ? "On" : result == disabled ? "Off" : "Unknown"
    }
    return [
      .init(id: "FileVault", value: read(.fileVault, "status", "FileVault is On.", "FileVault is Off."),
            detail: "Protects files on the startup disk when the Mac is locked down."),
      .init(id: "Gatekeeper", value: read(.assessment, "--status", "assessments enabled", "assessments disabled"),
            detail: "App assessment policy. This check can’t detect malware."),
      .init(id: "System Integrity Protection", value: read(.protection, "status",
            "System Integrity Protection status: enabled.", "System Integrity Protection status: disabled."),
            detail: "Custom or unreadable configurations appear as Unknown."),
      .init(id: "Accessibility", value: AXIsProcessTrusted() ? "Allowed" : "Unavailable",
            detail: "Optional. File reviews work without global control."),
      .init(id: "Screen recording", value: CGPreflightScreenCaptureAccess() ? "Allowed" : "Unavailable",
            detail: "Checked without requesting access. No screen content captured."),
      .init(id: "Full Disk Access", value: "Unknown", detail: "Review Files and Folders first. Grant only the access you need.")
    ]
  }
}
