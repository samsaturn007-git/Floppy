import AVFoundation
import Core
import Darwin
import Foundation
import FoundationModels
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

typealias Local<T> = SwiftUI.State<T>

@main struct FlowCheck {
  @MainActor static func checkDownloads(_ root: URL) async throws {
    let downloads = root.child("Downloads")
    let state = root.child("Review")
    try fm.createDirectory(at: downloads, withIntermediateDirectories: true)
    try Data("Old".utf8).write(to: downloads.child("Old.txt"))
    let job = try FolderJob(root: downloads, pin: false, reviewNewFiles: true)
    let db = try Journal(state)
    try db.save(job)
    let receipt = downloads.child("IMG_4231.png")
    let scan = downloads.child("Scan.pdf")
    let bill = downloads.child("Document.pdf")
    let draft = downloads.child("Untitled.txt")
    let text = "Northwind Invoice December 2026"
    let pdf = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 22)])
    let bitmap = NSImage(size: CGSize(width: 1200, height: 300))
    bitmap.lockFocus()
    NSColor.white.setFill()
    NSRect(origin: .zero, size: bitmap.size).fill()
    ("Northwind Receipt December" as NSString).draw(
      at: CGPoint(x: 45, y: 150),
      withAttributes: [.font: NSFont.systemFont(ofSize: 64), .foregroundColor: NSColor.black])
    bitmap.unlockFocus()
    let image = NSBitmapImageRep(data: bitmap.tiffRepresentation!)!
    try image.representation(using: .png, properties: [:])!.write(to: receipt)
    let scanned = PDFDocument()
    scanned.insert(PDFPage(image: bitmap)!, at: 0)
    try check(scanned.write(to: scan), "Scanned PDF fixture")
    let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 640, height: 260))
    view.textStorage?.setAttributedString(pdf)
    try view.dataWithPDF(inside: view.bounds).write(to: bill)
    try Data("March statement".utf8).write(to: draft)
    try Data("unfinished".utf8).write(to: downloads.child("Transfer.part"))
    try fm.createSymbolicLink(at: downloads.child("Link.txt"), withDestinationURL: draft)
    let model = Model(state: state)
    func poll(_ m: Model) async throws {
      m.pollJobs()
      await m.work?.value
      await m.namingDownloads?.value
      if let error = m.alert { throw Problem(error) }
    }
    try await poll(model)
    try check(model.newDownloads.isEmpty, "First observation suggested a move")
    try Data("March statement final".utf8).write(to: draft)
    try await poll(model)
    try check(
      model.newDownloads.count == 3 && model.downloadIdeas.count == 3,
      "Unexpected downloads \(model.newDownloads.map(\.name)) ideas \(model.downloadIdeas.count)")
    func suggestion(_ url: URL) throws -> OrganizationChange {
      guard let idea = model.downloadIdeas.first(where: { $0.value.file.stamp.matches(url) })?.value
      else {
        throw Problem("Missing suggestion for " + url.name)
      }
      return idea
    }
    var invoice = try suggestion(bill)
    let photo = try suggestion(receipt)
    let scannedPhoto = try suggestion(scan)
    try check(
      invoice.folder == "Invoices" && invoice.title != invoice.original
        && photo.folder == "Receipts" && scannedPhoto.folder == "Receipts"
        && photo.title != photo.original && scannedPhoto.title != scannedPhoto.original
        && receipt.exists && scan.exists && bill.exists && model.receipts.isEmpty,
      "Document, image or scanned PDF review failed")
    print(
      "PASS PDF text and Vision OCR on image and scan. Model availability:",
      SystemLanguageModel.default.availability, "title basis:", invoice.basis)
    model.reviewDownloads([invoice.file, photo.file])
    try check(model.plan.count == 2 && model.panel == .finderOrganize, "Selection review")
    model.plan = []
    model.panel = nil
    model.skipDownload(photo.file)
    try check(model.alert == nil && receipt.exists, "Skip moved a file")
    var unsafe = invoice
    unsafe.folder = "../Private"
    try check(!unsafe.valid, "Traversal accepted")
    unsafe.folder = "Link"
    try fm.createSymbolicLink(at: downloads.child("Link"), withDestinationURL: state)
    try check(
      (try? unsafe.move(in: job.location, sync: [], db: db, progress: { _, _ in })) == nil,
      "Moved into a symlink")
    invoice.title = "December Invoice"
    let collision = downloads.child(invoice.relative)
    try fm.createDirectory(at: collision.parent, withIntermediateDirectories: false)
    try Data("Existing".utf8).write(to: collision)
    model.applyOrganization([invoice], in: job.location)
    await model.work?.value
    guard let result = model.undoable else { throw Problem(model.alert ?? "Missing history") }
    try check(
      try result.target.name == "December Invoice (2).pdf" && !bill.exists
        && Data(contentsOf: collision) == Data("Existing".utf8), "Renaming collision")
    let undo = try MoveIntent.move(
      Item(result.target), to: result.source, db: db,
      kind: "Undo", progress: { _, _ in })
    try check(undo.hash == result.hash && bill.exists, "Undo changed a document")
    try Data("Changed after preview".utf8).write(to: scan)
    try check(
      (try? scannedPhoto.move(in: job.location, sync: [], db: db, progress: { _, _ in })) == nil,
      "Moved a changed scan")
    let next = Model(state: state)
    try await poll(next)
    try await poll(next)
    try check(
      Set(next.newDownloads.map(\.name)) == [draft.name, scan.name],
      "Relaunch suggested old, skipped or undone items")
    print(
      "PASS stable arrivals, no unapproved moves, skip, editable names, collisions, stale review, undo and relaunch"
    )
  }

  @MainActor static func checkDiscovery(_ root: URL) async throws {
    let domain = "local.floppy.appearance.\(UUID())"
    let prefs = UserDefaults(suiteName: domain)!
    defer { prefs.removePersistentDomain(forName: domain) }
    for (old, style) in [
      ("AMOLED Black", FloppyAppearance.dark), ("Light", .light), ("Match Mac", .system),
    ] {
      prefs.set(old, forKey: "appearance")
      try check(
        FloppyAppearance.load(from: prefs) == style
          && prefs.string(forKey: "appearance") == style.rawValue,
        "Appearance migration failed")
    }
    let downloads = root.child("Downloads")
    let tools = root.child("Applications")
    let library = root.child("Library")
    let app = tools.child("Utilities/Editor.app")
    let contents = app.child("Contents")
    let support = library.child("Caches/local.floppy.editor")
    for folder in [downloads, contents, support] {
      try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    let plist = ["CFBundleIdentifier": "local.floppy.editor", "CFBundlePackageType": "APPL"]
    try PropertyListEncoder().encode(plist).write(to: contents.child("Info.plist"))
    let blob = Data(repeating: 0x77, count: 8192)
    try blob.write(to: contents.child("Test"))
    try blob.write(to: support.child("Cache"))
    try fm.linkItem(at: contents.child("Test"), to: contents.child("Other"))
    try fm.createSymbolicLink(at: tools.child("Link.app"), withDestinationURL: app)
    try fm.createSymbolicLink(at: contents.child("Link"), withDestinationURL: root)
    try blob.write(to: downloads.child("Setup.dmg"))
    try blob.write(to: downloads.child("Notes.txt"))
    try blob.write(to: downloads.child("Ongoing.part"))
    try blob.write(to: downloads.child("Local.log"))
    let synced = downloads.child("Dropbox")
    try fm.createDirectory(at: synced, withIntermediateDirectories: false)
    try blob.write(to: synced.child("Skip.txt"))
    let model = Model(state: root.child("StartupState"))
    model.beginFolderAccess(downloads)
    try check(model.folderPhase == .checking, "Checking access reported as scanning")
    try await Task.sleep(for: .seconds(1.7))
    try check(model.folderPhase == .waiting, "Slow opening needs an actionable access state")
    model.stopStartupFolder()
    try check(!model.folderLoading && model.folderTarget == nil, "Stop left a spinner behind")
    model.loadApplications(in: [tools], library: library)
    model.prepareStartupFolder(base: root)
    try check(
      model.busy == nil && model.route == .page(.overview), "Launch scan blocked the workspace")
    await model.folderTask?.value
    await model.ideasTask?.value
    await model.appTask?.value
    try check(
      !model.folderLoading && model.appsChecked == 1 && !model.checkingApps,
      "Scan indicators still active or incomplete")
    try check(model.apps.count == 1, "Missing or repeated app")
    let installed = model.apps[0]
    let actual =
      try Item(contents.child("Test")).allocated + Item(contents.child("Info.plist")).allocated
    try check(
      installed.size == actual && installed.support.map(\.path) == [support.path],
      "App measurements or related data")
    try check(
      model.selectionRoot?.path == downloads.path && model.scan.files.count == 4,
      "Startup scan: " + (model.folderIssue ?? "unexpected files"))
    try check(
      model.ideas.possibleMatches && model.ideas.suggestions[.loose]?.count == 2,
      "Unexpected organization candidates")
    model.show(.loose)
    try check(
      model.route == .page(.organize) && model.fileFilter == "Loose files",
      "Suggestion did not open Organize")
    let note = try Item(downloads.child("Notes.txt"))
    let excerpt = "Acme Invoice December 2026"
    try check(
      NamingIdeas.folder(for: note, excerpt: excerpt) == "Invoices"
        && NamingIdeas.grounded("Acme Invoice", in: excerpt) == "Acme Invoice"
        && NamingIdeas.grounded("Acme Invoice 2025", in: excerpt) == nil
        && NamingIdeas.grounded("../../Acme Invoice", in: excerpt) == nil,
      "Unsubstantiated title or unsafe path suggested")
    try model.previewOrganization([downloads.child("Notes.txt")])
    try check(
      model.panel == .finderOrganize && model.plan.map(\.name) == ["Notes.txt"],
      "Finder selection expanded to siblings")
    model.panel = nil
    model.plan = []
    var blocked = false
    do { try model.previewOrganization([downloads]) } catch { blocked = true }
    try check(blocked && model.plan.isEmpty, "Finder service expanded a directory")
    let future = Date().addingTimeInterval(100 * 86400)
    let files = model.scan.files
    let ideas = FileIdeas.compute(files, duplicates: [:], now: future)
    try check(
      ideas.suggestions[.installers]?.count == 1 && ideas.suggestions[.older]?.count == 1
        && ideas.suggestions[.managed]?.count == 1, "Incorrect age or type recommendations")
    let names = FileResults.make(
      files, filter: "Loose files", query: FileQuery(""), sort: [FileOrder.name.comparator],
      grouping: .kind, matches: [:], now: future)
    try check(
      names.sections.count == 2 && names.rows.map(\.name) == ["Notes.txt", "Setup.dmg"],
      "Filter or sorting error")
    let narrowed = FileResults.make(
      files, filter: FileFocus.installers.rawValue, query: FileQuery("Setup"),
      sort: [FileOrder.modified.comparator], grouping: .ext, matches: [:], now: future)
    try check(
      narrowed.sections.first?.id == "DMG" && narrowed.rows.count == 1, "Search with filter")
    let groups = try Scan.duplicates(files)
    let compared = FileIdeas.compute(files, duplicates: groups, now: future)
    try check(
      compared.suggestions[.duplicates]?.count == 4
        && compared.suggestions[.duplicates]?.allocated == 3 * files[0].allocated,
      "Duplicate accounting")
    let options = StorageOptions(filter: .old, order: .name, grouping: .folder)
    try check(options.sections(files, now: future).first?.rows.count == 4, "Storage options")
    model.route = .page(.apps)
    try check(
      model.fileFilter == "All" && model.apps.count == 1,
      "Navigation discarded inventory or retained a filter")
    try check(
      StartupFolder(root, home: root) == nil && StartupFolder(library, home: root) == nil,
      "Ineligible auto scan")
    let remembered = StartupFolder(downloads, home: root)!
    try model.journal?.save(remembered)
    try fm.moveItem(at: downloads, to: root.child("Old"))
    try fm.createDirectory(at: downloads, withIntermediateDirectories: false)
    let reopened = Model(state: root.child("StartupState"))
    reopened.prepareStartupFolder(base: root)
    await reopened.folderTask?.value
    try check(
      reopened.selectionRoot == nil && reopened.folderIssue != nil,
      "Replaced startup folder accepted")
    reopened.prepareStartupFolder(base: root)
    reopened.startScan(support)
    await reopened.work?.value
    try check(
      reopened.scan.files.first?.name == "Cache" && reopened.selectionRoot == support
        && !reopened.folderLoading,
      "Startup task replaced explicit scan")
    let failed = Model(state: root.child("MissingState"))
    failed.startScan(root.child("Missing folder"))
    await failed.work?.value
    try check(
      failed.selectionRoot == nil && !failed.folderLoading && failed.folderIssue != nil,
      "A missing folder appeared as a completed empty scan")
    print(
      "PASS appearance migration, app inventory, startup ownership, suggestions, filters, sorting and grouping"
    )
  }

  static func checkDiskUsage(_ root: URL) throws {
    let project = root.child("Workspace")
    let omitted = root.child("Ignored")
    for path in [project, omitted] {
      try fm.createDirectory(at: path, withIntermediateDirectories: true)
    }
    let file = project.child("Data")
    try Data(repeating: 23, count: 46000).write(to: file)
    try fm.linkItem(at: file, to: project.child("Second name"))
    try fm.createSymbolicLink(at: project.child("Loop"), withDestinationURL: root)
    try Data(repeating: 1, count: 34000).write(to: omitted.child("Remote"))
    let actual = try Item(file).allocated
    var meter = DiskMeter()
    meter.excluded = [omitted.path]
    var status = stat()
    try check(lstat(root.path, &status) == 0, "Missing disk usage fixture")
    try meter.measure(root, group: .developer, device: status.st_dev)
    let slices = meter.usage.slices(used: actual + 900)
    let category = slices.first { $0.id == .developer }
    let children = category?.entries.first?.children ?? []
    try check(
      category?.size == actual && children.count == 1 && children.first?.size == actual
        && children.first?.url?.path == project.path,
      "Incorrect allocated size, link handling or largest child")
    try check(slices.first { $0.id == .remainder }?.size == 900, "Incorrect unclassified space")
    try check(
      meter.usage.slices(used: actual - 1).count == 1, "Negative remainder")
    let pictures = root.child("Pictures")
    let library = pictures.child("Example.photoslibrary")
    try fm.createDirectory(at: library, withIntermediateDirectories: true)
    let photo = library.child("Sample")
    try Data(repeating: 1, count: 12288).write(to: photo)
    try meter.measure(pictures, group: .media, device: status.st_dev)
    let measured = meter.usage.entries[.media]?.first
    let diskSize = try Item(photo).allocated
    try check(
      measured?.size == diskSize && measured?.children.first?.url?.path == library.path
        && measured?.children.first?.children.isEmpty == true
        && measured?.children.first?.canExplore == false,
      "Media should expose only the library aggregate")
    let mapped = try DiskMeter.folder(root, home: root, excluding: [omitted.path])
    try check(
      mapped.entry.size == actual + diskSize && mapped.omitted == 1
        && mapped.entry.children.count == 2 && mapped.entry.children.allSatisfy(\.canExplore),
      "Folder map counted a hard link twice, followed a loop or included an excluded location")
    let wide = project.child("Many files")
    try fm.createDirectory(at: wide, withIntermediateDirectories: true)
    for i in 0..<110 {
      try Data(repeating: 1, count: 8704).write(to: wide.child("File-\(i)"))
    }
    let nested = try DiskMeter.folder(project, home: root, excluding: [])
    let first = nested.entry.children.first
    try check(
      first?.url?.path == wide.path && first?.canExplore == true,
      "Map lost nested folder")
    let level = try DiskMeter.folder(wide, home: root, excluding: [])
    try check(
      level.entry.children.count == 110 && level.entry.size == first?.size
        && level.entry.children.allSatisfy { !$0.canExplore && $0.url != nil }
        && level.entry.children.reduce(0) { $0 + $1.size } == level.entry.size,
      "Folder map truncated direct children or allocated bytes")
    let plist = [
      "Containers": [
        [
          "Volumes": [
            ["DeviceIdentifier": "disk2s1", "Roles": ["System"], "CapacityInUse": 300],
            ["DeviceIdentifier": "disk2s2", "Roles": ["Data"], "CapacityInUse": 1000],
          ]
        ],
        [
          "Volumes": [
            ["DeviceIdentifier": "disk1s1", "Roles": ["System"], "CapacityInUse": 9000]
          ]
        ],
      ]
    ]
    let report = try PropertyListSerialization.data(
      fromPropertyList: plist, format: .binary, options: 0)
    let volumes = DiskMeter.accounting(from: report, device: "disk2s2").volumes
    try check(
      volumes.count == 1 && volumes[0].size == 300,
      "APFS volumes must belong to the home disk and exclude user data")
    let custom = root.child("NewHome")
    let locations = [
      ".brand-new-tool", ".Trash", "Library/Containers/test.bundle",
      "Library/Group Containers/custom", "Library/NotOnAList", "Applications/Extra",
      "Library/CloudStorage/excluded",
    ]
    for name in locations {
      let url = custom.child(name)
      try fm.createDirectory(at: url, withIntermediateDirectories: true)
      try Data(repeating: 1, count: 46000).write(to: url.child("Example"))
    }
    var dynamic = DiskMeter()
    let roots = dynamic.homeRoots(custom, device: status.st_dev)
    for location in roots {
      try dynamic.measure(
        location.url, group: location.group, device: status.st_dev, label: location.label,
        extra: location.extra)
    }
    let block = try Item(custom.child(".Trash/Example")).allocated
    try check(
      dynamic.usage.measured == 6 * block && dynamic.usage.entries[.trash]?.first?.size == block
        && dynamic.usage.entries[.containers]?.count == 2
        && dynamic.usage.entries[.support]?.count == 2
        && dynamic.usage.additional["Hidden home items"] == block
        && dynamic.usage.entries[.apps]?.first?.size == block,
      "Dynamic roots overlapped, skipped a local item or entered a cloud provider")
    var denied = DiskUsage()
    denied.failed("Containers", EPERM)
    denied.failed("Containers", EACCES)
    denied.failed("Deleted", ENOENT)
    try check(
      denied.blocked["Containers"] == 2 && denied.measured == 0 && denied.errors == 0,
      "Access errors must not invent usage")
    let apfs = [
      "Containers": [
        [
          "CapacityCeiling": 2000, "CapacityFree": 300,
          "Volumes": [
            ["DeviceIdentifier": "disk9s1", "Roles": ["System"], "CapacityInUse": 500],
            ["DeviceIdentifier": "disk9s2", "Roles": ["Data"], "CapacityInUse": 1000],
            ["DeviceIdentifier": "disk9s3", "Roles": [], "CapacityInUse": 150],
          ],
        ]
      ]
    ]
    let container = try PropertyListSerialization.data(
      fromPropertyList: apfs, format: .binary, options: 0)
    let totals = DiskMeter.accounting(from: container, device: "disk9s2")
    try check(
      totals.dataBytes == 1000 && totals.volumes.reduce(0) { $0 + $1.size } == 700
        && totals.volumes.contains { $0.name == "APFS container overhead" && $0.size == 50 },
      "Container overhead or extra volume counted incorrectly")
    print("PASS dynamic home, hidden app data, Bin, containers, errors and APFS overhead")
    print(
      "PASS storage allocation, child folders, hard links, symlinks, exclusions and APFS accounting"
    )
  }

  // Test only a fresh private copy. Do not consider any real application data.
  static func checkCopiedApp(_ root: URL, installedAt source: URL) throws {
    try check(source.pathExtension == "app" && !source.within(root), "Choose a signed application")
    try AppArchive.assess(source)
    let original = try Stamp(source, directory: true)
    let apps = root.child("Applications")
    let library = root.child("Library")
    let copy = apps.child(source.name)
    let db = try Journal(root.child("State"))
    for dir in [apps, library] { try fm.createDirectory(at: dir, withIntermediateDirectories: true) }
    try fm.copyItem(at: source, to: copy)
    try check(try Stamp(copy, directory: true).key != original.key, "Expected a separate app copy")
    guard let app = try AppInventory.discover(in: [apps], library: library).first,
          try Stamp(app.id, directory: true) == Stamp(copy, directory: true), AppRemoval.validID(app.bundle) else {
      throw Problem("Expected only the copied fixture app.")
    }
    let preferences = library.child("Preferences/" + app.bundle + ".plist")
    try fm.createDirectory(at: preferences.parent, withIntermediateDirectories: true)
    try Data("Fixture settings".utf8).write(to: preferences)
    let parts = try AppRemoval.review(app, library: library)
    try check(parts.count == 2 && parts.allSatisfy { $0.id.path == app.id.path || $0.id.path == preferences.path },
              "Unexpected location in fixture review")
    try AppRemoval.authorize(app, parts: parts, folders: [apps], library: library)
    let batch = UUID()
    for part in parts {
      try TrashRecord.move(part, title: app.name, bundle: app.bundle, batch: batch, db: db)
    }
    try check(!copy.exists && !preferences.exists, "Copied app was not moved")
    for item in try db.load(TrashRecord.self) { try item.restore(db) }
    try AppArchive.assess(copy)
    try AppArchive.assess(source)
    try check(try Stamp(source,directory:true) == original && Data(contentsOf: preferences) == Data("Fixture settings".utf8),
              "Original app changed or test settings lost")
    print("PASS signed third-party app copy and isolated preferences restored from Trash. Installed bundle intact.")
  }

  static func checkRemoval(_ root: URL) throws {
    let library = root.child("Library")
    let app = root.child("Applications/Film Lab.app")
    let bundle = "org.example.FilmLab"
    let support = library.child("Application Support/" + bundle)
    let nameOnly = library.child("Logs/Film Lab")
    let containers = library.child("Containers/" + bundle)
    let shared = library.child("Group Containers/" + bundle)
    let settings = library.child(
      "Preferences/ByHost/" + bundle + "." + UUID().uuidString + ".plist")
    let unrelated = library.child("Caches/" + bundle + "-other")
    let link = library.child("Caches/" + bundle)
    for dir in [app, support, nameOnly, containers, shared, settings.parent, unrelated] {
      try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    try fm.createSymbolicLink(at: link, withDestinationURL: unrelated)
    try Data("prefs".utf8).write(to: settings)
    try Data("project".utf8).write(to: support.child("Project"))
    let macOS = app.child("Contents/MacOS")
    try fm.createDirectory(at: macOS, withIntermediateDirectories: true)
    try fm.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: macOS.child("FilmLab"))
    let info = [
      "CFBundleExecutable": "FilmLab", "CFBundleIdentifier": bundle, "CFBundlePackageType": "APPL",
    ]
    try PropertyListEncoder().encode(info).write(to: app.child("Contents/Info.plist"))
    let sign = Process()
    sign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
    sign.arguments = ["--force", "--sign", "-", app.path]
    try sign.run()
    sign.waitUntilExit()
    try check(sign.terminationStatus == 0, "signing test app")
    let installed = Installed(id: app, bundle: bundle, support: [], used: nil)
    let parts = try AppRemoval.review(installed, library: library)
    try AppRemoval.authorize(installed, parts: parts, folders: [app.parent], library: library)
    try check(
      Set(parts.map(\.id.path)) == Set([app, support, nameOnly, containers, settings].map(\.path))
        && parts.filter(\.byName).map(\.id.path) == [nameOnly.path]
        && !AppRemoval.validID("..") && !AppRemoval.validID("Com.Apple.Mail"),
      "unsafe app-data review")
    let db = try Journal(root.child("Journal"))
    let batch = UUID()
    for part in parts where !part.byName {
      try TrashRecord.move(part, title: "Film Lab", bundle: bundle, batch: batch, db: db)
    }
    let records = try db.load(TrashRecord.self)
    try check(
      records.count == 4 && !app.exists && !support.exists && link.exists && shared.exists
        && nameOnly.exists && unrelated.exists && !settings.exists, "Trash scope")
    let fixture = records.first { $0.original.path == settings.path }!
    try Data("conflict".utf8).write(to: settings)
    var blocked = false
    do { try fixture.restore(db) } catch { blocked = true }
    try check(blocked, "restore replaced a new item")
    try fm.removeItem(at: settings)
    for record in records { try record.restore(db) }
    try check(
      try Data(contentsOf: support.child("Project")) == Data("project".utf8)
        && Data(contentsOf: settings) == Data("prefs".utf8) && app.exists
        && db.load(TrashRecord.self).allSatisfy { $0.restored != nil }, "app restore failed")
    let old = try RemovalPart(settings, "Settings", directory: false, size: 5)
    try Data("edited".utf8).write(to: settings)
    blocked = false
    do { try TrashRecord.move(old, title: "Changed", batch: batch, db: db) } catch {
      blocked = true
    }
    try check(blocked && settings.exists, "stale review removed changed data")
    try AppArchive.assess(app)
    print(
      "PASS app, preferences, support and container Trash + undo, name, shared, symlink, replacement and stale protections"
    )
  }

  @MainActor static func main() async throws {
    let suite = "local.floppy.checks." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    try check(DesktopMode(defaults: defaults) == .both, "Unexpected initial desktop mode")
    defaults.set(false, forKey: "showMenu")
    defaults.set(false, forKey: "dock")
    try check(DesktopMode(defaults: defaults) == .menu, "Lost both Floppy controls")
    for mode in DesktopMode.allCases {
      mode.save(to: defaults)
      try check(DesktopMode(defaults: defaults) == mode &&
        (defaults.bool(forKey: "dock") || defaults.bool(forKey: "showMenu")),
        "Desktop mode failed to persist")
    }
    print("PASS desktop mode migration, persistence and reachable controls")
    var cloud = CloudForm(
      provider: .s3, address: "https://example.invalid/bucket/", username: "demo",
      password: "generated", token: "temporary")
    cloud.selected = "file.floppyshare"
    try check(try cloud.store().address.path == "/bucket/file.floppyshare", "Selected cloud file")
    cloud.address = "reports.s3.eu-west-2.amazonaws.com/team/"
    cloud.addressChanged()
    try check(
      cloud.username.isEmpty && cloud.password.isEmpty && cloud.token.isEmpty,
      "Cloud credentials remained in form")
    try check(
      try cloud.region == "eu-west-2" && cloud.store().address.scheme == "https"
        && cloud.selected.isEmpty, "S3 region inference")
    var google = CloudForm(provider: .google, address: "gs://bucket/reports/file")
    try check(
      try google.store().address.absoluteString
        == "https://storage.googleapis.com/bucket/reports/file", "Storage URI")
    google.address = "http://storage.googleapis.com/bucket"
    do {
      _ = try google.store()
      throw Problem("Invalid URL accepted")
    } catch let e as Problem where e.localizedDescription.contains("HTTPS") {}
    print("PASS Google bucket shortcut, HTTPS enforcement and S3 region inference")
    for receiving in [false, true] {
      for resumable in [false, true] {
        let view = NSHostingView(
          rootView: SharePanel(cloud: true, resumable: resumable, receiving: receiving))
        let size = view.fittingSize
        try check(
          size.width == 525 && size.height > 260 && size.height < 690,
          "Unexpected cloud panel size \(size)")
        print("PASS cloud panel layout \(size), file selection and credential reset")
      }
    }
    let root = fm.temporaryDirectory.child("Floppy-Flow-\(UUID())")
    let source = root.child("From")
    let dest = root.child("To")
    let nested = source.child("nested")
    try fm.createDirectory(at: nested, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    try fm.createDirectory(at: dest, withIntermediateDirectories: false)
    try checkDiskUsage(root.child("DiskUsage"))
    try await checkDiscovery(root.child("Discovery"))
    try await checkDownloads(root.child("Smart"))
    try checkRemoval(root.child("Removal"))
    if let source = ProcessInfo.processInfo.environment["FLOPPY_APP_FIXTURE"] {
      try checkCopiedApp(root.child("Third party"), installedAt: URL(fileURLWithPath: source))
    }
    let cancelRoot = root.child("Cancel")
    try fm.createDirectory(at: cancelRoot, withIntermediateDirectories: false)
    for i in 0..<300 { try Data().write(to: cancelRoot.child("row-\(i)")) }
    let cancellation = Task.detached { () throws -> Double in
      var began = Date()
      do {
        _ = try Scan.run([cancelRoot]) { _ in
          began = Date()
          withUnsafeCurrentTask { $0?.cancel() }
        }
        throw Problem("Scan ignored cancellation")
      } catch is CancellationError { return Date().timeIntervalSince(began) }
    }
    let latency = try await cancellation.value
    try check(latency < 1, "Cancellation too slow")
    print("PASS scan engine cancellation after first batch in \(latency*1000) ms")
    let contents = Data("A complete workflow".utf8)
    try contents.write(to: nested.child("Test.txt"))
    try contents.write(to: source.child("Duplicate.txt"))
    let model = Model(state: root.child("State"))
    func finish() async throws {
      await model.work?.value
      if let error = model.alert { throw Problem(error) }
    }
    model.startScan(source)
    try await finish()
    try check(model.scan.files.count == 2, "Scan failed")
    model.findDuplicates()
    try await finish()
    try check(model.duplicates.count == 2, "Duplicates failed")
    model.review(model.scan.files)
    try check(model.panel == .connect, "Missing destination flow")
    let d = try Location(dest)
    try model.add(d)
    try check(model.panel == .review, "Plan not preserved")
    model.transfer(d)
    try await finish()
    try check(model.pending.isEmpty && model.receipts.count == 2, "Receipt count")
    try check(try Data(contentsOf: dest.child("nested/Test.txt")) == contents, "Copy result")
    let next = Model(state: root.child("State"))
    try check(next.drives.count == 1 && next.receipts.count == 2, "Persistent state")
    let job = try FolderJob(root: source, pin: true)
    model.schedule(job)
    try await finish()
    try check(model.receipts.filter { $0.kind == "Offline" }.isEmpty, "Copied unstable file")
    model.pollJobs()
    try await finish()
    let pinned = model.receipts.filter { $0.kind == "Offline" }
    try check(pinned.count == 2, "Nested pin")
    let saved = pinned[1]
    let snapshot = try RemovalPart(saved.target, "Offline copy", directory: false, size: saved.after.size)
    let db = model.journal!
    try TrashRecord.move(snapshot, title: saved.target.name, batch: UUID(), db: db, offlineCopy: saved)
    try model.reload()
    try check(model.latestTrashBatch.count == 1 && !model.receipts.contains { $0.id == saved.id },
              "Missing undo history for offline removal")
    try model.latestTrashBatch[0].restore(db)
    try model.reload()
    try check(model.latestTrashBatch.isEmpty && model.receipts.contains {
      $0.id == saved.id && $0.after.matches(saved.target)
    }, "Offline receipt lost on restore")
    print("PASS offline Trash history and pin restoration")
    let changed = pinned[0]
    try Data("edited offline".utf8).write(to: changed.target)
    try Data("source changed".utf8).write(to: changed.source)
    try contents.write(to: source.child("future.txt"))
    model.pollJobs()
    try await finish()
    model.pollJobs()
    try await finish()
    try check(
      try Data(contentsOf: changed.target) == Data("edited offline".utf8), "Local edit overwritten")
    try check(
      model.receipts.filter { $0.kind == "Offline" }.count == 3, "Future children not pinned")
    model.updateJob(job, remove: true)
    let rule = try FolderJob(
      root: source, pin: false, ext: "txt", keyword: "future", folder: "Approved", automatic: true)
    model.schedule(rule)
    try await finish()
    try check(source.child("future.txt").exists, "Rule fired early")
    model.pollJobs()
    try await finish()
    try check(source.child("Approved/future.txt").exists, "Stable rule did not fire")
    try contents.write(to: changed.source)
    model.startScan(source)
    try await finish()
    model.scan.files.removeAll { $0.name == "future.txt" }
    let receiptCount = model.receipts.count
    print("PASS pin stability, future child, preserved offline edit and scheduled move")
    let vaultLocation = root.child("Private")
    let kit = Kit()
    let vault = try Vault.create(vaultLocation, kit: kit)
    let privateDrive = try Location(vaultLocation, vault: true)
    model.session = vault
    model.unlocked = privateDrive.id
    try model.add(privateDrive)
    model.review(model.scan.files)
    model.transfer(privateDrive)
    try await finish()
    try check(model.entries.count == 2 && model.receipts.count == receiptCount, "Private import")
    let stream = try FinderStream(vault, model.entries[0])
    model.stream = stream
    _ = try await Task.detached { try stream.start(mount: false) }.value
    _ = try vault.read(model.entries[0], offset: 0, count: 1)
    try check(vault.cachedBytes > 0, "Preview skipped cache")
    model.lock()
    try check(vault.cachedBytes == 0, "Lock did not clear the preview cache")
    try check(model.stream == nil && !model.mounted, "Lock did not clear the Finder session")
    try check(model.entries.isEmpty && model.session == nil, "Lock")
    let reopened = try Vault(vaultLocation, kit: kit)
    let export = root.child("Export")
    try fm.createDirectory(at: export, withIntermediateDirectories: false)
    _ = try reopened.exportBatch(reopened.entries, to: export)
    try check(try Data(contentsOf: export.child("nested/Test.txt")) == contents, "Export result")
    let wav = root.child("sample.wav")
    let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
    do {
      let file = try AVAudioFile(forWriting: wav, settings: format.settings)
      let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44100)!
      buffer.frameLength = 44100
      for i in 0..<44100 { buffer.floatChannelData![0][i] = Float(i % 50) / 100 }
      for _ in 0..<18 { try file.write(from: buffer) }
    }
    let audio = try reopened.store(wav, path: wav.name, stamp: Stamp(wav))
    let loader = MediaReader(reopened, audio, .wav)
    let asset = loader.asset()
    alarm(35)
    let duration = try await asset.load(.duration)
    try check(abs(duration.seconds - 18) < 0.1, "Unexpected authenticated media duration")
    let tracks = try await asset.loadTracks(withMediaType: .audio)
    try check(!tracks.isEmpty, "No encrypted media tracks")
    alarm(0)
    loader.invalidate()
    print("PASS AVFoundation reading encrypted 18-second WAV metadata")
    print(
      "PASS app model scan → compare → connect → review → verify → relaunch → vault → lock → recover"
    )
  }
}
