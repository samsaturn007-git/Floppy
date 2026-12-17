import Core
import CryptoKit
import Foundation
import Network

// Explicitly opt in. Always use a fixed anonymous public object. No provider credentials.
package func publicLargeCheck(worker: Bool) throws {
  #if DEBUG
    let configuration = "debug"
  #else
    let configuration = "release"
  #endif
  guard let executable = Bundle.main.executableURL else {
    throw Problem("Unable to identify the running binary.")
  }
  if !worker {
    let version =
      Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
      ?? "standalone"
    print(
      "Public read using \(executable.lastPathComponent) \(version) (\(configuration)). Anonymous HTTPS only."
    )
    fflush(stdout)
  }
  let monitor = NWPathMonitor()
  let ready = DispatchSemaphore(value: 0)
  monitor.pathUpdateHandler = { _ in ready.signal() }
  monitor.start(queue: .global())
  defer { monitor.cancel() }
  try check(
    ready.wait(timeout: .now() + 10) == .success && monitor.currentPath.status == .satisfied
      && !monitor.currentPath.isConstrained && !monitor.currentPath.isExpensive,
    "No unrestricted network path.")
  let directory: URL
  if worker {
    guard let name = ProcessInfo.processInfo.environment["FLOPPY_PUBLIC_WORKER"],
      UUID(uuidString: name) != nil
    else { throw Problem("Run --public-multi-gib") }
    directory = fm.temporaryDirectory.child("FloppyInternet-" + name)
  } else {
    directory = fm.temporaryDirectory.child("FloppyInternet-" + UUID().uuidString)
    try fm.createDirectory(
      at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
  }
  defer { if !worker { try? fm.removeItem(at: directory) } }
  let started = Date()
  if !worker {
    try check(directory.free > 5 * 1024 * block, "Allow 5 GiB free.")
    let child = Process()
    child.executableURL = executable
    child.arguments = ["--public-read-worker"]
    child.environment = ProcessInfo.processInfo.environment.merging([
      "FLOPPY_PUBLIC_WORKER": String(directory.name.suffix(36))
    ]) { _, new in new }
    try child.run()
    child.waitUntilExit()
    try check(
      child.terminationStatus == 73 && !directory.child("index.csv.gz").exists,
      "Expected a worker exit after 32 MiB.")
  }
  let done = DispatchSemaphore(value: 0)
  final class Result: @unchecked Sendable {
    var error: Error?
    var offset: Int64 = -1
    var retries = 0
  }
  let result = Result()
  Task.detached {
    defer { done.signal() }
    do {
      let server = try CloudStore(
        address: "https://storage.googleapis.com/gcp-public-data-sentinel-2/index.csv.gz",
        username: "", password: "", provider: .google)
      let file = try await server.resumableDownload(into: directory, retryInterruptions: true) {
        stage, n, total in
        if stage.hasPrefix("Retry ") {
          result.retries += 1
          print(stage)
          fflush(stdout)
        }
        if stage == "Resuming download" {
          if result.offset == -1 { result.offset = n }
          print("Starting at \(n) / \(total) bytes")
          fflush(stdout)
        }
        if stage == "Download saved" {
          if worker && n == 32 * block {
            print("Simulated process loss at \(n)")
            fflush(stdout)
            _exit(73)
          }
          if n % Int64(128 * block) == 0 {
            print(
              "Checkpoint \(n) / \(total) bytes after \(Int(Date().timeIntervalSince(started))) s"
            )
            fflush(stdout)
          }
        }
      }
      let elapsed = Date().timeIntervalSince(started)
      try check(
        try !worker && result.offset == 32 * block && Stamp(file).size == 3_896_346_349,
        "Unexpected size or resume offset.")
      try check(
        try fm.contentsOfDirectory(atPath: directory.path) == ["index.csv.gz"],
        "Unfinished download state")
      try check(
        try (file as NSURL).resourceValues(forKeys: [.quarantinePropertiesKey])[
          .quarantinePropertiesKey] != nil, "No quarantine metadata.")
      // Compare the public object's x-goog-hash MD5 for transport integrity only.
      var md5 = Insecure.MD5()
      let input = try readHandle(file)
      defer { try? input.close() }
      while try autoreleasepool(invoking: { () throws -> Bool in
        guard let data = try input.read(upToCount: block), !data.isEmpty else { return false }
        md5.update(data: data)
        return true
      }) {}
      let value = Data(md5.finalize()).base64EncodedString()
      try check(value == "yKKzcnLRzXzjIyPtJVkQ2Q==", "Public sample changed or checksum mismatch.")
      let hash = try digest(file)
      try check(
        hash == "d3985ea5e9077ed524c131d6884953fd06efff2da7ba5b0012a2eba41486d313",
        "SHA-256 does not match the previously verified sample.")
      var usage = rusage()
      getrusage(RUSAGE_SELF, &usage)
      print(
        "PASS Google public HTTPS download 3896346349 bytes, process exit and HTTP 206 restart at \(result.offset), \(result.retries) retries, \(String(format:"%.2f",elapsed)) s including restart and local readback, quarantine and cleanup. MD5 base64 \(value) SHA-256 \(hash). Parent peak resident bytes \(usage.ru_maxrss)."
      )
    } catch { result.error = error }
  }
  try check(done.wait(timeout: .now() + 14400) == .success, "Public download test timed out.")
  if let error = result.error { throw error }
}
