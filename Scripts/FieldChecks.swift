import AVFoundation
@_spi(Checks) import Core
import Foundation

// A local test CA applies to these two requests only. The app's trust store,
// redirect policy and URLSession behavior for real users stay unchanged.
private final class LocalLoginTransport: URLProtocol, @unchecked Sendable {
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func stopLoading() {}
  override func startLoading() {
    do {
      let env = ProcessInfo.processInfo.environment
      guard let url = request.url, url.scheme == "https", url.host == "127.0.0.1",
        let server = env["FLOPPY_TEST_SERVER"], url.absoluteString.hasPrefix(server + "/"),
        let cert = env["FLOPPY_DRIVE_CA"], request.httpMethod == "POST"
      else {
        throw Problem("Invalid local test URL.")
      }
      let process = Process()
      process.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
      process.arguments = [
        "-q", "--silent", "--noproxy", "*", "--max-time", "15", "--cacert", cert,
        "-A", "Floppy for macOS", "-H", "Accept: application/json", "--data-binary", "@-",
        "-w", "%{http_code}", url.absoluteString,
      ]
      let pipe = Pipe()
      let input = Pipe()
      process.standardOutput = pipe
      process.standardInput = input
      try process.run()
      var body = request.httpBody ?? Data()
      if body.isEmpty, let stream = request.httpBodyStream {
        stream.open()
        defer { stream.close() }
        var buffer = [UInt8](repeating: 0, count: 8192)
        let count = stream.read(&buffer, maxLength: buffer.count)
        if count > 0 { body.append(contentsOf: buffer.prefix(count)) }
      }
      try input.fileHandleForWriting.write(contentsOf: body)
      try input.fileHandleForWriting.close()
      let bytes = pipe.fileHandleForReading.readDataToEndOfFile()
      process.waitUntilExit()
      guard process.terminationStatus == 0,
        let code = Int(String(decoding: bytes.suffix(3), as: UTF8.self)),
        let result = HTTPURLResponse(
          url: url, statusCode: code, httpVersion: nil, headerFields: nil)
      else { throw Problem("Local TLS request failed.") }
      client?.urlProtocol(self, didReceive: result, cacheStoragePolicy: .notAllowed)
      client?.urlProtocol(self, didLoad: bytes.dropLast(3))
      client?.urlProtocolDidFinishLoading(self)
    } catch { client?.urlProtocol(self, didFailWithError: error) }
  }
}

extension CloudChecks {
  static func checkPrivateMount(_ disk: CloudDisk, _ helper: Process,
                                name: String = "Floppy") throws -> URL {
    struct Record: Decodable { let socket: UUID }
    let id = try JSONDecoder().decode(Record.self,
      from: Data(contentsOf: disk.root.child("MountOwner.json"))).socket
    let socket = CloudDisk.socketURL(id)
    var info = stat()
    for dir in [disk.root, disk.cache, socket.parent] {
      try check(lstat(dir.path, &info) == 0 && info.st_uid == geteuid()
        && info.st_mode & S_IFMT == S_IFDIR && info.st_mode & 0o777 == 0o700,
        "Cloud Drive folder missing owner-only permissions")
    }
    try check(lstat(socket.path, &info) == 0 && info.st_uid == geteuid()
      && info.st_mode & S_IFMT == S_IFSOCK && info.st_mode & 0o777 == 0o600,
      "Private socket missing or accessible to another user")
    var volume = statfs()
    try check(statfs(disk.mount.path, &volume) == 0 && !disk.legacyMount, "Unexpected mount")
    let source = withUnsafeBytes(of: &volume.f_mntfromname) {
      String(cString: $0.baseAddress!.assumingMemoryBound(to: CChar.self))
    }
    try check(source == "<" + socket.path + ">:/" + name, "Unexpected NFS source")
    let flags = UInt32(MNT_NODEV | MNT_NOEXEC | MNT_NOSUID | MNT_DONTBROWSE)
    try check(volume.f_flags & flags == flags, "Raw server visible or unsafe mount options")
    let label = try disk.mount.resourceValues(forKeys: [.volumeLocalizedNameKey])
    try check(label.volumeLocalizedName == name, "Unexpected Finder volume name")
    func descriptors(_ flags: [String]) throws -> (Int32, String) {
      let p = Process(), output = Pipe()
      p.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
      p.arguments = ["-nP", "-a", "-p", String(helper.processIdentifier)] + flags
      p.standardOutput = output
      try p.run()
      let data = output.fileHandleForReading.readDataToEndOfFile()
      p.waitUntilExit()
      return (p.terminationStatus, String(decoding: data, as: UTF8.self))
    }
    let local = try descriptors(["-U"])
    let tcp = try descriptors(["-iTCP", "-sTCP:LISTEN"])
    try check(local.0 == 0 && local.1.contains(socket.path) && tcp.0 == 1 && tcp.1.isEmpty,
      "Expected a private socket and no TCP listener")
    print("PASS owner-only socket, private folders, mounted source and no TCP listener")
    return socket.parent
  }

