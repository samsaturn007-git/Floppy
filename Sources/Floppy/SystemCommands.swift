import Core
import Foundation

// Fixed executables only. No login shell, command interpolation, inherited
// Docker contexts or command output in the journal.
enum SystemCommand {
  enum Tool: String {
    case git, brew, docker, ps, fileVault = "fdesetup", assessment = "spctl", protection = "csrutil"
    var paths: [String] {
      switch self {
      case .docker: ["/Applications/Docker.app/Contents/Resources/bin/docker", "/opt/homebrew/bin/docker", "/usr/local/bin/docker"]
      case .brew: ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]
      case .git: ["/Library/Developer/CommandLineTools/usr/bin/git", "/Applications/Xcode.app/Contents/Developer/usr/bin/git"]
      case .ps: ["/bin/ps"]
      case .assessment: ["/usr/sbin/spctl"]
      default: ["/usr/bin/" + rawValue]
      }
    }
  }
  typealias Invoke = (Tool, [String]) throws -> String

  static func run(_ tool: Tool, _ args: [String]) throws -> String {
    guard let path = tool.paths.first(where: { fm.isExecutableFile(atPath: $0) }) else {
      throw Problem("\(tool.rawValue) is unavailable. Check the installation.")
    }
    let proc = Process(), output = Pipe()
    proc.qualityOfService = .background
    proc.currentDirectoryURL = URL(fileURLWithPath: "/")
    var env = ["HOME": fm.homeDirectoryForCurrentUser.path, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin",
               "LANG": "C", "LC_ALL": "C", "USER": NSUserName()]
    if tool == .git {
      // Even a local status check can invoke repository-configured filters.
      let policy = """
        (version 1)(allow default)(deny network*)(deny file-write*)(allow file-write* (literal "/dev/null"))
        (deny process-fork)(deny process-exec)(allow process-exec (literal "\(path)"))
        """
      proc.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
      proc.arguments = ["-p", policy, path, "--no-optional-locks", "-c", "core.fsmonitor=false",
                        "-c", "core.hooksPath=/dev/null", "-c", "core.untrackedCache=false"] + args
      env["GIT_CONFIG_NOSYSTEM"] = "1"
      env["GIT_CONFIG_GLOBAL"] = "/dev/null"
      env["GIT_TERMINAL_PROMPT"] = "0"
    } else {
      proc.executableURL = URL(fileURLWithPath: path)
      proc.arguments = args
      env["HOMEBREW_NO_AUTO_UPDATE"] = "1"
      env["HOMEBREW_NO_ANALYTICS"] = "1"
      env["HOMEBREW_NO_INSTALL_CLEANUP"] = "1"
      env["HOMEBREW_NO_INSTALLED_DEPENDENTS_CHECK"] = "1"
      env["HOMEBREW_NO_ENV_HINTS"] = "1"
    }
    proc.environment = env
    proc.standardInput = FileHandle.nullDevice
    proc.standardOutput = output
    proc.standardError = FileHandle.nullDevice
    do { try proc.run() } catch { throw Problem("Couldn’t launch \(tool.rawValue). Check access.") }
    let timeout = DispatchWorkItem { if proc.isRunning { proc.terminate() } }
    DispatchQueue.global(qos: .background).asyncAfter(deadline: .now() + (tool == .brew ? 600 : 25), execute: timeout)
    defer { timeout.cancel() }
    var data = Data()
    let reader = output.fileHandleForReading
    while let part = try reader.read(upToCount: 65536), !part.isEmpty {
      if data.count + part.count > 4_194_304 {
        try? reader.close()
        if proc.isRunning { proc.terminate() }
        throw Problem("Too many results to verify. Narrow the request.")
      }
      data.append(part)
    }
    proc.waitUntilExit()
    guard proc.terminationStatus == 0, let text = String(data: data, encoding: .utf8) else {
      throw Problem("\(tool.rawValue) failed (exit \(proc.terminationStatus)). Check access and refresh before retrying.")
    }
    return text
  }
}

struct BrewUpdate: Identifiable, Equatable {
  let name, installed, available: String
  let cask: Bool
  var id: String { (cask ? "Cask · " : "Formula · ") + name }
  var arguments: [String] { ["upgrade", cask ? "--cask" : "--formula", name] }

  static func list(_ invoke: SystemCommand.Invoke = SystemCommand.run) throws -> [Self] {
    struct Response: Decodable {
      struct Row: Decodable {
        let name: String
        let installed_versions: [String]
        let current_version: String
        let pinned: Bool?
      }
      let formulae, casks: [Row]
    }
    let raw = try invoke(.brew, ["outdated", "--json=v2"])
    guard let results = try? JSONDecoder().decode(Response.self, from: Data(raw.utf8)) else {
      throw Problem("Homebrew returned an unreadable update list. Check brew doctor in Terminal.")
    }
    var updates = [Self]()
    for (cask, rows) in [(false, results.formulae), (true, results.casks)] {
      for row in rows where row.pinned != true {
        guard row.name.range(of: "^[A-Za-z0-9][A-Za-z0-9@+._-]{0,119}$", options: .regularExpression) != nil,
              !row.installed_versions.isEmpty, !row.current_version.isEmpty else { continue }
        updates.append(Self(name: row.name, installed: row.installed_versions.joined(separator: ", "),
                            available: row.current_version, cask: cask))
      }
    }
    return updates
  }

