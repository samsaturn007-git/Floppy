import AppKit
import Core
import SwiftUI

// Exercise a single SwiftUI window and a temporary journal. This never starts the app delegate.
@main
@MainActor
enum LayoutChecks {
  static func main() {
    do {
      if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--m5" {
        try M5Checks.run(URL(fileURLWithPath: CommandLine.arguments[2]))
        return
      }
      if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--m5-services" {
        try M5Checks.services(URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true))
        return
      }
      if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--m5-undo" {
        try M5Checks.undo(URL(fileURLWithPath: CommandLine.arguments[2]))
        return
      }
      if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--guide-window" {
        try SampleAccess.toolsWindow(URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true), guide: true)
        return
      }
      if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--menu-window" {
        try SampleAccess.systemWindow(URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true), menu: true)
        return
      }
      if CommandLine.arguments.contains("--guide-accessibility") {
        try SampleAccess.test(tools: true, guide: true)
        try SampleAccess.test(tools: true, menu: true)
        return
      }
      if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--tools-window" {
        try SampleAccess.toolsWindow(URL(fileURLWithPath: CommandLine.arguments[2]))
        return
      }
      if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--system-window" {
        try SampleAccess.systemWindow(URL(fileURLWithPath: CommandLine.arguments[2]))
        return
      }
      if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--pilot-window" {
        try SampleAccess.systemWindow(URL(fileURLWithPath: CommandLine.arguments[2]), pilot: true)
        return
      }
      if CommandLine.arguments.contains("--pilot-accessibility") { try SampleAccess.test(tools: true, pilot: true); return }
      if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--utilities-window" {
        try SampleAccess.systemWindow(URL(fileURLWithPath: CommandLine.arguments[2]), utilities: true)
        return
      }
      if CommandLine.arguments.contains("--utilities-accessibility") { try SampleAccess.test(tools: true, utilities: true); return }
      if CommandLine.arguments.contains("--system-accessibility") { try SampleAccess.test(tools: true, system: true); return }
      if CommandLine.arguments.contains("--tools-accessibility") { try SampleAccess.test(tools: true); return }
      if CommandLine.arguments.contains("--sample-window") { SampleAccess.window(); return }
      if CommandLine.arguments.contains("--sample-accessibility") { try SampleAccess.test(); return }
      if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--drive-recovery" {
        try DriveRecoveryChecks.run(helper: URL(fileURLWithPath: CommandLine.arguments[2]))
      } else { try run() }
    } catch {
      print("FAIL", error.localizedDescription)
      exit(1)
    }
  }

  static func run() throws {
    _ = NSApplication.shared
    let ring = RingLayout(weights: [1, 1, 1, 1], width: 200, height: 120, depth: 18)
    let probes: [(CGPoint, Int?)] = [(.init(x: 160, y: 24), 0), (.init(x: 164, y: 97), 1),
      (.init(x: 40, y: 96), 2), (.init(x: 40, y: 24), 3), (.init(x: 110, y: 132), 1),
      (.init(x: 115, y: 24), 0), (.init(x: 100, y: 60), nil), (.init(x: 2, y: 4), nil)]
    for (point, expected) in probes {
      try check(ring.index(at: point) == expected, "Incorrect 3D chart hit at \(point)")
    }
    let launcher = RingSelection()
    var chosen: RingAction?, closed = false
    launcher.run = { chosen = $0 }
    launcher.close = { closed = true }
    func ringKey(_ code: UInt16, _ text: String = "", _ modifiers: NSEvent.ModifierFlags = []) -> Bool {
      launcher.key(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
        windowNumber: 0, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!)
    }
    try check(ringKey(123) && launcher.current == .explore && ringKey(124) && launcher.current == .actions &&
              ringKey(48) && launcher.current == .desktop && ringKey(125) && ringKey(36) && chosen == .clipboard &&
              ringKey(20, "3") && chosen == .capture && !ringKey(49, " ", [.control,.option]) && ringKey(53) && closed,
              "Action Ring keyboard navigation, selection, VoiceOver pass-through or Escape failed")
    try check(Set(RingAction.quick + RingAction.utilities).count == RingAction.allCases.count, "Missing Action Ring entry")
    let secondScreen = CGRect(x: -1440, y: 90, width: 1440, height: 830)
    try check(secondScreen.contains(ActionRing.frame(around: .init(x: -2, y: 95), inside: secondScreen)),
              "Action Ring escaped its display")
    print("PASS 3D top and side hit testing, Action Ring keyboard, VoiceOver commands and secondary display")
    // Reopening a menu-only launch has no existing window to order front.
    let presence = DesktopPresence.shared
    let initialMode = presence.mode
    let initialRequest = presence.workspaceRequest
    try check(!Delegate().applicationShouldHandleReopen(NSApp, hasVisibleWindows: false)
              && presence.workspaceRequest == initialRequest + 1 && presence.mode == initialMode,
              "Reopen must request the workspace without changing desktop preferences")
    // Resolve the same dynamic native colors used in the app before testing contrast.
    FloppyAppearance.dark.apply()
    defer { FloppyAppearance.system.apply() }
    func luminance(_ color: Color) -> CGFloat {
      var rgb: NSColor!
      NSApp.effectiveAppearance.performAsCurrentDrawingAppearance {
        rgb = NSColor(color).usingColorSpace(.sRGB)
      }
      func linear(_ c: CGFloat) -> CGFloat {
        c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
      }
      return 0.2126 * linear(rgb.redComponent) + 0.7152 * linear(rgb.greenComponent)
        + 0.0722 * linear(rgb.blueComponent)
    }
    try check(luminance(ColorTheme.darkDefault.colors.backdrop) < 0.0001, "default dark canvas must be black")
    try check(luminance(ColorTheme.emerald.colors.backdrop) == 0, "Emerald must have a black dark backdrop")
    let storageKey = DiskGroup.allCases
    let slicesForTheme = storageKey.map {
      SizeWedge(id: $0.rawValue, title: $0.rawValue, size: 100, source: .disk($0))
    }
    let fileSlice = SizeWedge(id: "Images", title: "Images", size: 100, source: .fileType)
    let freeSlice = SizeWedge(id: "free", title: "Free", size: 100, source: .free)
    for mode in [FloppyAppearance.light, .dark] {
      mode.apply()
      try check(ThemeSelection.shared.scheme == (mode == .dark ? .dark : .light),
                "App appearance did not update the active theme")
      var palettes = Set<[CGFloat]>()
      for theme in ColorTheme.allCases {
        let c = theme.colors
        let key = storageKey.map { luminance($0.color(in: c)) } + [luminance(c.freeSpace)]
        let chart = (slicesForTheme + [freeSlice]).map { luminance($0.color(in: c)) }
        try check(chart == key && fileSlice.color(in: c) == FileGlyph.style("Images", palette: c).color,
                  "Retained ring faces and legend disagree in \(mode) \(theme)")
        try check(Set(key).count == key.count, "Duplicate storage colors for \(mode) \(theme)")
        try check(palettes.insert(key).inserted, "Shared storage palette for \(mode) \(theme)")
        let pairs: [(String, Color, Color)] = [
          ("body", c.ink, c.surface), ("detail", c.muted, c.surface),
          ("title", c.ink, c.backdrop), ("group", c.muted, c.sidebar),
          ("selection", c.link, c.selected), ("link", c.link, c.surface),
          ("navigation", c.link, c.sidebar), ("action start", .white, c.accent),
          ("action end", .white, c.end), ("selected theme", c.ink, c.selected),
          ("theme description", c.muted, c.backdrop),
        ]
        for (name, foreground, background) in pairs {
          let a = luminance(foreground), b = luminance(background)
          let contrast = (max(a, b) + 0.05) / (min(a, b) + 0.05)
          try check(contrast >= 4.5, "\(mode) \(theme) \(name) contrast \(contrast) is below 4.5")
        }
      }
    }
    FloppyAppearance.system.apply()
    let themeSuite = "local.floppy.theme.\(UUID())"
    let isolated = UserDefaults(suiteName: themeSuite)!
    defer { isolated.removePersistentDomain(forName: themeSuite) }
    let selection = ThemeSelection(defaults: isolated)
    try check(selection.light == .retroBeige && selection.dark == .emerald
              && FloppyAppearance.load(from: isolated) == .system, "Default System pair is incorrect")
    selection.observeAppearance(of: NSApp)
    for light in ColorTheme.allCases {
      selection.select(light, for: .light)
      for dark in ColorTheme.allCases {
        selection.select(dark, for: .dark)
        let restored = ThemeSelection(defaults: isolated)
        try check(restored.light == light && restored.dark == dark, "Theme assignments did not persist")
      }
    }
    selection.reset()
    // Simulate an effective appearance change without writing a manual mode preference.
    for name in [NSAppearance.Name.aqua, .darkAqua, .aqua] {
      NSApp.appearance = NSAppearance(named: name)
      try check(LoadHistory.Metric.cpu.color == FloppyStyle.colors.graph
                && LoadHistory.Metric.ram.color == (FloppyStyle.artworkSeries ?? FloppyStyle.colors.storage).secondary,
                "The menu gauges and history must follow the active palette")
      try check(selection.theme == (name == .aqua ? .retroBeige : .emerald)
                && FloppyAppearance.load(from: isolated) == .system, "Automatic theme change failed")
    }
    FloppyAppearance.system.apply()
    try check(NSApp.appearance == nil, "System must release the app appearance override")
    for (mode, light, dark) in [(FloppyAppearance.light, ColorTheme.iris, ColorTheme.emerald),
                                (.dark, .retroBeige, .iris), (.system, .iris, .iris)] {
      isolated.removePersistentDomain(forName: themeSuite)
      isolated.set(mode.rawValue, forKey: "appearance")
      isolated.set("Iris", forKey: "colorTheme")
      let migrated = ThemeSelection(defaults: isolated)
      try check(migrated.light == light && migrated.dark == dark, "Single-theme migration failed")
      migrated.select(.pastel, for: .light)
      try check(ThemeSelection(defaults: isolated).light == .pastel, "Old preference overrode the new pair")
    }
    isolated.set("Unknown", forKey: "lightColorTheme")
    isolated.set("Unknown", forKey: "darkColorTheme")
    let unknown = ThemeSelection(defaults: isolated)
    try check(unknown.light == .retroBeige && unknown.dark == .emerald, "Unknown palette fallback failed")
    var usage = DiskUsage()
    try check(usage.capacitySlices(used: 100).isEmpty, "Empty disk breakdown should use a single color")
    usage.entries[.apps] = [DiskEntry(name: "Apps", size: 35)]
    usage.entries[.media] = [DiskEntry(name: "Media", size: 25)]
    let slices = usage.capacitySlices(used: 100)
    try check(slices.map(\.id) == [.apps, .media, .remainder] && slices.map(\.size) == [35, 25, 40]
              && usage.capacitySlices(used: 55).isEmpty, "Incorrect capacity bar breakdown")
    print("PASS 64 light/dark pairs, automatic changes, migration, contrast and storage colors")
    try check(
      Page.navigationOrder.count == Page.allCases.count
        && Set(Page.navigationOrder) == Set(Page.allCases),
      "View menu must reach every page exactly once")
    for page in Page.allCases {
      try check(
        NSImage(systemSymbolName: page.icon, accessibilityDescription: nil) != nil,
        "Missing symbol for \(page.rawValue)")
    }
    for weights: [Int64] in [[1], [5, 5], [2, 90000, 3, 17], Array(1...17)] {
      for size in [CGSize(width: 240, height: 300), CGSize(width: 690, height: 420)] {
        let tiles = Treemap.frames(weights, in: size)
        let total = Double(weights.reduce(0, +))
        for (index, tile) in tiles.enumerated() {
          try check(abs(tile.width * tile.height / (size.width * size.height) - Double(weights[index]) / total) < 0.000001
                    && !tiles.prefix(index).contains(where: { $0.intersection(tile).width * $0.intersection(tile).height > 0.0001 }),
                    "Treemap area or overlap")
        }
        let frames = SpacePacking.frames(weights, in: size)
        try check(frames.count == weights.count, "Missing storage bubble")
        for (i, frame) in frames.enumerated() {
          let ratio = frame.width / frames[0].width
          let area = Double(weights[i]) / Double(weights[0])
          try check(abs(ratio * ratio - area) < 1e-6, "Bubble area must scale with bytes")
          try check(CGRect(origin: .zero, size: size).insetBy(dx: -0.01, dy: -0.01).contains(frame),
                    "Clipped storage bubble")
          for other in frames.prefix(i) {
            try check(hypot(frame.midX - other.midX, frame.midY - other.midY)
                      >= (frame.width + other.width) / 2, "Overlapping storage bubbles")
          }
        }
      }
    }
    try check(
      MenuMark.template.isTemplate && MenuMark.template.size == NSSize(width: 18, height: 18),
      "Missing menu bar template")
    for scheme in [ColorScheme.light, .dark] {
      let renderer = ImageRenderer(content: MenuBarIcon().environment(\.colorScheme, scheme))
      renderer.scale = 2
      guard let image = renderer.cgImage else { throw Problem("Could not render menu bar icon") }
      let bitmap = NSBitmapImageRep(cgImage: image)
      var visible = 0
      for y in 0..<bitmap.pixelsHigh {
        for x in 0..<bitmap.pixelsWide {
          guard let pixel = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
            pixel.alphaComponent > 0.5
          else { continue }
          try check(
            abs(pixel.redComponent - pixel.greenComponent) < 0.02
              && abs(pixel.greenComponent - pixel.blueComponent) < 0.02
              && (scheme == .dark ? pixel.greenComponent > 0.7 : pixel.greenComponent < 0.3),
            "Menu bar icon must stay monochrome and adapt to \(scheme)")
          visible += 1
        }
      }
      try check(
        visible > 0 && visible < bitmap.pixelsWide * bitmap.pixelsHigh / 2,
        "Missing menu bar outline or transparency")
    }
    let features = FeatureGuide.sections.flatMap(\.entries)
    try check(Set(features.map(\.id)).count == features.count &&
      Page.allCases.allSatisfy { page in features.contains { $0.title == page.rawValue && !$0.detail.isEmpty } } &&
      features.contains { $0.matches("battery cycles") }, "Feature guide coverage")
    for query in ["theme", "color theme", "Appearance", "Dark Mode", "AMOLED", "light theme", "dark theme", "storage colors"] + ColorTheme.allCases.map(\.rawValue) {
      try check(FeatureGuide.results(for: query).first?.entries.first?.title == "Appearance and colors",
                "Searching for \(query) and pressing Return should open the appearance controls")
    }
    let root = fm.temporaryDirectory.child("Floppy-Layout-\(UUID())")
    try fm.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: root) }
    let scenes = Page.allCases.map(\.scenery) + [Scenery.ribbons, .sky, .prism, .landscape(.harbor)]
    try check(Set(scenes).count == scenes.count, "Workspace artwork repeated")
    for mode in [FloppyAppearance.dark, .light] {
      mode.apply()
      for scene in scenes {
        let palette = scene.palette
        let a = luminance(palette.accent)
        let b = luminance(FloppyStyle.sidebar)
        try check((max(a, b) + 0.05) / (min(a, b) + 0.05) >= 4.5, "Sidebar contrast in \(scene)")
        try check(1.05 / (luminance(palette.action) + 0.05) >= 4.5,
                  "Primary action contrast in \(scene)")
      }
    }
    FloppyAppearance.system.apply()
    var artwork = Set<Data>()
    for scene in Wallpaper.allCases {
      if let image = scene.image, let data = image.tiffRepresentation {
        try check(artwork.insert(data).inserted, "Duplicate artwork for \(scene.rawValue)")
      }
      try check(scene.image != nil, "Missing artwork for \(scene.rawValue)")
    }
    let model = Model(state: root.child("State"))
    let host = NSHostingView(rootView: Shell(showSidebar: .constant(true)).environmentObject(model))
    host.sizingOptions = []
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 1080, height: 746),
      styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    window.contentView = host
    var count = 0
    var paint = [Double]()

    // Check the document size, since hiding the indicator alone cannot prevent overflow.
    func checkPageFits(_ name: String) throws {
      func scrollArea(_ view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView, scroll.bounds.width > 320 { return scroll }
        for child in view.subviews {
          if let area = scrollArea(child) { return area }
        }
        return nil
      }
      guard let area = scrollArea(host), let document = area.documentView else {
        throw Problem("Missing detail scroll area for \(name)")
      }
      try check(document.bounds.height <= area.contentSize.height + 1,
                "Unexpected scroll in \(name) (\(document.bounds.height) vs \(area.contentSize.height))")
    }

    func render(_ route: Route, _ width: Int, _ height: Int, prefix: String, sidebar: Bool = true,
                afterAnimation: Bool = false) throws
    {
      let switching = model.route != route
      if switching { model.route = route }
      let size = NSSize(width: width, height: height)
      window.setContentSize(size)
      let settling = switching || model.folderLoading
      RunLoop.main.run(until: Date().addingTimeInterval(settling || afterAnimation ? 0.4 : 0.10))
      host.layoutSubtreeIfNeeded()
      let name = "\(prefix)-\(model.title)-\(width)x\(height)"
      try check(
        host.bounds.size == size && model.route == route, "Unexpected resize or route for \(name)")
      guard
        let image = NSBitmapImageRep(
          bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
          bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
          colorSpaceName: .deviceRGB,
          bytesPerRow: 0, bitsPerPixel: 0)
      else { throw Problem("Could not allocate layout bitmap") }
      let start = ProcessInfo.processInfo.systemUptime
      host.cacheDisplay(in: host.bounds, to: image)
      paint.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
      if let dir = ProcessInfo.processInfo.environment["FLOPPY_LAYOUT_OUTPUT"] {
        let url = URL(fileURLWithPath: dir)
        try fm.createDirectory(at: url, withIntermediateDirectories: true)
        try image.representation(using: .png, properties: [:])?.write(to: url.child(name + ".png"))
      }
      // The view hierarchy can still contain buttons when the sidebar has stopped drawing.
      // Sample the selection in the gap between the row icon and label.
      var selected: NSColor!
      window.effectiveAppearance.performAsCurrentDrawingAppearance {
        selected = NSColor(FloppyStyle.selected).usingColorSpace(.sRGB)!
      }
      // Letter edges in section headings can match a tint. Count contiguous runs only.
      var runs = [Int]()
      var streak = 0
      // The 8-point margins outside the sidebar show the workspace gradient,
      // which can match the theme's selected tint. Test only inside the plate.
      for y in 8..<(height - 8) {
        // The disclosure chevron and section text can cross an individual
        // sample column. A selected row paints the entire gap.
        let filled = [51, 53, 55].allSatisfy { x in
          guard let c = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
          return abs(c.greenComponent - selected.greenComponent) < 0.045
            && abs(c.redComponent - selected.redComponent) < 0.045
            && abs(c.blueComponent - selected.blueComponent) < 0.045
        }
        if filled {
          streak += 1
        } else if streak > 0 {
          if streak >= 8 { runs.append(streak) }
          streak = 0
        }
      }
      if streak >= 8 { runs.append(streak) }
      // A busy main thread can defer the first frame of the sidebar spring.
      // Check the settled frame once more, with the same pixel constraints.
      // The selection has a one-point border at both ends of the sampled fill.
      let rowHeight = height < 585 ? 27 : height < 680 + 36 * min(3, model.drives.count) ? 30 : 34
      let visible = runs.count == 1 && ((rowHeight - 2)...rowHeight).contains(runs[0])
      if sidebar && !visible && !afterAnimation {
        print("Rechecking sidebar after animation", name)
        return try render(route, width, height, prefix: prefix, sidebar: sidebar, afterAnimation: true)
      }
      try check(
        !sidebar || visible,
        "Missing or clipped selection in \(name) (\(runs) pixels)")
      // A blank detail pane has no high-contrast content away from the divider.
      var low: CGFloat = 1
      var high: CGFloat = 0
      for y in stride(from: 12, to: height - 12, by: 7) {
        for x in stride(from: 250, to: width - 12, by: 7) {
          if let c = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) {
            low = min(low, c.greenComponent)
            high = max(high, c.greenComponent)
          }
        }
      }
      try check(high - low > 0.3, "Empty detail pane in \(name)")
      count += 1
    }

    NSApp.appearance = NSAppearance(named: .darkAqua)
    for (index, key) in [DiskGroup.developer, .system, .support, .caches, .home, .media, .containers, .apps, .trash].enumerated() {
      model.diskUsage.entries[key] = [DiskEntry(name: key.rawValue, size: Int64([47, 35, 31, 19, 16, 1, 24, 11, 4][index]) * 1_000_000_000)]
    }
    try render(.page(.spaceMap), 1080, 746, prefix: "Start")
    model.diskUsage.current = "Application Support"
    model.folderTarget = root.child("Downloads")
    model.folderPhase = .waiting
    try render(.page(.overview), 1050, 666, prefix: "Access")
    try checkPageFits("Waiting for folder access")
    model.folderPhase = .scanning
    model.checkingApps = true
    try render(.page(.overview), 1050, 666, prefix: "Scanning")
    try checkPageFits("Scanning")
    model.selectionRoot = model.folderTarget
    model.scanReading.fraction = 0.58
    model.scanReading.files = 1240
    model.scanReading.bytes = 3_415_000_000
    model.busy = "Scanning Downloads"
    try render(.page(.clean), 1080, 746, prefix: "Scan")
    model.paused = true
    try render(.page(.clean), 760, 540, prefix: "Paused")
    model.paused = false
    model.folderPhase = .waiting
    try render(.page(.clean), 760, 540, prefix: "Access")
    model.selectionRoot = nil
    model.busy = nil
    model.stopStartupFolder()
    model.diskUsage.current = nil
    model.diskUsage.finished = Date()
    model.checkingApps = false
    for (mode, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
      NSApp.appearance = NSAppearance(named: appearance)
      for page in Page.allCases {
        try render(.page(page), 760, 540, prefix: mode)
        if [.overview, .shared, .cloudDrive].contains(page) {
          try checkPageFits(page.rawValue)
        }
        try render(.page(page), 1440, 880, prefix: mode)
        try render(.page(page), 1080, 746, prefix: mode)
      }
      for page in Page.allCases.reversed() {
        try render(.page(page), 895, 639, prefix: mode)
      }
      let previous = model.route
      model.query = "Settings history"
      for section in SettingsSection.allCases {
        model.showSettings(section)
        try check(model.route == .settings && model.title == "Settings" && model.settingsSection == section,
                  "Settings should use the active window")
        try render(.settings, 760, 540, prefix: mode + "-" + section.rawValue, sidebar: false)
        try render(.settings, 1080, 746, prefix: mode + "-" + section.rawValue, sidebar: false)
        try checkPageFits(section.rawValue)
      }
      model.goBack()
      try check(model.route == previous && model.query == "Settings history",
                "Changing Settings sections lost the originating workspace")
      model.query = ""
      let google = DriveAccount(name: "Google Drive", provider: .google)
      let other = DriveAccount(name: "Photos and documents for a second account", provider: .microsoft)
      let hub = CloudHub.shared
      hub.layoutSample(accounts: [google, other], activity: DriveActivity(
        preload: .init(loaded: 14, pending: 0, paused: false),
        pending: 2, uploading: 1, retrying: 1, space: [
          google.remote: .init(free: 6_000_000_000, total: 15_000_000_000),
          other.remote: .init(free: 0, total: 5_000_000_000),
        ]))
      try check(hub.needsAttention && hub.status.contains("retry"), "Retry not visible")
      try render(.page(.cloudDrive), 760, 540, prefix: "Mounted-" + mode)
      try render(.page(.cloudDrive), 1080, 746, prefix: "Mounted-" + mode)
      try render(.page(.overview), 895, 639, prefix: "Mounted-" + mode)
      hub.networkChanged(online: false)
      try check(hub.status.contains("Offline"), "Offline queue not visible")
      try render(.page(.cloudDrive), 895, 639, prefix: "Offline-" + mode)
      hub.networkChanged(online: true)
      hub.layoutSample(accounts: [google, other], activity: DriveActivity(
        issues: [google.id.uuidString: 401, other.id.uuidString: 507],
        pending: 2, uploading: 0, retrying: 2, space: [:]))
      try check(hub.needsAttention && hub.status.contains("Sign in again") && hub.shortStatus == "Saves paused",
                "An account hold was mistaken for an active retry")
      try render(.page(.cloudDrive), 760, 540, prefix: "SignIn-" + mode)
      try render(.page(.cloudDrive), 1080, 746, prefix: "SignIn-" + mode)
      hub.layoutSample(accounts: [google, other], activity: DriveActivity(
        stale: [google.id.uuidString: Int64(Date().addingTimeInterval(-600).timeIntervalSince1970 * 1000)],
        denied: [other.id.uuidString: true], ranges: [google.id.uuidString: true], listing: 1,
        pending: 0, uploading: 0, retrying: 0, space: [:]))
      try check(hub.needsAttention && hub.shortStatus == "Check access", "Missing Finder access warning")
      try render(.page(.cloudDrive), 760, 540, prefix: "Finder-" + mode)
      try render(.page(.cloudDrive), 1080, 746, prefix: "Finder-" + mode)
      hub.layoutSample(accounts: [other], activity: DriveActivity(
        pending: 0, uploading: 0, retrying: 0, space: [:]), localReserveLow: true)
      try check(hub.needsAttention && hub.shortStatus == "Low disk space", "Missing write reserve warning")
      try render(.page(.cloudDrive), 760, 540, prefix: "Reserve-" + mode)
      let dropbox = DriveAccount(name: "Dropbox", provider: .dropbox)
      hub.layoutSample(accounts: [dropbox], activity: DriveActivity(
        pending: 0, uploading: 0, retrying: 0,
        space: [dropbox.remote: .init(free: 1_800_000_000, total: 2_000_000_000)]))
      try render(.page(.cloudDrive), 1080, 746, prefix: "Dropbox-" + mode)
      hub.layoutSample(accounts: [], activity: nil)
    }

    host.rootView = Shell(showSidebar: .constant(false)).environmentObject(model)
    for page in Page.navigationOrder {
      try render(.page(page), 760, 540, prefix: "Hidden", sidebar: false)
    }
    host.rootView = Shell(showSidebar: .constant(true)).environmentObject(model)
    let folder = root.child("A long folder name to check the scan header and drive browser")
    try fm.createDirectory(at: folder, withIntermediateDirectories: false)
    for i in 1...24 { try Data("sample".utf8).write(to: folder.child("Test file \(i).txt")) }
    let drive = try Location(folder)
    model.selectionRoot = folder
    model.scan = try Scan.run([folder], inside: true)
    // The installed 1050 × 718 window has 666 points below its toolbar.
    for height in [540, 600, 640, 666, 746] {
      try render(.page(.overview), 1050, height, prefix: "Fit")
      try checkPageFits("Overview at \(height)")
    }
    model.drives = [drive]
    model.jobs = [try FolderJob(root: folder, pin: true)]
    model.notice = "Scan complete"
    for route in [
      Route.page(.clean), .page(.organize), .page(.automations), .drive(drive.id), .page(.overview),
    ] {
      try render(route, 760, 540, prefix: "Data")
      try render(route, 1080, 746, prefix: "Data")
      try render(route, 900, 640, prefix: "Data")
    }
    let originalScan = model.scan
    let studio = root.child("Design Studio")
    let screens = studio.child("Screenshots")
    try fm.createDirectory(at: screens, withIntermediateDirectories: true)
    for (i, wallpaper) in Wallpaper.allCases.prefix(6).enumerated() {
      if let data = wallpaper.image?.tiffRepresentation {
        try data.write(to: screens.child("Screenshot 2026-12-2\(i).tiff"))
      }
    }
    model.selectionRoot = screens
    model.scan = try Scan.run([screens], inside: true)
    let galleryScan = model.scan
    let photo = root.child("Aurora.jpg")
    try fm.copyItem(at: Bundle.main.url(forResource: "Aurora", withExtension: "jpg")!, to: photo)
    let inputPhoto = try Item(photo)
    let fitted = try FittedJPEG.render(inputPhoto, kb: 500, edge: 1600)
    let exported = try fitted.save(beside: inputPhoto, managed: [])
    let secondExport = try fitted.save(beside: inputPhoto, managed: [])
    let reopened = try Data(contentsOf: exported)
    try check(exported != secondExport && inputPhoto.stamp.matches(photo) && reopened == fitted.data
              && reopened.count <= 500_000 && max(fitted.width, fitted.height) <= 1600,
              "Fit image must preserve existing files and meet both limits")
    do {
      _ = try fitted.save(beside: inputPhoto, managed: [root])
      throw Problem("Saved to a managed location")
    } catch let error as Problem where error.localizedDescription.contains("location changed") {}
    var stalePhoto = inputPhoto
    stalePhoto.stamp.size += 1
    do {
      _ = try fitted.save(beside: stalePhoto, managed: [])
      throw Problem("Saved from a changed file")
    } catch let error as Problem where error.localizedDescription.contains("location changed") {}
    // Use a real sparse recording so the recommendation checks its current
    // identity and counts private blocks instead of a fabricated logical size.
    let downloads = studio.child("Downloads")
    try fm.createDirectory(at: downloads, withIntermediateDirectories: true)
    let examples = ["Design Kit.dmg", "Screen Recording 2026-12-21.mov", "Presentation.pdf",
                    "Presentation copy.pdf", "Manual.pdf", "Setup.pkg", "Notes.txt"]
    var sample = galleryScan
    for (index, name) in examples.enumerated() {
      let url = downloads.child(name)
      try Data(name.utf8).write(to: url)
      var item = try Item(url)
      item.stamp.size = [325, 154, 18, 18, 5, 43, 1][index] * 1_000_000
      item.allocated = item.stamp.size
      if index.isMultiple(of: 2) { item.stamp.modified -= 100 * 86400 }
      if index == 1 {
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: UInt64(item.size))
        try handle.close()
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-100 * 86400)], ofItemAtPath: url.path)
        item = try Item(url)
        item.used = nil
      }
      sample.files.append(item)
    }
    model.drives = []
    model.notice = nil
    model.selectionRoot = studio
    model.scan = sample
    model.duplicates = [downloads.child(examples[2]): 1, downloads.child(examples[3]): 1]
    model.compared = true
    model.route = .page(.clean)
    // Wait for the detached review calculation, even on a busy build host.
    let reviewDeadline = Date().addingTimeInterval(8)
    while model.ideas.review.count != CleanupGroup.allCases.count && Date() < reviewDeadline {
      RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }
    let missingGroups = CleanupGroup.allCases.filter { model.ideas.review[$0] == nil }.map(\.title)
    try check(missingGroups.isEmpty, "Missing cleanup categories · " + missingGroups.joined(separator: ", "))
    try check(model.ideas.reviewPlan?.items.count == 12, "Incorrect combined cleanup total")
    try check(model.ideas.cloudCandidate?.name == examples[1], "Suggest an old recording, never an installer")
    let cold = downloads.child(examples[1])
    try check(model.ideas.candidateBytes > 0 && model.ideas.candidateBytes < 154_000_000
      && FileIdeas.compute(sample.files, duplicates: [:], now: Date(), pins: [cold]).cloudCandidate == nil
      && FileIdeas.compute(sample.files, duplicates: [:], now: Date(), ignored: [RoomPolicy.token(cold)]).cloudCandidate == nil
      && FileIdeas.compute(sample.files, duplicates: [:], now: Date(), excluded: [downloads.path]).cloudCandidate == nil,
      "Suggestions ignored private allocation, a pin, Never suggest or an excluded folder")
    let nearFull = DiskHeadroom(name: "Internal", total: 256_000_000_000, free: 9_000_000_000)
    let external = DiskHeadroom(name: "Backup", total: 2_000_000_000_000, free: 51_000_000_000)
    try check(nearFull.shortfall == 16_600_000_000 && external.goal == 50_000_000_000
              && nearFull.pressure > external.pressure, "Rank volume pressure before file size")
    try check(FileIdeas.compute(sample.files, duplicates: [:], now: Date(), managed: [studio]).cloudCandidate == nil,
              "Do not recommend moving files from a configured sync root")
    try render(.page(.clean), 760, 540, prefix: "Categories")
    try render(.page(.clean), 1080, 746, prefix: "Categories")
    model.drives = [drive]
    model.duplicates = [:]
    model.selectionRoot = screens
    model.scan = galleryScan
    model.route = .page(.clean)
    model.fileFilter = CleanupGroup.screenshots.rawValue
    RunLoop.main.run(until: Date().addingTimeInterval(1.5))
    try render(.page(.clean), 1080, 746, prefix: "Screens")
    try render(.page(.clean), 760, 540, prefix: "Screens")
    model.selectionRoot = folder
    model.scan = originalScan
    model.duplicates = try Scan.duplicates(model.scan.files)
    model.compared = true
    model.show(.duplicates)
    RunLoop.main.run(until: Date().addingTimeInterval(0.35))
    try render(.page(.clean), 760, 540, prefix: "Match")
    try render(.page(.clean), 1080, 746, prefix: "Match")
    model.selected = Set(model.scan.files.prefix(1).map(\.id))
    try render(.page(.clean), 1080, 746, prefix: "Inspector")
    try render(.page(.clean), 760, 540, prefix: "Inspector")
    model.selected = Set(model.scan.files.prefix(2).map(\.id))
    try render(.page(.clean), 760, 540, prefix: "Selection")
    try render(.page(.clean), 1080, 746, prefix: "Selection")
    model.query = "4.txt"
    try render(.page(.clean), 760, 540, prefix: "Filter")
    try check(model.selected.isEmpty, "Hidden files remained selected after filtering")
    model.show(.loose)
    RunLoop.main.run(until: Date().addingTimeInterval(0.35))
    try render(.page(.organize), 760, 540, prefix: "Loose")
    try check(model.fileFilter == FileFocus.loose.rawValue, "Lost suggestion filter")
    model.duplicates = [:]
    model.compared = false
    // Keep the last selected drive visible as the list starts to scroll.
    for i in 1...12 {
      let other = root.child("Drive \(i)")
      try fm.createDirectory(at: other, withIntermediateDirectories: false)
      model.drives.insert(try Location(other), at: 0)
    }
    try render(.drive(drive.id), 1080, 740, prefix: "Locations")
    try render(.drive(drive.id), 760, 540, prefix: "Locations")
    try render(.page(.overview), 760, 540, prefix: "Locations")
    // Exercise real sheets in an isolated window, including their expanded states.
    let file = model.scan.files[0]
    model.plan = model.scan.files
    model.destination = drive.id
    var receipt = try copyVerified(
      file.url, to: root.child("Copy.txt"), stamp: file.stamp, location: drive)
    model.receipts = [receipt]
    let vault = try Vault.create(root.child("Sample Vault"), kit: Kit())
    let location = try Location(vault.root, vault: true)
    let entry = try vault.record(Data("Preview sample".utf8), path: "Example document.txt")
    let deleted = try vault.record(
      Data("Deleted sample".utf8), path: "Another example document.txt")
    try vault.setDeleted(deleted, true)
    model.session = vault
    model.unlocked = location.id
    model.entries = vault.entries
    model.drives = [drive, location]
    for route in [Route.drive(location.id), .page(.activity), .page(.deleted)] {
      if route == .page(.deleted) {
        receipt.trash = root.child("Simulated trash")
        model.receipts = [receipt]
      }
      for (width, height) in [(1080, 746), (760, 540), (1440, 880)] {
        try render(route, width, height, prefix: "Controls")
      }
    }
    let installed = Installed(
      id: folder, size: 1200, bundle: "local.example.Editor", support: [], used: nil)
    model.apps = [
      installed,
      Installed(
        id: root.child("Editor.app"), size: 900_000_000, bundle: "local.example.Write", support: [],
        used: nil),
    ]
    model.route = .page(.apps)
    model.appFilter = .large
    RunLoop.main.run(until: Date().addingTimeInterval(0.35))
    try render(.page(.apps), 760, 540, prefix: "Large")
    try render(.page(.overview), 1080, 746, prefix: "Ideas")
    // Exercise the two-column dashboard at its breakpoint, then simulate an unavailable disk.
    try render(.page(.overview), 950, 680, prefix: "Ideas")
    model.capacity = 0
    model.free = 0
    try render(.page(.overview), 760, 540, prefix: "Unavailable")
    model.refreshCapacity()
    let checked = RuleSetup(root: folder).fingerprint
    // Use only synthetic files, grants and jobs in this isolated journal.
    let grant = try AgentGrant(
      name: "Sample app", root: folder, destination: nil, token: AgentGrant.token())
    try model.journal?.save(grant)
    try model.journal?.save(AgentProposal(grant: grant, item: file, action: "propose_organization"))
    let empty = root.child("Empty folder")
    try fm.createDirectory(at: empty, withIntermediateDirectories: false)
    let cloud = try Location(empty, sync: true)
    let missingFolder = root.child("Disconnected")
    try fm.createDirectory(at: missingFolder, withIntermediateDirectories: false)
    let missing = try Location(missingFolder)
    try fm.removeItem(at: missingFolder)
    model.drives = [drive, location, cloud, missing]
    model.notice = nil
    for (mode, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
      NSApp.appearance = NSAppearance(named: appearance)
      for route in [Route.page(.agents), .drive(cloud.id), .drive(missing.id)] {
        try render(route, 760, 540, prefix: "Extra-" + mode)
      }
      model.lock()
      try render(.drive(location.id), 760, 540, prefix: "Locked-" + mode)
      model.session = vault
      model.unlocked = location.id
      model.entries = vault.entries
      model.pending = [try Pending(file, drive: drive, batch: UUID())]
      try render(.page(.activity), 760, 540, prefix: "Pending-" + mode)
      try render(.page(.overview), 1080, 746, prefix: "Pending-" + mode)
      model.pending = []
      let reviewedAccount = DriveAccount(name: "Personal", provider: .microsoft)
      let reviewedMovie = try Item(downloads.child(examples[1]))
      model.placements = [try CloudPlacement(file: reviewedMovie, root: studio, batch: UUID(),
        account: reviewedAccount.id, accountName: reviewedAccount.name, provider: reviewedAccount.provider.rawValue,
        move: false, protected: [])]
      CloudHub.shared.layoutSample(accounts: [reviewedAccount],
        activity: DriveActivity(pending: 0, uploading: 0, retrying: 0, space: [:]))
      try render(.page(.activity), 760, 540, prefix: "Archive-" + mode)
      try render(.page(.cloudDrive), 760, 540, prefix: "Archive-" + mode)
      let conflict = DriveConflict(original: "Personal/Projects/Ideas.txt",
        copy: "Personal/Projects/Ideas (Floppy conflict 8c3049b230a917684ea0).txt", account: reviewedAccount.id)
      let cacheFolder = root.child("Conflict-" + mode)
      let historyFolder = cacheFolder.child("FloppyConflicts")
      try fm.createDirectory(at: historyFolder, withIntermediateDirectories: true)
      try JSONEncoder().encode(conflict).write(to: historyFolder.child(conflict.id + ".json"))
      try Data("incomplete".utf8).write(to: historyFolder.child("broken.json"))
      let cache = try DriveCache(root: cacheFolder)
      try check(cache.conflicts == [conflict], "Invalid conflict entry was not isolated")
      let pin = CloudDisk.Download(id: UUID(), account: reviewedAccount.id, name: reviewedAccount.name,
        provider: reviewedAccount.provider, relative: "Projects/Long presentation recording.mov",
        source: .init(Size: 500_000_000, IsDir: false, ID: nil, ModTime: nil, Hashes: nil), offset: 12_000_000)
      CloudHub.shared.layoutSample(accounts: [reviewedAccount], activity: CloudHub.shared.activity,
                                   cache: cache, downloads: [pin])
      try render(.page(.cloudDrive), 1080, 746, prefix: "Conflict-" + mode)
      CloudHub.shared.layoutSample(accounts: [], activity: nil)
      model.placements = []
      model.skipped = 7
      for route in [
        Route.drive(drive.id), .drive(location.id), .page(.agents), .page(.automations), .page(.spaceMap),
        .page(.activity), .page(.deleted), .page(.clean), .page(.organize),
      ] {
        model.route = route
        RunLoop.main.run(until: Date().addingTimeInterval(0.35))
        model.query = "nothing matches this"
        try render(route, 760, 540, prefix: "Search-" + mode)
        try check(!model.query.isEmpty, "Lost search in \(model.title)")
      }
      try check(model.skipped == 7, "Drive listing changed the copy review")
      model.query = ""
      model.skipped = 0
    }
    model.drives = [drive, location]
    var watcher = try FolderJob(root: folder, pin: false, reviewNewFiles: true)
    watcher.result = "3 ready to review"
    model.jobs = [watcher]
    model.suggestions = [watcher.id: Array(model.plan.prefix(3))]
    for (i, file) in model.newDownloads.enumerated() {
      var idea = OrganizationChange(file)
      idea.folder = ["Invoices", "Statements", "Receipts"][i]
      idea.title = ["Northwind Invoice December", "Annual Account Statement", "Studio Supply Receipt"][i]
      idea.basis = "Document text"
      model.downloadIdeas[file.id] = idea
    }
    try render(.page(.automations), 760, 540, prefix: "Downloads")
    try render(.page(.automations), 1080, 746, prefix: "Downloads")
    let sampleHub = CloudHub()
    sampleHub.layoutSample(accounts: [DriveAccount(name: "Google Drive", provider: .google)], activity: nil)
    let samples = try DriveWorkspace.Kind.allCases.map { kind in
      let path = root.child("Example " + kind.rawValue)
      try fm.createDirectory(at: path, withIntermediateDirectories: true)
      return try DriveWorkspace(path, kind: kind, disk: sampleHub.disk)
    }
    sampleHub.layoutWorkspaces(samples)
    let meter = SpaceMonitor(defaults: nil)
    let sparseMeter = SpaceMonitor(defaults: nil)
    sparseMeter.update(free: 10_000_000_000, capacity: 250_000_000_000)
    for day in (-29 ... -2) where day != -4 && day != -15 {
      for hour in [0, 1, 2, 3, 4, 5, 6, 7] {
        let level = 41 + Int(6 * cos(Double(day))) + Int(4 * sin(Double(hour + day)))
        meter.update(free: Int64(level) * 1_000_000_000, capacity: 250_000_000_000,
          now: Date().addingTimeInterval(Double(day * 24 + hour) * 3600))
      }
    }
    let readings: [Int64] = [41, 43, 39, 38, 36, 40, 39, 45, 42, 41, 38, 36, 35, 33, 31, 37, 38, 40, 40, 42, 41, 39, 44, 46]
    for (i, gb) in readings.enumerated() {
      meter.update(free: gb * 1_000_000_000, capacity: 250_000_000_000,
                   now: Date().addingTimeInterval(Double(i - readings.count + 1) * 3600))
    }
    meter.alerts = true
    let minute = Date()
    for (i, gb) in readings.enumerated() {
      let date = minute.addingTimeInterval(Double(i - readings.count + 1) * 60)
      meter.update(free: gb * 1_000_000_000, capacity: 250_000_000_000, now: date)
      model.space.update(free: gb * 1_000_000_000, capacity: 250_000_000_000, now: date)
    }
    meter.remind(inDays: 7)
    var practice = PracticeCleanup()
    practice.section = .apps
    practice.chosen.formUnion(["Palette.app", "Finder.app", "Studio render cache"])
    practice.move()
    try check(practice.trash.count == 3 && !practice.trash.contains("Finder.app"), "Sample locks")
    practice.restore("Palette.app")
    practice.empty()
    try check(PracticeCleanup.size(practice.deleted) == 1810 && practice.trash.isEmpty, "Sample totals")
    practice.section = .apps
    let planner = CloudHub()
    let accounts = [DriveAccount(name: "Studio", provider: .google),
                    DriveAccount(name: "Personal", provider: .microsoft),
                    DriveAccount(name: "Travel", provider: .dropbox),
                    DriveAccount(name: "Local", provider: .folder)]
    let quotaTime = Int64(Date().timeIntervalSince1970 * 1000)
    var quota = DriveActivity(pending: 0, uploading: 0, retrying: 0, space: [
      accounts[0].remote: .init(free: 720_000_000, total: 15_000_000_000, checked: quotaTime),
      accounts[1].remote: .init(free: 12_000_000_000, total: 50_000_000_000, checked: quotaTime),
      accounts[2].remote: .init(free: 99_000_000_000, total: nil, stale: true),
    ])
    let movie = sample.files.first { $0.name == examples[1] }!
    planner.layoutSample(accounts: accounts, activity: quota)
    let choices = planner.fits(for: movie)
    try check(choices.count == 3 && choices.filter(\.fits).map(\.account) == [accounts[1]]
              && choices.last?.free == nil, "Incorrect quota ranking")
    try check(!CloudFit.ranked(accounts, size: 11_000_000_000, report: quota).contains(where: \.fits),
              "Preserve ten percent of the upload size as headroom")
    quota = DriveActivity(pending: 1, uploading: 0, retrying: 1, space: quota.space)
    try check(!CloudFit.ranked(accounts, size: 1, report: quota).contains(where: \.fits),
              "Suppress suggestions during writeback")
    let absent = CloudHub(), offline = CloudHub(), pending = CloudHub()
    offline.layoutSample(accounts: accounts, activity: quota, online: false)
    pending.layoutSample(accounts: accounts, activity: quota)
    try check(absent.fits(for: movie).isEmpty && offline.fits(for: movie).allSatisfy { $0.block == .offline }
              && pending.fits(for: movie).allSatisfy { $0.block == .pending }, "Unavailable drives offered")
    func single(_ free: Int64?, total: Int64? = nil, size: Int64 = 1) -> CloudFit {
      let report = DriveActivity(pending: 0, uploading: 0, retrying: 0,
        space: [accounts[0].remote: .init(free: free, total: total, checked: quotaTime)])
      return CloudFit.ranked([accounts[0]], size: size, report: report)[0]
    }
    try check(single(0).block == .full && single(-1).block == .unknown && single(nil).block == .unknown
              && single(100, total: 90).block == .unknown && single(Int64.max, size: -1).block == .invalid
              && single(1_000_000_001).fits && !single(1_000_000_000).fits
              && !single(11_000_000_001, size: 10_000_000_001).fits,
              "Invalid quota or reserve boundary")
    var huge = movie
    huge.stamp.size = Int64.max
    try check(CloudFit.total([movie, huge]) == 0 && CloudFit.total([movie, movie]) == movie.size * 2,
              "Invalid batch quota")
    let testModel = Model(state: root.child("Cancelled"))
    testModel.selectionRoot = studio
    var prompts = 0
    planner.offload([movie], to: accounts[1], model: testModel) { _, _ in prompts += 1; return false }
    planner.offload([movie], to: accounts[0], model: testModel) { _, _ in prompts += 1; return false }
    try check(prompts == 1 && testModel.busy == nil && testModel.work == nil && planner.busy == nil,
              "Cancelled or blocked offload must not start a worker")
    let changed = CloudHub()
    changed.layoutSample(accounts: accounts, activity: planner.activity)
    changed.offload([movie], to: accounts[1], model: testModel) { _, _ in
      changed.layoutSample(accounts: accounts, activity: nil)
      return true
    }
    try check(testModel.work == nil && testModel.notice?.contains("changed") == true, "Stale consent")
    changed.layoutSample(accounts: accounts, activity: planner.activity)
    changed.offload([movie], to: accounts[1], model: testModel) { _, _ in
      changed.layoutSample(accounts: accounts, activity: DriveActivity(pending: 0, uploading: 0, retrying: 0,
        space: [accounts[1].remote: .init(free: 11_000_000_000, total: 50_000_000_000, checked: quotaTime)]))
      return true
    }
    try check(testModel.work == nil && changed.busy == nil, "Quick Actions accepted changed quota")
    testModel.drives = [drive]
    testModel.review([movie])
    try check(testModel.plan == [movie] && testModel.panel == .review, "Copy review unavailable")
    var history = ScanHistory()
    let rootStamp = try Stamp(studio, directory: true)
    let firstScan = try ScanHistory.Snapshot(root: rootStamp, mode: "folder", exclusions: [], scan: sample)
    let secondScan = try ScanHistory.Snapshot(root: rootStamp, mode: "folder", exclusions: [], scan: galleryScan)
    let otherScope = try ScanHistory.Snapshot(root: rootStamp, mode: "personal", exclusions: [], scan: sample)
    let newPolicy = try ScanHistory.Snapshot(root: rootStamp, mode: "folder", exclusions: [downloads.path], scan: sample)
    try check(history.record(firstScan) == nil && history.record(otherScope) == nil && history.record(newPolicy) == nil,
              "Never compare different scopes")
    guard let delta = history.record(secondScan) else { throw Problem("Missing scan comparison") }
    try check(delta.delta < 0 && delta.kinds.contains("Videos") && delta.new.categories["Videos"] == nil,
              "Missing category must be reported without claiming deletion")
    let transfer = try CloudPlacement(file: Item(movie.url), root: studio, batch: UUID(), account: accounts[1].id,
      accountName: accounts[1].name, provider: accounts[1].provider.rawValue, move: false, protected: [])
    try testModel.journal?.save(transfer)
    guard let pause = ArchivePause(ProviderFailure(status: 429,
      until: Int64(Date().addingTimeInterval(900).timeIntervalSince1970 * 1000)),
      account: transfer.account, attempt: 0) else { throw Problem("Missing rate limit") }
    try testModel.journal?.save(pause)
    let reopenedTransfer = Model(state: root.child("Cancelled"))
    try check(reopenedTransfer.placements == [transfer] && reopenedTransfer.outstandingPlacements == 1
      && reopenedTransfer.archivePause(transfer.account) == pause
      && reopenedTransfer.archivePause(UUID()) == nil
      && planner.matchingAccount(transfer) == accounts[1] && absent.matchingAccount(transfer) == nil,
      "Relaunch lost or mismatched a transfer")
    var asked = false
    planner.offload([movie], to: accounts[1], model: reopenedTransfer) { _, _ in asked = true; return true }
    try check(!asked && reopenedTransfer.notice?.contains("pause") == true,
              "Account pause allowed another upload review")
    var fields = try JSONSerialization.jsonObject(with: JSONEncoder().encode(transfer)) as! [String: Any]
    fields["sessionUpload"] = true
    fields["phase"] = "uploading"
    fields["acknowledgedBytes"] = transfer.stamp.size / 2
    fields["issue"] = "waiting"
    let resumed = try JSONDecoder().decode(CloudPlacement.self, from: JSONSerialization.data(withJSONObject: fields))
    let exampleSearch = SearchSession()
    exampleSearch.practice()
    let sampleModel = SystemFinding(
      id: URL(fileURLWithPath: "/Users/Example/.ollama/models"), owner: "Ollama models",
      evidence: "Likely · matches ~/.ollama/models",
      reason: "Weights may be needed offline. Keep them until you can download or restore each model.",
      size: 5_318_000_000, date: Date(timeIntervalSince1970: 1_795_000_000))
    let shared = SystemFinding(id: URL(fileURLWithPath: "/Users/Example/Library/Group Containers/team.studio"),
      owner: "Shared container", evidence: "team.studio", reason: "Removing it can affect several apps.",
      size: 500_000_000, date: sampleModel.date)
    let fixtureDocker = DockerReview(socket: "unix:///fixture", items: [
      .init(kind: .volume, key: "studio-db", label: "studio-db", size: "Protected"),
      .init(kind: .stopped, key: String(repeating: "a", count: 64), label: "renderer", size: "860 MB"),
      .init(kind: .image, key: "sha256:" + String(repeating: "b", count: 64), label: "studio:latest", size: "2 GB"),
      .init(kind: .build, key: "builder", label: "All builders", size: "4 GB")])
    let health = [HealthReading(id: "FileVault", value: "Unknown", detail: "Access unavailable."),
                  HealthReading(id: "Full Disk Access", value: "Unknown", detail: "Review Files and Folders first.")]
    let receiptRows: [SystemReceipt] = [
      .init(state: .failed, operation: "Homebrew · sample", detail: "Offline. Check your network before retrying."),
      .init(state: .recoverable, operation: "Go build", size: 32_000_000),
      .init(state: .skipped, operation: "Cache review", detail: "Build running. Quit the tool and refresh.")]
    let updates = [BrewUpdate(name: "sample", installed: "1.0", available: "1.1", cask: false)]
    let clipboard = DesktopSession(fixture: true)
    clipboard.history.start(allowed: true, count: 0, app: "example.editor")
    for (i, text) in ["Thursday afternoon", "https://example.org/", "#067459", "Project notes"].enumerated() {
      clipboard.history.observe(count: i + 1, app: "example.editor", exclusions: [], allowed: true,
        safe: true, now: ProcessInfo.processInfo.systemUptime) { text }
    }
    clipboard.history.star(clipboard.history.entries[1].id)
    clipboard.history.enqueue(clipboard.history.entries[2].id)
    clipboard.history.enqueue(clipboard.history.entries[0].id)
    let systemSuite: [(String, AnyView)] = [
      ("M8Desktop", AnyView(DesktopUtilities(session: DesktopSession(fixture: true)))),
      ("M8Clipboard", AnyView(DesktopUtilities(session: DesktopSession(fixture: true), tab: .clipboard))),
      ("M8Queue", AnyView(DesktopUtilities(session: clipboard, tab: .clipboard))),
      ("M8Capture", AnyView(DesktopUtilities(session: DesktopSession(fixture: true), tab: .capture))),
      ("M8Integrations", AnyView(DesktopUtilities(session: DesktopSession(fixture: true), tab: .access))),
      ("M7Explain", AnyView(SystemTools(findings: [sampleModel]))),
      ("M7Storage", AnyView(SystemTools(tab: .storage, group: .apps, findings: [shared]))),
      ("M7Docker", AnyView(SystemTools(tab: .docker, docker: fixtureDocker))),
      ("M7AI", AnyView(SystemTools(tab: .ai, audit: HistoryAudit(sanitized: "Entry 1 · [masked] · possible credential\nEntry 2 · [masked]", warnings: 1)))),
      ("M7Updates", AnyView(SystemTools(tab: .updates, updates: updates))),
      ("M7Health", AnyView(SystemTools(tab: .health, health: health))),
      ("M7Receipts", AnyView(SystemTools(tab: .receipts, history: receiptRows)))
    ]
    let suite: [(String, AnyView)] = try RoomChecks.suite(root) + systemSuite + [
      ("SampleSearch", AnyView(SearchPane(session: exampleSearch, hub: absent,
        chooseFiles: { _ in }, openRemote: { _ in }).padding(20).frame(width: 712, height: 412))),
      ("SignInAgain", AnyView(AddCloudAccount(hub: planner, repair: accounts[1]))),
      ("RepairWebDAV", AnyView(AddCloudAccount(hub: planner, repair: DriveAccount(name: "Studio Server", provider: .webDAV)))),
      ("RepairNextcloud", AnyView(AddCloudAccount(hub: planner, repair: DriveAccount(name: "Studio Server", provider: .nextcloud)))),
      ("ResumeUpload", AnyView(TransferRow(row: resumed, hub: planner).frame(width: 450).padding(14))),
      ("CloudTransfer", AnyView(TransferRow(row: transfer, hub: planner).frame(width: 450).padding(14))),
      ("CloudTransferPaused", AnyView(TransferRow(row: transfer, hub: planner)
        .environmentObject(reopenedTransfer).frame(width: 450).padding(14))),
      ("ScanChanges", AnyView(ScanChanges(comparison: delta))),
      ("SimilarMedia", AnyView(SimilarityReview())),
      ("FileTools", AnyView(FileTools(urls: [inputPhoto.url]))),
      ("Launcher", AnyView(FileTools(urls: []))),
      ("FindSource", AnyView(FileTools(urls: [], page: .find))),
      ("FileShelf", AnyView(FileTools(urls: [], page: .shelf))),
      ("NumberedRename", AnyView(FileActionReview(operation: .rename, files: [inputPhoto]) { _ in })),
      ("QuickActionsOffline", AnyView(QuickActions(hub: offline, file: inputPhoto) { _ in })),
      ("QuickActionsPending", AnyView(QuickActions(hub: pending, file: movie) { _ in })),
      ("QuickActionsAbsent", AnyView(QuickActions(hub: absent, file: movie) { _ in })),
      ("QuickActions", AnyView(QuickActions(hub: planner, file: movie) { _ in })),
      ("ImageExport", AnyView(ImageExport(file: inputPhoto))),
      ("StudioImage", AnyView(StudioPanel(files: [inputPhoto], command: .studio))),
      ("StudioDocument", AnyView(StudioPanel(files: [inputPhoto], command: .docs))),
      ("StudioMedia", AnyView(StudioPanel(files: [movie], command: .studio))),
      ("StudioRedact", AnyView(StudioPanel(files: [inputPhoto], command: .redact))),
      ("StudioQR", AnyView(StudioPanel(files: [], command: .recipes))),
      ("LiveStatus", AnyView(SpaceHistoryView(monitor: meter, tab: 3))),
      ("FreeSpaceHistory", AnyView(SpaceHistoryView(monitor: meter))),
      ("FreeSpaceMonth", AnyView(SpaceHistoryView(monitor: meter, days: 30))),
      ("FreeSpaceSparse", AnyView(SpaceHistoryView(monitor: sparseMeter, days: 30))),
      ("FreeSpaceHour", AnyView(SpaceHistoryView(monitor: meter, days: 0))),
      ("CleanupActivity", AnyView(SpaceHistoryView(monitor: meter, tab: 1))),
      ("WidgetOptions", AnyView(SpaceHistoryView(monitor: meter, tab: 2))),
      ("PracticeApps", AnyView(CleanupWalkthrough(demo: practice))),
      ("SpaceWidget", AnyView(SpaceWidget(monitor: meter))),
      ("Schedule", AnyView(CacheScheduleView())),
      ("ScheduleHistory", AnyView(CacheScheduleView())),
      ("ScheduleApps", AnyView(CacheScheduleView())),
      ("ScanOptions", AnyView(ScanOptionsView())),
      ("ScanWelcome", AnyView(ScanWelcome())),
      ("AccessGuide", AnyView(AccessGuide())),
      ("StartupAccess", AnyView(ScanWelcome(startup: true))),
      ("Walkthrough", AnyView(CleanupWalkthrough())),
      ("Apps", AnyView(AppsPage().frame(width: 524, height: 520))),
      ("Chosen", AnyView(Sharing(files: model.plan.map(\.url)).frame(width: 524, height: 520))),
      ("SingleDriveMenu", AnyView(Tray())),
      ("HelpResults", AnyView(Help(query: "copy"))),
      ("HelpEmpty", AnyView(Help(query: "no matching results"))),
      ("AgentConfigured", AnyView(AgentSetup(configuration: "Sample configuration"))),
      ("DesktopAgent", AnyView(AgentSetup(root: folder, desktop: true))),
      ("DesktopPlugin", AnyView(AgentSetup(configuration: "Desktop plugin", desktop: true))),
      ("NewRule", AnyView(RuleSetup())),
      ("NewVault", AnyView(CreateVault())),
      ("Name", AnyView(NameEditor(f: file, excerpt: ""))),
      ("Start", AnyView(Connect())),
      ("MenuBar", AnyView(Tray())), ("WorkingMenu", AnyView(Tray())),
      ("MenuSystem", AnyView(Tray(showSystemFixture: true))),
      ("MenuActivity", AnyView(Tray(showActivityFixture: true))),
      ("ActionRing", AnyView(ActionRingView(selection: RingSelection()))),
      ("DownloadReview", AnyView(Tray(reviewingDownloads: true))),
      ("DropTray", AnyView(DropDestinations().frame(width: 480, height: 102))),
      ("RestoreSource", AnyView(Connect(restoring: true))),
      ("Connect", AnyView(Connect())), ("Help", AnyView(Help())),
      ("ReleasePilot", AnyView(ReleasePilot(hub: sampleHub))),
      ("PlacementLimits", AnyView(ReleasePilot(hub: sampleHub, tab: .safety))),
      ("Explore", AnyView(FeatureGuide())),
      ("Server", AnyView(NetworkFolder())),
      ("Vault", AnyView(CreateVault(root: folder, kitURL: root.child("Kit")))),
      ("Preview", AnyView(VaultPreview(entry: entry))),
      ("Review", AnyView(Review())), ("Restore", AnyView(RestorePicker())),
      ("Rule", AnyView(RuleSetup(root: folder, preview: model.plan, checked: checked))),
      ("Agent", AnyView(AgentSetup(root: folder))),
      ("LocalSend", AnyView(SharePanel())),
      ("LocalReceive", AnyView(SharePanel(receiving: true))),
      ("Workspaces", AnyView(WorkspacesPanel(hub: .shared))),
      ("WorkspaceLibrary", AnyView(WorkspacesPanel(hub: sampleHub))),
      ("AddAccount", AnyView(AddCloudAccount(hub: .shared))),
      ("AddNextcloud", AnyView(AddCloudAccount(hub: .shared, server: .nextcloud))),
      ("ManualNextcloud", AnyView(AddCloudAccount(hub: .shared, server: .nextcloud, manual: true))),
      ("AddWebDAV", AnyView(AddCloudAccount(hub: .shared, server: .webDAV))),
      (
        "GoogleBucket",
        AnyView(
          CloudFields(
            form: .constant(CloudForm(provider: .google)), sending: false, browse: {}, nextPage: {},
            login: {}
          ).frame(width: 477).padding(24))
      ),
      (
        "AmazonBucket",
        AnyView(
          CloudFields(
            form: .constant(CloudForm(provider: .s3)), sending: true, browse: {}, nextPage: {},
            login: {}
          ).frame(width: 477).padding(24))
      ),
      ("CloudSend", AnyView(SharePanel(cloud: true))),
      ("CloudReceive", AnyView(SharePanel(cloud: true, receiving: true))),
      ("ResumeSend", AnyView(SharePanel(cloud: true, resumable: true))),
      ("ResumeReceive", AnyView(SharePanel(cloud: true, resumable: true, receiving: true))),
      ("Folders", AnyView(StorageInsights(files: model.plan))),
      ("TrashReview", AnyView(TrashReview(review: CleanupSelection(root: folder,
        items: Array(model.scan.files.prefix(4)), scan: model.scan.files, matches: [:])))),
      ("Maintenance", AnyView(MaintenanceView())),
      ("CombinedReview", AnyView(CombinedReview())),
      ("FolderSpeed", AnyView(FolderSpeedPanel(hub: sampleHub, account: sampleHub.accounts[0],
        sample: DriveSpeed(root: 76, branches: [12, 42, 29, 54], nested: [18, 16, 35, 115], repeats: [1, 2, 5, 3])))),
      ("ChartBars", AnyView(StorageChart(height: 185, bars: true).frame(width: 512))),
      (
        "Inspector",
        AnyView(
          Inspector(
            f: file, excerpt: String(repeating: "Sample file text ", count: 75)))
      ),
      ("Rename", AnyView(NameEditor(f: file, excerpt: "A good sample"))),
      (
        "Organize",
        AnyView(
          RuleReview(
            files: model.plan, root: folder, mode: "Custom", ruleError: "Review the matches below.")
        )
      ),
      ("SuggestedNames", AnyView(Tidy(files: model.plan, root: folder, ideas: model.downloadIdeas))),
      ("Duplicates", AnyView(DuplicatePair(pair: Array(model.plan.prefix(2)), keeper: file.id))),
      ("Backup", AnyView(BackupView(application: installed))),
      ("MissingDestination", AnyView(Review())),
    ]
    var oversized = [String]()
    let panelWindow = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 760, height: 540),
      styleMask: [.titled], backing: .buffered, defer: false)
    for (mode, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
      NSApp.appearance = NSAppearance(named: appearance)
      for (name, view) in suite {
        model.cacheSchedule = CacheSchedule()
        if name == "ScheduleHistory" {
          model.cacheSchedule.activate([.pip, .yarn], frequency: .low, now: Date())
          model.cacheSchedule.reserve(at: Date())
        }
        if name == "ScheduleApps" {
          let cache = ScheduledAppCache(id: URL(fileURLWithPath: "/Users/Example/Library/Caches/local.example.Editor"),
            app: URL(fileURLWithPath: "/Applications/Editor.app"), bundle: installed.bundle,
            installation: try Stamp(root, directory: true))
          model.cacheSchedule.activate([], frequency: .weekly, now: Date(), appCaches: [cache])
          model.cacheSchedule.reserve(at: Date())
        }
        model.drives = name == "SingleDriveMenu" ? [cloud] : [drive, location]
        model.plan = name == "Start" ? [] : model.scan.files
        model.destination = name == "MissingDestination" ? nil : drive.id
        model.busy = name == "WorkingMenu" ? "Copying 24 files" : nil
        model.progress = "File 4 of 24 · 27 MB · 2 MB/s"
        if name == "WorkingMenu" {
          CloudHub.shared.layoutSample(accounts: [DriveAccount(name: "Google Drive", provider: .google)],
            activity: DriveActivity(pending: 2, uploading: 1, retrying: 0, space: [:]))
        } else {
          CloudHub.shared.layoutSample(accounts: [], activity: nil)
        }
        if name == "CombinedReview" {
          model.selectionRoot = studio
          model.scan = sample
          model.duplicates = [downloads.child(examples[2]): 1, downloads.child(examples[3]): 1]
          model.compared = true
        }
        let panel = NSHostingView(
          rootView: view.environmentObject(model).sheetStyle())
        panelWindow.contentView = panel
        panelWindow.setContentSize(panel.fittingSize)
        RunLoop.main.run(until: Date().addingTimeInterval(["ImageExport", "MenuSystem", "ActionRing"].contains(name) ? 1 : 0.1))
        let size = panel.fittingSize
        panelWindow.setContentSize(size)
        panel.layoutSubtreeIfNeeded()
        try check(size.width > 0 && size.height > 0, "Empty panel \(name)")
        if size.width > 760 || size.height > 540 {
          oversized.append("\(mode) \(name) \(size)")
        }
        guard let image = panel.bitmapImageRepForCachingDisplay(in: panel.bounds)
        else { throw Problem("Could not render \(name)") }
        panel.cacheDisplay(in: panel.bounds, to: image)
        if let dir = ProcessInfo.processInfo.environment["FLOPPY_LAYOUT_OUTPUT"] {
          let path = URL(fileURLWithPath: dir).child("Panel-\(mode)-\(name).png")
          try image.representation(using: .png, properties: [:])?.write(to: path)
        }
        // Check for visible action labels in the footer. Preview has Done at the top.
        if !["Apps", "Chosen", "ChartBars"].contains(name) {
          let scale = CGFloat(image.pixelsHigh) / size.height
          let start = name == "Preview" ? 10 : Int(size.height) - 48
          var low: CGFloat = 1
          var high: CGFloat = 0
          for y in stride(
            from: Int(CGFloat(start) * scale), to: Int(CGFloat(start + 36) * scale), by: 2)
          {
            for x in stride(from: 16, to: image.pixelsWide - 16, by: 3) {
              if let c = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) {
                low = min(low, c.greenComponent)
                high = max(high, c.greenComponent)
              }
            }
          }
          try check(high - low > 0.28, "Missing panel controls in \(mode) \(name)")
        }
      }
    }
    try check(oversized.isEmpty, "Oversized panels · " + oversized.joined(separator: ", "))
    paint.sort()
    print("Settled bitmap draw, ms · median", paint[paint.count / 2], "p95", paint[paint.count * 95 / 100])
    print("PASS \(count) rendered layouts and \(suite.count * 2) panel checks")
  }
}
