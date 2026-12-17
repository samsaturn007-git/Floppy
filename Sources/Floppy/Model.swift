import AppKit
import Core
import QuickLookUI
import SwiftUI

enum Page: String, CaseIterable, Identifiable {
  case overview = "Overview"
  case clean = "Free Up Space"
  case apps = "Applications"
  case organize = "Organize"
  case agents = "Agents"
  case automations = "Automations"
  case shared = "Shared"
  case activity = "Activity"
  case deleted = "Recently Deleted"
  var id: String { rawValue }
  var icon: String {
    switch self {
    case .overview: "square.grid.2x2"
    case .clean: "sparkles"
    case .apps: "app.badge"
    case .organize: "folder.badge.gearshape"
    case .agents: "point.3.connected.trianglepath.dotted"
    case .automations: "clock.arrow.2.circlepath"
    case .shared: "person.2"
    case .activity: "waveform.path.ecg"
    case .deleted: "trash"
    }
  }
}
enum Route: Hashable {
  case page(Page)
  case drive(UUID)
}
enum Panel: String, Identifiable {
  case connect, review, restore, help, create, rule, network, cloud
  var id: String { rawValue }
}

func choose(_ prompt: String, directories: Bool = true, files: Bool = false, multiple: Bool = false)
  -> [URL]
{
  let panel = NSOpenPanel()
  panel.prompt = prompt
  panel.canChooseDirectories = directories
  panel.canChooseFiles = files
  panel.allowsMultipleSelection = multiple
  panel.canCreateDirectories = directories
  panel.resolvesAliases = false
  let window = NSApp.keyWindow
  defer { window?.makeKeyAndOrderFront(nil) }
  return panel.runModal() == .OK ? panel.urls : []
}
func confirm(_ title: String, _ info: String, _ action: String, destructive: Bool = false) -> Bool {
  let alert = NSAlert()
  alert.messageText = title
  alert.informativeText = info
  alert.addButton(withTitle: action).hasDestructiveAction = destructive
  alert.addButton(withTitle: "Cancel")
  return alert.runModal() == .alertFirstButtonReturn
}
func reveal(_ url: URL) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
final class Preview: NSObject, QLPreviewPanelDataSource {
  static let shared = Preview()
  var file: URL?
  func show(_ u: URL) {
    file = u
    guard let panel = QLPreviewPanel.shared() else { return }
    panel.dataSource = self
    panel.reloadData()
    panel.makeKeyAndOrderFront(nil)
  }
  func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { file == nil ? 0 : 1 }
  func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
    file as NSURL?
  }
}
struct ScanSummary: Codable, Identifiable {
  var id = UUID(uuidString: "157CC546-2B39-429E-9FB0-E135DF6F039B")!
  var count: Int
  var skipped: Int
  var milliseconds: Int
  var report: String { "Last scan · \(count) files · \(skipped) skipped · \(milliseconds) ms" }
}
final class Control: @unchecked Sendable {
  private let lock = NSLock()
  var networkJob = false
  private var paused = false, cancelled = false
  private var last = Date.distantPast, start = Date(), previous: Int64 = 0, phase = ""
  let rate = UserDefaults.standard.integer(forKey: "speed")
  func pause(_ flag: Bool) { lock.withLock { paused = flag } }
  func cancel() {
    lock.withLock {
      cancelled = true
      paused = false
    }
  }
  func tick(_ n: Int64, _ label: String) throws {
    if networkJob && UserDefaults.standard.bool(forKey: "pauseCostly")
      && ConnectionMonitor.shared.expensive
    {
      DispatchQueue.main.async {
        Model.shared.progress = "Waiting for an unmetered connection · change in Settings"
      }
      while ConnectionMonitor.shared.expensive && UserDefaults.standard.bool(forKey: "pauseCostly")
      {
        if lock.withLock({ cancelled }) || Task.isCancelled { throw CancellationError() }
        Thread.sleep(forTimeInterval: 0.15)
      }
    }
    while lock.withLock({ paused }) { Thread.sleep(forTimeInterval: 0.08) }
    if lock.withLock({ cancelled }) || Task.isCancelled { throw CancellationError() }
    if label != phase || n < previous {
      start = Date()
      phase = label
      previous = 0
    }
    if rate > 0 && n > previous {
      let delay = Double(n - previous) / Double(rate * 1_048_576)
      Thread.sleep(forTimeInterval: min(0.5, delay))
    }
    previous = n
    if Date().timeIntervalSince(last) > 0.12 {
      last = Date()
      let speed = Int64(Double(n) / max(0.01, Date().timeIntervalSince(start)))
      DispatchQueue.main.async {
        Model.shared.progress = "\(label) · \(bytes(n)) · \(bytes(speed))/s"
      }
    }
  }
}