  static func pressure(_ disk: CloudDisk) async throws {
    let source = disk.root.parent.child("Pressure")
    try fm.createDirectory(at: source, withIntermediateDirectories: true)
    let size = 230 * block
    for i in 0..<5 {
      let h = try createHandle(source.child("Part-\(i).bin"))
      try h.truncate(atOffset: UInt64(size))
      try h.close()
    }
    _ = try disk.add(DriveAccount(name: "Local", provider: .folder, source: source))
    let worker = try disk.start(limit: 1)
    defer { try? disk.eject() }
    let folder = disk.mount.child("Local")
    for i in 0..<5 {
      let h = try readHandle(folder.child("Part-\(i).bin"))
      var count = 0
      while let data = try h.read(upToCount: 4 * block), !data.isEmpty { count += data.count }
      try h.close()
      try check(count == size, "Partial cache pressure read")
    }
    let before = try DriveCache(root: disk.cache)
    print("Cache data bytes after reading five files", before.bytesUsed)
    try await eventually("Clean files failed to age out under cache pressure", seconds: 100) {
      let c = try DriveCache(root: disk.cache)
      return c.bytesUsed <= 1024 * block && !c.recent.contains { $0.id.hasSuffix("Part-0.bin") }
        && c.recent.contains { $0.id.hasSuffix("Part-4.bin") }
    }
    let after = try DriveCache(root: disk.cache)
    try check(try DriveCache.names(in: source).count == 5, "Cache eviction changed source files")
    try disk.eject()
    worker.waitUntilExit()
    print(
      "PASS 1 GiB cache target, oldest evicted, newest available, sources intact, remaining bytes",
      after.bytesUsed)
  }

