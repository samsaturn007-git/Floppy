import AppKit

// Orbit Relay • an original, keyboard-controlled sliding puzzle. Each sector
// needs a map and its own sky texture from the folder beside the app.
private struct Sector {
  let walls: Set<Int>
  let stars: Set<Int>
  let spawn: Int
  let exit: Int
  let sky: NSImage

  init(_ number: Int, folder: URL) throws {
    let path = folder.appendingPathComponent("Levels/sector\(number)")
    let cells = try String(contentsOf: path.appendingPathExtension("txt"), encoding: .utf8)
      .split(whereSeparator: \.isNewline).flatMap { Array($0) }
    guard cells.count == 117, let start = cells.firstIndex(of: "S"),
      let goal = cells.firstIndex(of: "O"),
      let image = NSImage(data: try Data(contentsOf: path.appendingPathExtension("png")))
    else { throw CocoaError(.fileReadCorruptFile) }
    spawn = start
    exit = goal
    walls = Set(cells.indices.filter { cells[$0] == "#" })
    stars = Set(cells.indices.filter { cells[$0] == "*" })
    sky = image
  }
}

@MainActor private final class OrbitBoard: NSView {
  override var isFlipped: Bool { true }
  override var acceptsFirstResponder: Bool { true }
  let accent = NSColor(red: 0.22, green: 1, blue: 0.84, alpha: 1)
  let gold = NSColor(red: 1, green: 0.77, blue: 0.28, alpha: 1)
  let muted = NSColor(white: 0.88, alpha: 0.82)
  var folder: URL!
  var level: Sector?
  var remaining = Set<Int>()
  var number = 1, moves = 0, position = 0, strideBy = 0
  var stepStart = 0.0, resumeAt = 0.0
  var state = "loading"
  var timer: Timer?
  var now: Double { ProcessInfo.processInfo.systemUptime }
  let replay = CommandLine.arguments.contains("--replay")
  var completedMoves: [Int] = []
  var starsCollected = 0
  var inputs = Array("uldruuldrdrlu")
  var reportURL: URL? {
    guard replay, let id = CommandLine.arguments.last.flatMap(UUID.init(uuidString:)) else {
      return nil
    }
    return FileManager.default.temporaryDirectory.appendingPathComponent("Orbit-" + id.uuidString)
  }
  func report(_ text: String) {
    if let url = reportURL { try? Data(text.utf8).write(to: url, options: .atomic) }
  }

