@_spi(Checks) import Core
import CryptoKit
import Foundation

func cloudChecks(_ local: Bool) throws {
  final class Outcome: @unchecked Sendable { var error: Error? }
  let done = DispatchSemaphore(value: 0)
  let result = Outcome()
  Task.detached {
    defer { done.signal() }
    do {
      if local {
        try await localCloud()
      } else {
        try await publicCloud()
        try await publicPageChecks()
      }
    } catch { result.error = error }
  }
  try check(done.wait(timeout: .now() + (local ? 850 : 120)) == .success, "Cloud test timed out.")
  if let error = result.error { throw error }
}

// Fixed public datasets only. No ambient credentials, writes, or arbitrary target URLs.
private func publicCloud() async throws {
  let directory = fm.temporaryDirectory.child("PublicCloud-\(UUID())")
  try fm.createDirectory(at: directory, withIntermediateDirectories: false)
  defer { try? fm.removeItem(at: directory) }
  for (provider, root, name, marker) in [
    (
      CloudProvider.s3, "https://noaa-ghcn-pds.s3.amazonaws.com/", "ghcnd-countries.txt",
      "US United States"
    ),
    (
      .google, "https://storage.googleapis.com/cloud-samples-data/ai-platform/flowers/",
      "flowers.csv", "gs://cloud-samples-data/ai-platform/flowers/"
    ),
  ] {
    let folder = try CloudStore(address: root, username: "", password: "", provider: provider)
    let list = try await folder.list(matching: name)
    try check(list.names.contains(name), "Public listing mismatch for \(provider.rawValue)")
    let object = try folder.object(named: name)
    let saved = try await object.saveDownload(into: directory)
    try check(saved.name == name, "Download filename")
    let data = try Data(contentsOf: saved)
    let another = try await object.resumableDownload(into: directory)
    try check(
      try another.name != saved.name && Data(contentsOf: another) == data,
      "Resumable public read mismatch")
    print(
      "PASS live \(provider.rawValue) anonymous resumable mode, conditional GET, same content and existing file preserved"
    )
    try check(
      try (saved as NSURL).resourceValues(forKeys: [.quarantinePropertiesKey])[
        .quarantinePropertiesKey] != nil, "Missing download quarantine")
    try check(
      data.range(of: Data(marker.utf8)) != nil, "Unexpected public content for \(provider.rawValue)"
    )
    print(
      "PASS live \(provider.rawValue) anonymous list and GET \(name) \(data.count) bytes SHA256 \(hex(SHA256.hash(data:data)))"
    )
  }
}

private func publicPageChecks() async throws {
  for (provider, address) in [
    (CloudProvider.s3, "https://noaa-ghcn-pds.s3.amazonaws.com/csv.gz/"),
    (.google, "https://storage.googleapis.com/cloud-samples-data/ai-platform/flowers/daisy/"),
  ] {
    let folder = try CloudStore(address: address, username: "", password: "", provider: provider)
    let first = try await folder.list()
    let second = try await folder.list(after: first)
    try check(
      first.page == 1 && second.page == 2 && !first.names.isEmpty && !second.names.isEmpty
        && Set(first.names).isDisjoint(with: second.names), "Public page mismatch")
    print(
      "PASS live \(provider.rawValue) anonymous pages 1 and 2 with \(first.names.count) and \(second.names.count) distinct file names"
    )
  }
}

