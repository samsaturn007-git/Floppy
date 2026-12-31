import AppKit
import ApplicationServices

// Optional, interactive smoke test for a generated movie on an isolated
// read-only volume. Never send keyboard or mouse events to the desktop.
enum PlayerError: Error { case unavailable, noMovie, noTimeline, seekFailed }

func attribute<T>(_ element: AXUIElement, _ key: String) -> T? {
  var value: CFTypeRef?
  guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
  return value as? T
}

func find(_ root: AXUIElement, role: String, description: String, depth: Int = 0) -> AXUIElement? {
  guard depth < 10 else { return nil }
  if attribute(root, kAXRoleAttribute) as String? == role,
     attribute(root, kAXDescriptionAttribute) as String? == description { return root }
  for child in (attribute(root, kAXChildrenAttribute) as [AXUIElement]?) ?? [] {
    if let found = find(child, role: role, description: description, depth: depth + 1) { return found }
  }
  return nil
}

@MainActor func run() async throws {
  guard AXIsProcessTrusted(), CommandLine.arguments.count == 2,
    NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.QuickTimePlayerX").isEmpty
  else { throw PlayerError.unavailable }
  let url = URL(fileURLWithPath: CommandLine.arguments[1])
  guard url.lastPathComponent == "Floppy-Scrub-Fixture.mp4", url.path.hasPrefix("/private/tmp/Floppy-Player."),
    try url.resourceValues(forKeys: [.volumeIsReadOnlyKey]).volumeIsReadOnly == true else {
    throw PlayerError.noMovie
  }
  let prior = NSWorkspace.shared.frontmostApplication
  let config = NSWorkspace.OpenConfiguration()
  config.activates = false
  config.addsToRecentItems = false
  config.createsNewApplicationInstance = true
  let player = try await NSWorkspace.shared.open([url],
    withApplicationAt: URL(fileURLWithPath: "/System/Applications/QuickTime Player.app"), configuration: config)
  let pid = player.processIdentifier
  let app = AXUIElementCreateApplication(pid)
  AXUIElementSetMessagingTimeout(app, 1)
  defer {
    if player.isActive { _ = prior?.activate() }
    let windows = (attribute(app, kAXWindowsAttribute) as [AXUIElement]?) ?? []
    if windows.allSatisfy({ attribute($0, kAXTitleAttribute) as String? == url.lastPathComponent }) {
      _ = player.terminate()
    }
  }
  guard setpriority(PRIO_PROCESS, id_t(pid), 19) == 0 else { throw PlayerError.unavailable }
  for _ in 0..<120 where !player.isFinishedLaunching { try await Task.sleep(for: .milliseconds(100)) }
  try await Task.sleep(for: .milliseconds(250))
  if !player.isActive { _ = player.activate() }
  for _ in 0..<50 {
    try await Task.sleep(for: .milliseconds(100))
    let windows = (attribute(app, kAXWindowsAttribute) as [AXUIElement]?) ?? []
    guard let movie = windows.first(where: { attribute($0, kAXTitleAttribute) as String? == url.lastPathComponent }),
      let slider = find(movie, role: kAXSliderRole, description: "timeline"),
      let elapsed = find(movie, role: kAXStaticTextRole, description: "elapsed time"),
      let max = attribute(slider, kAXMaxValueAttribute) as NSNumber?, max.doubleValue > 0 else { continue }
    for seconds in [3, 12, 6, 14, 1] {
      let target = max.doubleValue * Double(seconds) / 16.0
      let status = AXUIElementSetAttributeValue(slider, kAXValueAttribute as CFString, NSNumber(value: target))
      guard status == .success else {
        print("QuickTime timeline rejected seek", status.rawValue)
        throw PlayerError.seekFailed
      }
      var matched = false
      for _ in 0..<25 {
        try await Task.sleep(for: .milliseconds(80))
        let value: String = attribute(elapsed, kAXValueAttribute) ?? ""
        if let t = Int(value.split(separator: ":").last ?? ""), abs(t - seconds) <= 1 {
          matched = true
          print("Requested", seconds, "s, QuickTime elapsed", value)
          break
        }
      }
      guard matched else { throw PlayerError.seekFailed }
    }
    print("PASS QuickTime Player opened the mounted movie and reported five forward and reverse seeks")
    return
  }
  throw PlayerError.noTimeline
}

do { try await run() } catch { print("FAIL QuickTime fixture", error); exit(1) }
