import AppKit
import Core
import Foundation

extension CloudChecks {
  @MainActor static func workspaceChecks(_ disk: CloudDisk) async throws {
    let root = disk.root.parent
    let job = WorkspaceJob()
    let server = root.child("account")
    let project = root.child("Test project")
    let games = root.child("Games")
    let app = games.child("Tiny.app")
    let exe = app.child("Contents/MacOS")
    let external = ProcessInfo.processInfo.environment["FLOPPY_WORKSPACE_TEST_VOLUME"]
    let testVolume = external.map { URL(fileURLWithPath: $0) } ?? root
    if external != nil {
      let info = try testVolume.resourceValues(forKeys: [.volumeNameKey, .volumeTotalCapacityKey])
      try check(
        info.volumeName == "FloppyFixture"
          && (info.volumeTotalCapacity ?? Int.max) <= 2 * 1024 * block
          && testVolume.parent.name.hasPrefix("workspace-volume.") && testVolume.name == "mount",
        "Expected the disposable FloppyFixture test image")
    }
    let copyRoot = testVolume.child("Copies")
    let restored = testVolume.child("Restored")
    for dir in [server, project, exe, copyRoot, restored] {
      try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    if external != nil {
      try check(
        try Stamp(copyRoot, directory: true).device != Stamp(root, directory: true).device,
        "Expected a separate destination volume")
    }
    let destination = try Location(copyRoot)
    let backupDestination = try Location(restored)

    func git(_ repo: URL, _ args: String...) throws {
      try job.run(
        "/usr/bin/git", ["-C", repo.path] + args, phase: "git " + args.joined(separator: " "))
    }
    let origin = root.child("Origin.git")
    try git(root, "init", "--bare", origin.path)
    try git(project, "init", "-b", "main")
    try git(project, "remote", "add", "origin", origin.path)
    let script = project.child("test.sh")
    try Data("#!/bin/sh\nexit 0\n".utf8).write(to: script)
    try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
    try fm.createSymbolicLink(
      atPath: project.child("test-link").path, withDestinationPath: script.name)
    try git(project, "add", ".")
    try git(
      project, "-c", "user.name=Fixture", "-c", "user.email=test@example.invalid", "commit", "-m",
      "Initial")
    let code = try DriveWorkspace(project, kind: .code, disk: disk)
    let moved = try code.copy(to: destination, disk: disk, job: job)
    try git(moved.url, "push", "-u", "origin", "main")
    try git(origin, "rev-parse", "--verify", "main")
    try job.run(moved.url.child("test-link").path, [], phase: "Running test suite")
    try check(
      (try? code.copy(to: destination, disk: disk, job: job)) == nil, "Overwrote existing copy")
    try check(
      (try? code.copy(to: code.location, disk: disk, job: job)) == nil, "Allowed nested copy")
    try check(
      (try? job.clone("https://token@example.invalid/private", to: destination, disk: disk)) == nil,
      "Accepted embedded credentials")
    print("PASS Git history, executable link, push to local origin, collision and nesting guards")

    let marker = root.child("Game launched")
    let source = root.child("fixture.c")
    try Data(
      """
      #include <stdio.h>
      #include <sys/resource.h>
      int main(void) {
        if (setpriority(PRIO_PROCESS, 0, 19)) return 1;
        FILE *file = fopen("\(marker.path)", "w");
        if (!file) return 1;
        return fclose(file);
      }
      """.utf8
    ).write(to: source)
    try job.run(
      "/usr/bin/clang", [source.path, "-o", exe.child("Tiny").path],
      phase: "Building tiny game fixture")
    let info = [
      "CFBundleIdentifier": "local.floppy.tiny" + UUID().uuidString,
      "CFBundleExecutable": "Tiny", "CFBundlePackageType": "APPL", "CFBundleVersion": "1",
    ]
    try PropertyListEncoder().encode(info).write(to: app.child("Contents/Info.plist"))
    try job.run("/usr/bin/codesign", ["-s", "-", "--force", app.path], phase: "Signing fixture")
    let library = try DriveWorkspace(games, kind: .game, disk: disk).selecting(app, disk: disk)
    let game = try library.copy(to: destination, disk: disk, job: job)
    let target = try game.gameURL(disk)
    try AppArchive.assess(target)
    _ = try await NSWorkspace.shared.openApplication(at: target, configuration: .init())
    try await eventually("Tiny app failed to launch", seconds: 8) { marker.exists }
    try check((try? game.selecting(app, disk: disk)) == nil, "Accepted an outside app")
    print("PASS explicitly launched a copied, signed Mac app from a game folder")

    // Exercise the real helper with a local alias in place of provider credentials.
    let alias = try disk.add(DriveAccount(name: "Test", provider: .folder, source: server))[0]
    let account = DriveAccount(id: alias.id, name: alias.name, provider: .dropbox)
    try JSONEncoder().encode([account]).write(to: disk.accountsURL)
    for entry in [library, code] {
      let snapshot = try entry.backup(to: account, disk: disk, job: job)
      var saved = entry
      saved.backups.append(snapshot)
      let reloaded = try JSONDecoder().decode(
        DriveWorkspace.self, from: JSONEncoder().encode(saved))
      var substituted = reloaded
      substituted.backups[0] = WorkspaceBackup(
        id: snapshot.id, account: snapshot.account, providerName: snapshot.providerName, date: snapshot.date,
        filename: snapshot.filename, archiveHash: "invalid", archiveSize: snapshot.archiveSize, tree: snapshot.tree)
      try check((try? substituted.restore(snapshot, to: backupDestination, disk: disk, job: job)) == nil,
                "Accepted a snapshot that no longer matches its saved receipt")
      let result = try reloaded.restore(snapshot, to: backupDestination, disk: disk, job: job)
      if entry.kind == .code {
        let mode = try fm.attributesOfItem(atPath: result.url.child("test.sh").path)[.posixPermissions]
        try check((mode as? NSNumber)?.intValue == 0o755, "Restore changed executable permissions")
        try git(result.url, "fsck")
        try git(result.url, "push", "origin", "main")
        try job.run(result.url.child("test-link").path, [], phase: "Test restored executable")
      } else {
        try AppArchive.assess(result.gameURL(disk))
      }
      let remote = server.child(snapshot.path)
      let handle = try FileHandle(forWritingTo: remote)
      try handle.write(contentsOf: Data("tampered".utf8))
      try handle.close()
      let bad = root.child("Tamper")
      if !bad.exists { try fm.createDirectory(at: bad, withIntermediateDirectories: false) }
      try check(
        (try? reloaded.restore(snapshot, to: Location(bad), disk: disk, job: job)) == nil,
        "Restored corrupted data")
      try check(
        try fm.contentsOfDirectory(atPath: bad.path).isEmpty, "Failed restore left files behind")
    }
    print(
      "PASS rclone archive upload, readback, restore, Git origin, game signature, corrupt archive rejection"
    )

    if let remote = ProcessInfo.processInfo.environment["FLOPPY_WORKSPACE_TEST_REPO"] {
      let cloned = try job.clone(remote, to: destination, disk: disk)
      try git(cloned.url, "rev-parse", "--verify", "origin/HEAD")
      print("PASS HTTPS clone and origin")
    }

    let cancelled = WorkspaceJob()
    cancelled.operation.cancel()
    do {
      _ = try cancelled.install(name: "Cancelled", kind: .folder, in: destination, disk: disk) {
        _, _ in
        throw Problem("Cancelled workspace began copying")
      }
      throw Problem("Cancellation was ignored")
    } catch is CancellationError {}
    let old = testVolume.child("Old")
    try fm.moveItem(at: copyRoot, to: old)
    try fm.createDirectory(at: copyRoot, withIntermediateDirectories: false)
    try check(
      !game.location.connected && (try? game.gameURL(disk)) == nil, "Played disconnected game")
    try check(
      (try? code.copy(to: destination, disk: disk, job: job)) == nil, "Wrote to a replaced disk")
    if external != nil {
      try job.run(
        "/usr/bin/hdiutil", ["detach", testVolume.path], phase: "Ejecting the fixture disk")
      try check(!backupDestination.connected && !restored.exists, "Destination survived eject")
      try check(
        (try? code.copy(to: backupDestination, disk: disk, job: job)) == nil && !restored.exists,
        "Wrote after disk eject")
      print("PASS external APFS volume eject and missing path guard")
    }
    let outside = project.child("outside")
    try fm.createSymbolicLink(at: outside, withDestinationURL: root)
    try check((try? WorkspaceTree(project, job: job)) == nil, "Accepted external link")
    print("PASS cancellation, disconnected source, replaced destination and external link guards")
  }
}

extension CloudChecks {
  @MainActor static func cloudRunChecks(_ disk: CloudDisk, server: URL, account: DriveAccount)
    async throws
  {
    let gameRoot = server.child("Play")
    let project = server.child("Code")
    let app = gameRoot.child("Sample.app")
    let exe = app.child("Contents/MacOS")
    for dir in [exe, project] {
      try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    for dir in [gameRoot, project] {
      let file = try createHandle(dir.child("unopened.dat"))
      try file.truncate(atOffset: 512 << 20)
      try file.close()
    }
    let asset = try createHandle(gameRoot.child("world.bin"))
    try asset.seek(toOffset: 64 << 20)
    try asset.write(contentsOf: Data("Z".utf8))
    try asset.close()
    let marker = disk.root.parent.child("stream-ok")
    // Exercise a normal AppKit launch. The folder arrives in an open event
    // after main() starts. Reading before that event can race macOS consent.
    let code = disk.root.parent.child("sample.m")
    try Data(
      """
      #import <AppKit/AppKit.h>
      #include <sys/resource.h>
      @interface Game : NSObject <NSApplicationDelegate>
      @end
      @implementation Game
      - (void)application:(NSApplication *)app openURLs:(NSArray<NSURL *> *)urls {
        if (urls.count != 1 || ![urls.firstObject.lastPathComponent isEqual:@"Game"]) exit(1);
        NSURL *asset = [urls.firstObject URLByAppendingPathComponent:@"world.bin"];
        FILE *f = fopen(asset.fileSystemRepresentation, "rb");
        if (!f || fseek(f, 64<<20, SEEK_SET) || fgetc(f) != 'Z') exit(2);
        fclose(f);
        f = fopen("\(marker.path)", "w");
        exit(f ? fclose(f) : 3);
      }
      @end
      int main(void) {
        if (setpriority(PRIO_PROCESS, 0, 19)) return 1;
        Game *game = [Game new];
        [NSApplication sharedApplication].delegate = game;
        [NSApp run];
        return 4;
      }
      """.utf8
    ).write(to: code)
    let job = WorkspaceJob()
    try job.run(
      "/usr/bin/clang", [code.path, "-framework", "AppKit", "-o", exe.child("Sample").path],
      phase: "Build streaming app")
    let info = [
      "CFBundleIdentifier": "local.floppy.sample" + UUID().uuidString,
      "NSNetworkVolumesUsageDescription": "Read a test asset from the selected game folder.",
      "CFBundleExecutable": "Sample", "CFBundlePackageType": "APPL", "CFBundleVersion": "1",
    ]
    try PropertyListEncoder().encode(info).write(to: app.child("Contents/Info.plist"))
    try job.run("/usr/bin/codesign", ["-s", "-", "--force", app.path], phase: "Signing fixture")
    try Data("#include <stdio.h>\nint main(void){puts(\"cloud build\");}\n".utf8)
      .write(to: project.child("build me.c"))
    try Data("cat value.txt\n".utf8).write(to: project.child("test.sh"))
    try Data("cloud source".utf8).write(to: project.child("value.txt"))
    try Data("from helper import number\nprint(number + 1)\n".utf8).write(
      to: project.child("main.py"))
    try Data("number = 41\n".utf8).write(to: project.child("helper.py"))
    try Data("exec /bin/sleep 10\n".utf8).write(to: project.child("wait.sh"))
    let orbit = server.child("Orbit Relay")
    if CommandLine.arguments.contains("--game") {
      let source = URL(fileURLWithPath: fm.currentDirectoryPath).child("dist/Orbit Relay")
      try fm.copyItem(at: source, to: orbit)
    }
    let process = try disk.start(limit: 1, streamReads: !CommandLine.arguments.contains("--cached"))
    defer {
      try? disk.gameDisk.eject()
      try? disk.eject()
    }
    try await drain(disk)
    let mount = disk.mount.child(account.name)
    let codeRoot = mount.child(project.name)
    let gameFolder = mount.child(gameRoot.name)
    let workspace = try CloudWorkspace(codeRoot, disk: disk)
    try check((try? CloudWorkspace(mount, disk: disk)) == nil, "Trusted entire account")
    try check(
      (try? CloudWorkspace(codeRoot, game: gameFolder.child(app.name), disk: disk)) == nil,
      "Trusted external game")
    try check(
      try workspace.run(codeRoot.child("test.sh"), disk: disk, operation: DriveRead())
        == "cloud source",
      "Failed to read source data")
    let output = try workspace.run(codeRoot.child("build me.c"), disk: disk, operation: DriveRead())
    try check(output == "cloud build\n", "Failed to compile from cloud · " + output)
    try check(
      try workspace.run(codeRoot.child("main.py"), disk: disk, operation: DriveRead()) == "42\n",
      "Cloud Python import failed")
    try check(
      (try? workspace.run(gameFolder.child("world.bin"), disk: disk, operation: DriveRead()))
        == nil,
      "Ran a file outside the chosen project")
    let stop = DriveRead()
    DispatchQueue.global().asyncAfter(
      deadline: .now() + 0.4, execute: DispatchWorkItem { stop.cancel() })
    do {
      _ = try workspace.run(codeRoot.child("wait.sh"), disk: disk, operation: stop)
      throw Problem("Ignored cancellation")
    } catch is CancellationError {}
    print("PASS Python module import, scope and cancellation")
    try Data("saved".utf8).write(to: codeRoot.child("changed.txt"))
    try await drain(disk)
    try check(
      try Data(contentsOf: project.child("changed.txt")) == Data("saved".utf8), "Cloud edit lost")
    print("PASS compiled C, ran shell project, read dependency and uploaded edit")
    let game = try CloudWorkspace(gameFolder, game: gameFolder.child(app.name), disk: disk)
    let (player, url) = try disk.streamGame(game)
    var flags = statfs()
    try check(
      statfs(mount.path, &flags) == 0 && flags.f_flags & UInt32(MNT_NOEXEC) != 0,
      "Main drive executable")
    try check(!disk.streamedFolder.child(project.name).exists, "Other project exposed")
    try check(
      try fm.contentsOfDirectory(atPath: disk.gameDisk.mount.path) == ["Game"],
      "Stream root must only expose the selected folder")
    try check((try? createHandle(disk.gameDisk.mount.child("write"))) == nil, "Game mount writable")
    let running = try await CloudWorkspace.launchGame(url, folder: disk.streamedFolder)
    defer { if !running.isTerminated { running.terminate() } }
    try await eventually("Streamed game didn’t read its asset", seconds: 20) {
      marker.exists && running.isTerminated
    }
    try disk.gameDisk.eject()
    player.waitUntilExit()
    if CommandLine.arguments.contains("--game") {
      try await orbitReplay(disk, folder: mount.child(orbit.name))
    }
    try check(try DriveCache(root: disk.cache).bytesUsed < 8 << 20, "Large persistent read cache")
    try disk.eject()
    process.waitUntilExit()
    try check((try? workspace.resolve(disk)) == nil, "Disconnected code resolved")
    print(
      "PASS signed cloud app, random asset read, scoped read-only mount, eject and offline rejection"
    )
  }
}

extension CloudChecks {
  @MainActor static func orbitReplay(_ disk: CloudDisk, folder: URL) async throws {
    let game = try CloudWorkspace(folder, game: folder.child("Orbit Relay.app"), disk: disk)
    let (worker, url) = try disk.streamGame(game)
    defer { try? disk.gameDisk.eject() }
    let token = UUID().uuidString
    let report = fm.temporaryDirectory.child("Orbit-" + token)
    let shot = report.appendingPathExtension("png")
    defer {
      try? fm.removeItem(at: report)
      try? fm.removeItem(at: shot)
    }
    let player = try await CloudWorkspace.launchGame(
      url, folder: disk.streamedFolder, arguments: ["--replay", token])
    defer { if !player.isTerminated { player.terminate() } }
    try check(
      player.bundleURL?.resolvingSymlinksInPath().path == url.resolvingSymlinksInPath().path,
      "Unexpected local game process")
    let started = Date()
    while !player.isTerminated && Date().timeIntervalSince(started) < 60 {
      try await Task.sleep(for: .milliseconds(200))
      if let message = try? String(contentsOf: report, encoding: .utf8), message.contains("failed")
      {
        throw Problem(message)
      }
    }
    let message = (try? String(contentsOf: report, encoding: .utf8)) ?? "No replay report"
    try check(
      player.isTerminated && message == "Won sectors 1 and 2 in 5 and 8 moves · 6 stars"
        && shot.exists, message)
    try Data(contentsOf: shot).write(
      to: URL(fileURLWithPath: fm.currentDirectoryPath).child(".build/OrbitRelay.png"),
      options: .atomic)
    try disk.gameDisk.eject()
    worker.waitUntilExit()
    print("PASS Orbit Relay on network mount · " + message)
  }
}
