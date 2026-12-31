import AppKit
import ApplicationServices

// Optional check. Leave Desktop alone and refuse to reuse an existing window or tab.
enum FinderCheckError: Error { case unavailable, existingWindows, invalidFixture, missingWindow, missingItems }

func get<T>(_ element: AXUIElement, _ key: String) -> T? {
  var value: CFTypeRef?
  guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
  return value as? T
}

func collect(_ element: AXUIElement, depth: Int = 0, into names: inout Set<String>) {
  guard depth < 16 else { return }
  for key in [kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute] {
    if let value = get(element, key) as String?, value.hasPrefix("FloppySample") {
      var size = CGSize.zero
      if let bounds = get(element, kAXSizeAttribute) as AXValue?,
        AXValueGetValue(bounds, .cgSize, &size), size.width > 0, size.height > 0 {
        names.insert((value as NSString).deletingPathExtension)
      }
    }
  }
  for child in (get(element, kAXChildrenAttribute) as [AXUIElement]?) ?? [] {
    collect(child, depth: depth + 1, into: &names)
  }
}

@MainActor func checkFinder() async throws {
  guard AXIsProcessTrusted(), CommandLine.arguments.count == 2,
    (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool != true,
    let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first,
    let location = app.bundleURL else { throw FinderCheckError.unavailable }
  let url = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
  let components = url.pathComponents
  guard components.count == 6, components[1...2] == ["private", "tmp"],
    components[3].hasPrefix("Floppy-Player."), components[4] == "Drive",
    components[5].hasPrefix("Floppy-View-"), UUID(uuidString: String(components[5].dropFirst(12))) != nil,
    try url.resourceValues(forKeys: [.volumeIsReadOnlyKey]).volumeIsReadOnly == true
  else { throw FinderCheckError.invalidFixture }
  let finder = AXUIElementCreateApplication(app.processIdentifier)
  AXUIElementSetMessagingTimeout(finder, 1)
  func windows() -> [AXUIElement]? {
    (get(finder, kAXWindowsAttribute) as [AXUIElement]?)?.filter {
      get($0, kAXSubroleAttribute) as String? != "AXDesktop"
    }
  }
  guard windows()?.isEmpty == true else { throw FinderCheckError.existingWindows }
  let config = NSWorkspace.OpenConfiguration()
  let previous = NSWorkspace.shared.frontmostApplication
  defer { if app.isActive { _ = previous?.activate() } }
  config.activates = true
  config.addsToRecentItems = false
  let start = ContinuousClock.now
  _ = try await NSWorkspace.shared.open([url], withApplicationAt: location, configuration: config)
  for _ in 0..<100 {
    if let window = windows()?.first(where: { get($0, kAXTitleAttribute) as String? == url.lastPathComponent }) {
      defer {
        if get(window, kAXTitleAttribute) as String? == url.lastPathComponent,
           let close = get(window, kAXCloseButtonAttribute) as AXUIElement? {
          _ = AXUIElementPerformAction(close, kAXPressAction as CFString)
        }
      }
      let appeared = ContinuousClock.now - start
      let expected = Set((1...4).map { "FloppySample" + String($0) })
      var names = Set<String>()
      for _ in 0..<60 {
        names.removeAll()
        collect(window, into: &names)
        if names == expected {
          print("PASS Finder window after", appeared, "and all four labels with layout bounds after", ContinuousClock.now - start)
          return
        }
        try await Task.sleep(for: .milliseconds(40))
      }
      print("Finder displayed", names.count, "of", expected.count, "expected labels")
      throw FinderCheckError.missingItems
    }
    try await Task.sleep(for: .milliseconds(40))
  }
  throw FinderCheckError.missingWindow
}

do { try await checkFinder() } catch { print("FAIL Finder window", error); exit(1) }
