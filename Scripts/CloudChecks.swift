import AVFoundation
import Core
import CoreSpotlight
import SwiftUI

typealias Local<Value> = SwiftUI.State<Value>
func reveal(_ url: URL) {}

@main enum CloudChecks {
  // The payload is a real short 4K movie. A sparse QuickTime free-space atom
  // exercises 64-bit offsets without provisioning a 40 GB test disk.
  static let movieLength: UInt64 = 40_000_000_000
  static func largeMovie(_ source: URL, at url: URL) throws {
    let handle = try createHandle(url)
    defer { try? handle.close() }
    let movie = try Data(contentsOf: source)
    try handle.write(contentsOf: movie)
    var length = (movieLength - UInt64(movie.count)).bigEndian
    try handle.write(contentsOf: Data([0, 0, 0, 1]) + Data("free".utf8))
    try withUnsafeBytes(of: &length) { try handle.write(contentsOf: Data($0)) }
    try handle.seek(toOffset: movieLength - 3)
    try handle.write(contentsOf: Data("end".utf8))
  }
  @MainActor
  static func checkStreaming(_ disk: CloudDisk, file: DriveFile, accounts: [DriveAccount]) async throws {
    let url = try file.resolve(in: disk, accounts: accounts)
    try check(UInt64(file.size) == movieLength, "Incorrect movie length")
    let before = try DriveCache(root: disk.cache)
    try check(before.bytesUsed == 0, "Metadata lookup fetched content")
    let clock = ContinuousClock()
    let started = clock.now
    let (item, duration) = try await CloudVideo.prepare(url)
    try check(duration > 1, "Missing duration")
    let output = AVPlayerItemVideoOutput(pixelBufferAttributes: nil)
    item.add(output)
    let player = AVPlayer(playerItem: item)
    player.isMuted = true
    defer { CloudVideo.release(player) }
    player.play()
    var decoded = false
    while started.duration(to: clock.now) < .seconds(15) {
      if let error = item.error { throw error }
      let time = player.currentTime()
      if output.hasNewPixelBuffer(forItemTime: time),
        let frame = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil)
      {
        try check(CVPixelBufferGetWidth(frame) == 3840 && CVPixelBufferGetHeight(frame) == 2160,
                  "Unexpected playback resolution")
        decoded = true
        break
      }
      try await Task.sleep(for: .milliseconds(10))
    }
    try check(decoded, "No 4K frame from the player")
    let elapsed = started.duration(to: clock.now)
    try await eventually("Playback stalled", seconds: 5) { player.currentTime().seconds >= 0.5 }
    player.pause()
    let input = try readHandle(url)
    defer { try? input.close() }
    try input.seek(toOffset: movieLength - 3)
    try check(try input.read(upToCount: 3) == Data("end".utf8), "Wrong bytes at 40 GB")
    let used = try DriveCache(root: disk.cache)
    try check(used.bytesUsed > 0 && used.bytesUsed < 16 * block && used.recent.isEmpty,
      "Large movie fetched too much or marked complete")
    print("PASS sparse 40 GB MOV, 4K frame in", elapsed, "cache data bytes", used.bytesUsed)
  }
  static func movie(_ url: URL) async throws {
    let w = 3840
    let h = 2160
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(
      mediaType: .video,
      outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
        AVVideoCompressionPropertiesKey: [AVVideoMaxKeyFrameIntervalKey: 6],
      ])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
      assetWriterInput: input,
      sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
      ])
    writer.add(input)
    try check(writer.startWriting(), "writer start")
    writer.startSession(atSourceTime: .zero)
    for i in 0..<36 {
      while !input.isReadyForMoreMediaData {
        try check(writer.status == .writing, "frame failed")
        try await Task.sleep(for: .milliseconds(10))
      }
      var out: CVPixelBuffer?
      CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &out)
      guard let frame = out else { throw Problem("buffer allocation failed") }
      CVPixelBufferLockBaseAddress(frame, [])
      memset(CVPixelBufferGetBaseAddress(frame), Int32(i * 6), CVPixelBufferGetDataSize(frame))
      CVPixelBufferUnlockBaseAddress(frame, [])
      try check(
        adaptor.append(frame, withPresentationTime: CMTime(value: Int64(i), timescale: 12)),
        "write frame")
    }
    input.markAsFinished()
    await writer.finishWriting()
    try check(writer.status == .completed, "finish movie")
  }
  static func drain(_ disk: CloudDisk) async throws {
    for _ in 0..<45 {
      try await Task.sleep(for: .seconds(1))
      if let c = try? DriveCache(root: disk.cache), c.pending == 0, disk.activity()?.pending == 0 {
        return
      }
    }
    throw Problem("Timed out waiting for queued writes")
  }
  static func eventually(_ failure: String, seconds: Int = 18, _ condition: () throws -> Bool)
    async throws
  {
    for _ in 0..<(seconds * 5) {
      if (try? condition()) == true { return }
      try await Task.sleep(for: .milliseconds(200))
    }
    throw Problem(failure)
  }

  static func checkLive(_ disk: CloudDisk, account: DriveAccount, source: URL, dav: URL?)
    async throws
  {
    let folder = disk.mount.child(account.name)
    try await eventually("Missing live queue or quota") {
      guard let state = disk.activity() else { return false }
      return state.pending == 0 && (state.space[account.remote]?.total ?? 0) > 0
    }
    try check(disk.activity(now: Date().addingTimeInterval(60)) == nil, "Stale report accepted")
    let misplaced = disk.mount.child("misplaced.txt")
    try check(
      (try? Data("never".utf8).write(to: misplaced)) == nil && !misplaced.exists,
      "Virtual root accepted an unrouteable write")
    let initial = Data("alpha".utf8)
    let updated = Data("bravo".utf8)
    try initial.write(to: folder.child("edit.txt"))
    try await eventually("Missing live queue", seconds: 3) { (disk.activity()?.pending ?? 0) > 0 }
    try await drain(disk)
    let direct = source.child("edit.txt")
    try check(try Data(contentsOf: direct) == initial, "Save failed")
    let mounted = folder.child("edit.txt")
    try check(try Data(contentsOf: mounted) == initial, "Missing cached version")
    try check(!folder.child("incoming.txt").exists, "Unexpected inbound file")
    if let dav {
      try initial.write(to: disk.mount.child("Server/external.txt"))
      try await drain(disk)
      try check(try Data(contentsOf: dav.child("external.txt")) == initial, "Initial WebDAV PUT")
      try check(
        try Data(contentsOf: disk.mount.child("Server/external.txt")) == initial,
        "Initial WebDAV cache")
    }
    // WebDAV timestamps can have one-second resolution. Do not signal the mount.
    try await Task.sleep(for: .milliseconds(1100))
    try updated.write(to: direct)
    try updated.write(to: source.child("incoming.txt"))
    if let dav { try updated.write(to: dav.child("external.txt")) }
    let began = Date()
    try await eventually("Stale same-size edit or missed inbound file on the live mount") {
      let names = try fm.contentsOfDirectory(atPath: folder.path)
      return try names.contains("incoming.txt") && Data(contentsOf: mounted) == updated
        && Data(contentsOf: folder.child("incoming.txt")) == updated
    }
    if dav != nil {
      try await eventually("WebDAV returned stale bytes after same-size edit") {
        try Data(contentsOf: disk.mount.child("Server/external.txt")) == updated
      }
    }
    print(
      "PASS protected root, live quota and queue, same-size inbound edits without remount in",
      String(format: "%.1f s", Date().timeIntervalSince(began)))
    try fm.moveItem(at: direct, to: source.child("renamed.txt"))
    try fm.removeItem(at: source.child("incoming.txt"))
    try disk.refresh()
    try await eventually("Refresh missed remote rename or deletion", seconds: 6) {
      let names = try fm.contentsOfDirectory(atPath: folder.path)
      return try !names.contains("edit.txt") && !names.contains("incoming.txt")
        && Data(contentsOf: folder.child("renamed.txt")) == updated
    }
    try fm.moveItem(at: folder.child("renamed.txt"), to: folder.child("outgoing.txt"))
    try await eventually("Finder rename did not propagate") {
      try !source.child("renamed.txt").exists
        && Data(contentsOf: source.child("outgoing.txt")) == updated
    }
    try fm.removeItem(at: folder.child("outgoing.txt"))
    try await eventually("Finder delete did not propagate") { !source.child("outgoing.txt").exists }
    print("PASS live refresh, rename and deletion in both directions")
    let edited = folder.child("Invoice – December.txt")
    try initial.write(to: edited, options: .atomic)
    try await drain(disk)
    try check(try Data(contentsOf: source.child(edited.name)) == initial, "Atomic create")
    try updated.write(to: edited, options: .atomic)
    try await drain(disk)
    try check(try Data(contentsOf: source.child(edited.name)) == updated, "Atomic replacement")
    print("PASS atomic editor save and replacement with a Unicode name")
  }

  static func checkRetry(_ disk: CloudDisk, source: URL) async throws {
    let blocked = source.child("Denied")
    try fm.createDirectory(at: blocked, withIntermediateDirectories: false)
    try disk.refresh()
    let directory = disk.mount.child("B/Denied")
    try await eventually("Missing test folder") { directory.exists }
    try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: blocked.path)
    defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: blocked.path) }
    let data = Data("save through a temporary outage".utf8)
    try data.write(to: directory.child("retry.txt"))
    try await eventually("Upload failure was not reported", seconds: 30) {
      (disk.activity()?.retrying ?? 0) > 0
    }
    let cache = try DriveCache(root: disk.cache)
    guard let copy = cache.unsent.first(where: { $0.id == "B/Denied/retry.txt" }) else {
      throw Problem("Unsent edit missing from recovery")
    }
    let backup = source.parent.child("salvaged.txt")
    try disk.saveCopy(copy, to: backup)
    try check(try Data(contentsOf: backup) == data && disk.mounted, "Recovery copy differs")
    try check((try? disk.eject()) == nil && disk.mounted, "Ejected with a failed upload")
    try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: blocked.path)
    try disk.refresh()
    try await eventually("Retry failed after access was restored") {
      try disk.activity()?.pending == 0 && Data(contentsOf: blocked.child("retry.txt")) == data
    }
    try check(
      (try? disk.saveCopy(copy, to: source.parent.child("stale.txt"))) == nil,
      "Stale recovery accepted")
    print("PASS failed upload visible, recovery copy, eject guard and automatic write-back retry")
  }
  static func query(_ title: String) async throws -> Bool {
    let ctx = CSSearchQueryContext()
    ctx.fetchAttributes = ["title"]
    let q = CSSearchQuery(queryString: "title == \"\(title)\"cd", queryContext: ctx)
    for try await _ in q.results { return true }
    return false
  }
  static func main() async {
    do { try await verify() } catch {
      print("FAIL", error.localizedDescription)
      exit(1)
    }
  }
  static func verifyClip(_ url: URL) async throws {
    let result = AVURLAsset(url: url)
    let seconds = try await result.load(.duration).seconds
    let video = try await result.loadTracks(withMediaType: .video)
    try check(
      try await video.first?.load(.naturalSize) == CGSize(width: 3840, height: 2160)
        && abs(seconds - 1) < 0.1, "clip verification")
    print("PASS 4K source, seek, trim and write-back, clip duration", seconds)
  }
  // Read only the local 302, without following it, opening a browser, or using any credentials.
  private final class Redirect: @unchecked Sendable {
    let host: String
    let client: String
    let scopes: Set<String>
    var verified = false
    init(_ host: String, _ client: String, scopes: Set<String> = []) {
      self.host = host
      self.client = client
      self.scopes = scopes
    }
    func open(_ url: URL) -> Bool {
      guard url.scheme == "http", url.host == "127.0.0.1", url.port == 53682, url.path == "/auth",
        let state = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first?
          .value,
        !state.isEmpty
      else { return false }
      let p = Process()
      p.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
      p.arguments = [
        "-q", "--noproxy", "*", "--max-time", "4", "-s", "-o", "/dev/null", "-w", "%{redirect_url}",
        "--config", "-",
      ]
      let input = Pipe()
      let output = Pipe()
      p.standardInput = input
      p.standardOutput = output
      p.standardError = FileHandle.nullDevice
      do {
        try p.run()
        try input.fileHandleForWriting.write(
          contentsOf: Data("url = \"\(url.absoluteString)\"\n".utf8))
        try input.fileHandleForWriting.close()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0,
          let target = URLComponents(string: String(decoding: data, as: UTF8.self)),
          target.scheme == "https", target.host == host
        else { return false }
        func field(_ key: String) -> String? { target.queryItems?.first { $0.name == key }?.value }
        let box = host == "floppy-box-auth.ox-ervice.workers.dev"
        let google = host == "accounts.google.com"
        let redirect = box || google ? "http://127.0.0.1:53682/" : "http://localhost:53682/"
        verified =
          field("state") == state && field("response_type") == "code"
          && field("client_id") == client && field("client_secret") == nil
          && field("code_verifier") == nil
          && field("code_challenge_method") == "S256"
          && field("code_challenge")?.count == 43
          && field("redirect_uri") == redirect
          && (!google || field("access_type") == "offline")
          && (host != "www.dropbox.com" || field("token_access_type") == "offline")
          && (!box || target.path == "/authorize")
          && (scopes.isEmpty
            || Set((field("scope") ?? "").split { $0 == " " || $0 == "+" }.map(String.init))
              == scopes)
        if !verified {
          print(
            "Unexpected callback or scopes", host, field("redirect_uri") ?? "-",
            field("scope") ?? "-", field("code_challenge_method") ?? "-",
            "ID matched", field("client_id") == client)
        }
      } catch { verified = false }
      return false
    }
  }

  static func signIns(_ disk: CloudDisk) async throws {
    let prior = try disk.accounts()
    let legacy = try JSONDecoder().decode(
      DriveAccount.self,
      from: Data(
        #"{"id":"5797355B-0F60-4083-8811-D25E28A221C7","name":"Google Drive","provider":"Google Drive"}"#
          .utf8))
    try check(
      legacy.hasKeychainEntry
        && DriveAccount.suggestedName("Google Drive", accounts: [legacy]) == "Google Drive 2",
      "Legacy Drive account or duplicate name")
    try check(
      !DriveAccount(name: "Google Drive", provider: .google, sharedGoogleClient: true)
        .hasKeychainEntry, "Unexpected Google key request")
    var disk = disk
    disk.clients.oneDrive = ""
    do {
      _ = try disk.add(DriveAccount(name: "OneDrive", provider: .microsoft))
      throw Problem("Accepted a missing Microsoft client")
    } catch let error as Problem
      where error.localizedDescription == "Invalid OneDrive registration."
    {}
    try check(try disk.accounts() == prior, "Missing Microsoft client changed accounts")
    disk.clients = .registered
    print("PASS no shared OneDrive fallback when the registration is invalid")
    let microsoftID = "60e30129-7a43-4aff-867e-de3c9f570789"
    let boxID = "0isltk2skiuz9pjaqynxnfhfzj7zv4q9"
    disk.boxSecret = { _ in throw Problem("New Box login requested a local developer key") }
    disk.clients.box = ""
    do {
      _ = try disk.add(DriveAccount(name: "Box", provider: .box))
      throw Problem("Accepted a missing Box client ID")
    } catch let error as Problem where error.localizedDescription == "Invalid Box registration." {}
    try check(try disk.accounts() == prior, "Missing Box client changed accounts")
    disk.clients = .registered
    print("PASS no shared Box fallback when the registration is invalid")
    let googleID = try GoogleOAuth.bundled().clientID
    let packaged = CommandLine.arguments.contains("--google-sign-in")
    try check((googleID != "floppy-checks.apps.googleusercontent.com") == packaged,
              "Unexpected desktop client for the Google Drive handoff test")
    let tests: [(DriveProvider, Redirect)] = [
      (
        .google,
        Redirect(
          "accounts.google.com", googleID,
          scopes: ["https://www.googleapis.com/auth/drive"])
      ),
      (
        .microsoft,
        Redirect(
          "login.microsoftonline.com", microsoftID,
          scopes: ["Files.ReadWrite", "offline_access"])
      ),
      (
        .box,
        Redirect(
          "floppy-box-auth.ox-ervice.workers.dev", boxID, scopes: ["root_readwrite"])
      ),
      (
        .dropbox,
        Redirect(
          "www.dropbox.com", "ze370m4twlq3qtx",
          scopes: [
            "account_info.read", "files.metadata.read", "files.metadata.write",
            "files.content.read", "files.content.write",
          ])
      ),
    ]
    for (provider, probe) in tests {
      let item = DriveAccount(name: provider.rawValue, provider: provider)
      let login = BrowserLogin { probe.open($0) }
      do {
        _ = try disk.add(item, login: login)
        throw Problem("Accepted a connection without consent")
      } catch let error as Problem where error.localizedDescription.contains("open your browser") {}
      try check(probe.verified, "Wrong redirect for " + provider.rawValue)
      try check(try disk.accounts() == prior, "Failed sign-in changed accounts")
      print("PASS browser handoff and rollback", provider.rawValue)
    }
    let ready = DispatchSemaphore(value: 0)
    let cancelled = BrowserLogin { _ in
      ready.signal()
      return true
    }
    let attempt = Task.detached {
      try disk.add(DriveAccount(name: "Cancel", provider: .google), login: cancelled)
    }
    let opened = await withCheckedContinuation { continuation in
      DispatchQueue.global().async {
        continuation.resume(returning: ready.wait(timeout: .now() + 10))
      }
    }
    cancelled.cancel()
    do {
      _ = try await attempt.value
      throw Problem("Cancelled login was accepted")
    } catch is CancellationError {}
    try check(try opened == .success && disk.accounts() == prior, "Cancel cleanup failed")
    print("PASS cancelling an active login without changing existing accounts")
  }

  static func checkFinderMetadata(_ root: URL) throws {
    let meta = root.child("vfsMeta/floppy")
    let data = root.child("vfs/floppy")
    try fm.createDirectory(at: meta.child("My Drive"), withIntermediateDirectories: true)
    try fm.createDirectory(at: data.child("My Drive"), withIntermediateDirectories: true)
    let block = Data(repeating: 1, count: 4096)
    let dirty = Data(#"{"Dirty":true,"Size":4096}"#.utf8)
    for name in [".DS_Store", "._.DS_Store"] {
      try dirty.write(to: meta.child(name))
      try block.write(to: data.child(name))
    }
    let rootOnly = try DriveCache(root: root)
    try check(rootOnly.pending == 0 && rootOnly.pendingBytes == 0 && rootOnly.bytesUsed > 0,
      "Virtual root Finder metadata should count only toward cache usage")
    try dirty.write(to: meta.child("My Drive/.DS_Store"))
    try block.write(to: data.child("My Drive/.DS_Store"))
    let account = try DriveCache(root: root)
    try check(account.pending == 1 && account.pendingBytes > 0
      && account.pendingBytes == account.bytesUsed - rootOnly.bytesUsed,
      "Pending account metadata must count toward uploads")
    try dirty.write(to: meta.child("My Drive/Pending.txt"))
    try dirty.write(to: meta.child("My Drive/._Pending.txt"))
    try dirty.write(to: meta.child("Document.txt"))
    try check(try DriveCache(root: root).pending == 4, "A real pending save was ignored")
    try check(
      (try? DriveCache(root: root, beforeMount: true)) == nil, "Missing write data accepted")
    try Data("{".utf8).write(to: meta.child("My Drive/._Pending.txt"))
    try check((try? DriveCache(root: root)) == nil, "Incomplete metadata accepted")
    print("PASS ignore only virtual root Finder metadata, retain account and document safeguards")
  }

  static func googleFixture(_ disk: CloudDisk) async throws {
    try check(disk.binary.parent.name.hasPrefix("fixture."), "Expected the loopback helper")
    let account = DriveAccount(name: "Google Drive", provider: .google, sharedGoogleClient: true)
    try fm.createDirectory(at: disk.root, withIntermediateDirectories: true)
    let config = """
      [\(account.remote)]
      type = drive
      scope = drive
      client_id = fixture.apps.googleusercontent.com
      client_secret = fixture
      token = {"access_token":"fixture","token_type":"Bearer","expiry":"2099-01-01T00:00:00Z"}

      """
    try Data(config.utf8).write(to: disk.config)
    try JSONEncoder().encode([account]).write(to: disk.accountsURL)
    let worker = try disk.start(limit: 1)
    defer { if disk.mounted { try? disk.eject() } }
    let file = disk.mount.child("Google Drive/example.txt")
    try check(try Data(contentsOf: file) == Data("first".utf8), "Drive API initial download")
    try await eventually("Drive change feed did not update mounted bytes", seconds: 9) {
      try Data(contentsOf: file) == Data("other".utf8)
    }
    try check(
      disk.activity()?.space[account.remote]?.free == 6_000_000_000,
      "Drive quota ignored other usage")
    for (folder, count) in [("small", 10), ("medium", 1000), ("catalog", 3000), ("large", 10000)] {
      let catalog = file.parent.appendingPathComponent(folder, isDirectory: true)
      let started = ContinuousClock.now
      let names = try DriveCache.names(in: catalog)
      let firstOpen = ContinuousClock.now - started
      let again = ContinuousClock.now
      let reopened = try DriveCache.names(in: catalog)
      let repeatOpen = ContinuousClock.now - again
      try check(Set(names) == Set((0..<count).map { String(format: "document-%04d.txt", $0) })
                && reopened == names, "Large Drive folder returned missing or reordered names")
      print("Drive", count, "entries · first", firstOpen, "repeat", repeatOpen)
      try check(repeatOpen < .seconds(1), "Repeated directory listing was too slow")
      if count == 10000 {
        var samples = [Duration]()
        for _ in 0..<20 {
          let begin = ContinuousClock.now
          let warm = try DriveCache.names(in: catalog)
          samples.append(ContinuousClock.now - begin)
          try check(warm == names, "Warm listing changed")
        }
        print("R1 warm listing p95", samples.sorted()[18])
        try check(samples.sorted()[18] < .milliseconds(150), "Warm directory p95 exceeded 150 ms")
      }
    }
    let cancelFolder = file.parent.appendingPathComponent("cancel", isDirectory: true)
    let requested = ContinuousClock.now
    let listing = Task.detached { try? DriveCache.names(in: cancelFolder) }
    while (disk.activity()?.listing ?? 0) == 0 && ContinuousClock.now - requested < .seconds(2) {
      try await Task.sleep(for: .milliseconds(5))
    }
    let progress = ContinuousClock.now - requested
    let stopping = ContinuousClock.now
    try disk.cancelListing()
    let cancelled = await listing.value
    let latency = ContinuousClock.now - stopping
    print("R1 cold progress", progress, "cancellation", latency)
    try check(cancelled == nil && progress < .milliseconds(300) && latency < .seconds(1),
              "A cold listing missed its progress or cancellation target")
    let slow = file.parent.appendingPathComponent("slow", isDirectory: true)
    let waiting = ContinuousClock.now
    let initial = try? DriveCache.names(in: slow)
    let cold = ContinuousClock.now - waiting
    print("Drive six-second first listing · initial wait", cold)
    try check(initial == nil && cold < .seconds(5), "Slow first read blocked or returned false data")
    try await eventually("First listing never recovered", seconds: 8) {
      try DriveCache.names(in: slow) == ["ready.txt"]
    }
    guard let marker = ProcessInfo.processInfo.environment["FLOPPY_FIXTURE_OFFLINE"] else {
      throw Problem("Run this check through test-google-drive.py")
    }
    let offline = URL(fileURLWithPath: marker)
    try Data().write(to: offline, options: .withoutOverwriting)
    defer { try? fm.removeItem(at: offline) }
    try disk.refresh()
    try await eventually("Drive refresh was not acknowledged") { !disk.refreshRequest.exists }
    let began = ContinuousClock.now
    try check(
      try DriveCache.names(in: file.parent).contains(file.name)
        && Data(contentsOf: file) == Data("other".utf8),
      "Lost the cached Drive file during a transport interruption")
    try Data("late save".utf8).write(to: file.parent.child("late.txt"))
    let stalled = ContinuousClock.now - began
    try await eventually("Stale listing age was not reported", seconds: 4) {
      (disk.activity()?.stale?[account.id.uuidString] ?? 0) > 0
    }
    try Data("offline draft".utf8).write(to: file)
    // The provider can still be inside its own transport retries for a minute.
    try await eventually("Offline save was never retried", seconds: 80) {
      try (disk.activity()?.retrying ?? 0) > 0 && DriveCache(root: disk.cache).unsent.contains {
        $0.id == "Google Drive/example.txt" && (try? Data(contentsOf: $0.file)) == Data("offline draft".utf8)
      }
    }
    try fm.removeItem(at: offline)
    try disk.refresh()
    try await drain(disk)
    try disk.refresh()
    try await eventually("Conflicting save overwrote the other client or lost the local draft") {
      let copies = try DriveCache.names(in: file.parent).filter {
        $0.hasPrefix("example (Floppy conflict ") && $0.hasSuffix(").txt")
      }
      return try copies.count == 1 && Data(contentsOf: file) == Data("rival".utf8)
        && Data(contentsOf: file.parent.child(copies[0])) == Data("offline draft".utf8)
    }
    print("PASS offline conflict retained both client versions")
    try Data("from Finder".utf8).write(to: file)
    try Data("new document".utf8).write(to: file.parent.child("created.txt"))
    try await drain(disk)
    // Both clients see an absent file and create it before either write-back starts.
    let second = CloudDisk(
      root: disk.root.parent.child("Other client"), binary: disk.binary, testKey: disk.testKey)
    try fm.createDirectory(at: second.root, withIntermediateDirectories: true)
    try fm.copyItem(at: disk.config, to: second.config)
    try fm.copyItem(at: disk.accountsURL, to: second.accountsURL)
    let other = try second.start(limit: 1)
    defer { if second.mounted { try? second.eject() } }
    let secondFolder = second.mount.child(account.name)
    let name = "concurrent.txt"
    try check(
      !file.parent.child(name).exists && !secondFolder.child(name).exists,
      "Expected a fresh target on both mounts")
    let one = Data("client one".utf8), two = Data("client two".utf8)
    try one.write(to: file.parent.child(name))
    try two.write(to: secondFolder.child(name))
    try await drain(disk)
    try await drain(second)
    for (drive, folder) in [(disk, file.parent), (second, secondFolder)] {
      try drive.refresh()
      try await eventually("Missing or duplicated concurrent edit") {
        let matching = try DriveCache.names(in: folder).filter {
          $0 == name || $0.hasPrefix("concurrent (Floppy conflict ")
        }
        let versions = try matching.map { try Data(contentsOf: folder.child($0)) }
        return versions.count == 2 && Set(versions) == [one, two]
      }
    }
    try second.eject()
    other.waitUntilExit()
    print("PASS independent Drive clients retained both simultaneous creates")
    let quotaFailure = offline.appendingPathExtension("quota")
    try Data().write(to: quotaFailure, options: .withoutOverwriting)
    try disk.refresh()
    try await eventually("Missing last-known quota during provider failure", seconds: 25) {
      guard let reading = disk.activity()?.space[account.remote] else { return false }
      return reading.stale == true && reading.free == 6_000_000_000
    }
    try check(try worker.isRunning && Data(contentsOf: file) == Data("from Finder".utf8),
              "Quota error interrupted existing file access")
    try fm.removeItem(at: quotaFailure)
    // No manual refresh or network-change event. The helper must retry the failed account.
    try await eventually("Provider quota did not recover automatically", seconds: 80) {
      guard let reading = disk.activity()?.space[account.remote] else { return false }
      return reading.stale != true && reading.free == 6_000_000_000
    }
    try check(worker.isRunning && disk.mounted, "Quota recovery interrupted the mount")
    print("PASS last-known quota, uninterrupted file access and automatic provider recovery")
    let denied = offline.appendingPathExtension("denied")
    try Data().write(to: denied, options: .withoutOverwriting)
    try disk.refresh()
    try await eventually("Denied listing reused previously visible names") {
      let result = try? DriveCache.names(in: file.parent)
      return result == nil && disk.activity()?.denied?[account.id.uuidString] == true
    }
    let search = CloudSearch(disk: disk, domain: "local.floppy.test." + UUID().uuidString)
    let prior = DriveFile(account: account.id, relative: "example.txt", size: 11)
    try await search.publish([prior], accounts: [account])
    let revoked = try search.refreshAvailable([account])
    try check(revoked.files.isEmpty && revoked.denied == [account.id], "Access revocation kept names")
    let remaining = try await search.exclude(Set(revoked.denied))
    try check(try remaining == 0 && search.load().isEmpty, "Spotlight retained revoked metadata")
    try await search.clear()
    try fm.removeItem(at: denied)
    print("PASS Finder metadata and opt-in Spotlight entries withdrawn after 403")
    try disk.eject()
    worker.waitUntilExit()
    try check(stalled < .seconds(1), "Offline create blocked on a stalled listing for \(stalled)")
    print("PASS create during stalled Drive refresh in \(stalled)")
    print("PASS Google fixture quota, same-size and same-time edit, offline listing and Finder save")

    // Wait for a signal from the API fixture before looking up any paths.
    // This distinguishes startup lookahead from a fast foreground read.
    let preload = offline.appendingPathExtension("preload")
    try Data().write(to: preload, options: .withoutOverwriting)
    let warm = try disk.start(limit: 1, readOnly: true, preload: true)
    try await eventually("Both nested folders should preload before the first user read", seconds: 6) {
      preload.appendingPathExtension("ready").exists
    }
    for name in ["Left", "Right"] {
      let url = disk.mount.appendingPathComponent("Google Drive/Branch/" + name, isDirectory: true)
      try check(try DriveCache.names(in: url) == ["example.txt"], "Wrong preloaded contents")
    }
    try await eventually("Missing live preload counts") {
      disk.activity()?.preload?.loaded == 3 && disk.activity()?.preload?.pending == 0
    }
    guard let account = try disk.accounts().first(where: { $0.provider == .google }) else {
      throw Problem("Missing Google Drive fixture")
    }
    let timings = try DriveSpeed.measure(disk, account: account)
    try check(timings.branches.count == 1 && timings.nested.count == 2 && timings.repeats.count == 2
      && DriveSpeed.median([12, 2, 5, 1]) == 3.5 && DriveSpeed.median([]) == nil, "Wrong folder sample")
    print("PASS in-app folder speed sample and live preload counts")
    try disk.eject()
    warm.waitUntilExit()
    print("PASS preloaded both visible nested Google folders before navigation")
  }

  static func offloadAndOffline(_ disk: CloudDisk, account: DriveAccount) throws {
    let original = disk.root.parent.child("Floppy offload \(UUID().uuidString).txt")
    let bytes = Data(repeating: 0x5a, count: 2 * block + 37)
    try bytes.write(to: original)
    let item = try Item(original)
    let batch = UUID()
    let worker = try disk.start(limit: 1, streamReads: true)
    let state = disk.root.parent.child("Offload History")
    var transfer = try CloudPlacement(file: item, root: original.parent, batch: batch,
      account: account.id, accountName: account.name, provider: account.provider.rawValue, move: true, protected: [])
    let journal = try Journal(state)
    try journal.save(transfer)
    try disk.withArchiveLock(account: account) {
      try transfer.execute(in: journal, backend: $0, protected: [])
    }
    let path = transfer.path
    let target = disk.mount.child(path)
    let db = try Journal(state)
    guard try db.entry(CloudPlacement.self, id: transfer.id) == transfer, transfer.finished,
      transfer.verifiedAt != nil, let id = transfer.trashID,
      let entry = try db.load(TrashRecord.self).first(where: { $0.id == id }) else {
      throw Problem("Missing verified offload receipt")
    }
    defer { if entry.canPutBack && entry.destination.exists { try? entry.restore(db) } }
    try check(try Stamp(original, symbolicLink: true).size > 0
              && Data(contentsOf: original) == bytes && Data(contentsOf: entry.destination) == bytes,
              "The original path did not open the verified cloud file.")
    try check(!disk.cache.child("vfs/floppy").child(path).exists, "Streaming cached the clean file.")
    do {
      try disk.keepOffline(target, limit: item.size - 1, operation: DriveRead())
      throw Problem("An over-budget offline download was admitted.")
    } catch let problem as Problem where problem.localizedDescription.contains("remaining offline") {}
    try check(try disk.offlineCopies().isEmpty, "Rejected download left an offline copy.")
    try disk.keepOffline(target, limit: item.size, operation: DriveRead())
    guard let copy = try disk.offlineCopies().first else { throw Problem("Offline copy missing.") }
    try disk.eject()
    worker.waitUntilExit()
    try check(try Data(contentsOf: disk.offlineFile(copy)) == bytes, "Offline copy changed after eject.")
    let mappings = try disk.accounts()
    for from in [true, false] {
      let changed = try disk.switchFinder(accounts: mappings, from: from, limit: 1,
        volume: FinderVolume("Archive"), days: 1, journal: db)
      try check(try changed.stream != from && disk.route(for: mappings) == changed && !disk.mounted,
                "Failed to switch a tracked shortcut")
    }
    print("PASS verified shortcut and offline snapshot across route switch and rollback")
    let fresh = try disk.start(limit: 1, streamReads: true, volume: FinderVolume("Archive"))
    try check(try Data(contentsOf: original) == bytes, "The shortcut broke after remount.")
    try entry.restore(db)
    try check(try Stamp(original).key == item.stamp.key && Data(contentsOf: original) == bytes
              && Data(contentsOf: target) == bytes, "Undo changed the original or cloud copy.")
    try disk.removeOfflineCopy(copy)
    try check(try disk.offlineCopies().isEmpty, "Offline copy removal failed.")
    if ProcessInfo.processInfo.environment["FLOPPY_DAV_PAUSE"] == "1" {
      let file = disk.root.parent.child("floppy-retry-check.txt")
      try bytes.write(to: file)
      var paused = try CloudPlacement(file: Item(file), root: file.parent, batch: UUID(),
        account: account.id, accountName: account.name, provider: account.provider.rawValue,
        move: true, protected: [])
      try db.save(paused)
      let start = Date()
      do {
        try disk.withArchiveLock(account: account) {
          try paused.execute(in: db, backend: $0, protected: [])
        }
        throw Problem("503 did not pause the archive")
      } catch let problem as ProviderFailure where problem.status == 503 {}
      let reopened = try Journal(state)
      let limits = try reopened.load(ArchivePause.self)
      try check(try limits.count == 1 && limits.first?.account == account.id
        && (limits.first?.until?.timeIntervalSince(start) ?? 0) > 88
        && paused.issue == .waiting && !paused.canRecheck(limits)
        && reopened.entry(CloudPlacement.self, id: paused.id) == paused && paused.trashID == nil
        && Data(contentsOf: file) == bytes
        && !DriveCache.names(in: disk.root).contains { $0.hasPrefix(".transfer-") },
        "Server pause was not preserved or the original was moved")
      print("PASS packaged HTTPS 503, Retry-After, preserved source and reopened account pause")
    }
    try disk.eject()
    fresh.waitUntilExit()
    print("PASS path-based shortcut after remount, streaming, bounded offline copy and Put Back")
  }

  static func verify() async throws {
    if CommandLine.arguments.count == 3 && ["--google-browse", "--google-rapid"].contains(CommandLine.arguments[2]) {
      try await googleBrowse(helper: URL(fileURLWithPath: CommandLine.arguments[1]),
                             rapid: CommandLine.arguments[2] == "--google-rapid")
      return
    }
    var base = fm.temporaryDirectory
    if CommandLine.arguments.contains("--studio"),
      let mount = ProcessInfo.processInfo.environment["FLOPPY_STUDIO_DISK"] {
      base = URL(fileURLWithPath: mount)
      let info = try base.resourceValues(forKeys: [.volumeNameKey, .volumeTotalCapacityKey])
      try check(info.volumeName == "FloppyStudio" && base.free > 2_000_000_000 &&
        (info.volumeTotalCapacity ?? Int.max) <= 8 * 1024 * block, "Expected an 8 GiB studio volume")
      print("PASS studio cache on isolated APFS disk. Free bytes",base.free)
    }
    let root = base.child("Floppy Check " + UUID().uuidString)
    var disk = CloudDisk(
      root: root.child("Cloud Drive"), binary: URL(fileURLWithPath: CommandLine.arguments[1]),
      testKey: UUID().uuidString)
    // If an assertion interrupts the pending-write test, unmount only the
    // isolated fixture. Never leave a test server or a mounted tree behind.
    defer {
      if disk.mounted {
        let unmount = Process()
        unmount.executableURL = URL(fileURLWithPath: "/sbin/umount")
        unmount.arguments = [disk.mount.path]
        if (try? unmount.run()) != nil { unmount.waitUntilExit() }
      }
      if !disk.mounted && !disk.gameDisk.mounted { try? fm.removeItem(at: root) }
    }
    if CommandLine.arguments.contains("--finder-media") {
      try await media(&disk)
      return
    }
    if CommandLine.arguments.contains("--finder-routes") {
      try await routes(disk)
      return
    }
    if CommandLine.arguments.contains("--auth-fixture") {
      try oauthRotation(disk)
      return
    }
    if CommandLine.arguments.contains("--repair") {
      try await credentialChecks(disk)
      return
    }
    if CommandLine.arguments.contains("--conflicts") {
      try await conflictChecks(disk)
      return
    }
    if CommandLine.arguments.contains("--archive") {
      disk.simulatedAlias = true
      try archiveChecks(disk)
      return
    }
    if CommandLine.arguments.contains("--workspaces") {
      try await workspaceChecks(disk)
      return
    }
    if CommandLine.arguments.contains("--nextcloud") {
      try await nextcloud(disk)
      return
    }
    if CommandLine.arguments.contains("--pressure") {
      try await pressure(disk)
      return
    }
    if CommandLine.arguments.contains("--studio") {
      try await studio(disk)
      return
    }
    if CommandLine.arguments.contains("--google-fixture") {
      try await googleFixture(disk)
      return
    }
    for invalid in ["", "   ", "<", "..", "../Files", "a:b", "X,Y", "A\nB", String(repeating: "x", count: 65)] {
      try check((try? FinderVolume(invalid)) == nil, "Accepted an invalid Finder name")
    }
    let renamed = try FinderVolume("  A One  ")
    try check(renamed.name == "A One", "Unexpected Finder name")
    try checkFinderMetadata(root.child("Finder fixture"))
    let a = root.child("one")
    let b = root.child("two")
    for dir in [a, b] { try fm.createDirectory(at: dir, withIntermediateDirectories: true) }
    let name = "FloppyCheck" + UUID().uuidString.replacingOccurrences(of: "-", with: "") + ".mov"
    try await movie(a.child(name))
    let f = try createHandle(a.child("large.dat"))
    try f.write(contentsOf: Data("begin".utf8))
    try f.seek(toOffset: 512 * 1024 * 1024)
    try f.write(contentsOf: Data("end".utf8))
    try f.close()
    let vault = b.child("vault")
    try fm.createDirectory(at: vault, withIntermediateDirectories: false)
    try Data().write(to: vault.child(Vault.header))
    try Data().write(to: vault.child("skip.txt"))
    // Simulate the default directory modes of a pre-upgrade installation.
    // All three directories are empty and inside our isolated scratch tree.
    for folder in [disk.root, disk.cache, disk.mount] {
      try fm.createDirectory(at: folder, withIntermediateDirectories: true)
      try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
    }
    _ = try disk.add(DriveAccount(name: "A One", provider: .folder, source: a))
    for folder in [disk.root, disk.cache, disk.mount] {
      var info = stat()
      try check(lstat(folder.path, &info) == 0 && info.st_mode & 0o777 == 0o700,
                "Old Cloud Drive directory permissions were not repaired")
    }
    print("PASS private permissions restored on existing Cloud Drive directories")
    var accounts = try disk.add(DriveAccount(name: "B", provider: .folder, source: b))
    if !CommandLine.arguments.contains("--stream") { try await signIns(disk) }
    if CommandLine.arguments.contains("--auth-only") { return }
    var dav: DriveAccount?
    defer { if let dav, !disk.mounted { _ = try? disk.remove(dav) } }
    let env = ProcessInfo.processInfo.environment
    if let cert = env["FLOPPY_DRIVE_CA"], let port = env["FLOPPY_DAV"],
      let user = env["FLOPPY_TEST_ID"], let password = env["FLOPPY_TEST_PASSWORD"]
    {
      disk.testCA = URL(fileURLWithPath: cert)
      let account = DriveAccount(name: "Server", provider: .webDAV)
      accounts = try disk.add(
        account, endpoint: "https://127.0.0.1:\(port)/dav/", user: user, password: password)
      dav = account
      print("PASS encrypted HTTPS WebDAV connection")
    }
    let largeRoot = env["FLOPPY_DAV_ROOT"].map { URL(fileURLWithPath: $0) } ?? b
    if CommandLine.arguments.contains("--stream") {
      guard let dav else { throw Problem("Run Scripts/live-local.py --drive --stream") }
      try await cloudRunChecks(disk, server: largeRoot, account: dav)
      return
    }
    try largeMovie(a.child(name), at: largeRoot.child("sparse-40GB.mov"))
    let search = CloudSearch(disk: disk, domain: "local.floppy.test." + UUID().uuidString)
    let cancelled = DriveRead()
    cancelled.cancel()
    do {
      _ = try search.refresh(accounts, operation: cancelled)
      throw Problem("Cancelled Spotlight refresh started")
    } catch is CancellationError {}
    let files = try search.refresh(accounts)
    try check(files.count == 3 && !DriveFile.allowed("../bad"), "unsafe index contents")
    let proc = try disk.start(limit: 1)
    defer { try? disk.eject() }
    let privateDirectory = try checkPrivateMount(disk, proc)
    try check(try DriveCache(root: disk.cache).bytesUsed == 0, "listing read file contents")
    print(
      "Mounted volume",
      try disk.mount.resourceValues(forKeys: [.volumeNameKey]).volumeName ?? "Unknown")
    guard let padded = files.first(where: { $0.name == "sparse-40GB.mov" }) else {
      throw Problem("Large movie missing")
    }
    try await checkStreaming(disk, file: padded, accounts: accounts)
    let baseline = try DriveCache(root: disk.cache).bytesUsed
    let large = try files.first { $0.name == "large.dat" }!.resolve(in: disk, accounts: accounts)
    let fh = try readHandle(large)
    try check(try fh.read(upToCount: 5) == Data("begin".utf8), "first seek")
    try fh.seek(toOffset: 512 * 1024 * 1024)
    try check(try fh.read(upToCount: 3) == Data("end".utf8), "end seek")
    try fh.close()
    let usage = try DriveCache(root: disk.cache).bytesUsed - baseline
    try check(usage < 8 * block, "sparse seek downloaded too much")
    print("PASS two-account Finder mount, metadata filtering, sparse seek", usage)
    try await drain(disk)
    let local = try DriveWorkspace.selected(disk.mount.child("A One"), disk: disk)
    try check(try Location.fingerprint(local) == Location.fingerprint(a), "Wrong native workspace path")
    try check((try? DriveWorkspace.native(disk.mount, disk: disk)) == nil, "Used raw network mount")
    print("PASS local Finder account resolved to its native folder")
    var remoteMovie: URL?
    if let dav {
      let folder = root.child("Project")
      let destination = root.child("Restore")
      for dir in [folder, destination] { try fm.createDirectory(at: dir, withIntermediateDirectories: false) }
      let payload = Data("offline build".utf8)
      try payload.write(to: folder.child("source.txt"))
      var workspace = try DriveWorkspace(folder, kind: .code, disk: disk)
      let job = WorkspaceJob()
      let snapshot = try workspace.backup(to: dav, disk: disk, job: job, scratch: Location(destination))
      workspace.backups.append(snapshot)
      let result = try workspace.restore(snapshot, to: Location(destination), disk: disk, job: job)
      try check(try Data(contentsOf: result.url.child("source.txt")) == payload, "Workspace DAV mismatch")
      print("PASS authenticated HTTPS WebDAV workspace archive and verified restore")
      let path = try disk.upload(Item(a.child(name)), to: dav, batch: UUID(), progress: { _, _ in })
      // Offload bypasses the mounted cache. Mirror CloudHub's refresh after the upload.
      try disk.refresh()
      try await eventually("Archive did not appear after Refresh Drive", seconds: 6) {
        disk.mount.child(path).exists
      }
      try check(
        try digest(disk.mount.child(path)) == digest(a.child(name)), "DAV read through Finder")
      remoteMovie = disk.mount.child(path)
      print("PASS provider upload, independent SHA-256 readback and mounted read")
      try Data("cloud".utf8).write(to: disk.mount.child("Server/from-finder.txt"))
      try await drain(disk)
      try check(
        try disk.listing(dav).contains { $0.Path == "from-finder.txt" && $0.Size == 5 }, "DAV write"
      )
      print("PASS mounted WebDAV write and direct remote listing")
    }
    let url = disk.mount.child("B/test.txt")
    try Data("Hello Disk".utf8).write(to: url)
    let pending = try DriveCache(root: disk.cache).pending
    try check(pending > 0, "missing queue")
    do { try disk.eject() } catch {}
    try check(disk.mounted, "ejected during save")
    let movie = try files.first { $0.name == name }!.resolve(in: disk, accounts: accounts)
    let clip = try await CloudVideo.trim(remoteMovie ?? movie, start: 0.5, end: 1.5)
    try await drain(disk)
    try check(
      try String(contentsOf: b.child("test.txt"), encoding: .utf8) == "Hello Disk", "writeback")
    if let dav {
      let length = try Stamp(clip).size
      try check(
        try disk.listing(dav).contains { $0.Path.hasSuffix("/" + clip.name) && $0.Size == length },
        "Missing cloud clip")
      print("PASS cloud clip uploaded to WebDAV")
    }
    try await verifyClip(dav == nil ? a.child(clip.name) : clip)
    try await search.publish(files, accounts: accounts)
    var matched = false
    for _ in 0..<12 {
      try await Task.sleep(for: .milliseconds(500))
      if try await query(name) {
        matched = true
        break
      }
    }
    let resultItem = try search.load().first { $0.name == name }
    try check(try resultItem?.resolve(in: disk, accounts: accounts) == movie, "result routing")
    let unavailable = DriveAccount(name: "Missing", provider: .folder)
    let remembered = DriveFile(account: unavailable.id, relative: "Remembered.txt", size: 18)
    try await search.publish([remembered], accounts: [unavailable])
    let partial = try search.refreshAvailable([unavailable, accounts[0]])
    try check(partial.unavailable == ["Missing"]
      && partial.files.contains { $0.id == remembered.id }
      && partial.files.contains { $0.name == name }, "One account prevented Spotlight updates")
    try await search.publish(partial.files, accounts: [unavailable, accounts[0]])
    try check(try search.load().contains { $0.name == name }, "Missing healthy search result")
    print("PASS Spotlight refreshed a healthy account and retained names for an unavailable account")
    let remaining = try await search.exclude([unavailable.id])
    try check(try remaining > 0 && !search.load().contains { $0.account == unavailable.id },
              "Denied account remained indexed")
    print("PASS selective Spotlight removal preserved the other account")
    try await search.publish([], accounts: accounts)
    try check(try search.load().isEmpty, "Missing removal of stale filenames")
    try await search.clear()
    try check(matched, "Spotlight did not find published file")
    print("PASS Core Spotlight query and result resolution")
    try await checkLive(
      disk, account: accounts[1], source: b,
      dav: env["FLOPPY_DAV_ROOT"].map { URL(fileURLWithPath: $0) })
    try await checkRetry(disk, source: b)
    try disk.eject()
    try check(!disk.mounted, "Clip is still open")
    proc.waitUntilExit()
    try check(!privateDirectory.exists, "Private socket directory remained after eject")
    let cached = try DriveCache(root: disk.cache)
    guard let recent = cached.recent.first(where: { $0.id == "B/test.txt" }) else {
      throw Problem("Offline file missing")
    }
    var offline: CachedPreview? = try CachedPreview(recent, disk: disk)
    let snapshot = offline!.file
    try check(try snapshot != recent.file && Data(contentsOf: snapshot) == Data("Hello Disk".utf8),
              "Offline preview differed after eject")
    offline = nil
    try check(!snapshot.exists && recent.file.exists, "Temporary preview cleanup damaged the cache")
    print("PASS independent offline preview after eject and temporary file cleanup")
    if let dav, env["FLOPPY_DAV_ROOT"] != nil {
      try check(disk.testKey != nil && largeRoot.name == "dav" && largeRoot.parent.name == "www"
                && largeRoot.parent.parent.name.hasPrefix("FloppyLive-"), "Requires the loopback Apache fixture")
      let file = DriveFile(account: dav.id, relative: "Review-" + UUID().uuidString + ".txt", size: 7)
      let local = largeRoot.child(file.relative)
      try Data("fixture".utf8).write(to: local, options: .withoutOverwriting)
      // Apache uses a weak ETag for very recent writes. Give the fixture
      // distinct, settled mtimes. Weak tags must remain ineligible.
      try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-10)], ofItemAtPath: local.path)
      let approval = try disk.reviewRemoval(file, account: dav)
      try check(approval.Action == "delete", "Missing DAV precondition support")
      let journal = try Journal(disk.root.parent.child("Removal"))
      try Data("updated".utf8).write(to: local, options: .atomic)
      try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-5)], ofItemAtPath: local.path)
      try check((try? disk.removeReviewed(file, account: dav, approval: approval, journal: journal)) == nil
                && local.exists, "Changed DAV object removed")
      let reviewed = try disk.reviewRemoval(file, account: dav)
      try disk.removeReviewed(file, account: dav, approval: reviewed, journal: journal)
      try check(try !local.exists && journal.load(CloudRemoval.self).filter(\.confirmed).count == 1,
                "Missing DAV removal receipt")
      print("PASS real Apache DAV preconditions, replacement preserved and approved file removed")
    }
    let next = try disk.start(limit: 1, volume: renamed, cacheDays: 3)
    let nextDirectory = try checkPrivateMount(disk, next, name: renamed.name)
    try check(try Data(contentsOf: url) == Data("Hello Disk".utf8),
              "Renaming to an account label broke the combined root")
    print("PASS custom Finder volume, stable paths and cache across rename")
    try check(nextDirectory != privateDirectory, "Private socket directory was reused")
    try Data("resume me".utf8).write(to: disk.mount.child("B/pending.txt"))
    try check(try DriveCache(root: disk.cache).pending > 0, "expected pending write")
    let eject = Process()
    eject.executableURL = URL(fileURLWithPath: "/sbin/umount")
    eject.arguments = [disk.mount.path]
    try eject.run()
    eject.waitUntilExit()
    try check(eject.terminationStatus == 0, "external eject failed")
    next.waitUntilExit()
    try await eventually("Stale socket after external eject", seconds: 3) { !nextDirectory.exists }
    let final = try disk.start(limit: 1)
    try await drain(disk)
    try check(
      try String(contentsOf: b.child("pending.txt"), encoding: .utf8) == "resume me",
      "restart recovery")
    try disk.eject()
    final.waitUntilExit()
    let custom = try FinderVolume("Studio 2")
    let crashed = try disk.start(limit: 1, volume: custom)
    let crashDirectory = try checkPrivateMount(disk, crashed, name: custom.name)
    try check(!disk.stoppedMount, "Live helper classified as stopped")
    let draft = Data(repeating: 0x5a, count: 131_077)
    try draft.write(to: disk.mount.child("B/crash.bin"))
    try check(try DriveCache(root: disk.cache).pending > 0, "Missing save before crash")
    try check(kill(crashed.processIdentifier, SIGKILL) == 0, "Could not stop fixture helper")
    crashed.waitUntilExit()
    try check(!disk.mounted || disk.stoppedMount, "Orphaned fixture mount was not recognized")
    let recovered = try disk.start(limit: 1)
    try await eventually("Stale socket after crash recovery", seconds: 3) { !crashDirectory.exists }
    try await drain(disk)
    try check(try Data(contentsOf: b.child("crash.bin")) == draft, "Crash lost a queued save")
    try disk.eject()
    recovered.waitUntilExit()
    print("PASS abrupt helper termination, stale mount recovery and byte-verified replay")
    _ = try disk.remove(accounts[1])
    try check(
      try disk.accounts().count == accounts.count - 1 && b.child("test.txt").exists,
      "disconnect changed source")
    print("PASS cached offline file, external eject, restart upload recovery and disconnect")
    if let dav { try offloadAndOffline(disk, account: dav) }
  }
}
