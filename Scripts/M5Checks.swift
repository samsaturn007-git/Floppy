import AppKit
import Core
import Foundation

@MainActor enum M5Checks {
  static func refuse(_ name: String, _ action: () throws -> Void) throws {
    do { try action() } catch { return }
    throw Problem("Accepted " + name)
  }

  // Exercise the actual Objective-C Services handler with an isolated profile,
  // private pasteboard, no visible window and no system-wide registration.
  static func services(_ home: URL) throws {
    let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
    try check(home.name.hasPrefix("Floppy-M5-") && home.parent.standardizedFileURL == fm.temporaryDirectory.standardizedFileURL
      && support?.path == home.child("Library/Application Support").path && NSHomeDirectory() == home.path,
      "Service test needs an isolated home")
    let app = NSApplication.shared
    try check(app.setActivationPolicy(.prohibited) || app.activationPolicy() == .prohibited, "Cannot isolate Services test")
    let model = Model.shared
    try check(model.journal != nil, "Services test journal unavailable")
    model.welcome = false
    let delegate = Delegate()
    for name in ["quickActionsInFloppy", "organizeInFloppy"] {
      try check(delegate.responds(to: NSSelectorFromString(name + ":userData:error:")), "Missing service selector " + name)
    }
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    var error: NSString?
    delegate.quickActionsInFloppy(board, userData: nil, error: &error)
    try check(error != nil && model.panel == nil, "Accepted an empty Services request")
    let input = [home.child("Trip's order.txt"), home.child("Invoice #2.txt")]
    for file in input { try Data("test".utf8).write(to: file) }
    board.clearContents()
    try check(board.writeObjects(input.map { $0 as NSURL }), "Missing test file URLs")
    error = nil
    delegate.quickActionsInFloppy(board, userData: nil, error: &error)
    try check(error == nil && model.panel == .tools && model.toolPage == .actions && model.toolURLs == input,
              "Services lost selection or order")
    delegate.quickActionsInFloppy(board, userData: nil, error: &error)
    try check(error != nil && model.toolURLs == input, "Services displaced an open review")
    model.panel = nil
    try model.previewOrganization(input)
    try check(model.panel == .finderOrganize && model.plan.count == input.count
      && input.allSatisfy { $0.exists } && model.receipts.isEmpty, "Finder preview mutated its inputs")
    print("PASS Services selectors, private pasteboard, ordered file URLs, open review guard and organization preview")
  }