  func start(_ root: URL) {
    guard folder == nil else { return }
    folder = root
    load()
    timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.tick() }
    }
  }

  func load() {
    state = "loading"
    strideBy = 0
    let root = folder!
    let index = number
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      let data = Result { try Sector(index, folder: root) }
      DispatchQueue.main.async { [weak self] in
        guard let self else { return }
        do {
          self.level = try data.get()
          self.reset()
          self.report("Loaded sector \(index)")
        } catch {
          self.state = "failed"
          self.report("Load failed · " + error.localizedDescription)
        }
      }
    }
  }

  func reset() {
    guard let level else { return }
    remaining = level.stars
    position = level.spawn
    strideBy = 0
    moves = 0
    state = "playing"
    resumeAt = now + 0.55
  }

  override func keyDown(with event: NSEvent) {
    let key = event.charactersIgnoringModifiers?.lowercased()
    if event.keyCode == 53 {
      NSApp.terminate(nil)
      return
    }
    if key == "r" {
      if state == "failed" {
        load()
      } else if state == "complete" {
        number = 1
        completedMoves.removeAll()
        starsCollected = 0
        load()
      } else if state == "playing" {
        reset()
      }
      return
    }
    guard state == "playing", strideBy == 0, let level else { return }
    let arrows = [123: -1, 124: 1, 125: 13, 126: -13]
    let direction = arrows[Int(event.keyCode)] ?? ["a": -1, "d": 1, "s": 13, "w": -13][key ?? ""]
    guard let direction, !level.walls.contains(position + direction) else { return }
    moves += 1
    strideBy = direction
    stepStart = now
  }

  func tick() {
    defer { needsDisplay = true }
    guard let level else { return }
    if state == "cleared", now >= resumeAt {
      if replay && number == 2 {
        report(
          "Won sectors 1 and 2 in \(completedMoves[0]) and \(completedMoves[1]) moves · \(starsCollected) stars"
        )
        NSApp.terminate(nil)
      } else if number == 6 {
        state = "complete"
      } else {
        number += 1
        load()
      }
      return
    }
    guard state == "playing" else { return }
    if strideBy != 0 && now - stepStart >= 0.087 {
      position += strideBy
      stepStart = now
      remaining.remove(position)
      if remaining.isEmpty && position == level.exit {
        completedMoves.append(moves)
        starsCollected += level.stars.count
        state = "cleared"
        strideBy = 0
        resumeAt = now + 0.55
        return
      }
      if level.walls.contains(position + strideBy) {
        strideBy = 0
        resumeAt = now + 0.10
      }
    }
    guard replay, strideBy == 0, now >= resumeAt, !inputs.isEmpty else { return }
    if number == 2 && moves == 0, let url = reportURL,
      let bitmap = bitmapImageRepForCachingDisplay(in: bounds)
    {
      cacheDisplay(in: bounds, to: bitmap)
      try? bitmap.representation(using: .png, properties: [:])?.write(
        to: url.appendingPathExtension("png"))
    }
    // Send input to this game only. Replays exercise the normal key handling,
    // animation, collisions, collectibles, exit and next-sector loading.
    let key = inputs.removeFirst()
    let code: UInt16 = ["l": 123, "r": 124, "d": 125, "u": 126][key]!
    if let event = NSEvent.keyEvent(
      with: .keyDown, location: .zero, modifierFlags: [],
      timestamp: now, windowNumber: window!.windowNumber, context: nil,
      characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)
    {
      window?.sendEvent(event)
    }
  }

  func center(_ i: Int) -> CGPoint {
    CGPoint(x: 85 + 50 * (i % 13), y: 112 + 50 * (i / 13))
  }
  func box(_ at: CGPoint, _ w: CGFloat, _ r: CGFloat) -> NSBezierPath {
    NSBezierPath(
      roundedRect: NSRect(x: at.x - w / 2, y: at.y - w / 2, width: w, height: w), xRadius: r,
      yRadius: r)
  }
  func label(
    _ text: String, x: CGFloat, y: CGFloat, size: CGFloat, color: NSColor, bold: Bool = false
  ) {
    let font =
      bold
      ? NSFont.systemFont(ofSize: size, weight: .bold)
      : NSFont.monospacedSystemFont(ofSize: size, weight: .semibold)
    text.draw(at: NSPoint(x: x, y: y), withAttributes: [.font: font, .foregroundColor: color])
  }
  func glow(_ point: CGPoint, _ color: NSColor, _ radius: CGFloat) {
    NSGradient(starting: color.withAlphaComponent(0.48), ending: color.withAlphaComponent(0))?
      .draw(fromCenter: point, radius: 0, toCenter: point, radius: radius, options: [])
  }

  override func draw(_ dirtyRect: NSRect) {
    NSColor.black.setFill()
    bounds.fill()
    level?.sky.draw(
      in: bounds, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil
    )
    label("Orbit Relay", x: 60, y: 25, size: 30, color: .white, bold: true)
    label("SECTOR  0\(number) / 06", x: 305, y: 39, size: 14, color: accent)
    label("★  \(3 - remaining.count) / 3", x: 485, y: 36, size: 16, color: gold)
    label("MOVES  \(moves)", x: 610, y: 39, size: 14, color: .white)
    label(
      "← ↑ ↓ →  Thrust until a wall    •    Collect all stars and dock", x: 60, y: 561, size: 13,
      color: muted)
    label("R  Reset", x: 642, y: 561, size: 13, color: accent)
    if let level {
      for i in 0..<117 {
        let at = center(i)
        if level.walls.contains(i) {
          let shape = box(at, 46, 10)
          NSColor(red: 0.055, green: 0.1, blue: 0.21, alpha: 0.9).setFill()
          shape.fill()
          NSColor(red: 0.22, green: 0.39, blue: 0.62, alpha: 0.84).setStroke()
          shape.stroke()
          let top = NSBezierPath()
          top.move(to: CGPoint(x: at.x - 13, y: at.y - 20))
          top.line(to: CGPoint(x: at.x + 13, y: at.y - 20))
          top.lineWidth = 1.5
          top.stroke()
        } else {
          muted.withAlphaComponent(0.35).setFill()
          box(at, 3, 1.5).fill()
        }
      }
      let dock = center(level.exit)
      let tint = remaining.isEmpty ? accent : NSColor.systemPurple
      glow(dock, tint, 32)
      tint.setStroke()
      for radius in [36.0, 24.0] {
        let ring = box(dock, radius, radius / 2)
        ring.lineWidth = 2.5
        ring.stroke()
      }
      for star in remaining {
        let at = center(star)
        glow(at, gold, 26 + 3 * sin(now * 4))
        let path = NSBezierPath()
        for k in 0..<10 {
          let angle = Double(k) * .pi / 5
          let r = k % 2 == 0 ? 14.0 : 6.3
          let p = CGPoint(x: at.x + r * sin(angle), y: at.y - r * cos(angle))
          if k == 0 { path.move(to: p) } else { path.line(to: p) }
        }
        path.close()
        gold.setFill()
        path.fill()
      }
      var ship = center(position)
      let to = center(position + strideBy)
      let phase = min(1, (now - stepStart) / 0.087)
      ship.x += (to.x - ship.x) * phase
      ship.y += (to.y - ship.y) * phase
      glow(ship, accent, 36)
      NSGraphicsContext.saveGraphicsState()
      let transform = NSAffineTransform()
      transform.translateX(by: ship.x, yBy: ship.y)
      transform.rotate(byDegrees: [1: 90, -1: -90, 13: 180][strideBy] ?? 0)
      transform.concat()
      let triangle = NSBezierPath()
      triangle.move(to: CGPoint(x: 0, y: -18))
      for (x, y) in [(14, 14), (0, 8), (-14, 14)] { triangle.line(to: CGPoint(x: x, y: y)) }
      triangle.close()
      accent.setFill()
      triangle.fill()
      NSColor.black.setFill()
      box(.zero, 7, 3.5).fill()
      NSGraphicsContext.restoreGraphicsState()
    }
    if state != "playing" {
      NSColor.black.withAlphaComponent(0.8).setFill()
      NSBezierPath(
        roundedRect: NSRect(x: 170, y: 264, width: 430, height: 95), xRadius: 20, yRadius: 20
      ).fill()
      let text = [
        "loading": "Loading sector…", "failed": "Load failed · R to retry",
        "cleared": "Sector clear!", "complete": "Mission complete · R to replay",
      ][state]!
      label(text, x: 208, y: 295, size: 23, color: accent, bold: true)
    }
  }
}

@main @MainActor private final class OrbitRelay: NSObject, NSApplicationDelegate {
  static let instance = OrbitRelay()
  var window: NSWindow!
  let board = OrbitBoard(frame: NSRect(x: 0, y: 0, width: 770, height: 605))
  static func main() {
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    app.delegate = instance
    app.run()
  }
  func applicationWillFinishLaunching(_ notification: Notification) {
    window = NSWindow(
      contentRect: board.bounds, styleMask: [.titled, .closable, .miniaturizable],
      backing: .buffered, defer: false)
    window.title = "Orbit Relay"
    window.appearance = NSAppearance(named: .darkAqua)
    window.contentView = board
    window.center()
    window.makeKeyAndOrderFront(nil)
    window.makeFirstResponder(board)
  }
  func application(_ application: NSApplication, open urls: [URL]) {
    if let folder = urls.first { board.start(folder) }
  }
  func applicationDidFinishLaunching(_ notification: Notification) {
    if board.folder == nil { board.start(Bundle.main.bundleURL.deletingLastPathComponent()) }
  }
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
