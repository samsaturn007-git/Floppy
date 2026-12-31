import AppKit
import Carbon.HIToolbox
import Core
import IOKit.pwr_mgt

struct AwakeTimer {
  private var token: IOPMAssertionID?
  private(set) var deadline: TimeInterval?
  var running: Bool { token != nil }
  mutating func start(minutes: Int, now: TimeInterval, safety: DesktopSafety,
                      acquire: (Double) -> IOPMAssertionID? = Self.acquire) -> Bool {
    guard !running, [5, 15, 30, 60].contains(minutes), safety.canStayAwake,
          let id = acquire(Double(minutes * 60)) else { return false }
    token = id
    deadline = now + Double(minutes * 60)
    return true
  }
  mutating func tick(now: TimeInterval, safety: DesktopSafety, release: (IOPMAssertionID) -> Void = Self.release) {
    guard let deadline, now >= deadline || !safety.canStayAwake else { return }
    stop(release: release)
  }
  mutating func stop(release: (IOPMAssertionID) -> Void = Self.release) {
    if let token { release(token) }
    token = nil
    deadline = nil
  }
  private static func acquire(_ seconds: Double) -> IOPMAssertionID? {
    var id = IOPMAssertionID()
    let result = IOPMAssertionCreateWithDescription(kIOPMAssertPreventUserIdleSystemSleep as CFString,
      "Floppy awake timer" as CFString, nil, nil, nil, seconds, kIOPMAssertionTimeoutActionRelease as CFString, &id)
    return result == kIOReturnSuccess ? id : nil
  }
  #if M8_CHECKS
  static func briefCheck() -> Bool? {
    guard DesktopSafety.current().canStayAwake else { return nil }
    guard let token = acquire(1) else { return false }
    return IOPMAssertionRelease(token) == kIOReturnSuccess
  }
  #endif
  private static func release(_ id: IOPMAssertionID) { IOPMAssertionRelease(id) }
}

@MainActor final class DesktopSession: NSObject, ObservableObject {
  static let shared = DesktopSession()
  @Published var history = ClipHistory()
  @Published private(set) var exclusions: Set<String>
  @Published var note = ""
  @Published var shot: CGImage?
  @Published var color = ""
  @Published var review: PartnerReview?
  @Published var epoch = 0
  @Published private(set) var busy = false
  @Published private(set) var awakeUntil: TimeInterval?
  private var awake = AwakeTimer()
  private let overlay = DesktopOverlay()
  private var operation: Task<Void, Never>?
  private var timer: Timer?
  private var visible = false
  private var blocked = false
  private var requestingAccess = false
  private let fixture: Bool
  private let key = "clipboardExcludedApps"
  private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