@MainActor final class Model: ObservableObject {
  static let shared = Model()
  @Published var route: Route? = .page(.overview) {
    didSet {
      query = ""
      selected = []
      if case .drive(let id) = route { browse(id) }
    }
  }
  @Published var panel: Panel?
  @Published var alert: String?
  @Published var notice: String?
  @Published var query = ""
  @Published var drives = [Location]()
  @Published var receipts = [Receipt]()
  @Published var pending = [Pending]()
  @Published var summary: ScanSummary?
  @Published var scan = Scan()
  @Published var selectionRoot: URL?
  @Published var selected = Set<URL>()
  @Published var duplicates = [URL: Int]()
  @Published var plan = [Item]()
  @Published var destination: UUID?
  @Published var listing = [Item]()
  @Published var entries = [Entry]() {
    didSet {
      if let id = stream?.id, !entries.contains(where: { $0.id == id && $0.deleted == nil }) {
        stopStream()
      }
    }
  }
  @Published var unlocked: UUID?
  @Published var busy: String?
  @Published var progress = ""
  @Published var paused = false
  @Published var capacity: Int64 = 0
  @Published var free: Int64 = 0
  @Published var skipped = 0
  @Published var lastCheck: Date?
  @Published var appArchives = [AppArchive]()
  @Published var preferences = [PreferencePlan]()
  @Published var jobs = [FolderJob]()
  @Published var suggestions = [UUID: [Item]]()
  @Published var interrupted = [MoveIntent]()
  var observed = [UUID: [URL: Stamp]](), polling = false
  let offlineRoot: URL
  var journal: Journal?, control = Control(), work: Task<Void, Never>?
  var session: Vault? {
    willSet { if session !== newValue { stopStream() } }
  }
  @Published var stream: FinderStream?
  @Published var mounted = false
  private var expiry: Task<Void, Never>?
  func stopStream() {
    expiry?.cancel()
    expiry = nil
    stream?.stop()
    stream = nil
    mounted = false
  }
  func mountStream(_ entry: Entry) {
    guard let vault = session, stream == nil, idle,
      confirm(
        "Show one readable file in Finder?",
        "For up to 15 minutes, local apps and other users on this Mac may read this version through a temporary WebDAV volume. macOS may cache the entire file. Locking stops new reads. Existing copies and caches can remain. Use only on a trusted Mac.",
        "Mount Read-Only"), session === vault
    else { return }
    do {
      let preview = try FinderStream(vault, entry)
      stream = preview
      expiry = Task {
        do { try await Task.sleep(for: .seconds(900)) } catch { return }
        if stream === preview { stopStream() }
      }
      Task {
        do {
          _ = try await Task.detached { try preview.start() }.value
          guard stream === preview else {
            preview.stop()
            return
          }
          mounted = true
          NSWorkspace.shared.open(preview.folder)
        } catch {
          guard stream === preview else { return }
          stopStream()
          alert = error.localizedDescription
        }
      }
    } catch { alert = error.localizedDescription }
  }
  let home = fm.homeDirectoryForCurrentUser
  var current: Location? {
    if case .drive(let id) = route { return drives.first { $0.id == id } }
    return nil
  }
  var picked: [Item] { selected.isEmpty ? [] : scan.files.filter { selected.contains($0.id) } }
  var title: String {
    if case .page(let p) = route { return p.rawValue }
    return current?.title ?? "Locations"
  }
  var idle: Bool {
    if busy != nil {
      alert = "Wait for the current operation to finish or cancel it in Activity."
      return false
    }
    return true
  }
  init(state: URL? = nil) {
    offlineRoot =
      (state ?? fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].child("Floppy"))
      .child("Offline")
    do {
      let db = try Journal(
        state ?? fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].child("Floppy"))
      journal = db
      summary = try db.load(ScanSummary.self).first
      appArchives = try db.load(AppArchive.self)
      preferences = try db.load(PreferencePlan.self)
      jobs = try db.load(FolderJob.self)
      interrupted = try db.load(MoveIntent.self)
      drives = try db.load(Location.self)
      receipts = try db.load(Receipt.self)
      pending = try db.load(Pending.self)
    } catch { alert = error.localizedDescription }
    refresh()
  }
  func refresh() {
    let v = try? home.resourceValues(forKeys: [
      .volumeTotalCapacityKey, .volumeAvailableCapacityKey,
    ])
    capacity = Int64(v?.volumeTotalCapacity ?? 0)
    free = Int64(v?.volumeAvailableCapacity ?? 0)
    if let id = current?.id { browse(id) }
  }
  func reload() throws {
    guard let journal else {
      throw Problem("Local journal unavailable. Check Application Support permissions.")
    }
    receipts = try journal.load(Receipt.self)
    pending = try journal.load(Pending.self)
    appArchives = try journal.load(AppArchive.self)
    preferences = try journal.load(PreferencePlan.self)
    jobs = try journal.load(FolderJob.self)
    interrupted = try journal.load(MoveIntent.self)
    drives = try journal.load(Location.self)
  }
  func run(
    _ label: String, _ body: @escaping (Control, Journal) throws -> String,
    done: (() -> Void)? = nil
  ) {
    guard idle else { return }
    guard let journal else {
      alert = "Activity database unavailable."
      return
    }
    let c = Control()
    control = c
    paused = false
    busy = label
    progress = "Preparing…"
    notice = nil
    work = Task.detached(priority: .userInitiated) {
      let result = Result { try body(c, journal) }
      await MainActor.run {
        self.busy = nil
        self.work = nil
        self.paused = false
        do {
          try self.reload()
          self.notice = try result.get()
          done?()
        } catch is CancellationError {
          self.notice = "Cancelled · completed items are in Activity."
        } catch { self.alert = error.localizedDescription }
        self.refresh()
      }
    }
  }
  func pause() {
    paused.toggle()
    control.pause(paused)
  }
  func cancel() {
    control.cancel()
    work?.cancel()
  }
  func connect(_ mode: String) {
    guard idle, let u = choose(mode == "vault" ? "Open Vault" : "Connect").first else { return }
    do {
      let isVault = u.child(Vault.header).exists
      try check(mode != "vault" || isVault, "Choose the folder containing Floppy.v1.")
      let d = try Location(u, sync: mode == "sync", vault: isVault)
      if var old = drives.first(where: { $0.identity == d.identity }) {
        try check(
          old.vault == d.vault, "Storage mode changed. Disconnect the original entry first.")
        old.url = d.url
        old.sync = old.sync || d.sync
        try journal?.save(old)
        try reload()
        destination = old.id
        if plan.isEmpty {
          route = .drive(old.id)
          panel = nil
        } else {
          panel = .review
        }
        return
      }
      try check(isVault || !insideVault(u), "Do not connect a vault subfolder as ordinary storage.")
      try add(d)
    } catch { alert = error.localizedDescription }
  }
  func insideVault(_ u: URL) -> Bool {
    u.inVault
  }
  func add(_ d: Location) throws {
    try journal?.save(d)
    try reload()
    destination = d.id
    if plan.isEmpty {
      panel = nil
      route = .drive(d.id)
    } else {
      panel = .review
    }
  }
  func disconnect(_ d: Location) {
    guard idle,
      confirm(
        "Disconnect \(d.title)?",
        "Files and receipts remain. Related rules pause and client grants are revoked. Finish or discard pending transfers before disconnecting.",
        "Disconnect")
    else { return }
    do {
      guard let db = journal else { throw Problem("Activity storage unavailable.") }
      try check(
        !pending.contains { $0.drive.id == d.id || $0.source.within(d.url) },
        "Finish or discard related transfers in Activity before disconnecting.")
      if UserDefaults.standard.bool(forKey: d.id.uuidString) { try DeviceUnlock.forget(d) }
      try db.transaction {
        for var job in jobs where job.parent == d.id || job.location.url.within(d.url) {
          job.paused = true
          try db.save(job)
        }
        for grant in try db.load(AgentGrant.self)
        where grant.root.url.within(d.url) || grant.destination?.url.within(d.url) == true {
          try grant.revoke(db)
        }
        try db.remove(d.id)
      }
      if unlocked == d.id { lock() }
      route = .page(.overview)
      try reload()
    } catch { alert = error.localizedDescription }
  }
  func lock() {
    session = nil
    entries = []
    unlocked = nil
    query = ""
  }
  func unlock(_ d: Location) {
    guard idle, let file = choose("Use Recovery Kit", directories: false, files: true).first else {
      return
    }
    do {
      session = try Vault(d.url, kit: Kit(file: file))
      unlocked = d.id
      entries = session!.entries
      if !plan.isEmpty { panel = .review }
    } catch { alert = error.localizedDescription }
  }
  var listingTask: Task<Void, Never>?
  func browse(_ id: UUID) {
    listingTask?.cancel()
    listing = []
    guard let d = drives.first(where: { $0.id == id }), d.connected else { return }
    if d.vault {
      if unlocked == id && busy == nil {
        do {
          try session?.refresh()
          entries = session?.entries ?? []
        } catch {
          lock()
          alert = error.localizedDescription
        }
      }
      return
    }
    listingTask = Task.detached {
      let result = try? Scan.run([d.url], inside: true)
      if let result, !Task.isCancelled {
        await MainActor.run {
          if self.current?.id == id {
            self.listing = result.files
            self.skipped = result.skipped
          }
        }
      }
    }
  }
  func demo() {
    guard idle else { return }
    do {
      let root = fm.temporaryDirectory.child("Floppy-\(UUID())").child("Sample Inbox")
      let sub = root.child("Receipts")
      try fm.createDirectory(
        at: sub, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
      let text = Data("Example meeting notes for a duplicate check.".utf8)
      try text.write(to: root.child("Notes.txt"))
      try text.write(to: root.child("Notes copy.txt"))
      try Data("Test invoice,0".utf8).write(to: sub.child("Invoice.csv"))
      startScan(root)
    } catch { alert = error.localizedDescription }
  }
  func migrate(_ type: FileManager.SearchPathDirectory) {
    guard idle, let folder = fm.urls(for: type, in: .userDomainMask).first else { return }
    let warning =
      folder.isSync || folder.resolvingSymlinksInPath().isSync
      ? "This folder appears to be synced. Keep originals. Changes may propagate to other devices."
      : "Check iCloud and other sync settings first. Changes to synced files can affect other devices."
    guard
      confirm(
        "Plan a copy from " + folder.name + "?",
        warning
          + "\n\nScan first, select files and choose Review Copy. After verification, Activity can create Finder aliases for ordinary copies. Your system folder stays in place.",
        "Scan")
    else { return }
    startScan(folder)
  }
  func chooseScan() {
    guard idle else { return }
    let picker = NSOpenPanel()
    picker.prompt = "Scan Folder"
    picker.canChooseDirectories = true
    picker.canChooseFiles = false
    picker.resolvesAliases = false
    picker.allowsMultipleSelection = false
    let window = NSApp.mainWindow ?? NSApp.keyWindow
    let finish: (NSApplication.ModalResponse) -> Void = { result in
      NSApp.activate(ignoringOtherApps: true)
      window?.makeKeyAndOrderFront(nil)
      guard result == .OK, let u = picker.url else { return }
      if self.insideVault(u) {
        self.alert = "Unlock this vault in Locations."
        return
      }
      self.startScan(u)
    }
    if let window {
      picker.beginSheetModal(for: window, completionHandler: finish)
    } else {
      picker.begin(completionHandler: finish)
    }
  }
  func startScan(_ folder: URL) {
    guard idle else { return }
    selectionRoot = folder
    scan = Scan()
    duplicates = [:]
    selected = []
    if route != .page(.organize) { route = .page(.clean) }
    run("Scanning \(folder.name)") { c, _ in
      let started = Date()
      var last = Date.distantPast
      var buffer = [Item]()
      let result = try Scan.run([folder], inside: true) { batch in
        try c.tick(0, "Scanning")
        buffer += batch
        if Date().timeIntervalSince(last) > 0.25 {
          let group = buffer
          buffer = []
          last = Date()
          DispatchQueue.main.async { self.scan.files += group }
        }
      }
      let metrics = ScanSummary(
        count: result.files.count, skipped: result.skipped,
        milliseconds: Int(Date().timeIntervalSince(started) * 1000))
      DispatchQueue.main.async {
        self.scan = result
        self.summary = metrics
        try? self.journal?.save(metrics)
      }
      return "\(result.files.count) files found · \(result.skipped) skipped"
    }
  }
  func findDuplicates() {
    let files = scan.files
    run("Checking exact duplicates") { c, _ in
      let groups = try Scan.duplicates(files, progress: c.tick)
      DispatchQueue.main.async { self.duplicates = groups }
      let count = Set(groups.values).count
      return "\(count) duplicate \(count==1 ? "group":"groups") · \(groups.count) files"
    }
  }
  func prepare(_ urls: [URL], preferred: UUID? = nil) {
    guard idle, !urls.isEmpty else { return }
    if urls.contains(where: insideVault) {
      alert = "Export files from inside the vault browser."
      return
    }
    run("Preparing review") { _, _ in
      let result = try Scan.run(urls)
      try check(
        !result.files.isEmpty,
        "No supported regular files found. Packages, links and vaults are excluded.")
      DispatchQueue.main.async {
        self.plan = result.files
        self.skipped = result.skipped
      }
      return "Ready for review"
    } done: {
      self.review(self.plan, skipped: self.skipped)
      if let preferred { self.destination = preferred }
    }
  }
  func review(_ files: [Item], skipped: Int = 0) {
    guard idle, !files.isEmpty else { return }
    plan = files
    self.skipped = skipped
    destination = current?.id ?? drives.first?.id
    panel = drives.isEmpty ? .connect : .review
  }
  func transfer(_ drive: Location) {
    guard idle, !plan.isEmpty else { return }
    let batch = plan
    let vault = drive.vault ? session : nil
    guard !drive.vault || unlocked == drive.id else { return }
    panel = nil
    plan = []
    route = .page(.activity)
    run("Copying \(batch.count) files") { c, db in
      c.networkJob =
        drive.sync
        || (try? drive.url.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal) == false
      var failures = 0
      if let vault {
        for (i, f) in batch.enumerated() {
          try c.tick(0, "File \(i+1) of \(batch.count)")
          try check(drive.connected, "Drive disconnected. Reconnect before retrying.")
          try vault.store(f.url, path: f.relative, stamp: f.stamp, progress: c.tick)
        }
      } else {
        let group = UUID()
        var jobs = try batch.map { try Pending($0, drive: drive, batch: group) }
        try db.transaction { for job in jobs { try db.save(job) } }
        for i in jobs.indices {
          try c.tick(0, "File \(i+1) of \(jobs.count)")
          do { try jobs[i].perform(db, progress: c.tick) } catch is CancellationError {
            throw CancellationError()
          } catch {
            failures += 1
            if !drive.connected { break }
          }
        }
      }
      if failures > 0 {
        throw Problem("\(failures) copies need attention. Review Activity. Originals were kept.")
      }
      return "\(batch.count) verified · originals kept"
    } done: {
      if let vault, self.unlocked == drive.id {
        self.entries = vault.entries
        self.route = .drive(drive.id)
      }
    }
  }
  func resumeJobs(_ items: [Pending]) {
    guard !items.isEmpty, idle else { return }
    let available = drives
    run("Resuming copies") { c, db in
      var completed = 0
      for var job in items {
        try c.tick(0, "Checking approval")
        guard
          let drive = available.first(where: {
            $0.id == job.drive.id && $0.identity == job.drive.identity && $0.sync == job.drive.sync
              && $0.url == job.drive.url
          }), drive.connected
        else { continue }
        c.networkJob =
          drive.sync
          || (try? drive.url.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal) == false
        do {
          try job.perform(db, progress: c.tick)
          completed += 1
        } catch is CancellationError { throw CancellationError() } catch { continue }
      }
      return "\(completed) verified · \(items.count-completed) still need attention"
    }
  }
  func discardJob(_ job: Pending) {
    guard idle,
      confirm(
        "Forget this job?",
        "Any matching partial file goes to Trash. The source and any published copy stay in place.",
        "Forget Job", destructive: true)
    else { return }
    do {
      if let journal {
        try job.discard(journal)
        try reload()
      }
    } catch { alert = error.localizedDescription }
  }
  @discardableResult
  func restore(_ r: Receipt, original: Bool = false) -> Bool {
    guard idle else { return false }
    var url = r.source
    if !original {
      guard let u = choose("Restore Here").first else { return false }
      url = u.child(r.source.name)
    }
    guard
      confirm(
        "Restore \(r.source.name)?",
        "A verified copy will be saved to \(url.path). Occupied names are numbered.", "Restore")
    else { return false }
    run("Restoring") { c, db in
      let saved = try copyVerified(
        r.target, to: url, stamp: Stamp(r.target), kind: "Restore", expected: r.hash,
        progress: c.tick)
      var updated = r
      updated.restored = saved.target
      try db.transaction {
        try db.save(updated)
        try db.save(saved)
      }
      return "Verified restore · \(saved.target.name)"
    }
    return busy != nil
  }
  func release(_ r: Receipt) {
    guard let location = r.location,
      drives.contains(where: {
        $0.id == location.id && $0.identity == location.identity && !$0.sync && !$0.vault
      }),
      !drives.contains(where: { $0.sync && r.source.within($0.url) }),
      UserDefaults.standard.bool(forKey: "tested-" + location.identity)
    else {
      alert = "Reconnect and test the original destination. Synced folders cannot be released."
      return
    }
    guard
      confirm(
        "Move original to Trash?",
        "\(r.source.path)\n\nVerified copy: \(r.target.path)\nConfirm both are ordinary, non-sync folders. Trash can sync deletions. Only file data is verified. Keep a separate backup. Space is pending until you empty Trash.",
        "Move to Trash", destructive: true)
    else { return }
    run("Rechecking both versions") { c, db in
      var x = r
      x.releaseRequested = Date()
      try db.save(x)
      do { try x.release(progress: c.tick) } catch {
        if x.before.matches(x.source) {
          x.releaseRequested = nil
          try db.save(x)
        }
        throw error
      }
      try db.save(x)
      return "\(bytes(r.before.size)) in Trash · space pending"
    }
  }
  func undo(_ r: Receipt) {
    if r.kind != "Organize" {
      restore(r, original: true)
      return
    }
    guard
      confirm(
        "Undo organization?",
        "Move \(r.target.path) back to \(r.source.path). Conflicts get a numbered name.", "Undo")
    else { return }
    run("Undoing move") { c, db in
      try check(r.after.matches(r.target), "Changed since move. Kept both paths untouched.")
      let back = try MoveIntent.move(
        Item(r.target), to: r.source, db: db, kind: "Undo", progress: c.tick)
      var previous = r
      previous.restored = back.target
      try db.transaction {
        try db.save(previous)
        try db.save(back)
      }
      return "Moved back to \(back.target.name)"
    }
  }
  var undoable: Receipt? {
    receipts.first { ($0.kind == "Organize" || $0.trash != nil) && $0.restored == nil }
  }
  func sample(_ drive: Location? = nil) {
    let vault = drive?.vault == true ? session : nil
    if let drive {
      UserDefaults.standard.set(false, forKey: "tested-" + drive.identity)
      guard drive.connected else {
        alert = "Drive disconnected."
        return
      }
    }
    run("Testing recovery") { c, _ in
      let folder = fm.temporaryDirectory.child("Floppy-\(UUID())")
      try fm.createDirectory(at: folder, withIntermediateDirectories: false)
      defer { try? fm.removeItem(at: folder) }
      let sample = folder.child("Recovery test \(UUID()).txt")
      let data = Data("Floppy recovery sample • \(UUID())".utf8)
      try data.write(to: sample)
      let output: URL
      if let vault {
        let e = try vault.store(sample, path: sample.name, stamp: Stamp(sample))
        output = try vault.export(e, to: folder)
      } else {
        let dest = (drive?.url ?? folder).child(UUID().uuidString + ".txt")
        let r = try copyVerified(sample, to: dest, stamp: Stamp(sample), location: drive)
        defer { if r.after.matches(dest) { try? fm.removeItem(at: dest) } }
        output = try copyVerified(dest, to: sample, stamp: r.after, expected: r.hash).target
      }
      try check(try Data(contentsOf: output) == data, "Recovery test failed.")
      return "Recovery passed · restored bytes match"
    } done: {
      self.lastCheck = Date()
      if let drive {
        UserDefaults.standard.set(true, forKey: "tested-" + drive.identity)
        if vault != nil && self.unlocked == drive.id { self.entries = vault!.entries }
      }
    }
  }
}