private func localCloud() async throws {
  #if DEBUG
    let env = ProcessInfo.processInfo.environment
    guard let pem = env["FLOPPY_CA"], let account = env["FLOPPY_TEST_ID"],
      let password = env["FLOPPY_TEST_PASSWORD"], let s3 = UInt16(env["FLOPPY_MINIO"] ?? ""),
      let interrupted = UInt16(env["FLOPPY_INTERRUPTION"] ?? ""),
      let dav = UInt16(env["FLOPPY_DAV"] ?? "")
    else { throw Problem("Run Scripts/live-local.py.") }
    let ca = try Data(contentsOf: URL(fileURLWithPath: pem))
    let directory = fm.temporaryDirectory.child("CloudCheck-\(UUID())")
    try fm.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: directory) }
    let stub = "https://127.0.0.1:\(interrupted)/"
    var partial = try CloudStore(address: stub + "cut.bin", username: "", password: "")
    do {
      _ = try await partial.download()
      throw Problem("Untrusted certificate accepted.")
    } catch let error as Problem where error.localizedDescription.contains("HTTPS transfer failed")
    {}
    try partial.useTestCA(ca)
    do {
      _ = try await partial.saveDownload(into: directory)
      throw Problem("Incomplete download accepted.")
    } catch let error as Problem
      where error.localizedDescription.contains("HTTPS transfer failed")
      || error.localizedDescription.contains("Incomplete response")
    {}
    var stalled = try CloudStore(address: stub + "slow.bin", username: "", password: "")
    try stalled.useTestCA(ca)
    let operation = Task { try await stalled.saveDownload(into: directory) }
    let mark = URL(fileURLWithPath: pem).parent.child("started")
    for _ in 0..<100 {
      if mark.exists { break }
      try await Task.sleep(for: .milliseconds(50))
    }
    try check(mark.exists, "Stalled transfer did not start")
    operation.cancel()
    let cancelledAt = Date()
    let cancelled = await operation.result
    if case .success = cancelled { throw Problem("Cancelled download saved.") }
    try check(Date().timeIntervalSince(cancelledAt) < 5, "Slow cancellation")
    try check(
      try fm.contentsOfDirectory(atPath: directory.path).isEmpty, "Partial download published")
    print(
      "PASS untrusted TLS rejected, premature disconnect and in-flight cancellation with no partial file"
    )
    try await testDownloadPause(directory, stub: stub, ca: ca)
    try await retryChecks(directory, stub: stub, ca: ca, logs: URL(fileURLWithPath: pem).parent)
    let multi = env["FLOPPY_MULTI"] == "1"
    if multi {
      try check(
        directory.free > 16 * 1024 * block, "Allow at least 16 GiB free for the large network test."
      )
    }
    let file = directory.child("Sample – cloud.txt")
    let writer = try createHandle(file)
    for index in 0..<65 {
      try writer.write(contentsOf: Data(repeating: UInt8(index), count: block))
    }
    try writer.write(contentsOf: Data(repeating: 47, count: 55))
    try writer.close()
    let expected = try digest(file)
    for (provider, port, prefix) in [
      (CloudProvider.s3, s3, "floppy-test/Demo%20folder/"), (.webDAV, dav, "dav/"),
    ] {
      let root = "https://127.0.0.1:\(port)/\(prefix)"
      var folder = try CloudStore(
        address: root, username: account, password: password, provider: provider)
      try folder.useTestCA(ca)
      try await interruptedUpload(
        folder, file: file, expected: expected, directory: directory, multi: multi)
      let share = try FileShare(file: file, stagingIn: directory)
      let object = try await folder.upload(share)
      try check(object.lastPathComponent == share.object, "Upload name")
      let listing = try await folder.list()
      try check(listing.names.contains(share.object), "Missing file in live listing")
      do {
        _ = try await folder.upload(share)
        throw Problem("Duplicate upload accepted.")
      } catch let error as Problem where error.localizedDescription.contains("HTTP 412") {}
      let signedFile = try folder.object(named: share.object)
      let raw = try await signedFile.saveDownload(into: directory)
      try check(try Stamp(raw).size > 65 * block, "Large raw download size")
      let output = try await signedFile.saveDownload(into: directory, code: share.code)
      try check(try digest(output) == expected && output != file, "Live restore mismatch")
      print(
        "PASS live TLS \(provider.rawValue) 65 MiB + 55 bytes upload, readback, list, 412 on duplicate, raw and decrypted restore"
      )
    }
  #else
    throw Problem("Run Scripts/live-local.py with a debug build.")
  #endif
}

