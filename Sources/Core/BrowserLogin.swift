import Foundation

/// One cancellable helper interaction. Keeps the callback state and helper diagnostics
/// in memory, and never forwards arbitrary links or log text to the UI.
public final class BrowserLogin: @unchecked Sendable {
  private let lock = NSLock()
  private var active: Process?
  private var cancelled = false
  private let open: @Sendable (URL) -> Bool
  public init(open: @escaping @Sendable (URL) -> Bool) { self.open = open }

  public func cancel() {
    lock.withLock {
      cancelled = true
      if let active, active.isRunning { active.terminate() }
    }
  }
  public func checkCancellation() throws {
    if lock.withLock({ cancelled }) { throw CancellationError() }
  }
  private static func link(in text: String) -> URL? {
    guard
      let match = text.firstMatch(
        of: #/http://127\.0\.0\.1:53682/auth\?state=[a-zA-Z0-9_-]+(?=\s)/#)
    else { return nil }
    return URL(string: String(match.output))
  }

  public func run(_ p: Process, provider: String, browser: Bool, timeout: TimeInterval = 300) throws
  {
    let log = Pipe()
    p.standardError = log
    try lock.withLock {
      if cancelled { throw CancellationError() }
      try p.run()
      active = p
    }
    let deadline = Date().addingTimeInterval(timeout)
    let limit = DispatchWorkItem { [weak p] in if let p, p.isRunning { p.terminate() } }
    DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: limit)
    defer {
      limit.cancel()
      lock.withLock { active = nil }
    }
    var diagnostics = ""
    var launched = false
    var refused = false
    while true {
      let bytes = log.fileHandleForReading.availableData
      guard !bytes.isEmpty else { break }
      diagnostics = String((diagnostics + String(decoding: bytes, as: UTF8.self)).suffix(16384))
      if browser && !launched && !refused, let link = Self.link(in: diagnostics) {
        if open(link) {
          launched = true
        } else {
          refused = true
          if p.isRunning { p.terminate() }
        }
      }
    }
    p.waitUntilExit()
    try checkCancellation()
    guard !refused else { throw Problem("Couldn’t open your browser. Try again.") }
    guard p.terminationStatus == 0 else {
      let message = diagnostics.lowercased()
      if Date() >= deadline {
        throw Problem("\(provider) timed out. Check your connection and try again.")
      }
      if message.contains("address already in use") {
        throw Problem("Another sign-in is active on this Mac. Finish it, then try again.")
      }
      if message.contains("access_denied") || message.contains("access denied") {
        throw Problem(
          "\(provider) access was declined. You can try again or choose a different account.")
      }
      if message.contains("invalid_client") || message.contains("deleted_client")
        || message.contains("disabled_client")
      {
        throw Problem(
          "\(provider) no longer accepts this sign-in client. Update Floppy or connect a synced folder."
        )
      }
      if message.contains("401") || message.contains("403") {
        throw Problem("\(provider) refused access. Check your account permissions or app password.")
      }
      if message.contains("certificate") {
        throw Problem("Can’t verify the server’s certificate. Check the HTTPS address.")
      }
      throw Problem(
        "Couldn’t connect to \(provider). Check your connection and permissions, then try again.")
    }
  }
}
