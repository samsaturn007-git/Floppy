import Core
import CryptoKit
import Darwin
import Foundation

struct WorkspaceBackup: Identifiable, Codable, Equatable {
  let id: UUID
  let account: UUID
  let providerName: String
  let date: Date
  let filename: String
  let archiveHash: String
  let archiveSize: Int64
  let tree: WorkspaceTree

  var path: String { "Floppy Archive/\(id.uuidString)/\(filename)" }
}

struct DriveWorkspace: Identifiable, Codable {
  enum Kind: String, Codable, CaseIterable {
    case game = "Game"
    case code = "Code"
    case folder = "Folder"
    var icon: String {
      switch self {
      case .game: "gamecontroller.fill"
      case .code: "chevron.left.forwardslash.chevron.right"
      case .folder: "folder.fill"
      }
    }
  }

  let id: UUID
  let kind: Kind
  let location: Location
  var launcher: String?
  var backups: [WorkspaceBackup] = []
  var url: URL { location.url }
  var app: Bool { url.pathExtension.lowercased() == "app" }

  init(_ source: URL, kind: Kind, disk: CloudDisk) throws {
    id = UUID()
    self.kind = kind
    location = try Self.native(source, disk: disk)
    try check(
      !disk.root.within(location.url) && location.url.path != "/"
        && location.url.path != fm.homeDirectoryForCurrentUser.path,
      "Choose just the game or project folder.")
    try check(!app || kind == .game, "Choose Game to add an app bundle.")
  }

  // An SSD may also appear as a folder account in Finder. Work directly on its
  // checked native path so editors and games retain the disk’s filesystem semantics.
  static func selected(_ raw: URL, disk: CloudDisk) throws -> URL {
    let path = raw.standardizedFileURL.pathComponents
    let base = disk.mount.standardizedFileURL.pathComponents
    guard path.starts(with: base) else { return raw }
    let suffix = path.dropFirst(base.count)
    guard let name = suffix.first, disk.mounted,
      let account = try disk.accounts().first(where: { $0.name == name && $0.provider == .folder }),
      let source = account.source, try Location.fingerprint(source) == account.identity
    else {
      throw Problem("Select a folder on your Mac or SSD. For cloud backups, choose Restore a Copy.")
    }
    try check(
      try DriveCache(root: disk.cache).pending == 0 && disk.activity()?.pending == 0,
      "Wait for pending saves to finish before opening the original folder.")
    let target = suffix.dropFirst().reduce(source) { $0.child($1) }
    try check(target.within(source), "Choose a folder inside this account.")
    return target
  }

  static func native(_ raw: URL, disk: CloudDisk) throws -> Location {
    try check(
      raw.isFileURL
        && !raw.standardizedFileURL.pathComponents.starts(with: disk.root.pathComponents),
      "Choose a folder outside Cloud Drive. Restore backups to your Mac or an SSD first.")
    let location = try Location(raw)
    let url = location.url
    var volume = statfs()
    try check(
      statfs(url.path, &volume) == 0 && volume.f_flags & UInt32(MNT_LOCAL) != 0
        && volume.f_flags & UInt32(MNT_NOEXEC | MNT_RDONLY) == 0
        && !location.sync && !url.inVault && !url.within(disk.root),
      "Use a local folder or external Mac disk that allows running apps, outside sync folders and vaults."
    )
    return location
  }

  func validate(_ disk: CloudDisk) throws {
    try check(
      location.connected,
      "Reconnect the original disk or add the folder again. Its identity changed.")
    _ = try Self.native(url, disk: disk)
  }

  func gameURL(_ disk: CloudDisk) throws -> URL {
    try validate(disk)
    let target = app ? url : url.child(launcher ?? "")
    try check(
      kind == .game && target.pathExtension.lowercased() == "app"
        && target.within(url) && target.resolvingSymlinksInPath().path == target.path,
      "Choose a Mac game app inside this folder.")
    _ = try Stamp(target, directory: true)
    return target
  }

  func selecting(_ game: URL, disk: CloudDisk) throws -> Self {
    try check(
      !app && game.pathComponents.starts(with: url.pathComponents),
      "Choose an app inside this game folder.")
    var changed = self
    changed.launcher = game.pathComponents.dropFirst(url.pathComponents.count).joined(
      separator: "/")
    _ = try changed.gameURL(disk)
    return changed
  }