#if DEBUG
  // Simulate process loss without stack unwinding, including an uncheckpointed tail.
  func stopTransferWorker(downloading: Bool) throws {
    let env = ProcessInfo.processInfo.environment
    guard let checkpoint = env["TEST_CHECKPOINT"], let ca = env["FLOPPY_CA"],
      let user = env["FLOPPY_TEST_ID"], let password = env["FLOPPY_TEST_PASSWORD"],
      let provider = CloudProvider(rawValue: env["TEST_PROVIDER"] ?? ""),
      let url = env["TEST_FOLDER"],
      URL(string: url)?.host == "127.0.0.1", let bytes = try FileHandle.standardInput.readToEnd(),
      let code = String(data: bytes, encoding: .utf8)
    else { throw Problem("Invalid local worker") }
    var store = try CloudStore(address: url, username: user, password: password, provider: provider)
    try store.useTestCA(Data(contentsOf: URL(fileURLWithPath: ca)))
    let folder = store
    let done = DispatchSemaphore(value: 0)
    Task.detached {
      do {
        if downloading {
          _ = try await folder.resumableDownload(
            into: URL(fileURLWithPath: checkpoint).parent, code: code
          ) { stage, n, _ in
            if stage == "Downloading" && n >= 21 * block { _exit(74) }
          }
        } else {
          _ = try await folder.resume(URL(fileURLWithPath: checkpoint), code: code) { stage, n, _ in
            if stage == "Saved on server" && n >= 32 * block { _exit(72) }
          }
        }
      } catch { print("Worker stopped:", error.localizedDescription) }
      done.signal()
    }
    _ = done.wait(timeout: .now() + 90)
    throw Problem("Expected a transfer interruption")
  }

  private func interruptedUpload(
    _ folder: CloudStore, file: URL, expected: String, directory: URL, multi: Bool
  ) async throws {
    let work = directory.child(UUID().uuidString)
    try fm.createDirectory(at: work, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: work) }
    let provider = folder.provider
    let large = work.child("Network.bin")
    if multi {
      let h = try createHandle(large)
      try h.truncate(atOffset: UInt64(2048 * block + 55))
      try h.seek(toOffset: UInt64(2048 * block))
      try h.write(contentsOf: Data("Beyond two GiB".utf8))
      try h.close()
    }
    let source = multi ? large : file
    let checksum = source == file ? expected : try digest(large)
    let pending = try PendingUpload.prepare(
      file: source, expected: Stamp(source), folder: work, store: folder)
    func interrupt(_ url: URL, downloading: Bool) throws {
      let child = Process()
      child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
      child.arguments = [downloading ? "--stop-download" : "--stop-upload"]
      child.environment = ProcessInfo.processInfo.environment.merging([
        "TEST_CHECKPOINT": pending.checkpoint.path,
        "TEST_PROVIDER": provider.rawValue, "TEST_FOLDER": url.absoluteString,
      ]) { _, new in new }
      let pipe = Pipe()
      child.standardInput = pipe
      try pipe.fileHandleForWriting.write(contentsOf: Data(pending.code.utf8))
      try pipe.fileHandleForWriting.close()
      try child.run()
      child.waitUntilExit()
      try check(
        child.terminationStatus == (downloading ? 74 : 72),
        "Worker did not stop on \(provider.rawValue)")
    }
    try interrupt(folder.address, downloading: false)
    final class Meter: @unchecked Sendable {
      var restart: Int64 = -1
      var downloadStart: Int64 = -1
      var firstAck: Int64 = -1
      var final: Int64 = -1
    }
    let meter = Meter()
    let start = Date()
    let target = try await folder.resume(pending.checkpoint, code: pending.code) { phase, n, _ in
      if phase == "Resuming" { meter.restart = n }
      if phase == "Saved on server" && n > meter.restart {
        if meter.firstAck == -1 { meter.firstAck = n }
        meter.final = n
      }
    }
    let resumeTime = Date().timeIntervalSince(start)
    let count = try Stamp(source).size
    try check(
      meter.restart == 32 * block && meter.firstAck == 48 * block && meter.final > count,
      "Resume offset mismatch")
    let download = try folder.object(named: target.lastPathComponent)
    try interrupt(download.address, downloading: true)
    let output = try await download.resumableDownload(into: work, code: pending.code) {
      stage, n, _ in
      if stage == "Resuming download" { meter.downloadStart = n }
    }
    try check(
      meter.downloadStart == 16 * block, "Download did not restart from the last saved block")
    try check(
      try !fm.contentsOfDirectory(atPath: work.path).contains(where: {
        $0.hasSuffix(".floppydownload")
      }), "Download state remained")
    print(
      "PASS \(provider.rawValue) encrypted HTTP 206 download after process exit at 21 MiB, restarted from \(meter.downloadStart), cleanup passed"
    )
    try check(
      try digest(output) == checksum && Stamp(output).size == count, "Restored upload differs")
    print(
      "PASS \(provider.rawValue) \(count) bytes. Child exit after \(meter.restart), next ack \(meter.firstAck), final ciphertext \(meter.final), resume + readback \(String(format:"%.2f",resumeTime)) s. Restored SHA-256 \(checksum)."
    )
    var stats = rusage()
    getrusage(RUSAGE_SELF, &stats)
    print("Checks peak resident bytes so far: \(stats.ru_maxrss)")
    fflush(stdout)
  }
#endif