  static func nextcloud(_ original: CloudDisk) async throws {
    let env = ProcessInfo.processInfo.environment
    guard let server = env["FLOPPY_TEST_SERVER"], let ca = env["FLOPPY_DRIVE_CA"],
      let python = env["FLOPPY_TEST_PYTHON"], let login = env["FLOPPY_TEST_SCRIPT"],
      let user = env["FLOPPY_TEST_ID"], server.hasPrefix("https://127.0.0.1:")
    else {
      throw Problem("Use Scripts/live-nextcloud.py for this check.")
    }
    var disk = original
    disk.testCA = URL(fileURLWithPath: ca)
    try disk.prepare()
    var client = try NextcloudLogin(server: server + "/index.php/apps/files/files/1?dir=/")
    client.useFixture(LocalLoginTransport.self)
    func authenticate() async throws -> NextcloudLogin.Access {
      let browser = Process()
      defer { if browser.isRunning { browser.terminate() } }
      let grant = try await client.authorize { url in
        do {
          let pipe = Pipe()
          browser.executableURL = URL(fileURLWithPath: python)
          browser.arguments = [login, "--approve"]
          browser.standardInput = pipe
          try browser.run()
          try pipe.fileHandleForWriting.write(contentsOf: Data(url.absoluteString.utf8))
          try pipe.fileHandleForWriting.close()
          return true
        } catch { return false }
      }
      browser.waitUntilExit()
      try check(
        browser.terminationStatus == 0 && grant.username == user
          && grant.appPassword != env["FLOPPY_TEST_PASSWORD"], "Invalid Nextcloud grant.")
      return grant
    }
    let grant = try await authenticate()
    print("PASS real Nextcloud browser consent, pending poll and distinct app password")
    var account = DriveAccount(name: "Nextcloud", provider: .nextcloud)
    let accounts = try disk.add(
      account, endpoint: grant.endpoint.absoluteString,
      user: grant.username, password: grant.appPassword)
    defer {
      try? disk.eject()
      if !disk.mounted, (try? disk.accounts().contains(account)) == true {
        _ = try? disk.remove(account)
      }
    }
    let folder = disk.mount.child(account.name)
    let title = "Décembre 2026.txt"
    let remote = folder.child(title)
    let one = Data("From Nextcloud".utf8)
    let two = Data("Saved in Finder".utf8)
    var worker = try disk.start(limit: 1)
    try check(try Data(contentsOf: remote) == one, "Missing incoming Nextcloud file")
    try two.write(to: remote, options: .atomic)
    let notes = folder.child("Project")
    try fm.createDirectory(at: notes, withIntermediateDirectories: false)
    let bytes = Data(repeating: 71, count: 2_097_325)
    try bytes.write(to: notes.child("Large.bin"))
    try await drain(disk)
    let index = try CloudSearch(disk: disk).refresh(accounts)
    try check(try DriveCache(root: disk.cache).conflicts.isEmpty, "Spurious Nextcloud conflict after save")
    try check(index.contains { $0.relative == title && $0.size == two.count },
      "Nextcloud listing missed the updated text")
    try check(
      index.contains { $0.relative == "Project/Large.bin" && $0.size == bytes.count },
      "Missing Nextcloud listing")
    let archived = disk.root.parent.child("Travel.pdf")
    try bytes.write(to: archived)
    let batch = UUID()
    let item = try Item(archived)
    let db = try Journal(disk.root.parent.child("History"))
    var transfer = try CloudPlacement(file: item, root: archived.parent, batch: batch,
      account: account.id, accountName: account.name, provider: account.provider.rawValue,
      move: true, protected: [])
    try db.save(transfer)
    try disk.withArchiveLock(account: account) {
      try transfer.execute(in: db, backend: $0, protected: [])
    }
    guard transfer.finished, transfer.verifiedAt != nil, let record = transfer.trashID,
      let entry = try db.load(TrashRecord.self).first(where: { $0.id == record }) else {
      throw Problem("Missing verified offload receipt")
    }
    defer { if entry.canPutBack && entry.destination.exists { try? entry.restore(db) } }
    try entry.restore(db)
    try check(try Data(contentsOf: archived) == bytes, "Restored original changed")
    if let signal = env["FLOPPY_TEST_PAUSE"] {
      let marker = URL(fileURLWithPath: signal)
      try check(marker.parent == URL(fileURLWithPath: ca).parent && marker.name == "pause"
        && marker.parent.name.hasPrefix("floppy-nc-"), "Wrong interruption fixture")
      let video = archived.parent.child("Mountains.mov")
      let payload = Data(repeating: 0x37, count: 10 * block)
        + Data(repeating: 0x56, count: 10 * block) + Data(repeating: 0xe1, count: 13257)
      try payload.write(to: video)
      var job = try CloudPlacement(file: Item(video), root: video.parent, batch: UUID(),
        account: account.id, accountName: account.name, provider: account.provider.rawValue,
        move: true, protected: [])
      try db.save(job)
      do {
        try disk.withArchiveLock(account: account) { try job.execute(in: db, backend: $0, protected: []) }
        throw Problem("Second part did not pause")
      } catch let response as ProviderFailure where response.status == 503 {}
      let journal = try Journal(disk.root.parent.child("History"))
      guard var restored = try journal.entry(CloudPlacement.self, id: job.id),
            restored.resumable, restored.acknowledgedBytes == Int64(10 * block), restored.issue == .waiting,
            let pause = try journal.load(ArchivePause.self).first?.until else {
        throw Problem("Missing durable Nextcloud checkpoint")
      }
      try fm.removeItem(at: marker)
      let renewal = try await authenticate()
      try check(renewal.appPassword != grant.appPassword, "Nextcloud reused its original grant")
      try disk.suspendForSignIn(account)
      worker.waitUntilExit()
      let replacement = try disk.renew(account, endpoint: renewal.endpoint.absoluteString,
        user: renewal.username, password: renewal.appPassword)[0]
      try check(replacement.id == job.account && replacement.remote != account.remote,
                "Signing in again changed the Nextcloud account")
      account = replacement
      worker = try disk.start(limit: 1)
      try CloudPlacement.signedIn(account: account.id, in: journal)
      try check(try journal.load(ArchivePause.self).first?.until == pause,
                "New credential bypassed the server deadline")
      print("PASS Nextcloud obtained a fresh browser grant mid-transfer and preserved its retry deadline")
      try await Task.sleep(for: .seconds(max(0, pause.timeIntervalSinceNow) + 0.2))
      try disk.withArchiveLock(account: account) { archive in
        try restored.execute(in: journal, backend: archive, protected: [], recovering: true, automatic: true)
        try check(try restored.finished && restored.trashID == nil && archive.acknowledged(restored) == nil
          && Data(contentsOf: video) == payload && Data(contentsOf: disk.mount.child(restored.path)) == payload,
          "Resumed Nextcloud copy differs or moved the original")
      }
      print("PASS interrupted Nextcloud transfer resumed from a new helper and preserved original")
    }
    try disk.eject()
    worker.waitUntilExit()
    let fresh = try disk.start(limit: 1)
    try check(try Data(contentsOf: remote) == two, "Edited Nextcloud text changed on remount")
    try check(try Data(contentsOf: disk.mount.child(transfer.path)) == bytes,
      "Nextcloud archive changed on remount")
    try check(disk.testKey != nil && server.hasPrefix("https://127.0.0.1:") && user == "fieldtest",
              "Expected disposable Nextcloud server")
    let sibling = "Project/Review-" + UUID().uuidString + ".bin"
    let copy = folder.child(sibling)
    try bytes.write(to: copy, options: .withoutOverwriting)
    try await drain(disk)
    let candidate = DriveFile(account: account.id, relative: sibling, size: Int64(bytes.count))
    let keeper = DriveFile(account: account.id, relative: "Project/Large.bin", size: Int64(bytes.count))
    try check(try disk.compareOnline(candidate, keeper, account: account, operation: DriveRead()),
              "Equal Nextcloud files compared differently")
    let reviewed = try disk.reviewRemoval(candidate, account: account)
    let proof = try disk.verifyKeeper(keeper, for: candidate, account: account, approval: reviewed, operation: DriveRead())
    try check(reviewed.Action == "delete" && reviewed.Fingerprint.count == 64, "Missing guarded Nextcloud action")
    try check((try? disk.removeReviewed(candidate, account: account, approval: reviewed, journal: db)) == nil,
              "Allowed deletion with mounted writer")
    try Data(repeating: 44, count: bytes.count).write(to: copy)
    try await drain(disk)
    try check(try !disk.compareOnline(candidate, keeper, account: account, operation: DriveRead()),
              "Accepted changed same-size duplicate")
    try disk.eject()
    fresh.waitUntilExit()
    try check((try? disk.removeReviewed(candidate, account: account, approval: reviewed, journal: db)) == nil,
              "Stale approval removed a replacement")
    let changed = try disk.reviewRemoval(candidate, account: account)
    try check(changed != reviewed, "Changed revision was not detected")
    try check((try? disk.removeReviewed(candidate, account: account, approval: changed, journal: db, keeper: proof)) == nil,
              "Reused duplicate proof after a candidate revision changed")
    try disk.removeReviewed(candidate, account: account, approval: changed, journal: db)
    let retained = try disk.listing(account)
    try check(try !retained.contains { $0.Path == sibling } && retained.contains { $0.Path == keeper.relative }
              && db.load(CloudRemoval.self).filter(\.confirmed).count == 1, "Wrong removal or missing receipt")
    print("PASS Nextcloud duplicate readback, mounted refusal, changed revision, conditional removal and keeper")
    _ = try disk.remove(account)
    print(
      "PASS Nextcloud encrypted connection, mount, edits, listing, verified offload, Trash, undo, remount and disconnect"
    )
  }