  // Stage beside the final folder. Nothing in the source is renamed, deleted or executed.
  func copy(to folder: Location, disk: CloudDisk, job: WorkspaceJob) throws -> Self {
    try validate(disk)
    try check(!folder.url.within(url), "Choose a destination outside the source folder.")
    var result = try job.install(name: url.name, kind: kind, in: folder, disk: disk) {
      stage, output in
      let original = try WorkspaceTree(url, job: job)
      try job.capacity(stage, bytes: original.size)
      try job.run("/usr/bin/ditto", [url.path, output.path], phase: "Copying \(url.name)")
      try validate(disk)
      try check(
        try WorkspaceTree(output, job: job) == original, "The copy differs from the original.")
    }
    result.launcher = launcher
    return result
  }

  func backup(
    to account: DriveAccount, disk: CloudDisk, job: WorkspaceJob, scratch: Location? = nil
  ) throws -> WorkspaceBackup {
    try validate(disk)
    try check(account.provider != .folder, "Select a cloud provider for this backup.")
    let tree = try WorkspaceTree(url, job: job)
    let staging = try scratch ?? Location(url.parent)
    _ = try Self.native(staging.url, disk: disk)
    try check(!staging.url.within(url), "Choose a temporary folder outside the workspace.")
    return try job.stage(in: staging) { temp in
      try job.capacity(temp, bytes: tree.size)
      let title = String(decoding: url.name.utf8.prefix(120), as: UTF8.self)
      let archive = temp.child(title + ".tar.gz")
      try job.run(
        "/usr/bin/tar", ["-czf", archive.path, "-C", url.parent.path, "--", url.name],
        phase: "Packing \(url.name)")
      try validate(disk)
      try check(
        try WorkspaceTree(url, job: job) == tree,
        "Files changed during backup. Close the app or editor and try again.")
      let file = try Item(archive)
      let batch = UUID()
      let upload = try disk.verifiedUpload(
        file, to: account, batch: batch, progress: job.progress,
        operation: job.operation)
      return WorkspaceBackup(
        id: batch, account: account.id, providerName: account.name, date: Date(),
        filename: archive.name, archiveHash: upload.hash, archiveSize: file.size, tree: tree)
    }
  }

  func restore(_ snapshot: WorkspaceBackup, to folder: Location, disk: CloudDisk, job: WorkspaceJob)
    throws -> Self
  {
    try check(backups.contains(snapshot), "Choose a backup for this workspace.")
    let (required, overflow) = snapshot.archiveSize.addingReportingOverflow(snapshot.tree.size)
    try check(!overflow && snapshot.archiveSize > 0 && snapshot.tree.size >= 0,
              "Invalid workspace backup size.")
    var result = try job.install(name: url.name, kind: kind, in: folder, disk: disk) {
      temp, output in
      try job.capacity(temp, bytes: required)
      let archive = temp.child(UUID().uuidString + ".tar.gz")
      try disk.downloadWorkspace(snapshot, to: archive, job: job)
      // The verified tree includes permission bits. Preserve the recorded modes
      // inside private staging even when the current umask is more restrictive.
      try job.run(
        "/usr/bin/tar", ["-xpzf", archive.path, "-C", temp.path],
        phase: "Restoring \(url.name)")
      try check(
        try WorkspaceTree(output, job: job) == snapshot.tree,
        "The restored files differ from the saved workspace.")
    }
    result.launcher = launcher
    return result
  }
}

// Hash relative names, file contents, link text and access modes. Never walk links or mounted disks.
struct WorkspaceTree: Codable, Equatable {
  let size: Int64
  let hash: String

  init(_ root: URL, job: WorkspaceJob) throws {
    job.report("Checking \(root.name)")
    let device = try Stamp(root, directory: true).device
    if root.child(".git").exists && (try? Stamp(root.child(".git"), directory: true)) == nil {
      throw Problem(
        "This checkout uses a separate Git directory. Use it in place or clone a standalone repository."
      )
    }
    var count: Int64 = 0
    var hasher = SHA256()
    func walk(_ directory: URL) throws {
      let names = try fm.contentsOfDirectory(atPath: directory.path).sorted()
      try check(!names.contains(Vault.header), "Exclude private vaults from the workspace.")
      for name in names {
        try autoreleasepool {
          try job.operation.checkCancellation()
          let url = directory.appendingPathComponent(name, isDirectory: false)
          var info = stat()
          try check(
            lstat(url.path, &info) == 0 && info.st_dev == device,
            "Missing file or nested disk in \(directory.name).")
          hasher.update(data: Data("\(name)\0\(info.st_mode)\0".utf8))
          switch info.st_mode & S_IFMT {
          case S_IFDIR:
            try walk(url)
            hasher.update(data: Data([0]))
          case S_IFREG:
            let stamp = try Stamp(url)
            let hash = try digest(url) { n, _ in try job.progress(count + n, "Checking files") }
            try check(stamp.matches(url), "Close files that are still changing and try again.")
            hasher.update(data: Data(hash.utf8))
            count += stamp.size
          case S_IFLNK:
            let target = try fm.destinationOfSymbolicLink(atPath: url.path)
            try check(
              !target.hasPrefix("/") && url.within(root),
              "The link \(name) points outside this workspace. Use the folder in place.")
            hasher.update(data: Data((target + "\0").utf8))
          default: throw Problem("Close tools using sockets or special files in this folder.")
          }
        }
      }
    }
    try walk(root)
    size = count
    hash = hex(hasher.finalize())
  }
}

