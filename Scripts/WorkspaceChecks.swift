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
      int main(void) { FILE *file = fopen("\(marker.path)", "w"); if (!file) return 1; return fclose(file); }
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
      let result = try reloaded.restore(snapshot, to: backupDestination, disk: disk, job: job)
      if entry.kind == .code {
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
