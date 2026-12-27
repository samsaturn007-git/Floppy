import AppKit
import Core
import SwiftUI

// Exercise a single SwiftUI window and a temporary journal. This never starts the app delegate.
@main
@MainActor
enum LayoutChecks {
  static func main() {
    do {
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
    try check(luminance(FloppyStyle.canvas) < 0.0001, "dark canvas must be black")
    for (foreground, background) in [
      (FloppyStyle.ink, FloppyStyle.surface), (FloppyStyle.muted, FloppyStyle.surface),
      (FloppyStyle.link, FloppyStyle.selected), (.white, FloppyStyle.accent),
    ] {
      try check(
        (luminance(foreground) + 0.05) / (luminance(background) + 0.05) >= 4.5,
        "Insufficient contrast in dark appearance")
    }
    FloppyAppearance.system.apply()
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
      host.cacheDisplay(in: host.bounds, to: image)
      if let dir = ProcessInfo.processInfo.environment["FLOPPY_LAYOUT_OUTPUT"] {
        let url = URL(fileURLWithPath: dir)
        try fm.createDirectory(at: url, withIntermediateDirectories: true)
        try image.representation(using: .png, properties: [:])?.write(to: url.child(name + ".png"))
      }
      // The view hierarchy can still contain buttons when the sidebar has stopped drawing.
      // Sample the selection in the gap between the row icon and label.
      let scene: Scenery
      switch route {
      case .page(let page): scene = page.scenery
      case .drive: scene = model.current!.scenery
      }
      var selected: NSColor!
      window.effectiveAppearance.performAsCurrentDrawingAppearance {
        selected = NSColor(scene.palette.selection).usingColorSpace(.sRGB)!
      }
      // Letter edges in section headings can match a tint. Count contiguous runs only.
      var runs = [Int]()
      var streak = 0
      for y in 0..<height {
        if let c = image.colorAt(x: 46, y: y)?.usingColorSpace(.sRGB),
          abs(c.greenComponent - selected.greenComponent) < 0.045,
          abs(c.redComponent - selected.redComponent) < 0.045,
          abs(c.blueComponent - selected.blueComponent) < 0.045
        {
          streak += 1
        } else if streak > 0 {
          if streak >= 8 { runs.append(streak) }
          streak = 0
        }
      }
      if streak >= 8 { runs.append(streak) }
      // A busy main thread can defer the first frame of the sidebar spring.
      // Check the settled frame once more, with the same pixel constraints.
      let visible = runs.count == 1 && (26...40).contains(runs[0])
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

    window.appearance = NSAppearance(named: .darkAqua)
    for (index, key) in [DiskGroup.developer, .system, .support, .caches, .home, .media, .containers, .apps, .trash].enumerated() {
      model.diskUsage.entries[key] = [DiskEntry(name: key.rawValue, size: Int64([47, 35, 31, 19, 16, 1, 24, 11, 4][index]) * 1_000_000_000)]
    }
    try render(.page(.spaceMap), 1080, 746, prefix: "Start")
    model.diskUsage.current = "Application Support"
    model.folderTarget = root.child("Downloads")
    model.folderPhase = .waiting
    try render(.page(.overview), 1050, 666, prefix: "Access")
    try checkPageFits("Waiting for folder access")
    model.folderPhase = .scanning(1792)
    model.checkingApps = true
    try render(.page(.overview), 1050, 666, prefix: "Scanning")
    try checkPageFits("Scanning")
    model.stopStartupFolder()
    model.diskUsage.current = nil
    model.diskUsage.finished = Date()
    model.checkingApps = false
    for (mode, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
      window.appearance = NSAppearance(named: appearance)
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
    model.notice = "24 files found · 0 skipped"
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
    // Give every category a value without allocating large media fixtures.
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
      window.appearance = NSAppearance(named: appearance)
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
    let suite: [(String, AnyView)] = [
      ("FreeSpaceHistory", AnyView(SpaceHistoryView(monitor: meter))),
      ("CleanupActivity", AnyView(SpaceHistoryView(monitor: meter, tab: 1))),
      ("WidgetOptions", AnyView(SpaceHistoryView(monitor: meter, tab: 2))),
      ("PracticeApps", AnyView(CleanupWalkthrough(demo: practice))),
      ("SpaceWidget", AnyView(SpaceWidget(monitor: meter))),
      ("Schedule", AnyView(CacheScheduleView())),
      ("ScheduleHistory", AnyView(CacheScheduleView())),
      ("ScheduleApps", AnyView(CacheScheduleView())),
      ("ScanOptions", AnyView(ScanOptionsView())),
      ("ScanWelcome", AnyView(ScanWelcome())),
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
      ("DownloadReview", AnyView(Tray(reviewingDownloads: true))),
      ("DropTray", AnyView(DropDestinations().frame(width: 480, height: 102))),
      ("RestoreSource", AnyView(Connect(restoring: true))),
      ("Connect", AnyView(Connect())), ("Help", AnyView(Help())),
      ("Settings", AnyView(Preferences())),
      ("SettingsFiles", AnyView(Preferences(tab: .files))),
      ("SettingsPrivacy", AnyView(Preferences(tab: .vault))),
      ("SettingsDiagnostics", AnyView(Preferences(tab: .diagnostics))),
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
      panelWindow.appearance = NSAppearance(named: appearance)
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
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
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
        // Settings uses a scrolling form with no pinned footer.
        if !name.hasPrefix("Settings") && !["Apps", "Chosen", "ChartBars"].contains(name) {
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
    print("PASS \(count) rendered layouts and \(suite.count * 2) panel checks")
  }
}