  init(fixture: Bool = false) {
    self.fixture = fixture
    exclusions = fixture ? [] : Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
    super.init()
    guard !fixture else { return }
    let center = NSWorkspace.shared.notificationCenter
    for name in [NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.willSleepNotification,
                 NSWorkspace.screensDidSleepNotification, NSWorkspace.willPowerOffNotification] {
      center.addObserver(self, selector: #selector(interrupt), name: name, object: nil)
    }
    center.addObserver(self, selector: #selector(changedApp), name: NSWorkspace.didActivateApplicationNotification, object: nil)
    DistributedNotificationCenter.default().addObserver(self, selector: #selector(interrupt),
      name: Notification.Name("com.apple.screenIsLocked"), object: nil, suspensionBehavior: .deliverImmediately)
    NotificationCenter.default.addObserver(self, selector: #selector(interrupt),
      name: NSApplication.willTerminateNotification, object: nil)
    NotificationCenter.default.addObserver(self, selector: #selector(screenChanged),
      name: NSApplication.didChangeScreenParametersNotification, object: nil)
  }

  @objc private func changedApp() {
    if history.state == .collecting { history.boundary() }
  }
  @objc private func screenChanged() { overlay.cancel() }
  @objc func interrupt() {
    history.stop()
    requestingAccess = false
    stopAwake()
    clearPanel()
    blocked = true
    note = "Private tools stopped. Check the session and start again."
    schedule()
  }
  func appear() { visible = true; schedule() }
  func leave() { visible = false; clearPanel(); schedule() }
  func clearPanel() {
    epoch &+= 1
    operation?.cancel()
    operation = nil
    overlay.cancel()
    busy = false
    shot = nil
    color = ""
    review = nil
    note = ""
  }
  private func schedule() {
    guard !fixture, visible || awake.running || history.state == .collecting || !history.entries.isEmpty else {
      timer?.invalidate(); timer = nil; return
    }
    guard timer == nil else { return }
    let timer = Timer(timeInterval: 0.4, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.tick() }
    }
    timer.tolerance = 0.08
    RunLoop.main.add(timer, forMode: .common)
    self.timer = timer
  }
  private func tick() {
    guard DesktopSafety.active else { if !blocked { interrupt() }; return }
    blocked = false
    overlay.tick(now)
    if awake.running {
      awake.tick(now: now, safety: .current())
      if !awake.running { awakeUntil = nil; note = "Awake timer ended." }
    }
    if !history.entries.isEmpty {
      var updated = history
      updated.expire(now)
      if updated.entries.count != history.entries.count { history = updated }
    }
    if history.state == .paused && !history.entries.isEmpty && NSPasteboard.general.accessBehavior != .alwaysAllow {
      history.stop()
      note = "Clipboard access changed. History cleared."
    }
    if history.state == .collecting {
      let board = NSPasteboard.general, app = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
      let count = board.changeCount, excluded = exclusions
      let permission = board.accessBehavior
      let initial = requestingAccess && permission == .default
      let permitted = initial || permission == .alwaysAllow
      guard history.pending(count, app: app) || !permitted else { return }
      // Reading a promised flavor can re-enter AppKit. Commit only against the same session.
      var updated = history
      let version = epoch
      var requested = false
      updated.observe(count: count, app: app, exclusions: excluded,
                      allowed: permitted, safe: true, now: now) {
        requested = initial
        let value = ClipHistory.read(board, count: count, exclusions: excluded)
        guard DesktopSafety.active, NSWorkspace.shared.frontmostApplication?.bundleIdentifier == app,
              board.accessBehavior == .alwaysAllow, board.changeCount == count else { return nil }
        return value
      }
      if version == epoch && history.state == .collecting {
        if requested || !permitted || permission == .alwaysAllow {
          if requestingAccess { note = "" }
          requestingAccess = false
          if board.accessBehavior != .alwaysAllow {
            updated.stop()
            updated.start(allowed: false, count: count, app: app)
            note = Self.permissionHelp
          }
        }
        history = updated
      }
    }
    schedule()
  }

  private static let permissionHelp = "Check Floppy’s pasteboard access in Privacy & Security. Choose Always Allow and retry."
  func startHistory() {
    guard !fixture, DesktopSafety.active else { note = "Secure input or session restriction. Try again later."; return }
    let board = NSPasteboard.general
    // Start at the current count. Only the next copy can prompt macOS, and
    // programmatic collection never continues with per-paste or denied access.
    requestingAccess = board.accessBehavior == .default
    let allowed = requestingAccess || board.accessBehavior == .alwaysAllow
    if !allowed { history.clear() }
    history.start(allowed: allowed, count: board.changeCount,
                  app: NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
    note = !allowed ? Self.permissionHelp : requestingAccess
      ? "Copy harmless text in another app to request access. Allow ongoing access in Privacy & Security." : ""
    schedule()
  }
  func changeExclusion(_ bundle: String, add: Bool) {
    let id = bundle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard id.contains("."), id.utf8.count <= 200, !id.contains(" ") else { note = "Enter an app bundle ID."; return }
    if add { exclusions.insert(id) } else { exclusions.remove(id) }
    if !fixture { UserDefaults.standard.set(exclusions.sorted(), forKey: key) }
    history.clear()
    history.boundary()
    epoch &+= 1
    note = "Exclusions updated. History cleared."
  }
  func copy(_ id: UUID? = nil) {
    guard !fixture else { return }
    let ok = history.copy(id, now: now, safe: DesktopSafety.active) { ClipHistory.stage($0, on: .general) }
    note = ok ? "Copied on this Mac. Press ⌘V in the destination." : "Copy unavailable or expired."
  }
  func startAwake(_ minutes: Int) {
    guard !fixture, awake.start(minutes: minutes, now: now, safety: .current()) else {
      note = "Connect power, check Low Power Mode and let your Mac cool before trying again."; return
    }
    awakeUntil = awake.deadline
    note = "Idle system sleep delayed. The display can still sleep."
    schedule()
  }
  func stopAwake() { awake.stop(); awakeUntil = nil }
  func start(_ tool: ScreenTool, minutes: Int) {
    guard !fixture, !busy else { return }
    shot = nil
    color = ""
    note = ""
    busy = true
    overlay.show(tool, minutes: minutes) { [weak self] result in
      guard let self else { return }
      busy = false
      do {
        if let image = try result.get() {
          if tool == .color { color = try ScreenTool.sample(image) } else { shot = image }
        }
      } catch { note = error.localizedDescription }
    }
  }
  func run(_ job: @escaping () throws -> String) {
    guard !fixture, !busy, DesktopSafety.active else { note = "Session unavailable."; return }
    busy = true
    note = "Waiting for a response…"
    let version = epoch
    operation = Task {
      let worker = Task.detached(priority: .background) { try job() }
      let result = await withTaskCancellationHandler { await worker.result } onCancel: { worker.cancel() }
      guard !Task.isCancelled, version == epoch else { return }
      guard DesktopSafety.active else { interrupt(); return }
      busy = false
      operation = nil
      switch result {
      case .success(let message): note = message
      case .failure(let error): note = error.localizedDescription
      }
    }
  }

  func lockScreen() {
    guard !fixture, DesktopSafety.active else { return }
    interrupt()
    // Use the standard system shortcut only with existing permission. Never request
    // Accessibility, invoke a private lock API or change the login policy.
    guard CGPreflightPostEventAccess(), let source = CGEventSource(stateID: .combinedSessionState),
          let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_Q), keyDown: true),
          let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_Q), keyDown: false) else {
      note = "Press ⌃⌘Q now to lock your Mac."; return
    }
    down.flags = [.maskCommand, .maskControl]
    up.flags = down.flags
    down.post(tap: .cghidEventTap)
    up.post(tap: .cghidEventTap)
    note = "If the screen stayed unlocked, press ⌃⌘Q."
  }
}
