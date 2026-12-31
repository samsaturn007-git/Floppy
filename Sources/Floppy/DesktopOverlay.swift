import UniformTypeIdentifiers
import AppKit
import Carbon.HIToolbox
import Core
import ScreenCaptureKit

enum ScreenTool: String, CaseIterable {
  case region = "Region", window = "Window", display = "Display", color = "Sample color"
  case focus = "Focus", cleaning = "Clean screen"
  var captures: Bool { self != .focus && self != .cleaning }
  var instruction: String {
    switch self {
    case .region: "Drag to capture an area"
    case .window: "Click a window to capture it"
    case .display: "Click the display to capture"
    case .color: "Click a color to sample"
    case .focus: "Drag around your work"
    case .cleaning: "Cleaning · system shortcuts still work"
    }
  }
  static func quartz(_ rect: CGRect, mainHeight: CGFloat) -> CGRect {
    CGRect(x: rect.minX, y: mainHeight - rect.maxY, width: rect.width, height: rect.height)
  }
  static func sample(_ image: CGImage) throws -> String {
    var rgba = [UInt8](repeating: 0, count: 4)
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
      let context = CGContext(data: &rgba, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                              space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
      throw Problem("Color unavailable.")
    }
    context.interpolationQuality = .none
    context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    return String(format: "#%02X%02X%02X", rgba[0], rgba[1], rgba[2])
  }
}

private final class MaskPanel: NSPanel {
  override var canBecomeKey: Bool { true }
}

private final class SelectionMask: NSView {
  var start: CGPoint?
  var hole: CGRect? { didSet { needsDisplay = true } }
  var tool = ScreenTool.region
  var selected: ((CGRect, CGPoint) -> Void)?
  override func draw(_ dirtyRect: NSRect) {
    let path = NSBezierPath(rect: bounds)
    if let hole { path.appendRect(hole) }
    path.windingRule = .evenOdd
    let alpha: CGFloat = tool == .cleaning ? 1 : tool == .focus ? 0.64 : tool == .color ? 0.01 : 0.20
    NSColor.black.withAlphaComponent(alpha).setFill()
    path.fill()
    if let hole, start != nil {
      NSColor.white.setStroke()
      NSBezierPath.stroke(hole)
    }
  }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func mouseDown(with event: NSEvent) { start = event.locationInWindow }
  override func mouseDragged(with event: NSEvent) {
    guard let start, tool == .focus || tool == .region else { return }
    let p = event.locationInWindow
    hole = CGRect(x: min(start.x, p.x), y: min(start.y, p.y), width: abs(p.x - start.x),
                  height: abs(p.y - start.y)).intersection(bounds).integral
  }
  override func mouseUp(with event: NSEvent) {
    guard let window, start != nil, tool != .cleaning else { return }
    mouseDragged(with: event)
    start = nil
    let p = event.locationInWindow
    let rect: CGRect
    switch tool {
    case .focus, .region:
      guard let hole, hole.width >= 4, hole.height >= 4 else { return }
      rect = hole
    case .color: rect = CGRect(x: floor(p.x), y: floor(p.y), width: 1, height: 1)
    default: rect = bounds
    }
    guard bounds.contains(p) || tool == .region || tool == .focus else { return }
    selected?(window.convertToScreen(rect), window.convertPoint(toScreen: p))
  }
}

/// Only focus is click-through. Escape is a temporary, single registered shortcut
/// for that mode. Other modes consume events only in our own application.
@MainActor final class DesktopOverlay: NSObject {
  private var masks = [MaskPanel]()
  private var exits = [NSPanel]()
  private var buttons = [NSButton]()
  private var local: Any?
  private var hotKey: EventHotKeyRef?
  private var handler: EventHandlerRef?
  private var focused = false
  private var task: Task<Void, Never>?
  private var deadline: TimeInterval = 0
  private var tool: ScreenTool = .region
  private var completed: ((Result<CGImage?, Error>) -> Void)?
  private var remaining = 0
  private var focusSeconds = 0
  var running: Bool { completed != nil }

