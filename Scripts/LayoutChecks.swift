import AppKit
import Core
import SwiftUI

// Exercise a single SwiftUI window and a temporary journal. This never starts the app delegate.
@main
@MainActor
enum LayoutChecks {
  static func main() {
    do { try run() } catch {
      print("FAIL", error.localizedDescription)
      exit(1)
    }
  }

  static func run() throws {
    _ = NSApplication.shared
    let root = fm.temporaryDirectory.child("Floppy-Layout-\(UUID())")
    try fm.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: root) }
    let model = Model(state: root.child("State"))
    let host = NSHostingView(rootView: Shell(showSidebar: .constant(true)).environmentObject(model))
    host.sizingOptions = []
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 1080, height: 746),
      styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    window.contentView = host
    var count = 0

    func render(_ route: Route, _ width: Int, _ height: Int, prefix: String) throws {
      if model.route != route { model.route = route }
      let size = NSSize(width: width, height: height)
      window.setContentSize(size)
      RunLoop.main.run(until: Date().addingTimeInterval(0.10))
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
      // Check the blue selection in the gap between the row icon and label.
      var selectedRows = 0
      for y in 0..<height {
        if let c = image.colorAt(x: 46, y: y)?.usingColorSpace(.sRGB),
          c.blueComponent - c.redComponent > 0.38 && c.blueComponent > 0.65
        {
          selectedRows += 1
        }
      }
      try check(
        (26...40).contains(selectedRows),
        "Missing or clipped selection in \(name) (\(selectedRows) pixels)")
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

    for (mode, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
      window.appearance = NSAppearance(named: appearance)
      for page in Page.allCases {
        try render(.page(page), 760, 540, prefix: mode)
        try render(.page(page), 1440, 880, prefix: mode)
        try render(.page(page), 1080, 746, prefix: mode)
      }
      for page in Page.allCases.reversed() {
        try render(.page(page), 895, 639, prefix: mode)
      }
    }

    let folder = root.child("A long folder name to check the scan header and drive browser")
    try fm.createDirectory(at: folder, withIntermediateDirectories: false)
    for i in 1...24 { try Data("sample".utf8).write(to: folder.child("Test file \(i).txt")) }
    let drive = try Location(folder)
    model.drives = [drive]
    model.selectionRoot = folder
    model.scan = try Scan.run([folder], inside: true)
    model.jobs = [try FolderJob(root: folder, pin: true)]
    model.notice = "24 files found · 0 skipped"
    for route in [
      Route.page(.clean), .page(.organize), .page(.automations), .drive(drive.id), .page(.overview),
    ] {
      try render(route, 760, 540, prefix: "Data")
      try render(route, 1080, 746, prefix: "Data")
      try render(route, 900, 640, prefix: "Data")
    }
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
    let deleted = try vault.record(Data("Deleted sample".utf8), path: "Another example document.txt")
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
    let checked = RuleSetup(root: folder).fingerprint
    let suite: [(String, AnyView)] = [
      ("Connect", AnyView(Connect())), ("Help", AnyView(Help())),
      ("Settings", AnyView(Preferences())), ("Server", AnyView(NetworkFolder())),
      ("Vault", AnyView(CreateVault(root: folder, kitURL: root.child("Kit")))),
      ("Preview", AnyView(VaultPreview(entry: entry))),
      ("Review", AnyView(Review())), ("Restore", AnyView(RestorePicker())),
      ("Rule", AnyView(RuleSetup(root: folder, preview: model.plan, checked: checked))),
      ("Agent", AnyView(AgentSetup(root: folder))),
      ("LocalSend", AnyView(SharePanel())),
      ("LocalReceive", AnyView(SharePanel(receiving: true))),
      ("CloudSend", AnyView(SharePanel(cloud: true))),
      ("CloudReceive", AnyView(SharePanel(cloud: true, receiving: true))),
      ("ResumeSend", AnyView(SharePanel(cloud: true, resumable: true))),
      ("ResumeReceive", AnyView(SharePanel(cloud: true, resumable: true, receiving: true))),
      ("Folders", AnyView(StorageInsights(files: model.plan))),
      ("Inspector", AnyView(Inspector(
        f: file, excerpt: String(repeating: "Sample file text ", count: 75)))),
      ("Rename", AnyView(NameEditor(f: file, excerpt: "A good sample"))),
      ("Organize", AnyView(Tidy(
        files: model.plan, root: folder, mode: "Custom", ruleError: "Review the matches below."))),
      ("Duplicates", AnyView(DuplicatePair(pair: Array(model.plan.prefix(2)), keeper: file.id))),
      ("Backup", AnyView(BackupView(application: installed))),
      ("MissingDestination", AnyView(Review())),
    ]
    let panelWindow = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 760, height: 540),
      styleMask: [.titled], backing: .buffered, defer: false)
    for (mode, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
      panelWindow.appearance = NSAppearance(named: appearance)
      for (name, view) in suite {
        model.destination = name == "MissingDestination" ? nil : drive.id
        let panel = NSHostingView(
          rootView: view.environmentObject(model).background(Color(nsColor: .windowBackgroundColor)))
        panelWindow.contentView = panel
        panelWindow.setContentSize(panel.fittingSize)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        let size = panel.fittingSize
        panelWindow.setContentSize(size)
        panel.layoutSubtreeIfNeeded()
        try check(
          size.width > 0 && size.width <= 760 && size.height > 0 && size.height <= 540,
          "Oversized or empty panel \(name) \(size)")
        guard let image = panel.bitmapImageRepForCachingDisplay(in: panel.bounds)
        else { throw Problem("Could not render \(name)") }
        panel.cacheDisplay(in: panel.bounds, to: image)
        if let dir = ProcessInfo.processInfo.environment["FLOPPY_LAYOUT_OUTPUT"] {
          let path = URL(fileURLWithPath: dir).child("Panel-\(mode)-\(name).png")
          try image.representation(using: .png, properties: [:])?.write(to: path)
        }
        // Check for visible action labels in the footer. Preview has Done at the top.
        // Settings uses a scrolling form with no pinned footer.
        if name != "Settings" {
          let scale = CGFloat(image.pixelsHigh) / size.height
          let start = name == "Preview" ? 10 : Int(size.height) - 48
          var low: CGFloat = 1
          var high: CGFloat = 0
          for y in stride(from: Int(CGFloat(start) * scale), to: Int(CGFloat(start + 36) * scale), by: 2) {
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
    print("PASS \(count) rendered layouts and \(suite.count * 2) panel checks")
  }
}