  @MainActor
  static func studio(_ original: CloudDisk) async throws {
    let env = ProcessInfo.processInfo.environment
    guard let port = env["FLOPPY_STUDIO_PORT"], Int(port) != nil, let ca = env["FLOPPY_DRIVE_CA"],
      let ffmpeg = env["FLOPPY_TEST_FFMPEG"]
    else { throw Problem("Use Scripts/live-studio.py") }
    var disk = original
    disk.testCA = URL(fileURLWithPath: ca)
    let account = DriveAccount(name: "Studio", provider: .webDAV)
    let output = disk.root.parent.child("Exports")
    try fm.createDirectory(at: output, withIntermediateDirectories: true)
    _ = try disk.add(DriveAccount(name: "Exports", provider: .folder, source: output))
    let accounts = try disk.add(
      account, endpoint: "https://127.0.0.1:\(port)/dav/",
      user: "fixture", password: UUID().uuidString)
    defer {
      try? disk.eject()
      if !disk.mounted { _ = try? disk.remove(account) }
    }
    let names = try CloudSearch(disk: disk).refresh(accounts)
    guard let file = names.first(where: { $0.name == "Studio.mp4" }), file.size >= 40_000_000_000
    else { throw Problem("Missing 40 GB movie") }
    let worker = try disk.start(limit: 1)
    let movie = try file.resolve(in: disk, accounts: accounts)
    try check(try DriveCache(root: disk.cache).bytesUsed == 0, "Listing used movie data")
    do {
      if env["FLOPPY_STUDIO_PLAYBACK"] == "1" {
        try await playback(movie, disk: disk)
      }
      let seconds = try await seek(movie, disk: disk)
      try await cut(movie, seconds: seconds, ffmpeg: ffmpeg, disk: disk, output: output)
    } catch {
      // Let the main run loop finish releasing the player on assertion failures.
      try? await Task.detached { try original.eject() }.value
      throw error
    }
    try await Task.detached { try original.eject() }.value
    worker.waitUntilExit()
    print("PASS eject immediately after finishing the edit")
  }