#if DEBUG
  private final class TransferSignal: @unchecked Sendable {
    private let lock = NSLock()
    private var reached = false
    func signal() { lock.withLock { reached = true } }
    func waitForProgress() async throws -> Bool {
      for _ in 0..<400 {
        if lock.withLock({ reached }) { return true }
        try await Task.sleep(for: .milliseconds(20))
      }
      return false
    }
  }
  private func testDownloadPause(_ directory: URL, stub: String, ca: Data) async throws {
    var test = try CloudStore(address: stub + "pause.bin", username: "", password: "")
    try test.useTestCA(ca)
    let server = test
    let ready = TransferSignal()
    let task = Task.detached {
      try await server.resumableDownload(into: directory) { stage, done, _ in
        if stage == "Downloading" && done == block { ready.signal() }
      }
    }
    defer { task.cancel() }
    try check(try await ready.waitForProgress(), "First MiB did not arrive")
    do {
      _ = try await server.resumableDownload(into: directory)
      throw Problem("Concurrent download accepted")
    } catch let error as Problem
      where error.localizedDescription.hasPrefix("Download already running")
    {}
    task.cancel()
    if case .success = await task.result { throw Problem("Paused partial published") }
    try check(!directory.child("pause.bin").exists, "Premature publication")
    let final = try await server.resumableDownload(into: directory)
    try check(
      try Data(contentsOf: final) == Data(repeating: 65, count: block)
        + Data(repeating: 66, count: block), "Unexpected bytes after pause")
    print(
      "PASS local TLS pause at 1 MiB, concurrent download refused, exact HTTP 206 continuation and final bytes"
    )
  }
#endif

#if DEBUG
  private func retryChecks(_ dir: URL, stub: String, ca: Data, logs: URL) async throws {
    func store(_ name: String) throws -> CloudStore {
      var test = try CloudStore(address: stub + name + ".bin", username: "", password: "")
      try test.useTestCA(ca)
      return test
    }
    func requests(_ name: String) throws -> [String] {
      try String(contentsOf: logs.child(name + ".log"), encoding: .utf8).split(separator: "\n").map(
        String.init)
    }
    func offsets(_ name: String) throws -> [Int] {
      let raw = try requests(name)
      try check(raw.first == "first", "Expected initial full request")
      return try raw.dropFirst().map { value in
        guard value.hasPrefix("bytes="), value.hasSuffix("-"),
          let n = Int(value.dropFirst(6).dropLast()), n > 0, n <= block
        else { throw Problem("Invalid range after drop") }
        return n
      }
    }
    let success = try await store("retry").resumableDownload(into: dir, retryInterruptions: true)
    let starts = try offsets("retry")
    try check(
      try Data(contentsOf: success) == Data(repeating: 65, count: block)
        + Data(repeating: 66, count: block) && starts.count == 1,
      "Failed to recover a short connection")
    print(
      "PASS local TLS connection loss, one automatic range request at \(starts[0]), matching 2 MiB content"
    )
    let waiting = TransferSignal()
    let cancel = try store("cancel")
    let operation = Task.detached {
      try await cancel.resumableDownload(into: dir, retryInterruptions: true) { stage, _, _ in
        if stage.hasPrefix("Retry ") { waiting.signal() }
      }
    }
    defer { operation.cancel() }
    try check(try await waiting.waitForProgress(), "Retry timer did not start")
    operation.cancel()
    do {
      _ = try await operation.value
      throw Problem("Cancelled retry published a file")
    } catch is CancellationError {}
    for (name, status) in [("changed", "HTTP 412"), ("denied", "HTTP 403")] {
      do {
        _ = try await store(name).resumableDownload(into: dir, retryInterruptions: true)
        throw Problem("Unexpected HTTP success")
      } catch let e as Problem where e.localizedDescription.contains(status) {}
      try check(
        try offsets(name).count == (name == "changed" ? 1 : 0)
          && !dir.child(name + ".bin").exists, "Unexpected retry after HTTP failure")
    }
    try check(
      try requests("cancel") == ["first"] && !dir.child("cancel.bin").exists, "Cancellation retried"
    )
    print("PASS cancelled backoff and refusal to retry HTTP 403 or a changed version (412)")
    let interrupted = try store("cut-again")
    do {
      _ = try await interrupted.resumableDownload(into: dir, retryInterruptions: true)
      throw Problem("Unexpected completion of repeatedly interrupted response")
    } catch let e as Problem
      where e.localizedDescription.contains("HTTPS transfer failed")
      || e.localizedDescription.contains("Incomplete response")
    {}
    let work = interrupted.downloadWorkspace(in: dir, decrypting: false)
    let retries = try offsets("cut-again")
    let retained = try Data(contentsOf: work.child("content.part"))
    let saved = [0] + retries + [retained.count]
    try check(
      retries.count == 3
        && zip(saved, saved.dropFirst()).allSatisfy({ $1 > $0 && $1 - $0 <= 262144 })
        && !dir.child("cut-again.bin").exists
        && retained == Data(repeating: 67, count: retained.count),
      "Retry cap or durable prefix failed")
    print(
      "PASS three-retry limit on repeated TLS disconnects, four GETs total, \(retained.count) bytes kept and no published output"
    )
    fflush(stdout)
  }
#endif
