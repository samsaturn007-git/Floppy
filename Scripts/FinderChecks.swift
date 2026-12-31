import AVFoundation
import Core
import Foundation

extension CloudChecks {
  static func media(_ disk: inout CloudDisk) async throws {
    let env = ProcessInfo.processInfo.environment
    let root = URL(fileURLWithPath: env["FLOPPY_MEDIA_ROOT"]!)
    let port = UInt16(env["FLOPPY_MEDIA_PORT"]!)!
    let account = DriveAccount(name: "Media", provider: .webDAV)
    disk.testCA = root.child("ca.crt")
    let drive = disk
    _ = try drive.add(account, endpoint: "https://127.0.0.1:\(port)/dav/",
                      user: "media", password: UUID().uuidString)
    defer { if !drive.mounted { _ = try? drive.remove(account) } }
    let process = try drive.start(limit: 1, streamReads: env["FLOPPY_MEDIA_CACHE"] != "1", readOnly: true)
    defer { try? drive.eject() }
    let url = drive.mount.child("Media/Movie.mp4")
    let size = try Stamp(url).size
    func wire() throws -> Int64 {
      Int64(try String(contentsOf: root.child("bytes"), encoding: .utf8)) ?? -1
    }
    try check(try size >= 20_000_000_000 && wire() == 0, "Browse fetched content")
    // Release all AVFoundation file owners before requesting normal eject.
    func decode() async throws -> (Duration, Duration) {
      let started = ContinuousClock.now
      let (item, duration) = try await CloudVideo.prepare(url)
      try check(duration > 18000, "Unexpected H.264 duration")
      let asset = await item.asset
      let generator = AVAssetImageGenerator(asset: asset)
      generator.requestedTimeToleranceBefore = .zero
      generator.requestedTimeToleranceAfter = .zero
      let frame = try await generator.image(at: .zero)
      let first = ContinuousClock.now - started
      let initial = try wire()
      try check(frame.image.width == 1280 && initial > 0 && initial < 32 << 20, "Initial media read exceeded budget")
      print("First decoded frame", first, "wire payload", initial, "disk", try DriveCache(root: drive.cache).bytesUsed)
      var seed: UInt64 = 0xafd95
      var seeks = [Duration]()
      for _ in 0..<100 {
        seed = seed &* 6364136223846793005 &+ 1
        let time = CMTime(value: Int64(seed % UInt64((duration - 1) * 24)), timescale: 24)
        let start = ContinuousClock.now
        let image = try await generator.image(at: time)
        seeks.append(ContinuousClock.now - start)
        try check(image.image.height == 720 && abs(image.actualTime.seconds - time.seconds) < 0.042,
                  "Seek returned the wrong frame")
      }
      let p95 = seeks.sorted()[94]
      print("100 exact video seeks · p95", p95, "maximum", seeks.max()!, "payload", try wire(),
            "disk", try DriveCache(root: drive.cache).bytesUsed)
      generator.cancelAllCGImageGeneration()
      asset.cancelLoading()
      return (first, p95)
    }
    let (first, p95) = try await decode()
    // An HTTP 200 must never populate a random offset or become a pin.
    let refused = drive.mount.child("Media/Full.mp4")
    let input = try readHandle(refused)
    try input.seek(toOffset: 8_000_000_000)
    let data = try? input.read(upToCount: 128)
    try input.close()
    try check(data == nil && (try drive.offlineCopies()).isEmpty, "Full response was accepted")
    try await eventually("Missing consent fallback") { drive.activity()?.ranges?[account.id.uuidString] == true }
    try check((try? drive.keepOffline(refused, limit: 1 << 30, operation: DriveRead())) == nil,
              "Insufficient budget admitted a full download")
    print("PASS full-response fallback blocked, Keep Offline offered, 1 GiB budget rejected")
    try await eventually("AVFoundation did not release the test movie") {
      if drive.mounted { try? drive.eject() }
      return !drive.mounted
    }
    process.waitUntilExit()
    try check(first < .seconds(3) && p95 < .seconds(2), "R2 target missed")
  }

  static func routes(_ disk: CloudDisk) async throws {
    let source = disk.root.parent.child("Source")
    try fm.createDirectory(at: source, withIntermediateDirectories: true)
    let journal = try Journal(disk.root.parent.child("Journal"))
    let items = try disk.add(DriveAccount(name: "Legacy", provider: .folder, source: source))
    let file = disk.mount.child("Legacy/Original.txt")
    let bytes = Data("build 35 fixture".utf8)
    try bytes.write(to: source.child(file.name))
    let link = disk.root.parent.child("Old shortcut")
    try fm.createSymbolicLink(atPath: link.path, withDestinationPath: file.path)
    let volume = try FinderVolume("Test")
    func change(_ from: Bool, _ accounts: [DriveAccount]) throws -> FinderRoute {
      try disk.switchFinder(accounts: accounts, from: from, limit: 1, volume: volume, days: 1, journal: journal)
    }
    try check(try disk.route(for: items) == nil, "A legacy profile has no route record")
    let stalled = Process()
    stalled.executableURL = URL(fileURLWithPath: "/bin/sleep")
    stalled.arguments = ["15"]
    try stalled.run()
    defer { if stalled.isRunning { stalled.terminate() } }
    let began = ContinuousClock.now
    try disk.withMountLock {
      try check((try? disk.finishFinderProbe(stalled, grace: .milliseconds(100))) == nil,
                "A stalled probe was accepted")
    }
    try await eventually("Detached read-only probe did not stop", seconds: 3) { !stalled.isRunning }
    try check(try ContinuousClock.now - began < .seconds(4) && disk.route(for: items) == nil,
              "Probe timeout changed the route or blocked shutdown")
    print("PASS bounded shutdown of a stalled read-only probe without changing the route")
    let original = try disk.start(limit: 1)
    defer { try? disk.eject() }
    try check(try Data(contentsOf: link) == bytes, "Legacy shortcut unavailable")
    let revised = try disk.label(items[0], as: "Home")
    try check(try revised.first?.id == items.first?.id && revised.first?.name == "Legacy" &&
      disk.accounts().first?.displayName == "Home" && Data(contentsOf: link) == bytes, "Label broke the path")
    try bytes.write(to: disk.mount.child("Legacy/Pending.txt"))
    try check((try? change(false, revised)) == nil && (try? disk.start(limit: 1)) == nil &&
              (try? disk.eject()) == nil && disk.mounted, "Busy switch or second writer admitted")
    try await drain(disk)
    try disk.eject()
    original.waitUntilExit()
    try check(try Data(contentsOf: source.child("Pending.txt")) == bytes, "Unverified pending save")
    try check((try? change(false, items)) == nil, "Stale account approval reused")
    try disk.withAccountLock(revised[0].id) {
      try check((try? change(false, revised)) == nil, "Switched during an active archive")
    }
    for stream in [true, false] {
      let result = try change(!stream, revised)
      try check(try result.stream == stream && result.previous != stream &&
                disk.route(for: disk.accounts()) == result && !disk.mounted && !disk.ownerRunning,
                "Route did not commit cleanly")
      let next = try disk.start(limit: 1, streamReads: stream)
      try check(try Data(contentsOf: link) == bytes && (try? disk.start(limit: 1)) == nil, "Missing shortcut or duplicate writer")
      try disk.eject()
      next.waitUntilExit()
    }
    try check((try? disk.add(DriveAccount(name: "Duplicate", provider: .folder, source: source))) == nil,
      "A second account claimed the same tree")
    print("PASS legacy folder, label, queued save, exclusive mount, stale approval, read-only probe, switch and rollback")
  }
}