  @MainActor static func playback(_ movie: URL, disk: CloudDisk) async throws {
    let clock = ContinuousClock()
    let opened = clock.now
    let (item, seconds) = try await CloudVideo.prepare(movie)
    let output = AVPlayerItemVideoOutput(pixelBufferAttributes: nil)
    item.add(output)
    let player = AVPlayer(playerItem: item)
    player.isMuted = true
    defer { CloudVideo.release(player) }
    var samples = [Double]()
    for i in 0..<30 {
      // Only the first position starts on a keyframe. Subsequent seeks must
      // decode the intervening frames while moving back and forth in time.
      let time = i == 0 ? 0 : floor((seconds - 4) * Double((i * 17) % 30) / 29) + 0.625
      let start = i == 0 ? opened : clock.now
      if i > 0 {
        let target = CMTime(seconds: time, preferredTimescale: 600)
        let ready = await player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
        try check(ready, "Playback seek was interrupted")
      }
      player.play()
      var frames = 0
      var first: ContinuousClock.Instant?
      let watch = i == 0 ? 15.0 : 0.5
      while start.duration(to: clock.now) < .seconds(watch + 10) {
        if let error = item.error { throw error }
        let point = player.currentTime()
        if point.seconds >= time - 0.05 && point.seconds < time + watch + 1,
          output.hasNewPixelBuffer(forItemTime: point),
          let frame = output.copyPixelBuffer(forItemTime: point, itemTimeForDisplay: nil)
        {
          if first == nil {
            first = clock.now
            let d = start.duration(to: clock.now).components
            samples.append(Double(d.seconds) * 1000 + Double(d.attoseconds) / 1e15)
            try check(
              CVPixelBufferGetWidth(frame) == 3840 && CVPixelBufferGetHeight(frame) == 2160,
              "Unexpected playback size")
          }
          frames += 1
          if point.seconds >= time + watch { break }
        }
        try await Task.sleep(for: .milliseconds(10))
      }
      if ProcessInfo.processInfo.environment["FLOPPY_TRACE_STUDIO"] != nil {
        print(
          "Playback at", time, "advanced", player.currentTime().seconds - time,
          "frames", frames, "elapsed", start.duration(to: clock.now), "rate", player.rate,
          "waiting", player.reasonForWaitingToPlay?.rawValue ?? "no")
        fflush(stdout)
      }
      player.pause()
      try check(
        frames >= Int(watch * 18) && player.currentTime().seconds >= time + watch,
        "4K playback stalled near \(time) seconds after \(frames) frames")
      if i == 0, let first {
        print("PASS 15 s playback,", frames, "frames in", first.duration(to: clock.now))
      }
    }
    let cache = try DriveCache(root: disk.cache)
    try check(cache.recent.isEmpty, "Partial movie was advertised as available offline")
    print(
      "PASS 30 playback positions with paced HTTPS,", timings(samples), "cache", cache.bytesUsed)
  }

