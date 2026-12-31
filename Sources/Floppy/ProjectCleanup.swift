import Core
import Foundation

// Project cleanup is opt-in. Read metadata and bounded JSON only. Floppy
// never runs a package manager, an install hook or a project's code.
struct ProjectCleanup: Equatable {
  let tree: MaintenanceEntry.Snapshot
  let modules: MaintenanceEntry.Snapshot
  let manifest: Stamp
  let lockfile: Stamp

  static func worktree(_ project: URL, invoke: SystemCommand.Invoke = SystemCommand.run) throws {
    guard (try? Stamp(project.child(".git"), directory: true)) != nil else {
      throw Problem("No independent Git worktree here. Linked or unverified projects stay in place.")
    }
    let args = ["-C", project.path]
    let root = try invoke(.git, args + ["rev-parse", "--show-toplevel"]).trimmingCharacters(in: .newlines)
    try check(URL(fileURLWithPath: root).standardizedFileURL.path == project.standardizedFileURL.path, "The project and Git boundaries differ.")
    let changes = try invoke(.git, args + ["status", "--porcelain=v1", "-z", "--untracked-files=normal",
                                           "--ignore-submodules=none"])
    try check(changes.isEmpty, "Uncommitted changes or untracked files. Keep this worktree.")
    let tracked = try invoke(.git, args + ["ls-files", "-z", "--", "package.json", "package-lock.json", "node_modules"])
    try check(Set(tracked.split(separator: "\0")) == ["package.json", "package-lock.json"],
              "Track both npm manifests and keep dependencies out of Git.")
  }

