import AppKit
import Core
import SwiftUI

// The child contains only the sample. Inspect its public accessibility tree
// from the parent so SwiftUI builds the same elements seen by assistive clients.
// Return events are sent directly to that child window, never to the desktop.
@MainActor enum SampleAccess {
  static func window() {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let host = NSHostingView(rootView: CleanupWalkthrough().sheetStyle())
    let panel = NSWindow(contentRect: CGRect(origin: .zero, size: host.fittingSize),
                         styleMask: [.titled, .closable], backing: .buffered, defer: false)
    panel.title = "Floppy sample accessibility fixture"
    panel.contentView = host
    panel.setFrameOrigin(NSPoint(x: -8000, y: -8000))
    panel.orderFront(nil)
    FileHandle.standardInput.readabilityHandler = { handle in
      let command = handle.availableData
      DispatchQueue.main.async {
        guard command.first == 13 else { exit(0) }
        if let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
            context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36) {
          if !panel.performKeyEquivalent(with: key) { panel.sendEvent(key) }
        }
      }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 30) { exit(1) }
    app.run()
  }

  static func toolsWindow(_ root: URL, guide: Bool = false) throws {
    try check(root.name.hasPrefix("Floppy-Tools-") && root.parent.standardizedFileURL.path == fm.temporaryDirectory.standardizedFileURL.path, "Fixture root")
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let model = Model(state: root.child("Journal"))
    model.route = .page(.agents)
    let input = root.child("Practice.txt")
    let view = NSHostingView(rootView: Shell(showSidebar: .constant(true)).environmentObject(model))
    let window = NSWindow(contentRect: NSRect(x: -8000, y: -8000, width: 960, height: 680),
                          styleMask: [.titled, .closable], backing: .buffered, defer: false)
    window.title = "Floppy tools accessibility fixture"
    window.contentView = view
    window.setFrameOrigin(NSPoint(x: -8000, y: -8000))
    window.orderFront(nil)
    if !guide { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { model.openTools([input]) } }
    DispatchQueue.main.asyncAfter(deadline: .now() + 45) { exit(1) }
    app.run()
  }

  static func systemWindow(_ root: URL, utilities: Bool = false, pilot: Bool = false, menu: Bool = false) throws {
    try check(root.name.hasPrefix("Floppy-Tools-") && root.parent.standardizedFileURL.path == fm.temporaryDirectory.standardizedFileURL.path, "Fixture root")
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let model = Model(state: root.child("Journal"))
    if pilot { model.scan.files = [try Item(root.child("Practice.txt"))] }
    let content = menu ? AnyView(Tray()) : pilot ? AnyView(ReleasePilot(hub: .shared)) : utilities ? AnyView(DesktopUtilities(session: DesktopSession(fixture: true))) :
      AnyView(SystemTools(initialURL: root.child("Practice.txt").resolvingSymlinksInPath()))
    let host = NSHostingView(rootView: content.environmentObject(model).sheetStyle())
    let panel = NSWindow(contentRect: CGRect(origin: .zero, size: host.fittingSize),
                         styleMask: [.titled, .closable], backing: .buffered, defer: false)
    panel.title = "System Tools fixture"
    panel.contentView = host
    panel.setFrameOrigin(NSPoint(x: -8000, y: -8000))
    panel.orderFront(nil)
    DispatchQueue.main.asyncAfter(deadline: .now() + 45) { exit(1) }
    app.run()
  }

  static func test(tools: Bool = false, guide: Bool = false, system: Bool = false, utilities: Bool = false,
                   pilot: Bool = false, menu: Bool = false) throws {
    try check(AXIsProcessTrusted(), "Accessibility access is unavailable for the test host.")
    let child = Process(), input = Pipe()
    child.standardInput = input
    child.executableURL = Bundle.main.executableURL
    let root = fm.temporaryDirectory.child("Floppy-Tools-\(UUID())")
    if tools {
      try fm.createDirectory(at: root, withIntermediateDirectories: false)
      try Data("Fixture".utf8).write(to: root.child("Practice.txt"))
    }
    defer { if tools { try? fm.removeItem(at: root) } }
    child.arguments = tools ? ["--tools-window", root.path] : ["--sample-window"]
    if guide { child.arguments = ["--guide-window", root.path] }
    if menu { child.arguments = ["--menu-window", root.path] }
    if pilot { child.arguments = ["--pilot-window", root.path] }
    if utilities { child.arguments = ["--utilities-window", root.path] }
    if system { child.arguments = ["--system-window", root.path] }
    try child.run()
    defer {
      try? input.fileHandleForWriting.close()
      if child.isRunning { child.terminate() }
      child.waitUntilExit()
    }
    let app = AXUIElementCreateApplication(child.processIdentifier)
    func read(_ element: AXUIElement, _ field: String) -> CFTypeRef? {
      var result: CFTypeRef?
      guard AXUIElementCopyAttributeValue(element, field as CFString, &result) == .success else { return nil }
      return result
    }
    struct Control {
      let element: AXUIElement, label: String, enabled: Bool
    }
    func controls(_ element: AXUIElement, depth: Int = 0) -> [Control] {
      guard depth < 18 else { return [] }
      var list = [Control]()
      let role = read(element, kAXRoleAttribute) as? String
      if role == kAXButtonRole || role == kAXCheckBoxRole || role == kAXRadioButtonRole
        || (guide && role == kAXMenuButtonRole) {
        var text = [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute].compactMap {
          read(element, $0) as? String
        }.joined(separator: " ")
        // macOS links grouped form switches to a separate static-text label.
        if text.isEmpty, let title = read(element, kAXTitleUIElementAttribute),
           CFGetTypeID(title) == AXUIElementGetTypeID() {
          text = read(title as! AXUIElement, kAXValueAttribute) as? String ?? ""
        }
        list.append(Control(element: element, label: text, enabled: read(element, kAXEnabledAttribute) as? Bool == true))
      }
      for sub in read(element, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
        list += controls(sub, depth: depth + 1)
      }
      return list
    }
    func find(_ label: String, enabled: Bool = true) throws -> Control {
      let end = Date().addingTimeInterval(tools ? 9 : 4)
      var visible = [Control]()
      repeat {
        let next = controls(app)
        if !next.isEmpty { visible = next }
        if let found = next.first(where: { $0.label == label && $0.enabled == enabled }) { return found }
        if label != "Cancel", let found = next.first(where: { $0.label.contains(label) && $0.enabled == enabled }) { return found }
        Thread.sleep(forTimeInterval: 0.12)
      } while child.isRunning && Date() < end
      throw Problem("Missing accessible sample control " + label + " · " + visible.map(\.label).joined(separator: " / "))
    }
    func press(_ label: String) throws {
      let control = try find(label)
      if tools { print("Fixture control", control.label) }
      try check(AXUIElementPerformAction(control.element, kAXPressAction as CFString) == .success, "Cannot press " + label)
    }
    if menu {
      _ = try find("Menu Bar Settings")
      try press("Activity")
      _ = try find("All Activity")
      _ = try find("Free space history")
      try press("This Mac")
      _ = try find("Read system summary")
      try press("Pause")
      try press("Resume")
      try press("Shortcuts")
      _ = try find("System details")
      print("PASS accessible menu bar tabs, settings, system summary and pause controls")
      return
    }
    if guide {
      _ = try find("Explore all Floppy features")
      try check(!controls(app).contains { $0.label.contains("Appearance and colors") },
                "Theme selection belongs in Settings only")
      let original = read(app, kAXWindowsAttribute) as? [AXUIElement] ?? []
      try press("Settings")
      _ = try find("Edit light theme")
      _ = try find("Edit dark theme")
      let current = read(app, kAXWindowsAttribute) as? [AXUIElement] ?? []
      try check(original.count == 1 && current.count == 1 && CFEqual(original[0], current[0]),
                "Settings must stay in the workspace window")
      try press("Storage")
      _ = try find("3D bubbles")
      try press("Menu Bar")
      _ = try find("CPU load")
      try press("Done")
      _ = try find("Explore all Floppy features")
      try check(!controls(app).contains { $0.label == "CPU load" }, "Done left Settings on screen")
      print("PASS accessible inline Settings, theme choices, storage graphs and menu preferences")
      try press("Explore all Floppy features")
      _ = try find("Recently Deleted. Review Trash")
      _ = try find("App caches. Measure")
      _ = try find("Appearance and colors. Choose separate themes for Light Mode and Dark Mode")
      try press("Cloud Drive. Connect")
      _ = try find("Add Account")
      _ = try find("Nextcloud")
      try press("Explore all Floppy features")
      try press("Live status. Read CPU")
      try press("Pause")
      try press("Resume")
      print("PASS accessible feature guide, Cloud Drive navigation and live system readings")
      return
    }
    if pilot {
      _ = try find("Try Sample")
      try press("Test devices")
      try press("Return to trial")
      try press("Start Preview")
      _ = try find("Review files")
      try press("End trial preview")
      _ = try find("Open Activity")
      _ = try find("Cloud Drive")
      try press("Placement limits")
      _ = try find("Pause new placements")
      let db = try Journal(root.child("Journal"))
      try check(try MacPilot.load(db).ended && !PlacementControl.load(db).halted &&
                Data(contentsOf: root.child("Practice.txt")) == Data("Fixture".utf8), "Preview changed data.")
      print("PASS accessible pilot, hidden offers, explicit start, expiry and recovery navigation")
      return
    }
    if utilities {
      _ = try find("Stay awake")
      _ = try find("Clean screen")
      try press("Clipboard")
      _ = try find("Enable history")
      try press("Excluded apps")
      _ = try find("Exclude", enabled: false)
      try press("Back to clipboard")
      try press("Capture")
      _ = try find("Save PNG", enabled: false)
      _ = try find("Sample color")
      try press("Integrations")
      _ = try find("Export companion")
      _ = try find("Attachments")
      _ = try find("Choose file")
      print("PASS accessible Desktop Utilities, opt-in, exclusions, disabled save, capture and integrations")
      return
    }
    if system {
      _ = try find("Reveal in Finder")
      try press("Ignore")
      _ = try find("Explain", enabled: false)
      try press("AI history")
      _ = try find("Choose history")
      try press("Models & sessions")
      _ = try find("Inspect")
      try press("Live status")
      try press("Pause")
      try press("Resume")
      try press("Processes")
      _ = try find("Overview")
      try check(try Data(contentsOf: root.child("Practice.txt")) == Data("Fixture".utf8), "Changed fixture")
      print("PASS accessible System Tools, explain, ignore, history, model inventory, live monitoring, pause, resume and processes")
      return
    }
    if tools {
      try press("Add to shelf")
      try press("Select all")
      try press("Actions (1)")
      _ = try find("Edit wheel")
      try press("Duplicate")
      _ = try find("Duplicate 1")
      let copy = root.child("Practice copy.txt")
      try check(!copy.exists, "Action ran before approval")
      try press("Cancel")
      _ = try find("Edit wheel")
      try press("Duplicate")
      try press("Duplicate 1")
      let deadline = Date().addingTimeInterval(8)
      while !copy.exists && Date() < deadline { Thread.sleep(forTimeInterval: 0.1) }
      try check(try copy.exists && digest(copy) == digest(root.child("Practice.txt")), "Missing approved duplicate")
      print("PASS accessible actions, add to shelf, select, review, cancel, review again and verify approved duplicate")
      return
    }
    _ = try find("Glacier.mov", enabled: false)
    _ = try find("Glacier copy.mov")
    _ = try find("Review")
    try input.fileHandleForWriting.write(contentsOf: Data([13]))
    _ = try find("Move to Sample Trash")
    try press("Back")
    try press("Review")
    try press("Move to Sample Trash")
    try press("Put back Glacier copy.mov")
    _ = try find("Empty Sample Trash", enabled: false)
    try press("Reset")
    _ = try find("Glacier copy.mov")
    print("PASS sample keyboard Return, accessibility labels, disabled keeper, review, back, move, restore and reset")
  }
}