  func apply(_ invoke: SystemCommand.Invoke = SystemCommand.run) throws {
    try check(try Self.list(invoke).filter { $0.id == id } == [self],
              "Installed or available version changed. Refresh Homebrew and review again.")
    do { _ = try invoke(.brew, arguments) }
    catch { throw Problem("Homebrew update failed. \(error.localizedDescription) Check the network, free space and brew doctor. Some dependencies may have changed.") }
    let info = try invoke(.brew, ["list", "--versions", cask ? "--cask" : "--formula", name])
    let fields = info.split(whereSeparator: \.isWhitespace)
    try check(fields.first == Substring(name) && fields.dropFirst().contains(Substring(available)),
              "Couldn’t verify the requested version after updating. Check Homebrew before retrying.")
  }
}

struct DockerItem: Identifiable, Equatable {
  enum Kind: String { case image = "Image", stopped = "Stopped container", volume = "Volume", build = "Build cache" }
  let kind: Kind
  let key, label, size: String
  var id: String { kind.rawValue + key }
  var command: [String]? {
    switch kind {
    case .stopped where key.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil:
      ["container", "rm", key]
    case .image where key.range(of: "^sha256:[0-9a-f]{64}$", options: .regularExpression) != nil:
      ["image", "rm", "--no-prune", key]
    default: nil
    }
  }
  var detail: String {
    switch kind {
    case .image: "May need a download or rebuild. Local-only images can be lost."
    case .stopped: "Removing the writable layer can lose local changes. Volumes stay."
    case .volume: "Protected. May hold databases or persistent user data."
    case .build: "Shared layers. Inspect in Docker Desktop. No bulk prune."
    }
  }
}

struct DockerReview {
  let socket: String
  let items: [DockerItem]
  static func localSocket(home: URL) throws -> String {
    for url in [home.child(".docker/run/docker.sock"), URL(fileURLWithPath: "/var/run/docker.sock")] {
      var info = stat()
      let real = url.resolvingSymlinksInPath()
      guard real.path == home.child(".docker/run/docker.sock").path || real.path == "/private/var/run/docker.sock",
            lstat(real.path, &info) == 0, info.st_mode & S_IFMT == S_IFSOCK,
            info.st_uid == getuid() || info.st_uid == 0 else { continue }
      return "unix://" + real.path
    }
    throw Problem("No local Docker socket. Start Docker Desktop. Remote contexts and backing disks are excluded.")
  }

  static func inspect(socket: String, invoke: SystemCommand.Invoke = SystemCommand.run) throws -> Self {
    try check(socket.hasPrefix("unix:///"), "Only local Docker is supported.")
    func lines(_ args: [String]) throws -> [[String]] {
      let text = try invoke(.docker, ["--host", socket] + args)
      return text.split(separator: "\n").map { $0.components(separatedBy: "\t") }
    }
    var items = [DockerItem]()
    for row in try lines(["system", "df", "--format", "{{.Type}}\t{{.Size}}"]) where row.count == 2 {
      if row[0].lowercased().contains("build") {
        items.append(.init(kind: .build, key: "builder", label: "All builders", size: row[1]))
      }
    }
    for row in try lines(["volume", "ls", "--format", "{{.Name}}"]) where row.count == 1 {
      items.append(.init(kind: .volume, key: row[0], label: row[0], size: "Protected"))
    }
    for row in try lines(["container", "ls", "-a", "--no-trunc", "--size", "--filter", "status=exited",
                          "--format", "{{.ID}}\t{{.Names}}\t{{.Size}}"]) where row.count == 3 {
      items.append(.init(kind: .stopped, key: row[0], label: row[1], size: row[2]))
    }
    for row in try lines(["image", "ls", "--no-trunc", "--format", "{{.ID}}\t{{.Repository}}:{{.Tag}}\t{{.Size}}"])
      where row.count == 3 {
      if let i = items.firstIndex(where: { $0.key == row[0] && $0.kind == .image }) {
        items[i] = .init(kind: .image, key: row[0], label: items[i].label + ", " + row[1], size: row[2])
      } else {
        items.append(.init(kind: .image, key: row[0], label: row[1], size: row[2]))
      }
    }
    return Self(socket: socket, items: items)
  }

  func remove(_ item: DockerItem, approved: Bool, invoke: SystemCommand.Invoke = SystemCommand.run) throws {
    guard approved, items.contains(item), let args = item.command else { throw Problem("Review and reconfirm an exact image or stopped container.") }
    let fresh = try Self.inspect(socket: socket, invoke: invoke)
    try check(fresh.items.contains(item), "Docker target changed or started. Inspect again.")
    _ = try invoke(.docker, ["--host", socket] + args)
    try check(try !Self.inspect(socket: socket, invoke: invoke).items.contains { $0.id == item.id },
              "Docker did not confirm removal. Refresh the list.")
  }
}