  private static func timings(_ samples: [Double]) -> String {
    let sorted = samples.sorted()
    let median = (sorted[14] + sorted[15]) / 2
    return String(format: "first/median/p95 ms %.1f %.1f %.1f", samples[0], median, sorted[28])
  }

  @MainActor static func seek(_ movie: URL, disk: CloudDisk) async throws -> Double {
    let clock = ContinuousClock()
    let started = clock.now
    let (item, seconds) = try await CloudVideo.prepare(movie)
    let asset = item.asset
    try check(seconds > 6000, "Short movie")
    let images = AVAssetImageGenerator(asset: asset)
    images.requestedTimeToleranceAfter = .zero
    images.requestedTimeToleranceBefore = .zero
    var samples = [Double]()
    for i in 0..<30 {
      let time = Int((seconds - 2) * Double((i * 13) % 30) / 29)
      let start = i == 0 ? started : clock.now
      let frame = try await images.image(at: CMTime(seconds: Double(time), preferredTimescale: 600))
      try check(
        frame.image.width == 3840 && frame.image.height == 2160
          && abs(frame.actualTime.seconds - Double(time)) < 0.05, "Incorrect 4K seek")
      let elapsed = start.duration(to: clock.now).components
      samples.append(Double(elapsed.seconds) * 1000 + Double(elapsed.attoseconds) / 1e15)
    }
    let cache = try DriveCache(root: disk.cache)
    try check(cache.recent.isEmpty && cache.bytesUsed < 1024 * block, "Incorrect offline contents")
    print(
      "PASS 30 4K frames across", Int(seconds), "seconds,", timings(samples), "cache",
      cache.bytesUsed)
    images.cancelAllCGImageGeneration()
    asset.cancelLoading()
    return seconds
  }
  static func cut(_ movie: URL, seconds: Double, ffmpeg: String, disk: CloudDisk, output: URL)
    async throws
  {
    let encoder = Process()
    encoder.executableURL = URL(fileURLWithPath: ffmpeg)
    let target = disk.mount.child("Exports").child("Cut.mp4")
    encoder.arguments = [
      "-nostdin", "-loglevel", "error", "-ss", String(Int(seconds * 0.79)),
      "-i", movie.path, "-t", "1", "-c", "copy", target.path,
    ]
    try encoder.run()
    encoder.waitUntilExit()
    try check(encoder.terminationStatus == 0, "External cut failed")
    try await drain(disk)
    let result = AVURLAsset(url: output.child("Cut.mp4"))
    let clipDuration = try await result.load(.duration).seconds
    let frame = try await AVAssetImageGenerator(asset: result).image(at: .zero)
    try check(
      clipDuration >= 0.95 && clipDuration < 1.1 && frame.image.width == 3840,
      "Saved clip failed independent decoding")
    print(
      "PASS external FFmpeg seek, trim and mounted save, AVFoundation verified the uploaded cut")
  }
}