final class WorkspaceJob {
  let operation = DriveRead()
  let report: (String) -> Void
  private var next = Date.distantPast
  init(report: @escaping (String) -> Void = { _ in }) { self.report = report }

  func progress(_ n: Int64, _ message: String) throws {
    try operation.checkCancellation()
    if Date() >= next {
      next = Date().addingTimeInterval(0.3)
      report(n > 0 ? "\(message) · \(bytes(n))" : message)
    }
  }

  func capacity(_ folder: URL, bytes required: Int64) throws {
    try check(
      folder.free - (512 << 20) >= required,
      "Allow \(bytes(required)) plus 512 MB of free space on this disk.")
  }

  func run(_ tool: String, _ args: [String], phase: String) throws {
    report(phase)
    let command = Process()
    command.executableURL = URL(fileURLWithPath: tool)
    command.arguments = args
    command.environment = [
      "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": fm.homeDirectoryForCurrentUser.path,
      "GIT_TERMINAL_PROMPT": "0", "LC_CTYPE": "UTF-8",
    ]
    command.standardInput = FileHandle.nullDevice
    command.standardOutput = FileHandle.nullDevice
    command.standardError = FileHandle.nullDevice
    try operation.start(command)
    command.waitUntilExit()
    try operation.finish()
    try check(
      command.terminationStatus == 0, "\(phase) failed. Check access, disk space and the source.")
  }

  func stage<T>(in folder: Location, body: (URL) throws -> T) throws -> T {
    try operation.checkCancellation()
    try check(folder.connected, "Reconnect the original destination disk.")
    let temp = folder.url.child(".floppy-work-\(UUID())")
    try fm.createDirectory(
      at: temp, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    let identity = try Location(temp)
    defer { if identity.connected { try? fm.removeItem(at: temp) } }
    return try body(temp)
  }

  func install(
    name: String, kind: DriveWorkspace.Kind, in folder: Location, disk: CloudDisk,
    prepare: (URL, URL) throws -> Void
  ) throws -> DriveWorkspace {
    _ = try DriveWorkspace.native(folder.url, disk: disk)
    try check(
      !name.contains("/") && (kind == .game || !name.lowercased().hasSuffix(".app")),
      "Use a simple folder name for this workspace.")
    let target = try folder.url.safeChild(name)
    try check(
      !target.exists, "A folder named \(name) already exists. Choose a different destination.")
    return try stage(in: folder) { temp in
      let output = temp.child(name)
      try prepare(temp, output)
      try operation.checkCancellation()
      _ = try Stamp(output, directory: true)
      try check(folder.connected, "The destination changed.")
      try publish(output, target)
      return try DriveWorkspace(target, kind: kind, disk: disk)
    }
  }

  func clone(_ address: String, to folder: Location, disk: CloudDisk) throws -> DriveWorkspace {
    guard let remote = URL(string: address), remote.scheme == "https",
      remote.host?.isEmpty == false,
      remote.user == nil, remote.password == nil, remote.query == nil, remote.fragment == nil,
      !remote.path.isEmpty
    else { throw Problem("Enter an HTTPS Git URL without credentials or query parameters.") }
    let name = remote.pathExtension == "git" ? remote.deletingPathExtension().name : remote.name
    try check(!name.hasPrefix(".") && !name.contains("/"), "Check the repository name.")
    return try install(name: name, kind: .code, in: folder, disk: disk) { _, output in
      try run(
        "/usr/bin/git",
        [
          "-c", "protocol.allow=never", "-c", "protocol.https.allow=always",
          "clone", "--", remote.absoluteString, output.path,
        ],
        phase: "Cloning with Git over HTTPS")
    }
  }
}