  static func run(_ agent: URL) throws {
    _ = NSApplication.shared
    let base = fm.temporaryDirectory.child("Floppy-M5-\(UUID())")
    try fm.createDirectory(at: base, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? fm.removeItem(at: base) }
    let probe = Process()
    probe.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
    probe.environment = ["CFFIXED_USER_HOME": base.path, "HOME": base.path, "TMPDIR": fm.temporaryDirectory.path]
    probe.arguments = ["--m5-services", base.path]
    try probe.run()
    probe.waitUntilExit()
    try check(probe.terminationStatus == 0, "Isolated Services check failed")
    let root = base.child("Downloads"), output = base.child("Review"), state = base.child("State")
    for folder in [root, output] { try fm.createDirectory(at: folder, withIntermediateDirectories: false) }
    let screenshot = root.child("Screenshot 01.png")
    let bitmap = NSImage(size: NSSize(width: 1200, height: 300))
    bitmap.lockFocus()
    NSColor.white.setFill()
    NSRect(origin: .zero, size: bitmap.size).fill()
    ("Northwind Receipt December" as NSString).draw(at: CGPoint(x: 45, y: 150),
      withAttributes: [.font: NSFont.systemFont(ofSize: 64), .foregroundColor: NSColor.black])
    bitmap.unlockFocus()
    let image = NSBitmapImageRep(data: bitmap.tiffRepresentation!)!
    try image.representation(using: .png, properties: [:])!.write(to: screenshot)
    let file = root.child("Order.pdf"), note = root.child("Notes.txt")
    let text = NSTextView(frame: NSRect(x: 0, y: 0, width: 640, height: 260))
    text.string = "Project Magnolia"
    try text.dataWithPDF(inside: text.bounds).write(to: file)
    try Data("Sunday brunch".utf8).write(to: note)
    try Data("unfinished".utf8).write(to: root.child("Pending.part"))
    try fm.createSymbolicLink(at: root.child("Link.txt"), withDestinationURL: note)
    let blocked = root.child("Private")
    try fm.createDirectory(at: blocked, withIntermediateDirectories: false)
    try Data("Sunday brunch".utf8).write(to: blocked.child("Personal.txt"))
    func provenance(_ url: URL, _ address: String) throws {
      let data = try PropertyListSerialization.data(fromPropertyList: [address], format: .binary, options: 0)
      try check(data.withUnsafeBytes {
        setxattr(url.path, "com.apple.metadata:kMDItemWhereFroms", $0.baseAddress, data.count, 0, XATTR_NOFOLLOW)
      } == 0, "Source fixture")
    }
    try provenance(file, "https://web.whatsapp.com/private?token=secret")
    try provenance(note, "https://whatsapp.com.example.org/path")
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
    calendar.firstWeekday = 2
    let now = calendar.date(from: DateComponents(year: 2026, month: 3, day: 10, hour: 15))!
    var parsed = SearchFilters.parse("PDFs from WhatsApp last week", now: now, calendar: calendar)
    let bilingual = SearchFilters.parse("pichle hafte ke WhatsApp se PDFs", now: now, calendar: calendar)
    try check(parsed == bilingual && parsed.kind == "PDF" && parsed.source == "WhatsApp" && parsed.words.isEmpty
      && calendar.component(.day, from: parsed.from!) == 2 && calendar.component(.day, from: parsed.through!) == 8,
      "English/Hinglish or DST date boundary")
    try fm.setAttributes([.modificationDate: now], ofItemAtPath: file.path)
    let metadata = try SearchLibrary.load(root, contents: false, excluded: [blocked.path])
    try check(metadata.hits.count == 3 && metadata.hits.allSatisfy { $0.text.isEmpty }, "Metadata-only search")
    let library = try SearchLibrary.load(root, contents: true, excluded: [blocked.path])
    func count(_ q: String) -> Int { library.hits.filter { SearchFilters.parse(q).matches($0) }.count }
    try check(library.hits.count == 3 && count("Northwind December") == 1 && count("Sunday brunch") == 1
      && count("Magnolia") == 1 && count(">0mb <50mb") == 3 && count("Unknown") == 1
      && count("WhatsApp") == 1 && count("secret") == 0, "Local OCR, PDF, literal, origin or scope failure")
    let document = library.hits.first { $0.name == file.name }!
    try check(!parsed.matches(document, calendar: calendar), "Last week included this week")
    parsed.through = now
    try check(parsed.matches(document, calendar: calendar), "Date correction failed")
    parsed.source = "Unknown"
    try check(!parsed.matches(document, calendar: calendar), "Changing source needs a rescan")
    let remote = SearchHit(DriveFile(account: UUID(), relative: "Remote/Brochure.pdf", size: 42), account: "Studio")
    try check(remote.text.isEmpty && remote.file == nil && SearchFilters.parse("Brochure").matches(remote)
      && !SearchFilters.parse("today").matches(remote), "Remote search fetched or invented metadata")
    let session = SearchSession()
    session.library = library
    session.folder = root
    session.selected = [document.id]
    session.forget()
    try check(session.folder == nil && session.selected.isEmpty && session.library.hits.isEmpty, "Forgotten search hits")
    session.load(root, read: true, excluded: [blocked.path])
    session.forget()
    RunLoop.main.run(until: Date().addingTimeInterval(0.25))
    try check(!session.busy && session.library.hits.isEmpty, "Cancelled OCR republished")
    print("PASS local screenshot OCR, text, PDF, source, DST, editable filters, Hinglish, remote metadata and revocation")

    let model = Model(state: state)
    guard let db = model.journal else { throw Problem("Fixture journal") }
    let files = try [screenshot, note].map { try Item($0) }
    try model.updateShelf(files)
    let shelf = try model.shelf.map { try $0.resolve(excluded: []) }
    try check(shelf.map(\.url) == files.map(\.url), "Shelf order")
    let plan = try FileActionPlan(.move, files: shelf, destination: output)
    try check(files.allSatisfy { $0.url.exists } && plan.rows.allSatisfy { !$0.target.exists }, "Preview mutated files")
    try plan.perform(db) { _, _ in }
    let moved = try db.load(ShelfEntry.self)
    try check(try moved.count == 2 && moved.allSatisfy { try $0.resolve(excluded: []).url.parent.path == output.path },
              "Shelf did not follow move")
    let child = Process()
    child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
    child.arguments = ["--m5-undo", base.path]
    try child.run()
    child.waitUntilExit()
    try check(child.terminationStatus == 0 && files.allSatisfy { $0.url.exists }, "Process relaunch undo")
    try check(try db.load(ShelfEntry.self).allSatisfy { try $0.resolve(excluded: []).url.parent.path == root.path },
              "Shelf did not follow undo")
    print("PASS shelf selection, exact reviewed move, new-process undo and persistent relink")

    let original = try Item(note)
    let conflict = try FileActionPlan(.copy, files: [original], destination: output)
    try Data("Occupied".utf8).write(to: conflict.rows[0].target)
    try refuse("stale copy destination") { try conflict.perform(db) { _, _ in } }
    let copy = try FileActionPlan(.copy, files: [original], destination: output)
    try check(copy.rows[0].target != conflict.rows[0].target, "No collision preview")
    try copy.perform(db) { _, _ in }
    try check(try digest(note) == digest(copy.rows[0].target), "Verified copy")
    let duplicate = try FileActionPlan(.duplicate, files: [original])
    try duplicate.perform(db) { _, _ in }
    let newFile = duplicate.rows[0].target
    let duplicateReceipt = try db.load(Receipt.self).first { $0.target == newFile }!
    let copyReceipt = try db.load(Receipt.self).first { $0.target == copy.rows[0].target }!
    try Data("Replacement".utf8).write(to: copyReceipt.target)
    try refuse("edited output removal") { try copyReceipt.undoOutput(db, excluded: []) { _, _ in } }
    try check(copyReceipt.target.exists && duplicateReceipt.createdOutput, "Edited output not retained")
    let secondCopy = try FileActionPlan(.copy, files: [original], destination: output)
    try secondCopy.perform(db) { _, _ in }
    let freshCopy = try db.load(Receipt.self).first { $0.target == secondCopy.rows[0].target }!
    try freshCopy.undoOutput(db, excluded: []) { _, _ in }
    let trashed = try db.load(TrashRecord.self).first { $0.original == freshCopy.target }!
    try check(!freshCopy.target.exists && note.exists, "Output undo touched the original")
    try trashed.restore(db)
    try check(try digest(note) == digest(freshCopy.target), "Put Back of generated copy")
    try refuse("repeat output undo") { try freshCopy.undoOutput(db, excluded: []) { _, _ in } }
    try check(try digest(newFile) == digest(note), "Duplicate bytes")
    let zip = try FileActionPlan(.zip, files: [original, Item(screenshot)], destination: output)
    try zip.perform(db) { _, _ in }
    try check(try db.load(Receipt.self).first?.archiveInputs == [note, screenshot], "ZIP receipt")
    try refuse("unsafe name") { _ = try FileActionPlan(.rename, files: [original], base: "../Hidden") }
    try refuse("excluded scope") { _ = try FileActionPlan(.move, files: [original], destination: output, excluded: [root.path]) }
    try refuse("symbolic link") { try LocalSelection.checkURL(root.child("Link.txt")) }
    let linked = base.child("Redirect")
    try fm.createSymbolicLink(at: linked, withDestinationURL: root)
    try refuse("redirected ancestor") { try LocalSelection.checkURL(linked.child(note.name)) }
    let partial = try FileActionPlan(.copy, files: [original, Item(newFile)], destination: output)
    try refuse("cancelled copy continued") {
      try partial.perform(db) { _, _ in
        if partial.rows[0].target.exists && !partial.rows[1].target.exists
          && ((try? db.load(Receipt.self).contains { $0.batch == partial.id }) == true) { throw CancellationError() }
      }
    }
    try check(try partial.rows[0].target.exists && !partial.rows[1].target.exists
      && db.load(Receipt.self).filter { $0.batch == partial.id }.count == 1, "Missing partial success receipt")
    print("PASS output undo, changed output refused, Put Back, redirected ancestor and partial batch cancellation")
    let rename = try FileActionPlan(.rename, files: [original, Item(newFile)], base: "Trip", start: 8)
    try check(rename.rows.map(\.target.name) == ["Trip 08.txt", "Trip 09.txt"], "Numbered preview order")
    try rename.perform(db) { _, _ in }
    let receipts = try db.load(Receipt.self).filter { $0.batch == rename.id }
    try Data("edited".utf8).write(to: receipts[0].target)
    try refuse("undo edited file") { try receipts[0].undoMove(db, excluded: []) { _, _ in } }
    try fm.moveItem(at: root, to: base.child("Moved"))
    try fm.createDirectory(at: root, withIntermediateDirectories: false)
    try refuse("replaced folder") { try receipts[1].undoMove(db, excluded: []) { _, _ in } }
    try refuse("stale shelf reference") { _ = try db.load(ShelfEntry.self)[0].resolve(excluded: []) }
    print("PASS numbered rename, ZIP verification, duplicate, collision, edited output, missing shelf and scope guards")

    let demo = root.child("private-name.txt")
    try Data("do not expose".utf8).write(to: demo)
    let token = AgentGrant.token()
    let grant = try AgentGrant(name: "CLI", root: root, destination: nil, token: token)
    try db.save(grant)
    func cli(_ options: [String], succeeds: Bool = true, action: String = "organize", using key: String = token) throws -> String {
      let process = Process(), pipe = Pipe()
      process.executableURL = agent
      process.arguments = ["--fixture", state.path, "preview", action] + options
      process.environment = ["FLOPPY_GRANT": key]
      process.standardOutput = pipe
      process.standardError = FileHandle.nullDevice
      try process.run()
      let data = pipe.fileHandleForReading.readDataToEndOfFile()
      process.waitUntilExit()
      try check((process.terminationStatus == 0) == succeeds, "Unexpected CLI result")
      return String(decoding: data, as: UTF8.self)
    }
    let plain = try cli([])
    let json = try cli(["--json"])
    let answer = try JSONSerialization.jsonObject(with: Data(json.utf8)) as! [String: Any]
    try check(try plain.contains("Preview only") && answer["count"] as? Int == 1
      && !json.contains("private-name") && !json.contains(root.path) && !json.contains("do not expose")
      && db.load(AgentProposal.self).isEmpty, "CLI preview leaked or queued")
    _ = try cli(["--limit", "21"], succeeds: false)
    _ = try cli(["--request"], succeeds: false, action: "purge")
    try check(try cli([], action: "copy").contains("0 changes"), "Missing copy destination")
    let trash = try cli(["--json"], action: "trash")
    try check(try trash.contains("\"action\":\"trash\"") && !trash.contains("private-name")
      && db.load(AgentProposal.self).isEmpty && demo.exists, "Trash preview changed a file or disclosed names")
    _ = try cli(["--request", "--json"])
    let request = try db.load(AgentProposal.self)[0]
    try check(request.awaitingApproval() && demo.exists, "CLI executed a move")
    try db.transaction { try grant.revoke(db) }
    try refuse("revoked review") { try request.approve(db) { _, _ in } }
    _ = try cli([], succeeds: false)
    let expired = try AgentGrant(name: "Expired", root: root, destination: nil, token: token, expires: .distantPast)
    try db.save(expired)
    _ = try cli([], succeeds: false)
    print("PASS CLI text and JSON, consent, no content or path leak, request limit, expiry and revocation")

    let copyKey = AgentGrant.token()
    let copyGrant = try AgentGrant(name: "Copy", root: root, destination: Location(output), token: copyKey,
                                    names: true, cleanupDetails: true, expires: Date().addingTimeInterval(900))
    try db.save(copyGrant)
    let preview = try cli(["--request", "--json"], action: "copy", using: copyKey)
    guard let job = try db.load(AgentProposal.self).first(where: { $0.client == copyGrant.id }) else {
      throw Problem("Missing copy proposal")
    }
    let target = output.child(demo.name)
    try check(preview.contains(demo.name) && preview.contains("\"kind\"") && !preview.contains(root.path)
      && !preview.contains("do not expose") && job.target == target && !target.exists, "Copy preview or consent")
    try job.approve(db) { _, _ in }
    try check(try digest(target) == digest(demo), "Approved CLI copy verification")
    try refuse("replayed CLI approval") { try job.approve(db) { _, _ in } }
    _ = try cli(["--request"], action: "trash", using: copyKey)
    guard let declined = try db.load(AgentProposal.self).first(where: { $0.client == copyGrant.id && $0.action == "propose_trash" }) else {
      throw Problem("Missing Trash proposal")
    }
    try declined.reject(db)
    try refuse("declined Trash proposal") { try declined.approve(db) { _, _ in } }
    try check(demo.exists, "Declining touched a file")
    print("PASS packaged CLI copy and Trash, explicit metadata, single-use approved copy, denied deletion and unsupported purge")

    for ext in ["pdf", "mp4", "m4a", "jpg", "txt"] {
      let asset = root.child("example." + ext)
      try Data("example".utf8).write(to: asset)
      let selection = ToolSelection([asset])
      let pins = selection.available.prefix(8).map(\.rawValue)
      try check(Set(selection.defaults).count == 6 && selection.preferred([selection.context.rawValue: pins]).count == 8
        && selection.preferred([:]) == selection.defaults, "Wheel favorites or reset")
    }
    try fm.createDirectory(at: root.child("Example.app"), withIntermediateDirectories: false)
    try check(ToolSelection([root.child("Example.app")]).context == .app, "App context")
    for values in [[], [root], [root.child("Example.app")], [demo, root.child("example.jpg")]] {
      let selection = ToolSelection(values)
      try check(selection.defaults.count == 6 && Set(selection.defaults).isSubset(of: selection.available), "Wheel defaults")
    }
    let bounds = NSRect(x: -1400, y: 40, width: 1360, height: 720)
    for point in [bounds.origin, NSPoint(x: bounds.maxX, y: bounds.maxY)] {
      try check(bounds.contains(DropTray.frame(at: point, in: bounds)), "Drag panel outside visible screen")
    }
    let sample = SearchSession()
    sample.practice()
    sample.practiceMoved = [sample.library.hits[0].id]
    sample.practice()
    try check(sample.practiceMoved.isEmpty && sample.library.hits.count == 3 && sample.library.hits.allSatisfy { $0.file == nil },
              "Search practice reset")
    print("PASS command contexts, pinned order and reset, mixed selection and multi-display bounds")
  }
  static func undo(_ base: URL) throws {
    try check(base.name.hasPrefix("Floppy-M5-") && base.parent.standardizedFileURL.path == fm.temporaryDirectory.standardizedFileURL.path,
              "Undo fixture root")
    let model = Model(state: base.child("State"))
    guard let db = model.journal, model.receipts.count == 2 else { throw Problem("Missing persisted receipts") }
    for receipt in model.receipts {
      try check(receipt.source.within(base) && receipt.target.within(base), "Fixture receipt outside test")
      try receipt.undoMove(db, excluded: []) { _, _ in }
    }
  }
}
