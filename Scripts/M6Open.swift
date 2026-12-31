import AppKit
import ApplicationServices

enum Issue: Error { case noAccess, unexpectedPath, busy, missingDocument, priority }

func attribute<T>(_ element: AXUIElement, _ name: String) -> T? {
  var ref: CFTypeRef?
  guard AXUIElementCopyAttributeValue(element, name as CFString, &ref) == .success else {
    return nil
  }
  return ref as? T
}

@MainActor
func verify(_ url: URL, app: String, id: String) async throws {
  guard AXIsProcessTrusted() else { throw Issue.noAccess }
  guard url.path.hasPrefix("/private/tmp/Floppy-M6."), url.pathComponents.count == 5,
    !url.lastPathComponent.hasPrefix("."),
    url.resolvingSymlinksInPath().standardizedFileURL == url.standardizedFileURL
  else { throw Issue.unexpectedPath }
  guard NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty else {
    throw Issue.busy
  }
  let prior = NSWorkspace.shared.frontmostApplication
  let configuration = NSWorkspace.OpenConfiguration()
  configuration.activates = false
  configuration.addsToRecentItems = false
  configuration.createsNewApplicationInstance = true
  let instance = try await NSWorkspace.shared.open(
    [url], withApplicationAt: URL(fileURLWithPath: "/System/Applications/\(app).app"),
    configuration: configuration)
  let pid = instance.processIdentifier
  let ax = AXUIElementCreateApplication(pid)
  AXUIElementSetMessagingTimeout(ax, 1)
  func owned(_ window: AXUIElement) -> Bool {
    let title: String = attribute(window, kAXTitleAttribute) ?? ""
    let path: String = attribute(window, kAXDocumentAttribute) ?? ""
    return title.contains(url.deletingPathExtension().lastPathComponent)
      || URL(string: path)?.path == url.path
  }
  defer {
    if instance.isActive { _ = prior?.activate() }
    let windows: [AXUIElement] = attribute(ax, kAXWindowsAttribute) ?? []
    if windows.allSatisfy(owned) { _ = instance.terminate() }
  }
  guard setpriority(PRIO_PROCESS, id_t(pid), 19) == 0 else { throw Issue.priority }
  let policy = Process()
  policy.executableURL = URL(fileURLWithPath: "/usr/sbin/taskpolicy")
  policy.arguments = ["-b", "-p", String(pid)]
  try policy.run()
  policy.waitUntilExit()
  guard policy.terminationStatus == 0 else { throw Issue.priority }
  print("Checking", app, "at nice", getpriority(PRIO_PROCESS, id_t(pid)))
  fflush(stdout)
  let deadline = Date().addingTimeInterval(60)
  var retried = false
  var activated = false
  while !instance.isTerminated && Date() < deadline {
    try await Task.sleep(for: .milliseconds(100))
    let windows: [AXUIElement] = attribute(ax, kAXWindowsAttribute) ?? []
    if !retried && instance.isFinishedLaunching && windows.isEmpty {
      retried = true
      let again = NSWorkspace.OpenConfiguration()
      again.activates = false
      again.addsToRecentItems = false
      _ = try await NSWorkspace.shared.open(
        [url], withApplicationAt: URL(fileURLWithPath: "/System/Applications/\(app).app"),
        configuration: again)
    }
    if !activated && retried && windows.isEmpty && instance.isFinishedLaunching {
      activated = true
      _ = instance.activate()
    }
    if windows.contains(where: owned) {
      print("PASS \(app) reopened the verified \(url.pathExtension.uppercased()) copy")
      fflush(stdout)
      return
    }
  }
  throw Issue.missingDocument
}

do {
  let root = URL(fileURLWithPath: CommandLine.arguments[1])
  var missing = false
  do {
    try await verify(
      root.appendingPathComponent("GST invoice.pdf"), app: "Preview", id: "com.apple.Preview")
  } catch {
    print("Preview:", error)
    missing = true
  }
  try await verify(
    root.appendingPathComponent("QuickTime-Fixture.mp4"), app: "QuickTime Player",
    id: "com.apple.QuickTimePlayerX")
  if missing { throw Issue.missingDocument }
} catch {
  print("FAIL Native reopen", error)
  exit(1)
}