  static func inspect(_ folder: URL, home: URL, excluded: [URL], now: Date) throws -> Self {
    // Directory enumeration can return /private/var for a /var home.
    // Normalize only the trusted anchor. Check every project component below it.
    guard let resolved = realpath(home.path, nil) else { throw Problem("Home folder unavailable.") }
    defer { free(resolved) }
    let home = URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
    let project = folder.parent
    let relative = project.pathComponents.dropFirst(home.pathComponents.count)
    let blocked = ["Library", "node_modules", "Applications"]
    try check(folder.name == "node_modules" && project.pathComponents.starts(with: home.pathComponents)
      && !relative.isEmpty && !relative.contains(where: { $0.hasPrefix(".") || blocked.contains($0)
        || $0.lowercased().hasSuffix(".app") || $0.lowercased().hasSuffix(".photoslibrary") })
      && !project.isSync && !project.inVault
      && !ScanExclusions.overlaps(project, excluded),
      "Choose an ordinary local project outside protected folders.")
    _ = try home.safeChild(relative.joined(separator: "/") + "/node_modules")
    let device = try Stamp(home, directory: true).device
    try check(try Stamp(project, directory: true).device == device
      && Stamp(folder, directory: true).device == device, "Project disk changed.")
    let volume = try project.resourceValues(forKeys: [.volumeIsLocalKey, .isUbiquitousItemKey])
    try check(volume.volumeIsLocal == true && volume.isUbiquitousItem != true,
              "Only local projects can be reviewed.")
    for other in ["yarn.lock", "pnpm-lock.yaml", "bun.lock", "bun.lockb", "npm-shrinkwrap.json"] {
      var info = stat()
      try check(lstat(project.child(other).path, &info) != 0 && errno == ENOENT,
                "Ambiguous package manager.")
    }
    try check(project.child("package-lock.json").exists, "Missing npm lockfile. Keep this installation.")
    try worktree(project)
    let (manifest, package) = try metadata(project.child("package.json"))
    let (lockfile, lock) = try metadata(project.child("package-lock.json"))
    guard package["workspaces"] == nil,
      package["packageManager"] == nil || (package["packageManager"] as? String)?.hasPrefix("npm@") == true,
      [2, 3].contains(lock["lockfileVersion"] as? Int ?? 0),
      let packages = lock["packages"] as? [String: Any],
      let root = packages[""] as? [String: Any],
      packages.keys.contains(where: { $0.hasPrefix("node_modules/") })
    else { throw Problem("Check the npm project and lockfile.") }
    for field in ["dependencies", "devDependencies", "optionalDependencies", "peerDependencies"] {
      if package[field] == nil && root[field] == nil { continue }
      guard let deps = package[field] as? [String: String], deps == root[field] as? [String: String]
      else { throw Problem("The npm lockfile is out of date.") }
    }
    // A folder name alone does not establish ownership. Refuse loose files,
    // unexpected packages and linked package roots, including scoped packages.
    var installed = 0
    for item in try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: []) {
      if item.name == ".package-lock.json" { _ = try Stamp(item); continue }
      _ = try Stamp(item, directory: true)
      if item.name == ".bin" { continue }
      let names: [String]
      if item.name.hasPrefix("@") {
        let scoped = try fm.contentsOfDirectory(at: item, includingPropertiesForKeys: [])
        names = try scoped.map { child in
          _ = try Stamp(child, directory: true)
          return item.name + "/" + child.name
        }
      } else { names = [item.name] }
      for name in names {
        try Task.checkCancellation()
        guard let locked = packages["node_modules/" + name] as? [String: Any],
          let version = locked["version"] as? String, !version.isEmpty,
          locked["link"] as? Bool != true,
          let installedPackage = try? metadata(folder.child(name).child("package.json")).1,
          installedPackage["version"] as? String == version, installedPackage["name"] as? String == name else { throw Problem("Unrecognized installed package.") }
        installed += 1
      }
    }
    try check(installed > 0, "No installed npm packages.")
    let tree = try MaintenanceEntry.Snapshot.read(project, home: home, excluded: excluded, npmRoot: folder)
    let modules = try MaintenanceEntry.Snapshot.read(folder, home: home, excluded: excluded, npmRoot: folder)
    try check(modules.size > 0 && now.timeIntervalSince(max(tree.latest, modules.latest)) >= 30 * 86400
      && manifest.matches(project.child("package.json")) && lockfile.matches(project.child("package-lock.json")),
      "The project is empty, active or changed during review.")
    try worktree(project)
    return Self(tree: tree, modules: modules, manifest: manifest, lockfile: lockfile)
  }

  private static func metadata(_ url: URL) throws -> (Stamp, [String: Any]) {
    var info = stat()
    let before = try Stamp(url)
    try check(lstat(url.path, &info) == 0 && info.st_nlink == 1 && info.st_uid == getuid()
      && info.st_flags & UInt32(SF_DATALESS) == 0 && (1...16_777_216).contains(before.size)
      && (try? url.resourceValues(forKeys: [.isUbiquitousItemKey]).isUbiquitousItem) != true,
      "Cannot verify project metadata.")
    let input = try readHandle(url)
    defer { try? input.close() }
    guard let data = try input.read(upToCount: Int(before.size)), data.count == before.size,
      let json = try JSONSerialization.jsonObject(with: data) as? [String: Any], before.matches(url)
    else { throw Problem("Invalid project metadata.") }
    return (before, json)
  }

  // npm places executable links in .bin. Permit only relative links to
  // regular files inside this installation. Never follow a directory link.
  static func binLink(_ path: URL, root: URL?) -> Bool {
    guard let root, path.parent.name == ".bin", path.parent.parent.name == "node_modules",
      path.pathComponents.starts(with: root.pathComponents),
      let target = try? fm.destinationOfSymbolicLink(atPath: path.path),
      target.hasPrefix("../"), !target.dropFirst(3).split(separator: "/").contains(".."),
      let file = try? path.parent.parent.safeChild(String(target.dropFirst(3))),
      (try? Stamp(file)) != nil else { return false }
    return true
  }

  static func active(_ running: Set<String>) -> Bool {
    CacheTool.npm.active(running) || !running.isDisjoint(with: ["bun", "deno", "npx", "vite", "tsserver", "webpack", "esbuild", "rollup", "make", "ninja", "turbo", "next", "tsc"])
  }
}
