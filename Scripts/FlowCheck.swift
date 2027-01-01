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
      "Document review failed. PDF \(invoice.folder), image \(photo.folder), scan \(scannedPhoto.folder). "
        + "Image title changed \(photo.title != photo.original), PDF title changed \(invoice.title != invoice.original). "
        + "Inputs retained \(receipt.exists && scan.exists), receipts \(model.receipts.count).")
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
    try check(FloppyAppearance.load(from: prefs) == .system, "New installations should follow macOS")
    try check(Page.primary == [.overview, .clean, .organize, .cloudDrive, .activity]
              && Page.spaceMap.sidebarPage(pinMap: false) == .clean
              && Page.shared.sidebarPage(pinMap: false) == .organize
              && Page.deleted.sidebarPage(pinMap: false) == .activity, "Incorrect workspace navigation")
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

  @MainActor static func checkSavedScans(_ root: URL) async throws {
    let folder = root.child("Scan"), state = root.child("State")
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    let canonical = folder.resolvingSymlinksInPath()
    for i in 0..<512 {
      try Data("private content not to cache".utf8).write(to: canonical.child("File-\(i).txt"))
    }
    func fresh() -> Model {
      let model = Model(state: state)
      model.keepSnapshots = true
      return model
    }
    let model = fresh()
    model.startScan(canonical)
    await model.work?.value
    let files = model.scan.files
    try check(files.count == 512, "Snapshot fixture incomplete")
    model.duplicates = [files[0].url: 1, files[1].url: 1]
    model.compared = true
    model.saveMatches()
    var disk = DiskUsage()
    disk.entries[.home] = [DiskEntry(name: "Test", url: canonical, size: 1000, isDirectory: true)]
    disk.finished = Date()
    model.saveSnapshot(.disk) { disk }
    model.saveSnapshot(.apps) { [Installed(id: canonical.child("Demo.app"), size: 123, bundle: "demo", support: [], used: nil)] }
    model.snapshots.flush()
    let cache = state.child("ScanSnapshots")
    let file = cache.child("files-v1.json")
    try check(try Data(contentsOf: file).range(of: Data("private content not to cache".utf8)) == nil,
              "Snapshot saved file contents")
    let mode = try fm.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
    try check(mode == 0o600, "Invalid snapshot permissions")
    try Data("replaced".utf8).write(to: files[0].url, options: .atomic)
    let next = fresh()
    await next.restoreScans(launch: false).value
    try check(next.scan.files.count == files.count && next.scan.files.first?.stamp == files[0].stamp
              && next.savedFileDate != nil && !next.folderLoading && next.work == nil && next.diskTask == nil
              && next.diskUsage.measured == 1000 && next.apps.first?.size == 123 && next.compared
              && next.duplicates == model.duplicates && next.scan.files[0].matches("file-"),
              "Relaunch did not restore inventory, search, duplicate groups, disk and app sizes")
    try check(!next.scan.files[0].stamp.matches(files[0].url), "Old file accepted after replacement")
    model.personalScan = true
    model.saveInventory()
    model.saveMatches()
    model.snapshots.flush()
    let store = model.snapshots
    let earlier: ScanSnapshots.Record<ScanSnapshots.Inventory>? = store.read(store.inventoryKind(for: .last), home: model.home, excluded: model.storageExclusions)
    let latest: ScanSnapshots.Record<ScanSnapshots.Inventory>? = store.read(store.inventoryKind(for: nil), home: model.home, excluded: model.storageExclusions)
    let matches: ScanSnapshots.Record<ScanSnapshots.Matches>? = store.read(.personalMatches, home: model.home, excluded: model.storageExclusions)
    try check(earlier?.value.id == next.inventoryID && latest?.value.scope == .personal
      && matches?.value.id == latest?.value.id && earlier?.value.id != latest?.value.id,
      "Switching scopes overwrote the last folder or its duplicate groups")
    let restricted = fresh()
    restricted.scanOptions.excluded = [canonical.path]
    await restricted.restoreScans(launch: false).value
    try check(restricted.selectionRoot == nil && restricted.diskUsage.finished == nil, "Ignoring changed exclusions")
    let racing = fresh()
    let loading = racing.restoreScans(launch: false)
    racing.startScan(canonical)
    await loading.value
    await racing.work?.value
    racing.snapshots.flush()
    try check(racing.savedFileDate == nil && racing.scan.files.allSatisfy { $0.stamp.matches($0.url) },
              "A late snapshot replaced the fresh scan")
    try Data("incomplete".utf8).write(to: file)
    let damaged = fresh()
    await damaged.restoreScans(launch: false).value
    try check(damaged.selectionRoot == nil && damaged.apps.count == 1, "Corrupt snapshot affected unrelated results")
    damaged.clearSnapshots()
    damaged.snapshots.flush()
    try check(try fm.contentsOfDirectory(atPath: cache.path).isEmpty, "Saved metadata not cleared")
    print("PASS saved file, duplicate, disk and app inventories, private mode, restart, exclusions, stale files, corruption and clear")
  }

  @MainActor static func checkScanPresentation(_ home: URL) async throws {
    let folder = home.child("Documents")
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    for i in 0..<512 { try Data("fixture".utf8).write(to: folder.child("Note-\(i).txt")) }
    for subfolder in ["Caches", "DerivedData"] {
      let path = folder.child(subfolder)
      try fm.createDirectory(at: path, withIntermediateDirectories: true)
      try Data("fixture".utf8).write(to: path.child("Note.txt"))
    }
    let model = Model(state: home.child(".state"))
    model.startScan(folder)
    model.pause()
    try await Task.sleep(for: .milliseconds(180))
    try check(model.paused && model.folderLoading && model.scan.files.isEmpty, "Pause exposed a partial scan")
    var decisions = [String]()
    model.scanDecision = { decisions.append($0); return decisions.count == 2 }
    model.route = .page(.cloudDrive)
    try check(model.paused && model.folderLoading && model.backgroundScan && decisions == ["File scan"], "Background scan was lost")
    model.goBack()
    try check(!model.backgroundScan, "Returning to the scan should restore progress")
    model.route = .page(.activity)
    try check(decisions == ["File scan", "File scan"], "Missing abort prompt on navigation")
    await model.work?.value
    try check(!model.paused && !model.folderLoading && model.selectionRoot == nil && model.scan.files.isEmpty,
              "Cancelled scan did not release the workspace")
    try check(model.notice == "Scan cancelled" && model.folderIssue == nil && model.alert == nil,
              "Cancelling a scan should not report a failed transfer or an access problem")
    let revision = model.scanRevision
    model.startScan(folder)
    await model.work?.value
    await model.ideasTask?.value
    try check(model.scanRevision == revision + 2 && model.scan.files.count == 514,
              "Publish only the initial reset and the complete inventory")
    try check(model.scanReading.files == 514 && model.scanReading.fraction == 1 &&
              model.scanReading.bytes == 514 * 7, "Scan progress did not match completed inventory")
    let counts = Dictionary(grouping: model.scan.files, by: \.category).mapValues(\.count)
    try check(counts == ["Documents": 512, "Developer": 1, "Caches & logs": 1],
              "Extension caching changed path-specific classifications")
    try check(model.scan.files.allSatisfy { $0.stamp.matches($0.url) }, "Metadata changed during scan")
    print("PASS pause, cancel, complete scan, stable metadata and path-specific categories")
    let entry = DiskEntry(name: "Documents", url: folder, size: 514 * 4096, isDirectory: true)
    decisions = []
    model.route = .page(.spaceMap)
    model.measureMapFolder(entry, group: .home, folders: [])
    try check(model.spokenStatus.contains("Measuring Documents"), "Missing spoken Space Map status")
    model.route = .page(.activity)
    await model.mapTask?.value
    try check(decisions == ["Folder measurement"] && model.mapMeasurement?.finished == true &&
              model.mapMeasurement?.folders.last?.entry.children.count == 514, "Lost background folder measurement")
    model.route = .page(.spaceMap)
    model.measureMapFolder(entry, group: .home, folders: [])
    let scan = model.mapTask
    model.goBack()
    await scan?.value
    try check(decisions.count == 2 && model.mapTask == nil && model.mapMeasurement == nil,
              "Cancelled Space Map measurement published stale results")
    print("PASS Space Map status, background measurement and abort on Back")
  }

  @MainActor static func checkPersonalScan(_ home: URL) async throws {
    for name in PersonalFolders.names + ["Library", "Other"] {
      let folder = home.child(name)
      try fm.createDirectory(at: folder, withIntermediateDirectories: true)
      try Data("fixture".utf8).write(to: folder.child(name + ".pkg"))
    }
    let model = Model(state: home.child(".state"))
    model.scanOptions.excluded = [home.child("Documents").path]
    try model.journal?.save(Location(home.child("Movies"), sync: true))
    try model.reload()
    let roots = try PersonalFolders(home: home, excluded: model.storageExclusions)
    try check(Set(roots.skipped) == ["Documents", "Movies"], "Excluded and synced roots must stay out")
    model.startScan(home, personal: true)
    await model.work?.value
    await model.ideasTask?.value
    try check(model.notice == "Scan complete · 2 skipped" && !model.folderLoading,
              "Scan feedback must report access limits without a file counter")
    let expected = Set(["Downloads", "Desktop", "Music", "Pictures"])
    try check(model.personalScan && model.scan.files.count == 4
      && Set(model.scan.files.map(\.parentName)) == expected
      && model.ideas.reviewPlan?.items.count == 4, "Local scan included an unrelated path or lost a root")
    model.startScan(home, stay: true)
    await model.work?.value
    try check(model.personalScan && model.scan.files.count == 4, "Rescan expanded beyond the original folders")
    model.startScan(home.child("Downloads"))
    await model.work?.value
    try check(!model.personalScan && model.scan.files.count == 1, "Folder choice did not replace personal scope")
    let deps = home.child("Other/node_modules")
    try fm.createDirectory(at: deps, withIntermediateDirectories: true)
    try Data("fixture".utf8).write(to: deps.child("not-a-candidate.pkg"))
    let renamed = home.child("Other/Trip.png")
    try Data("tagged".utf8).write(to: renamed)
    try check(setxattr(renamed.path, "com.apple.metadata:kMDItemIsScreenCapture", "1", 1, 0, XATTR_NOFOLLOW) == 0,
      "Unable to tag a screen capture")
    model.startScan(home, mac: true)
    await model.work?.value
    await model.ideasTask?.value
    try check(model.macScan && !model.personalScan && model.scan.files.count == 6
      && model.ideas.review[.screenshots]?.count == 1
      && Set(model.scan.files.map(\.parentName)) == expected.union(["Other"]), "Mac review scope")
    model.startScan(home, stay: true)
    await model.work?.value
    try check(model.macScan && model.scan.files.count == 6, "Mac rescan lost its scope")
    let launch = Model(state: home.child(".state"))
    launch.scanOptions = model.scanOptions
    launch.scanOptions.compareLocal = true
    launch.scanOptions.minimumMB = 1
    launch.prepareStartupFolder(base: home, scope: .mac)
    await launch.folderTask?.value
    await launch.localComparison?.value
    try check(launch.macScan && launch.scan.files.count == 6 && launch.compared && launch.duplicates.isEmpty,
      "Launch scope or minimum comparison size ignored")
    launch.scanOptions.minimumMB = nil
    launch.compareLocalIfRequested()
    await launch.localComparison?.value
    try check(launch.duplicates.count == 5, "Expected local matches across visible folders")
    print("PASS broad home review, dependency pruning, renamed captures, launch scan and duplicate minimum")
    print("PASS personal folder scan, sync and custom exclusions, review and rescan scope")
  }

  static func checkCleanup(_ home: URL) throws {
    let folder = home.child("Downloads")
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    let names = ["Screenshot 2026-05-15 at 10.30.00.png", "Screen Recording 2026-05-15.mov",
                 "Screenshotting.png", "Installer.dmg", "secret.pem", "Notes.txt"]
    for (index, name) in names.enumerated() {
      try Data(repeating: UInt8(index), count: 1024).write(to: folder.child(name))
    }
    let files = try names.map { try Item(folder.child($0)) }
    let later = Date().addingTimeInterval(91 * 86400)
    let ideas = FileIdeas.compute(files, duplicates: [:], now: later)
    try check(ideas.review[.downloads]?.count == files.count && ideas.review[.installers]?.count == 1
      && ideas.review[.screenshots]?.count == 1 && ideas.review[.recordings]?.count == 1,
      "Wrong review totals")
    for group in [CleanupGroup.screenshots, .recordings, .downloads, .installers] {
      let results = FileResults.make(files, filter: group.rawValue, query: FileQuery(""),
        sort: [FileOrder.name.comparator], grouping: .none, matches: [:], now: later)
      try check(results.rows.count == ideas.review[group]?.count, "Category filter differs from review")
    }
    try check(!eligibleForTrash(files[4].url), "A key file was allowed")
    let copies = try ["original.txt", "copy.txt", "extra.txt"].map { name in
      let file = folder.child(name)
      try Data("same bytes".utf8).write(to: file)
      return try Item(file)
    }
    let all = files + copies
    let groups = try Scan.duplicates(all)
    let summary = FileIdeas.compute(all, duplicates: groups, now: later, root: folder)
    let candidates = summary.reviewPlan?.items ?? []
    try check(candidates.count == 7 && !candidates.contains { $0.name == "secret.pem" }
      && summary.reviewBytes == candidates.reduce(0) { $0 + $1.allocated }
      && summary.rankedGroups.first == .downloads, "Cleanup summary double counted files or included protected copies")
    var dated = copies
    for i in dated.indices { dated[i].stamp.modified += i * 60 }
    for preference in CopyPreference.allCases {
      let combined = try CleanupSelection.combined(root: folder, files: files + dated, matches: groups,
        now: later, groups: [.copies, .downloads, .installers, .screenshots], preference: preference)
      let expected = preference == .oldest ? dated[0].id : dated[2].id
      try check(combined.items.count == 7 && Set(combined.items.map(\.id)).count == 7 &&
        !combined.items.contains { $0.id == files[4].id || $0.id == expected } &&
        combined.keeper(dated[1].id)?.id == expected, "Combined review lost its keeper or counted an overlap")
    }
    let safeFolder = folder.child("Protected")
    try fm.createDirectory(at: safeFolder, withIntermediateDirectories: true)
    let inside = safeFolder.child("safe.txt")
    try Data("same bytes".utf8).write(to: inside)
    let protectedCopy = try Item(inside), scoped = all + [protectedCopy]
    let guarded = try CleanupSelection.combined(root: folder, files: scoped, matches: Scan.duplicates(scoped),
      now: later, groups: [.copies, .downloads], preference: .oldest, protected: safeFolder)
    try check(guarded.keeper(copies[0].id)?.id == inside && !guarded.items.contains(protectedCopy),
              "Protected copy entered a combined review")
    let justCopies = try CleanupSelection.combined(root: folder, files: all, matches: groups,
      now: later, groups: [.copies], preference: .newest)
    try check(try justCopies.parts(Set(justCopies.items.map(\.id)), knownSync: []).count == 2,
              "Combined review did not preserve exactly one match")
    print("PASS combined categories, unique selections, excluded keys and oldest/newest duplicate preferences")
    let selection = CleanupSelection(root: folder, items: copies + [files[5]], scan: all, matches: groups)
    let ids = Set(selection.items.map(\.id))
    guard let keep = selection.keeper(copies[0].id) else { throw Problem("Missing bulk keeper") }
    try check((try? selection.parts(ids, knownSync: [])) == nil,
              "Bulk Trash accepted every copy in a match group")
    let remaining = ids.subtracting([keep.id])
    try check(try selection.parts(remaining, knownSync: []).count == 3,
              "Mixed batch could not preserve its keeper")
    let filtered = CleanupSelection(root: folder, items: [copies[1]], scan: all, matches: groups)
    try check(filtered.keeper(copies[1].id)?.id != copies[1].id, "Hidden keeper ignored")
    try Data("changed".utf8).write(to: keep.id)
    try check((try? selection.parts(remaining, knownSync: [])) == nil && copies.allSatisfy { $0.url.exists },
              "Changed keeper was accepted")

    let bundle = "org.example.CleanupFixture"
    let policy = home.child("Policies").child(NSUserName()).child(bundle + ".plist")
    try fm.createDirectory(at: policy.parent, withIntermediateDirectories: true)
    try Data().write(to: policy)
    try check(!AppRemoval.unmanaged(bundle, policies: policy.parent.parent)
      && !AppRemoval.unmanaged("com.apple.Finder")
      && AppRemoval.unmanaged("org.example.Other", policies: policy.parent.parent),
      "Managed or protected app was eligible")
    let cache = home.child("Library/Caches/" + bundle)
    let backup = home.child("Library/Application Support/MobileSync/Backup")
    let project = home.child("Projects/Example")
    let dependencies = project.child("node_modules/demo")
    for dir in [cache, backup, dependencies] { try fm.createDirectory(at: dir, withIntermediateDirectories: true) }
    try Data("{}".utf8).write(to: project.child("package.json"))
    try Data("example".utf8).write(to: dependencies.child("index.js"))
    try Data("test cache".utf8).write(to: cache.child("test"))
    try Data("backup".utf8).write(to: backup.child("file"))
    let app = Installed(id: home.child("Apps/Example.app"), bundle: bundle, support: [], used: nil)
    let apps = try MaintenanceEntry.scan(.apps, home: home, apps: [app], files: [], excluded: [])
    guard apps.count == 1, let entry = apps.first else { throw Problem("No cache found") }
    let part = try entry.removal(home: home, excluded: [])
    let db = try Journal(home.child("State"))
    try TrashRecord.move(part, title: entry.title, batch: UUID(), db: db)
    guard let record = try db.load(TrashRecord.self).first else { throw Problem("Missing cache receipt") }
    try record.restore(db)
    try check(try Data(contentsOf: cache.child("test")) == Data("test cache".utf8), "Cache restore failed")
    let rescanned = try MaintenanceEntry.scan(.apps, home: home, apps: [app], files: [], excluded: [])
    try Data("next cache".utf8).write(to: cache.child("test"))
    try check(rescanned.count == 1 && (try? rescanned[0].removal(home: home, excluded: [])) == nil,
              "A nested file changed without invalidating the cache review")
    try fm.createSymbolicLink(at: cache.child("escape"), withDestinationURL: backup)
    let linked = try MaintenanceEntry.scan(.apps, home: home, apps: [app], files: [], excluded: [])
    try check(linked.allSatisfy { $0.snapshot == nil }, "Symlinked cache was removable")
    try check(try MaintenanceEntry.scan(.apps, home: home, apps: [app], files: [], excluded: [cache]).isEmpty,
              "Included a connected sync folder")
    let browser = Installed(id: home.child("Apps/Chrome.app"), bundle: "com.google.Chrome", support: [], used: nil)
    let chrome = home.child("Library/Caches/Google/Chrome")
    let profile = home.child("Library/Application Support/Google/Chrome")
    for dir in [chrome, profile] {
      try fm.createDirectory(at: dir, withIntermediateDirectories: true)
      try Data("example".utf8).write(to: dir.child("test"))
    }
    let browserRows = try MaintenanceEntry.scan(.apps, home: home, apps: [browser], files: [], excluded: [])
    let multiple = try MaintenanceEntry.scan(.apps, home: home, apps: [browser, browser], files: [], excluded: [])
    try check(try browserRows.count == 1 && multiple.isEmpty
      && browserRows[0].removal(home: home, excluded: []).id.path == chrome.path,
      "Browser cache match included profiles or an ambiguous installation")
    let report = try MaintenanceEntry.scan(.system, home: home, apps: [], files: [], excluded: [])
    try check(report.count == 1 && (try? report[0].removal(home: home, excluded: [])) == nil,
              "A backup appeared as a removable cache")
    let projectFiles = try Scan.run([project], inside: true).files
    let old = try MaintenanceEntry.scan(.tools, home: home, apps: [], files: projectFiles, excluded: [], now: later)
    let active = try MaintenanceEntry.scan(.tools, home: home, apps: [], files: projectFiles, excluded: [])
    try check(old.count == 1 && old[0].snapshot == nil && active.isEmpty, "Project age or protection failed")
    let modules = dependencies.parent, bin = modules.child(".bin")
    try fm.createDirectory(at: bin, withIntermediateDirectories: false)
    try fm.createSymbolicLink(atPath: bin.child("demo").path, withDestinationPath: "../demo/index.js")
    let lockfile = project.child("package-lock.json")
    let package = project.child("package.json")
    try Data(#"{"packageManager":"npm@11.0.0","dependencies":{"demo":"1"}}"#.utf8).write(to: package)
    let lock = Data(#"{"lockfileVersion":3,"packages":{"":{"dependencies":{"demo":"1"}},"node_modules/demo":{"version":"1.0.0"}}}"#.utf8)
    try lock.write(to: lockfile)
    try Data(#"{"name":"demo","version":"1.0.0"}"#.utf8).write(to: dependencies.child("package.json"))
    try Data("node_modules/\n".utf8).write(to: project.child(".gitignore"))
    func git(_ args: String...) throws {
      let p = Process()
      p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
      p.arguments = ["-C", project.path, "-c", "core.hooksPath=/dev/null", "-c", "user.name=Fixture",
                     "-c", "user.email=fixture@example.invalid"] + args
      p.environment = ["PATH": "/usr/bin:/bin", "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1"]
      try p.run()
      p.waitUntilExit()
      try check(p.terminationStatus == 0, "Create isolated worktree")
    }
    try git("init", "-q")
    try git("add", ".gitignore", "package.json", "package-lock.json")
    try git("commit", "-q", "-m", "fixture")
    func review() throws -> MaintenanceEntry {
      let rows = try MaintenanceEntry.scan(.tools, home: home, apps: [], files: projectFiles,
                                           excluded: [], now: later)
      guard let row = rows.first else { throw Problem("Missing project") }
      return row
    }
    let npm = try review()
    try check(npm.project != nil && !CacheReviewLevel.standard.allows(npm, now: later)
      && CacheReviewLevel.advanced.allows(npm, now: later), "npm review level · " + npm.note)
    try check((try? npm.removal(home: home, excluded: [], now: later) { ["node"] }) == nil
      && (try? npm.removal(home: home, excluded: [project], now: later) { [] }) == nil
      && (try? npm.removal(home: home, excluded: [], now: Date()) { [] }) == nil,
      "Active, excluded or recent project was removable")
    try Data("edited".utf8).write(to: project.child("README.md"))
    try check((try? npm.removal(home: home, excluded: [], now: later) { [] }) == nil, "Stale project review")
    let dirty = try review()
    let explained = try SystemFinding.explain(project, home: home, excluded: [], running: [])
    try check(dirty.project == nil && dirty.note.contains("Uncommitted") && explained.reason.contains("Uncommitted"),
              "Dirty worktree allowed")
    try fm.removeItem(at: project.child("README.md"))
    let approved = try review().removal(home: home, excluded: [], now: later) { [] }
    let receiptID = try TrashRecord.move(approved, title: npm.title, batch: UUID(), db: db)
    guard let receipt = try db.load(TrashRecord.self).first(where: { $0.id == receiptID }) else {
      throw Problem("Missing dependency receipt")
    }
    try check(try !modules.exists && package.exists && Data(contentsOf: lockfile) == lock, "Moved project files")
    try check(receipt.presentInTrash && receipt.measuredBytes == approved.size, "Trash status or size missing")
    try receipt.restore(db)
    try check(!receipt.presentInTrash, "Put Back left an available Trash item")
    try check(try Data(contentsOf: bin.child("demo")) == Data("example".utf8), "Dependency restore failed")
    guard let scheduled = try ScheduledProject(review()) else { throw Problem("Could not schedule project") }
    var schedule = CacheSchedule()
    schedule.activate([], frequency: .weekly, now: Date(), home: home, projects: [scheduled])
    try check(schedule.matchesHome(home) && !schedule.matchesHome(project)
      && schedule.due(at: later, free: 100, capacity: 200), "Home identity or standalone npm schedule")
    func runProject(_ running: Set<String>) -> UUID {
      let batch = UUID()
      _ = CacheSchedule.execute([], home: home, excluded: [], now: later, batch: batch, control: Control(),
                                db: db, projects: [scheduled], processes: { running })
      return batch
    }
    _ = runProject(["node"])
    try check(modules.exists, "Scheduled removal of an active project")
    let batch = runProject([])
    try check(try modules.exists && !db.load(TrashRecord.self).contains { $0.batch == batch },
              "A dry run moved project dependencies")
    try check(try scheduled.review(home: home, excluded: [], now: later).size > 0, "Project preview failed")
    try lock.write(to: lockfile, options: .atomic)
    _ = runProject([])
    try check(modules.exists && (try? scheduled.review(home: home, excluded: [], now: later)) == nil, "Replaced lockfile did not invalidate schedule")
    try Data("{}".utf8).write(to: package)
    try check(try review().project == nil, "Accepted inconsistent lockfile")
    try Data(#"{"dependencies":{"demo":"1"}}"#.utf8).write(to: package)
    let looseFile = modules.child("personal.txt")
    try Data("keep".utf8).write(to: looseFile)
    try check(try review().project == nil, "Accepted a loose file in node_modules")
    try fm.removeItem(at: looseFile)
    try fm.createSymbolicLink(at: bin.child("escape"), withDestinationURL: backup)
    try check(try review().project == nil, "Dependency tree allowed a link outside the project")
    print("PASS M7 clean and dirty worktrees, npm lockfile, active tool, exclusions, project changes, bin links, Trash and restoration")
    print("PASS cleanup categories, protected keys, duplicate keepers, cache review and restore, System Data and old projects")
  }

  static func checkHistoryPeriods() throws {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "America/Los_Angeles")!
    let anchor = cal.date(from: DateComponents(year: 2026, month: 3, day: 10, hour: 15))!
    var series = SpaceLog()
    for i in -29...0 where i != -3 {
      let afternoon = cal.date(byAdding: .day, value: i, to: anchor)!
      series.record(1_000_000_000, now: afternoon.addingTimeInterval(-3600))
      series.record(3_000_000_000, now: afternoon)
    }
    let week = SpaceWindow(series, days: 7, now: anchor, calendar: cal)
    let month = SpaceWindow(series, days: 30, now: anchor, calendar: cal)
    try check(week.daysRecorded == 6 && week.points.count == 12 && month.daysRecorded == 29 &&
      month.points.count == 29 && month.readings.count == 58 && week.points.first?.segment != week.points.last?.segment
      && week.domain.lowerBound > month.domain.lowerBound && month.domain.upperBound == week.domain.upperBound
      && week.domain.upperBound.timeIntervalSince(week.domain.lowerBound) == (7 * 24 - 1) * 3600,
      "Wrong period, gap handling or daylight-saving boundary")
    try check(month.points.allSatisfy { $0.low == 1_000_000_000 && $0.high == 3_000_000_000 && $0.last.free == $0.high },
      "Daily bands lost high, low or last reading")
    var sparse = SpaceLog()
    sparse.record(3, now: anchor)
    sparse.record(4, now: anchor.addingTimeInterval(3660))
    let short = SpaceWindow(sparse, days: 7, now: anchor, calendar: cal)
    let long = SpaceWindow(sparse, days: 30, now: anchor, calendar: cal)
    try check(short.points.count == 1 && long.points.count == 1 && long.domain.lowerBound < short.domain.lowerBound
        && long.nearest(long.domain.lowerBound) == 0 && short.high == 3
        && SpaceWindow(SpaceLog(), days: 30).nearest(nil) == nil, "Sparse graph stretched, future sample or unsafe selection")
    print("PASS fixed 7- and 30-day windows, hourly observations, daily ranges, missing days, sparse data and DST")
  }

  @MainActor static func checkMaintenance(_ root: URL) async throws {
    let now = Date(), day: TimeInterval = 86400
    try checkHistoryPeriods()
    var log = SpaceLog()
    for i in 0...32 { log.record(Int64(1000 + i), now: now.addingTimeInterval(Double(i - 32) * day)) }
    log.record(2000, now: now)
    try check(log.points.count == 31 && log.points.last?.free == 2000, "History retention or coalescing")
    let monitor = SpaceMonitor(defaults: nil)
    monitor.alerts = true
    monitor.update(free: 10, capacity: 100)
    try check(monitor.shouldDisplay, "Low space alert missing")
    monitor.hide()
    monitor.update(free: 5, capacity: 100)
    try check(!monitor.shouldDisplay, "Repeated low space alert after dismissal")
    monitor.update(free: 30_000_000_000, capacity: 50_000_000_000)
    monitor.update(free: 15_000_000_000, capacity: 50_000_000_000)
    try check(monitor.shouldDisplay, "Alert did not rearm")
    monitor.recording = false
    try check(monitor.history.points.isEmpty, "Space history retained after disabling")
    let domain = "local.floppy.monitor.\(UUID())"
    let settings = UserDefaults(suiteName: domain)!
    defer { settings.removePersistentDomain(forName: domain) }
    let weekly = SpaceMonitor(defaults: settings)
    weekly.remind(inDays: 7, now: now)
    for i in 0...70 {
      weekly.update(free: Int64(i), capacity: 100, now: now.addingTimeInterval(Double(i * 60)))
    }
    let relaunched = SpaceMonitor(defaults: settings)
    try check(relaunched.history.hour.count == 60 && relaunched.history.hour.first?.free == 11
      && !relaunched.due && relaunched.weekly, "Last hour history or reminder lost")
    let due = relaunched.reminderDate!
    relaunched.update(free: 80, capacity: 100, now: due)
    try check(relaunched.due && relaunched.shouldDisplay && relaunched.history.hour.count == 1,
              "Reminder not due after sleep")
    relaunched.remind(inDays: 1, now: due)
    relaunched.update(free: 80, capacity: 100, now: due.addingTimeInterval(3600))
    try check(!relaunched.shouldDisplay, "Snooze failed")
    relaunched.recording = false
    relaunched.reset()
    try check(relaunched.history.hour.isEmpty && !SpaceMonitor(defaults: settings).weekly,
              "Reset retained minute readings or weekly reminder")
    var plan = CacheSchedule()
    let nextDay = now.addingTimeInterval(day)
    let later = now.addingTimeInterval(day * 8)
    try check(!plan.due(at: later, free: 10, capacity: 100), "Opted in without permission")
    plan.activate([.npm], frequency: .low, now: now)
    try check(!plan.due(at: now, free: 10, capacity: 100)
      && !plan.due(at: nextDay, free: 20_000_000_000, capacity: 100_000_000_000)
      && !plan.due(at: nextDay, free: 0, capacity: 0)
      && plan.due(at: nextDay, free: 10, capacity: 100), "Daily cleanup threshold")
    plan.activate([.npm], frequency: .weekly, now: now)
    try check(!plan.due(at: nextDay, free: 1, capacity: 100)
      && plan.due(at: later, free: 1, capacity: 100), "Weekly cleanup interval")
    plan.reserve(at: later)
    try check(!plan.due(at: later, free: 1, capacity: 100) && !plan.due(at: now, free: 1, capacity: 100),
              "Repeated a reserved run after wake or clock change")
    let state = root.child("State")
    let db = try Journal(state)
    try db.save(plan)
    let cache = root.child(CacheTool.npm.rawValue)
    try fm.createDirectory(at: cache, withIntermediateDirectories: true)
    let item = cache.child("cached-blob")
    try Data("cache test".utf8).write(to: item)
    for name in ["auth.P8", "example.ppk", "vault.kdbx", "id_dsa", "id_ecdsa"] {
      let protected = cache.child(name)
      try Data("fixture".utf8).write(to: protected)
      try check((try? CacheTool.npm.review(home: root, excluded: [], running: [], now: later)) == nil,
                "Protected file was eligible for scheduled removal")
      try fm.removeItem(at: protected)
    }
    let entry = try CacheTool.npm.review(home: root, excluded: [], running: [], now: later)
    try check(!CacheReviewLevel.standard.allows(entry, now: now)
      && CacheReviewLevel.standard.allows(entry, now: later)
      && !CacheReviewLevel.cautious.allows(entry, now: later)
      && CacheReviewLevel.advanced.allows(entry, now: now), "Review levels")
    func run(_ date: Date, _ exclusions: [URL], _ control: Control, _ processes: () -> Set<String>) {
      _ = CacheSchedule.execute(plan.tools, home: root, excluded: exclusions, now: date, batch: UUID(),
                                control: control, db: db, processes: processes)
    }
    run(now, [], Control()) { [] }
    run(later, [cache], Control()) { [] }
    run(later, [], Control()) { ["node"] }
    let cancel = Control()
    cancel.cancel()
    run(later, [], cancel) { [] }
    var passes = 0
    run(later, [], Control()) { passes += 1; return passes == 1 ? [] : ["npm"] }
    try check(try item.exists && db.load(TrashRecord.self).isEmpty, "Scheduled cache protection")
    run(later, [], Control()) { [] }
    try check(try item.exists && db.load(TrashRecord.self).isEmpty, "A scheduled preview moved an npm cache")
    let part = try entry.removal(home: root, excluded: [])
    try entry.finish(part, title: "npm", home: root, excluded: [], permanent: false,
                     batch: UUID(), db: db, control: Control())
    guard let receipt = try db.load(TrashRecord.self).first else { throw Problem("Missing cache receipt") }
    try check(!cache.exists, "Cache was not moved")
    try receipt.restore(db)
    try check(try Data(contentsOf: item) == Data("cache test".utf8), "Cache restore")
    let second = root.child(CacheTool.pip.rawValue)
    try fm.createDirectory(at: second, withIntermediateDirectories: true)
    try Data("cache two".utf8).write(to: second.child("data"))
    let partial = Control(), batchID = UUID()
    let fresh = try CacheTool.npm.review(home: root, excluded: [], running: [], now: later)
    try fresh.finish(fresh.removal(home: root, excluded: []), title: "npm", home: root,
                     excluded: [], permanent: false, batch: batchID, db: db, control: partial)
    partial.cancel()
    let message = CacheSchedule.execute([.pip], home: root, excluded: [], now: later,
                                         batch: batchID, control: partial, db: db, processes: { [] })
    let moved = try db.load(TrashRecord.self).filter { $0.batch == batchID }
    try check(message.hasPrefix("Stopped") && moved.count == 1 && !cache.exists && second.exists,
              "Partial batch ignored cancellation or missed a receipt")
    try moved[0].restore(db)
    try check(try Data(contentsOf: item) == Data("cache test".utf8), "Partial batch restoration")
    let app = Installed(id: root.child("Example.app"), size: nil, bundle: "org.example.FloppyTest",
                        support: [], used: nil)
    try fm.createDirectory(at: app.id, withIntermediateDirectories: true)
    let directory = root.child("Library/Caches/" + app.bundle)
    try fm.createDirectory(at: directory, withIntermediateDirectories: true)
    let blob = directory.child("cached-asset")
    try Data("cache fixture".utf8).write(to: blob)
    let options = ScheduledAppCache.candidates(home: root, excluded: [], inventory: [app])
    try check(options.count == 1, "Missing app cache")
    var appPlan = CacheSchedule()
    appPlan.activate([], frequency: .weekly, now: now, home: root, appCaches: options)
    let decoded = try JSONDecoder().decode(CacheSchedule.self, from: JSONEncoder().encode(appPlan))
    try check(decoded.due(at: later, free: 1, capacity: 100) && decoded.appCaches == options,
              "Lost the approved app cache")
    func cleanApp(_ date: Date, _ inventory: [Installed], _ excluded: [URL], _ active: () -> Bool) -> UUID {
      let batch = UUID()
      _ = CacheSchedule.execute([], home: root, excluded: excluded, now: date, batch: batch,
        control: Control(), db: db, appCaches: options, inventory: inventory, appRunning: { _ in active() })
      return batch
    }
    _ = cleanApp(now, [app], []) { false }
    _ = cleanApp(later, [app, app], []) { false }
    _ = cleanApp(later, [], []) { false }
    _ = cleanApp(later, [app], [directory]) { false }
    _ = cleanApp(later, [app], []) { true }
    var runningChecks = 0
    _ = cleanApp(later, [app], []) { runningChecks += 1; return runningChecks > 1 }
    try check(runningChecks == 2 && blob.exists, "Moved an ineligible app cache")
    let cacheBatch = cleanApp(later, [app], []) { false }
    try check(try blob.exists && !db.load(TrashRecord.self).contains { $0.batch == cacheBatch },
              "A dry run changed the app cache")
    let (cacheEntry, cachePart) = try options[0].reviewed(home: root, excluded: [], now: later)
    try cacheEntry.finish(cachePart, title: "Fixture", home: root, excluded: [], permanent: false,
                          batch: cacheBatch, db: db, control: Control())
    guard let record = try db.load(TrashRecord.self).first(where: { $0.batch == cacheBatch }) else {
      throw Problem("No receipt for approved app cache")
    }
    try check(!blob.exists, "Approved idle cache wasn't moved")
    try record.restore(db)
    try Data("update".utf8).write(to: app.id.child("updated"))
    _ = cleanApp(later, [app], []) { false }
    try check(try Data(contentsOf: blob) == Data("cache fixture".utf8), "Changed app retained authorization")
    let sample = try CacheTool.pip.review(home: root, excluded: [], running: [], now: later)
    let checked = try sample.removal(home: root, excluded: [])
    let changed = second.child("data")
    try Data("modified after review".utf8).write(to: changed)
    try check((try? sample.finish(checked, title: "pip", home: root, excluded: [], permanent: true,
      batch: UUID(), db: db, control: Control())) == nil && changed.exists,
      "Permanent cleanup accepted changed content")
    let deletionBatch = UUID()
    let deletion = try CacheTool.pip.review(home: root, excluded: [], running: [], now: later)
    try deletion.finish(deletion.removal(home: root, excluded: []), title: "pip", home: root,
                        excluded: [], permanent: true, batch: deletionBatch, db: db, control: Control())
    let removed = try db.load(CacheDeletion.self)
    try check(try !second.exists && removed.count == 1 && removed[0].batch == deletionBatch
      && !db.load(TrashRecord.self).contains(where: { $0.batch == deletionBatch })
      && item.exists && blob.exists, "Permanent manual cleanup scope or receipt")
    let weeks = CleanupWeek.summarize(try db.load(TrashRecord.self), releases: [], deletions: removed, now: Date())
    try check(weeks.count == 4 && weeks.last?.deletions == 1 && weeks.last?.restores == 3
      && weeks.last?.moves == 3 && weeks.last?.deletedBytes == removed[0].size, "Weekly activity counts")
    print("PASS opt-in permanent cleanup, stale tree rollback, scoped receipts and weekly totals")
    print("PASS scheduled closed-app cache review, late launch, duplicate copies, changed app and Put Back")
    let folder = root.child("Files"), excluded = folder.child("Excluded")
    try fm.createDirectory(at: excluded, withIntermediateDirectories: true)
    for url in [folder.child("One.txt"), folder.child("Two.txt"), excluded.child("Three.txt")] {
      try Data("duplicate".utf8).write(to: url)
    }
    let prefs = ScanOptions(compareLocal: true, excluded: [excluded.path])
    try db.save(prefs)
    let model = Model(state: state)
    try check(model.cacheSchedule.enabled && model.cacheSchedule.records.count == 1, "Schedule lost after restart")
    model.disableSchedule()
    try check(!Model(state: state).cacheSchedule.enabled, "Stopping schedule did not persist")
    model.startScan(folder)
    await model.work?.value
    await model.localComparison?.value
    try check(model.scan.files.count == 2 && model.duplicates.count == 2 && model.comparedLocalOnly
              && model.storageExclusions.contains(excluded.path), "Excluded folder or automatic local comparison")
    try check(try Scan.run([excluded], excludedFolders: prefs.excluded).files.isEmpty,
              "A direct root bypassed exclusions")
    let aliases = ScanExclusions(["/private/var/example/Private"])
    try check(aliases.covers("/var/EXAMPLE/PRIVATE/file") && !aliases.covers("/var/example/private2"),
              "Exclusions missed an alternate path or matched an unrelated folder")
    try check(try Scan.run([folder], excludedFolders: [excluded.path.uppercased()]).files.count == 2,
              "Case variant bypassed a nested exclusion")
    print("PASS history and alert controls, timed cleanup, cancellation, tool launch, restore, exclusions and local comparison")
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
    let resetParts = try AppRemoval.review(installed, library: library).filter { $0.id.path == settings.path }
    try AppCare.validate(installed, parts: resetParts, folders: [app.parent], library: library, excluded: [], reset: true)
    let resetDB = try Journal(root.child("ResetJournal"))
    let resetID = try TrashRecord.move(resetParts[0], title: installed.name, bundle: bundle, batch: UUID(), db: resetDB)
    try check(!settings.exists && app.exists && support.exists && shared.exists, "Reset escaped its scope")
    guard let resetReceipt = try resetDB.entry(TrashRecord.self, id: resetID) else { throw Problem("No reset receipt") }
    try resetReceipt.restore(resetDB)
    try check(try Data(contentsOf: settings) == Data("prefs".utf8), "Reset could not be undone")
    print("PASS M7 signed test app reset and Put Back with bundle, work and shared state retained")
    let agent = library.child("LaunchAgents/" + bundle + ".plist")
    try fm.createDirectory(at: agent.parent, withIntermediateDirectories: true)
    let wrong = ["Label": bundle, "Program": "/usr/bin/true"]
    try PropertyListEncoder().encode(wrong).write(to: agent)
    try check(AppRemoval.agent(installed, library: library) == nil, "Matched an unrelated launch agent")
    let owned = ["Label": bundle, "Program": macOS.child("FilmLab").path]
    try PropertyListEncoder().encode(owned).write(to: agent)
    let parts = try AppRemoval.review(installed, library: library)
    try AppRemoval.authorize(installed, parts: parts, folders: [app.parent], library: library)
    try check(
      Set(parts.map(\.id.path)) == Set([app, support, nameOnly, containers, settings, agent].map(\.path))
        && parts.filter(\.byName).map(\.id.path) == [nameOnly.path]
        && !AppRemoval.validID("..") && !AppRemoval.validID("Com.Apple.Mail"),
      "unsafe app-data review")
    let db = try Journal(root.child("Journal"))
    let batch = UUID()
    try check(parts.filter(AppRemoval.initiallySelected).map(\.id) == [app], "App data preselected")
    // Simulate individual manual choices to exercise the underlying recovery API.
    for part in parts where part.isBundle || [support.path, containers.path, settings.path].contains(part.id.path) {
      try TrashRecord.move(part, title: "Film Lab", bundle: bundle, batch: batch, db: db)
    }
    let records = try db.load(TrashRecord.self)
    try check(
      records.count == 4 && !app.exists && !support.exists && link.exists && shared.exists
        && nameOnly.exists && agent.exists && unrelated.exists && !settings.exists, "Trash scope")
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

  @MainActor static func checkReviewRecovery(_ home: URL) async throws {
    let folder = home.child("Folder"), state = home.child("State")
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.child("sample.txt")
    let data = Data("My original file".utf8)
    try data.write(to: file)
    let first = Model(state: state)
    first.startScan(folder)
    await first.work?.value
    try check(first.scanChange == nil, "First scan must not infer a comparison")
    first.route = .page(.organize)
    first.query = "sample"
    first.selected = [file]
    first.route = .page(.shared)
    first.goBack()
    try check(first.route == .page(.organize) && first.query == "sample" && first.selected == [file],
              "Back lost the search or selection")
    let original = try Item(file)
    let plan = CleanupSelection(root: folder, items: [original], scan: [original], matches: [:])
    first.trashSelected(plan, checked: [file])
    while let work = first.work { await work.value }
    let next = Model(state: state)
    guard let db = next.journal, let moved = next.trashRecords.first else { throw Problem("No restart receipt") }
    defer { if moved.presentInTrash && !file.exists { try? moved.restore(db) } }
    try check(next.cleanupReceipt?.outcome == .completed && next.cleanupReceipt?.moved == 1
              && moved.presentInTrash && first.scanChange?.delta == -original.allocated,
              "Cleanup receipt or scan delta missing")
    try Data("Keep this".utf8).write(to: file, options: .withoutOverwriting)
    guard let alternate = moved.numberedTarget else { throw Problem("No numbered restore") }
    try Data("Also keep this".utf8).write(to: alternate, options: .withoutOverwriting)
    try check((try? moved.restore(db, numbered: alternate)) == nil && moved.presentInTrash,
              "Restore overwrote a collision")
    guard let target = moved.numberedTarget else { throw Problem("No next restore location") }
    try moved.restore(db, numbered: target)
    try check(try Data(contentsOf: target) == data && Data(contentsOf: file) == Data("Keep this".utf8)
              && Data(contentsOf: alternate) == Data("Also keep this".utf8)
              && Model(state: state).trashRecords.isEmpty, "Restored wrong content after relaunch")
    next.startScan(folder)
    await next.work?.value
    try check(next.scanChange?.delta ?? 0 > 0, "No growth recorded after restart")
    var options = next.scanOptions
    options.excluded.insert(folder.path)
    try check(try next.applyOptions(options) && next.scanChange == nil && db.load(ScanHistory.self).isEmpty,
              "Exclusion failed to invalidate prior scan totals")
    print("PASS Back, reviewed Trash, persistent summary, restart, occupied path, numbered restore and scan history")
  }

  @MainActor static func main() async throws {
    let suite = "local.floppy.checks." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(false, forKey: "needsScanWelcome")
    try check(Model.needsAccessSetup(defaults), "Legacy installs need one access review")
    defaults.set(true, forKey: "reviewedStartupAccess")
    try check(Model.needsAccessSetup(defaults), "Previous access setup should offer disk scanning once")
    Model.saveStartupAccess(defaults, measure: true, scan: true, scope: .mac)
    try check(!Model.needsAccessSetup(defaults) && defaults.bool(forKey: "autoScanFolder")
              && defaults.bool(forKey: "autoMeasureStorage")
              && defaults.string(forKey: "launchScope") == LaunchScan.mac.rawValue, "Mac scan did not persist")
    Model.saveStartupAccess(defaults, measure: false, scan: false, scope: .mac)
    try check(!Model.needsAccessSetup(defaults) && !defaults.bool(forKey: "autoScanFolder")
              && !defaults.bool(forKey: "autoMeasureStorage"), "Quiet launch did not persist")
    Model.saveStartupAccess(defaults, measure: true, scan: true, scope: .personal)
    try check(!Model.needsAccessSetup(defaults) && defaults.bool(forKey: "autoScanFolder")
              && defaults.bool(forKey: "autoMeasureStorage")
              && defaults.string(forKey: "launchScope") == LaunchScan.personal.rawValue, "Startup choices lost")
    print("PASS one-time access review, Mac scan, skip and explicit launch scopes")
    // Exercise the opt-in startup scanner with the existing synthetic home fixtures.
    UserDefaults.standard.register(defaults: ["autoScanFolder": true])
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
    guard let physical = realpath(fm.temporaryDirectory.path, nil) else { throw Problem("Temporary folder unavailable") }
    let root = URL(fileURLWithPath: String(cString: physical), isDirectory: true).child("Floppy-Flow-\(UUID())")
    free(physical)
    let source = root.child("From")
    let dest = root.child("To")
    let nested = source.child("nested")
    try fm.createDirectory(at: nested, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    try fm.createDirectory(at: dest, withIntermediateDirectories: false)
    try check(SystemReading.healthEstimate(full: 3900, design: 5000) == 78 &&
              SystemReading.healthEstimate(full: 100, design: 5000) == nil &&
              SystemReading.healthEstimate(full: 4000, design: nil) == nil, "Battery health estimate")
    let sampleReading = SystemReading.read()
    try check(sampleReading.gpu.map { (0...1).contains($0) } ?? true, "GPU reading outside range")
    try check(sampleReading.memoryFraction.map { (0...1).contains($0) } ?? true, "RAM reading outside range")
    print("PASS system readings and unsupported battery fallback")
    let previous = SystemReading(when: 1, ticks: [1, 1, 1, 1], wired: nil, received: 50, sent: 20, battery: nil, available: nil)
    let now = SystemReading(when: 3, ticks: [11, 16, 76, 1], wired: nil, received: 2050, sent: 10, battery: nil, available: nil)
    try check(now.cpu(since: previous) == 0.25 && now.rate(\.received, since: previous) == 1000
              && now.rate(\.sent, since: previous) == nil && now.cpu(since: now) == nil,
              "Incorrect CPU or network rates on counter resets")
    var history = LoadHistory()
    history.add(previous, since: nil)
    history.add(now, since: previous)
    try check(history.series(.cpu).count == 1 && history.series(.cpu).first?.fraction == 0.25 &&
              history.series(.gpu).isEmpty, "System chart fabricated an unsupported reading")
    history.add(SystemReading(when: 64, ticks: nil, wired: nil, received: nil, sent: nil, battery: nil, available: nil), since: nil)
    try check(history.series(.cpu).isEmpty && history.samples.count == 1, "System chart retained expired samples")
    let actual = SystemReading.read()
    try check(actual.ticks?.count == 4 && (actual.wired ?? 0) > 0 && (actual.available ?? -1) >= 0,
              "Missing Mac storage or memory reading")
    let monitorModel = Model(state: root.child("MonitorState"))
    for scheme in [ColorScheme.light, .dark] {
      let panel = NSHostingView(rootView: SpaceHistoryView(monitor: monitorModel.space, tab: 3)
        .environmentObject(monitorModel).environment(\.colorScheme, scheme))
      try check(panel.fittingSize.width == 555 && (360...540).contains(panel.fittingSize.height),
                "Live status panel overflow")
    }
    print("PASS host CPU, memory, disk, live status layout and network rates with counter reset")
    try M7Checks.run(root.child("SystemTools"))
    if CommandLine.arguments.contains("--m7") {
      try checkCleanup(root.child("Cleanup"))
      try await checkMaintenance(root.child("Maintenance"))
      try checkRemoval(root.child("Removal"))
      return
    }
    try checkDiskUsage(root.child("DiskUsage"))
    try await checkDiscovery(root.child("Discovery"))
    try await checkSavedScans(root.child("SnapshotTests"))
    try await checkScanPresentation(root.child("ScanPresentation"))
    try checkCleanup(root.child("Cleanup"))
    try await checkReviewRecovery(root.child("ReviewRecovery"))
    try await checkPersonalScan(root.child("Personal"))
    try await checkMaintenance(root.child("Maintenance"))
    try checkRemoval(root.child("Removal"))
    try await checkDownloads(root.child("Smart"))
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