// Explicit opt-in only. Use the app's existing Keychain flow and an encrypted
// config copy. The private mount is read-only at both the NFS and VFS layers.
// Do not include account identifiers, filenames or file contents in the output.
extension CloudChecks {
  static func googleBrowse(helper: URL, rapid: Bool) async throws {
    let saved = CloudDisk.standard
    guard let google = try saved.accounts().first(where: { $0.provider == .google }) else {
      throw Problem("No Google Drive account in Floppy.")
    }
    let dir = fm.temporaryDirectory.appendingPathComponent("Floppy-Browse-" + UUID().uuidString,
                                                          isDirectory: true)
    let disk = CloudDisk(root: dir, binary: helper)
    try fm.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { if !disk.mounted { try? fm.removeItem(at: dir) } }
    _ = try Stamp(saved.config)
    try fm.copyItem(at: saved.config, to: disk.config)
    try JSONEncoder().encode([google]).write(to: disk.accountsURL)
    let worker = try disk.start(limit: 1, volume: FinderVolume("Floppy Browse Test"), readOnly: true)
    defer { if disk.mounted { try? disk.eject() } }
    var fs = statfs()
    try check(statfs(disk.mount.path, &fs) == 0 && fs.f_flags & UInt32(MNT_RDONLY) != 0,
              "Expected a read-only benchmark volume.")
    print("Mounted a separate read-only Google Drive volume")
    let root = disk.mount.appendingPathComponent(google.name, isDirectory: true)
    func list(_ folder: URL) throws -> ([String], Double) {
      let start = DispatchTime.now().uptimeNanoseconds
      let names = try DriveCache.names(in: folder)
      let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
      return (names, ms)
    }
    var nestedTimes = [Double](), repeats = [Double]()
    func sample(_ folder: URL, _ level: String) throws -> [URL] {
      var read: ([String], Double)
      do { read = try list(folder) } catch {
        try check(worker.isRunning, "Helper stopped during a read.")
        Thread.sleep(forTimeInterval: 2)
        read = try list(folder)
        print("Temporary read error recovered")
      }
      let expected = Set(read.0)
      let start = DispatchTime.now().uptimeNanoseconds
      var children = [URL]()
      for name in read.0.prefix(50) where !name.hasPrefix(".") {
        let path = folder.appendingPathComponent(name, isDirectory: false)
        var info = stat()
        try check(lstat(path.path, &info) == 0, "A metadata lookup failed.")
        if info.st_mode & S_IFMT == S_IFDIR {
          children.append(folder.appendingPathComponent(name, isDirectory: true))
        }
      }
      let attributes = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
      var times = [Double]()
      for _ in 0..<5 {
        let (names, time) = try list(folder)
        try check(Set(names) == expected, "Directory contents changed during the sample.")
        times.append(time)
      }
      if level == "Nested" {
        nestedTimes.append(read.1)
        repeats += times
      }
      print(level, read.0.count, "entries", String(format: "open %.2f ms · median repeat %.2f ms · attributes %.2f ms",
        read.1, times.sorted()[2], attributes))
      return children
    }
    let children = try sample(root, "Root")
    var paths = [root]
    // Model opening a folder after looking through the account root.
    print(rapid ? "Immediate descent" : "Two-second root pause")
    if !rapid { try await Task.sleep(for: .seconds(2)) }
    for child in children.prefix(4) {
      paths.append(child)
      for nested in try sample(child, "Child").prefix(2) {
        paths.append(nested)
        _ = try sample(nested, "Nested")
      }
    }
    try check(!nestedTimes.isEmpty, "No nested folders found in the sample.")
    print("Nested opens under 100 ms", nestedTimes.filter { $0 < 100 }.count, "of", nestedTimes.count)
    for _ in 0..<3 {
      try await withThrowingTaskGroup(of: Void.self) { group in
        for path in paths { group.addTask { _ = try DriveCache.names(in: path) } }
        try await group.waitForAll()
      }
    }
    for (name, values) in [("Nested first opens", nestedTimes), ("Nested repeats", repeats)] where !values.isEmpty {
      let sorted = values.sorted(), n = values.count
      let median = (sorted[(n - 1) / 2] + sorted[n / 2]) / 2
      print(name, n, String(format: "median %.2f ms · p95 %.2f ms", median, sorted[(95 * n - 1) / 100]))
    }
    print("Concurrent listings completed", paths.count * 3)
    try await Task.sleep(for: .seconds(11))
    _ = try sample(root, "Expired root")
    try check(worker.isRunning && disk.activity()?.pending == 0, "Unexpected helper state.")
    try disk.eject()
    worker.waitUntilExit()
    print("PASS Google Drive browsing, no queued writes and clean eject")
  }
}