  func show(_ tool: ScreenTool, minutes: Int, completed: @escaping (Result<CGImage?, Error>) -> Void) {
    guard DesktopSafety.active, !running, NSApp.isActive, !NSScreen.screens.isEmpty else {
      completed(.failure(Problem("Return to Floppy when secure input is off."))); return
    }
    if tool.captures && !CGPreflightScreenCaptureAccess() {
      _ = CGRequestScreenCaptureAccess()
      completed(.failure(Problem("Check Screen & System Audio Recording in Privacy & Security. Retry after granting access.")))
      return
    }
    install(tool, minutes: minutes, visible: true, completed: completed)
  }
  private func install(_ tool: ScreenTool, minutes: Int, visible: Bool,
                       completed: @escaping (Result<CGImage?, Error>) -> Void) {
    self.tool = tool
    self.completed = completed
    focusSeconds = min(60, max(1, minutes)) * 60
    deadline = ProcessInfo.processInfo.systemUptime + (tool == .cleaning ? 60 : 30)
    for screen in NSScreen.screens {
      let panel = MaskPanel(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
      panel.worksWhenModal = true
      panel.isFloatingPanel = true
      panel.hidesOnDeactivate = false
      panel.level = .floating
      panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
      panel.isOpaque = false
      panel.backgroundColor = .clear
      panel.hasShadow = false
      let mask = SelectionMask(frame: CGRect(origin: .zero, size: screen.frame.size))
      mask.tool = tool
      mask.selected = { [weak self] rect, point in self?.select(rect, point: point) }
      panel.contentView = mask
      panel.setFrame(screen.frame, display: true)
      masks.append(panel)
      if visible { panel.orderFrontRegardless() }
      let bounds = screen.visibleFrame
      let rect = NSRect(x: bounds.midX - 214, y: bounds.maxY - 56, width: 428, height: 42)
      let hud = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
      hud.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
      hud.worksWhenModal = true
      hud.hidesOnDeactivate = false
      hud.collectionBehavior = panel.collectionBehavior
      hud.isOpaque = false
      hud.backgroundColor = .clear
      let exit = NSButton(title: "Exit · Esc", target: self, action: #selector(cancel))
      exit.bezelStyle = .rounded
      exit.controlSize = .large
      hud.contentView = exit
      buttons.append(exit)
      exits.append(hud)
      if visible { hud.orderFrontRegardless() }
    }
    update(ProcessInfo.processInfo.systemUptime, active: true)
    guard visible else { return }
    masks.first?.makeKey()
    local = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { [weak self] event in
      guard let self, !self.focused else { return event }
      if event.type == .keyDown { self.keyDown(event.keyCode) }
      return nil
    }
  }
  private func keyDown(_ key: UInt16) { if key == kVK_Escape { cancel() } }
  func tick(_ now: TimeInterval) { update(now, active: NSApp.isActive) }
  private func update(_ now: TimeInterval, active: Bool) {
    guard running else { return }
    guard now < deadline, focused || active else { cancel(); return }
    let seconds = Int(ceil(deadline - now))
    if seconds != remaining {
      remaining = seconds
      let label = focused ? "Focus" : tool.instruction
      for button in buttons { button.title = "\(label)   ·   \(seconds)s   ·   Exit (Esc)" }
    }
  }

  #if M8_CHECKS
  // Use the real, unordered panels. Never request screen access, monitor the
  // keyboard, register a shortcut, put a window onscreen or read desktop pixels.
  func checkExits() throws {
    for tool in ScreenTool.allCases {
      for mode in 0..<4 {
        var ended = 0
        let start = ProcessInfo.processInfo.systemUptime
        install(tool, minutes: 5, visible: false) { _ in ended += 1 }
        try check(!buttons.isEmpty && masks.count == NSScreen.screens.count &&
          buttons.allSatisfy { $0.title.contains("Exit") && $0.action == #selector(cancel) && $0.target === self }
          && !masks.contains { $0.isVisible } && !exits.contains { $0.isVisible }, "Overlay controls")
        try check(abs(deadline - start - (tool == .cleaning ? 60 : 30)) < 2, "Overlay deadline")
        update(deadline - 1, active: true)
        keyDown(0)
        try check(ended == 0 && running, "Early dismissal")
        switch mode {
        case 0: keyDown(UInt16(kVK_Escape))
        case 1: buttons[0].performClick(nil)
        case 2: update(deadline, active: true)
        default: update(deadline - 1, active: false)
        }
        try check(!running, "Missing exit")
        cancel()
        try check(ended == 1 && !running && buttons.isEmpty && masks.isEmpty && exits.isEmpty, "Overlay teardown")
      }
    }
  }
  #endif

  private func registerEscape() -> Bool {
    var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    let result = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
      var key = EventHotKeyID()
      guard let context, let event, GetEventParameter(event, EventParamName(kEventParamDirectObject),
        EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr,
        key.signature == 0x464C5059 && key.id == 8 else { return OSStatus(eventNotHandledErr) }
      let overlay = Unmanaged<DesktopOverlay>.fromOpaque(context).takeUnretainedValue()
      Task { @MainActor in overlay.cancel() }
      return noErr
    }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
    return result == noErr && RegisterEventHotKey(UInt32(kVK_Escape), 0,
      EventHotKeyID(signature: 0x464C5059, id: 8), GetApplicationEventTarget(),
      OptionBits(kEventHotKeyExclusive), &hotKey) == noErr
  }

  private func select(_ rect: CGRect, point: CGPoint) {
    guard running, !focused, task == nil, let main = NSScreen.screens.first, DesktopSafety.active else { cancel(); return }
    if tool == .focus {
      guard registerEscape() else { finish(.failure(Problem("Escape unavailable. Focus stopped."))); return }
      focused = true
      remaining = 0
      deadline = ProcessInfo.processInfo.systemUptime + Double(focusSeconds)
      for mask in masks {
        mask.ignoresMouseEvents = true
        (mask.contentView as? SelectionMask)?.hole = mask.convertFromScreen(rect)
      }
      return
    }
    let area = ScreenTool.quartz(rect, mainHeight: main.frame.height)
    let hit = CGPoint(x: point.x, y: main.frame.height - point.y)
    let own = Set((masks.map { $0.windowNumber } + exits.map { $0.windowNumber }))
    let target = tool == .window ? Self.window(at: hit, excluding: own) : nil
    for panel in masks + exits { panel.orderOut(nil) }
    task = Task {
      do {
        try await Task.sleep(for: .milliseconds(150))
        guard DesktopSafety.active, CGPreflightScreenCaptureAccess() else { throw Problem("Screen access unavailable.") }
        let image: CGImage
        if tool == .window {
          guard let target else { throw Problem("Choose a visible application window.") }
          let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
          guard let window = content.windows.first(where: { $0.windowID == target && $0.frame.contains(hit) }),
                Self.window(at: hit, excluding: own) == target, DesktopSafety.active, !Task.isCancelled else {
            throw Problem("Window changed. Try again.")
          }
          let config = SCScreenshotConfiguration()
          config.showsCursor = false
          config.includeChildWindows = false
          let result = try await SCScreenshotManager.captureScreenshot(
            contentFilter: SCContentFilter(desktopIndependentWindow: window), configuration: config)
          guard let shot = result.sdrImage else { throw Problem("Image unavailable.") }
          image = shot
        } else {
          image = try await SCScreenshotManager.captureImage(in: area)
        }
        guard !Task.isCancelled else { return }
        if DesktopSafety.active { finish(.success(image)) } else { cancel() }
      } catch {
        if !Task.isCancelled { finish(.failure(Problem("Capture unavailable. Check permission and try again."))) }
      }
    }
  }
  private static func window(at point: CGPoint, excluding: Set<Int>) -> CGWindowID? {
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
      as? [[String: Any]] ?? []
    for window in windows {
      guard let id = window[kCGWindowNumber as String] as? Int, !excluding.contains(id),
            window[kCGWindowLayer as String] as? Int == 0,
            let box = window[kCGWindowBounds as String] as? NSDictionary,
            let frame = CGRect(dictionaryRepresentation: box), frame.contains(point) else { continue }
      return CGWindowID(id)
    }
    return nil
  }
  @objc func cancel() { finish(.success(nil)) }
  private func finish(_ result: Result<CGImage?, Error>) {
    let callback = completed
    completed = nil
    task?.cancel()
    task = nil
    if let local { NSEvent.removeMonitor(local); self.local = nil }
    if let hotKey { UnregisterEventHotKey(hotKey); self.hotKey = nil }
    if let handler { RemoveEventHandler(handler); self.handler = nil }
    for panel in masks + exits { panel.orderOut(nil) }
    masks.removeAll()
    exits.removeAll()
    buttons.removeAll()
    remaining = 0
    focused = false
    callback?(result)
  }
}

extension ScreenTool {
  static func save(_ image: CGImage, to url: URL, excluded: Set<String>) throws {
    try LocalSelection.checkURL(url.parent, excluded: excluded, directory: true)
    let parent = try Location.fingerprint(url.parent)
    try check(!url.exists && url.pathExtension.lowercased() == "png", "Choose a new PNG filename.")
    let temp = url.parent.child(".floppy-shot-\(UUID())")
    let data = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
      throw Problem("PNG unavailable.")
    }
    CGImageDestinationAddImage(dest, image, nil)
    try check(CGImageDestinationFinalize(dest), "Could not encode PNG.")
    try Task.checkCancellation()
    let output = try createHandle(temp)
    defer { try? output.close(); try? fm.removeItem(at: temp) }
    try output.write(contentsOf: data as Data)
    try output.close()
    try Task.checkCancellation()
    try check(try Location.fingerprint(url.parent) == parent && DesktopSafety.active, "Session or folder changed.")
    try publish(temp, url)
  }
}
