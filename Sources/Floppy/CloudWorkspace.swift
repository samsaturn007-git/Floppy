import AppKit
import Core
import Darwin
import Foundation

// Store an account identity and relative names, never a path that can silently
// turn into a local directory on eject or point into a replacement account.
struct CloudWorkspace: Codable, Identifiable {
  let id: UUID
  let account: UUID
  let folder: String
  let launcher: String?
  var name: String { (folder as NSString).lastPathComponent }

  #if LAYOUT_CHECKS
    init(sample: UUID, game: Bool) {
      id = UUID()
      account = sample
      folder = game ? "Games/Orbit" : "Projects/Dashboard"
      launcher = game ? "Orbit.app" : nil
    }
  #endif

  init(_ directory: URL, game: URL? = nil, disk: CloudDisk) throws {
    id = UUID()
    let base = disk.mount.standardizedFileURL.pathComponents
    let path = directory.standardizedFileURL.pathComponents
    let parts = path.dropFirst(base.count)
    guard disk.mounted, path.starts(with: base), parts.count >= 2,
      let provider = try disk.accounts().first(where: {
        $0.name == parts.first && $0.provider != .folder
      })
    else {
      throw Problem(
        "Choose a folder inside a mounted cloud provider. For local folders, use Add Existing.")
    }
    account = provider.id
    folder = parts.dropFirst().joined(separator: "/")
    try check(
      DriveFile.allowed(folder), "Choose an unpacked project or the folder containing a game app.")
    if let game {
      let appPath = game.standardizedFileURL.pathComponents
      try check(
        appPath.starts(with: path) && appPath.count > path.count,
        "Choose a game inside this folder.")
      launcher = appPath.dropFirst(path.count).joined(separator: "/")
    } else {
      launcher = nil
    }
    let root = try resolve(disk)
    if launcher != nil { _ = try application(in: root) }
  }

  func provider(_ disk: CloudDisk) throws -> DriveAccount {
    guard disk.mounted, DriveFile.allowed(folder),
      let match = try disk.accounts().first(where: { $0.id == account && $0.provider != .folder })
    else { throw Problem("Mount the original cloud account before opening this workspace.") }
    return match
  }

  func resolve(_ disk: CloudDisk) throws -> URL {
    let base = try provider(disk)
    let result = try disk.mount.safeChild(base.name + "/" + folder)
    _ = try Stamp(result, directory: true)
    try check(!result.child(Vault.header).exists, "Choose a folder outside a private vault.")
    return result
  }

  func application(in base: URL) throws -> URL {
    guard let launcher, launcher.lowercased().hasSuffix(".app") else {
      throw Problem("Choose a Mac game app.")
    }
    let url = try base.safeChild(launcher)
    _ = try Stamp(url, directory: true)
    _ = try Stamp(url.child("Contents/Info.plist"))
    return url
  }

  @MainActor static func launchGame(_ app: URL, folder: URL, openFolder: Bool = true, arguments: [String] = []) async throws
    -> NSRunningApplication
  {
    let config = NSWorkspace.OpenConfiguration()
    config.createsNewApplicationInstance = true
    config.promptsUserIfNeeded = true
    config.arguments = arguments
    if openFolder {
      return try await NSWorkspace.shared.open([folder], withApplicationAt: app, configuration: config)
    }
    return try await NSWorkspace.shared.openApplication(at: app, configuration: config)
  }

  // Use an installed toolchain with the mounted folder as cwd. Only compiler
  // output and caches go into a private temporary directory. No shell command
  // is constructed from a cloud name or from user text.
  func run(_ source: URL, disk: CloudDisk, operation: DriveRead) throws -> String {
    let project = try resolve(disk)
    let path = source.standardizedFileURL.pathComponents
    let base = project.standardizedFileURL.pathComponents
    let relative = path.dropFirst(base.count).joined(separator: "/")
    try check(
      launcher == nil && path.starts(with: base) && DriveFile.allowed(relative),
      "Select a source file inside this project.")
    let file = try project.safeChild(relative)
    _ = try Stamp(file)
    let scratch = fm.temporaryDirectory.child("Floppy-Run-" + UUID().uuidString)
    try fm.createDirectory(
      at: scratch, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? fm.removeItem(at: scratch) }
    let binary = scratch.child("program")
    let directories = ["/usr/bin", "/bin", "/opt/homebrew/bin", "/usr/local/bin"]
    var output = Data()
    func execute(_ executable: URL, _ arguments: [String]) throws -> Bool {
      let process = Process()
      process.currentDirectoryURL = project
      process.executableURL = executable
      process.arguments = arguments
      process.environment = [
        "PATH": directories.joined(separator: ":"), "HOME": fm.homeDirectoryForCurrentUser.path,
        "TMPDIR": scratch.path, "PYTHONDONTWRITEBYTECODE": "1", "LC_CTYPE": "UTF-8",
      ]
      process.standardInput = FileHandle.nullDevice
      let pipe = Pipe()
      process.standardOutput = pipe
      process.standardError = pipe
      try operation.start(process)
      defer {
        if process.isRunning { process.terminate() }
        try? pipe.fileHandleForReading.close()
        try? operation.finish()
      }
      // A child can inherit stdout. Poll so Stop still works if the tool is
      // silent or exits without closing all copies of the output descriptor.
      var descriptor = pollfd(
        fd: pipe.fileHandleForReading.fileDescriptor, events: Int16(POLLIN), revents: 0)
      while true {
        try operation.checkCancellation()
        let ready = poll(&descriptor, 1, 150)
        if ready < 0 && errno == EINTR { continue }
        try check(ready >= 0, "Couldn’t read program output.")
        if ready == 0 {
          if !process.isRunning { break }
          continue
        }
        guard
          let chunk = try autoreleasepool(invoking: {
            try pipe.fileHandleForReading.read(upToCount: 8192)
          }), !chunk.isEmpty
        else { break }
        output.append(chunk)
        if output.count > 32768 { output.removeFirst(output.count - 32768) }
      }
      process.waitUntilExit()
      try operation.checkCancellation()
      if process.terminationStatus != 0 {
        output.append(Data("\nExited with status \(process.terminationStatus)".utf8))
        return false
      }
      return true
    }
    let tools = [
      "py": "python3", "rb": "ruby", "js": "node", "mjs": "node", "cjs": "node",
      "sh": "sh", "zsh": "zsh", "swift": "swift", "c": "clang", "cpp": "clang++", "cc": "clang++",
    ]
    guard let tool = tools[file.pathExtension.lowercased()] else {
      throw Problem(
        "Select Python, JavaScript, Swift, Ruby, shell, C or C++ source. For other projects use Terminal."
      )
    }
    guard
      let executable = directories.map({ URL(fileURLWithPath: $0).child(tool) })
        .first(where: { fm.isExecutableFile(atPath: $0.path) })
    else { throw Problem("Install \(tool) or run the project from Terminal.") }
    if tool.hasPrefix("clang") {
      if try execute(executable, [file.path, "-o", binary.path]) { _ = try execute(binary, []) }
    } else {
      _ = try execute(executable, [file.path])
    }
    return output.isEmpty ? "Finished without output." : String(decoding: output, as: UTF8.self)
  }
}
