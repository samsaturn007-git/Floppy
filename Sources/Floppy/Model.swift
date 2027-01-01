import AppKit
import Core
import QuickLookUI
import SwiftUI

enum Page: String, CaseIterable, Identifiable {
  case overview = "Overview"
  case spaceMap = "Space Map"
  case clean = "Free Up Space"
  case apps = "Applications"
  case organize = "Files"
  case agents = "Agents"
  case automations = "Automations"
  case shared = "Sharing"
  case cloudDrive = "Cloud Drive"
  case activity = "Activity"
  case deleted = "Recently Deleted"
  static let primary: [Page] = [.overview, .clean, .organize, .cloudDrive, .activity]
  static let tools: [Page] = [.apps, .automations, .agents]
  func sidebarPage(pinMap: Bool) -> Page {
    switch self {
    case .spaceMap: pinMap ? .spaceMap : .clean
    case .shared: .organize
    case .deleted: .activity
    default: self
    }
  }
  static let navigationOrder: [Page] = [
    .overview, .clean, .organize, .cloudDrive, .activity, .spaceMap, .shared, .deleted, .apps, .automations,
    .agents,
  ]
  var id: String { rawValue }
  var icon: String {
    switch self {
    case .overview: "house"
    case .spaceMap: "circle.hexagongrid"
    case .clean: "doc.text.magnifyingglass"
    case .apps: "square.grid.2x2"
    case .organize: "folder"
    case .agents: "point.3.connected.trianglepath.dotted"
    case .automations: "bolt.horizontal.circle"
    case .shared: "square.and.arrow.up"
    case .cloudDrive: "externaldrive.badge.icloud"
    case .activity: "list.bullet.rectangle"
    case .deleted: "trash"
    }
  }
}
enum Route: Hashable {
  case page(Page)
  case drive(UUID)
  case settings
}

enum SettingsSection: String, CaseIterable {
  case appearance = "Appearance"
  case desktop = "Desktop"
  case menu = "Menu Bar"
  case files = "Files"
  case storage = "Storage"
  case vault = "Privacy"
  case diagnostics = "Diagnostics"
}
enum Panel: String, Identifiable {
  case connect, review, finderOrganize, restore, restoreSource, restoreCloud, restoreNetwork, help,
    create, rule,
    network, cloud, tools, utilities, releasePilot, features, ringStatus, ringSystem
  static let navigationOrder: [Page] = [
    .overview, .spaceMap, .clean, .organize, .shared, .cloudDrive, .activity, .deleted, .apps, .automations,
    .agents,
  ]
  var id: String { rawValue }
}

func choose(_ prompt: String, directories: Bool = true, files: Bool = false, multiple: Bool = false, initialDirectory: URL? = nil)
  -> [URL]
{
  let panel = NSOpenPanel()
  if let initialDirectory { panel.directoryURL = initialDirectory }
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
func confirm(_ title: String, _ info: String, _ action: String, destructive: Bool = false,
             cancelDefault: Bool = false, cancelLabel: String = "Cancel") -> Bool {
  let alert = NSAlert()
  alert.messageText = title
  if info.count > 480 || info.split(separator: "\n").count > 7 {
    // Long approval lists must leave both confirmation buttons reachable.
    let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 420, height: 204))
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.borderType = .bezelBorder
    let text = NSTextView(frame: NSRect(origin: .zero, size: scroll.contentSize))
    text.isEditable = false
    text.isRichText = false
    text.isVerticallyResizable = true
    text.autoresizingMask = [.width]
    text.textContainer?.widthTracksTextView = true
    text.textContainerInset = NSSize(width: 6, height: 6)
    text.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
    text.string = info
    scroll.documentView = text
    alert.accessoryView = scroll
  } else {
    alert.informativeText = info
  }
  let accept = alert.addButton(withTitle: action)
  accept.hasDestructiveAction = destructive
  let cancel = alert.addButton(withTitle: cancelLabel)
  if destructive || cancelDefault {
    accept.keyEquivalent = ""
    cancel.keyEquivalent = "\r"
  }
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
  var report: String { "Last scan · \(milliseconds) ms · \(skipped) skipped" }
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
  func checkpoint() throws {
    while lock.withLock({ paused }) { Thread.sleep(forTimeInterval: 0.08) }
    if lock.withLock({ cancelled }) || Task.isCancelled { throw CancellationError() }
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
    try checkpoint()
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
  private struct Visit {
    let route: Route
    let query, filter: String
    let revision: Int
    let selection: Set<URL>
  }
  private var visits = [Visit]()
  private var navigatingBack = false
  var canGoBack: Bool { !visits.isEmpty }
  func goBack() {
    while let visit = visits.popLast() {
      if case .drive(let id) = visit.route, !drives.contains(where: { $0.id == id }) { continue }
      navigatingBack = true
      route = visit.route
      navigatingBack = false
      if scanRevision == visit.revision {
        query = visit.query
        fileFilter = visit.filter
        selected = visit.selection
      }
      break
    }
  }

  var scanDecision: ((String) -> Bool)?
  @Published var settingsSection = SettingsSection.appearance
  func showSettings(_ section: SettingsSection? = nil) {
    if let section { settingsSection = section }
    // Changing sections must not create a history entry or repeat a scan prompt.
    if route != .settings { route = .settings }
  }
  var linkedDiskGeneration: Int?
  var route: Route? {
    get { currentRoute }
    set {
      if newValue != currentRoute {
        leaveScan()
        if backgroundScan && !viewingFiles && (newValue == .page(.clean) || newValue == .page(.organize)) {
          backgroundScan = false
        }
      }
      currentRoute = newValue
    }
  }
  @Published private var currentRoute: Route? = .page(.overview) {
    didSet {
      if let oldValue, oldValue != route, !navigatingBack {
        visits.append(Visit(route: oldValue, query: query, filter: fileFilter,
                            revision: scanRevision, selection: selected))
        if visits.count > 32 { visits.removeFirst() }
      }
      if route != .page(.spaceMap) { initialMapGroup = nil }
      query = ""
      selected = []
      fileFilter = "All"
      appFilter = .all
      if case .drive(let id) = route {
        browse(id)
      } else {
        listingTask?.cancel()
        readingLocation = false
      }
    }
  }
  enum ToolPage: String, CaseIterable { case actions = "Quick Actions", find = "Find", shelf = "Shelf" }
  var utilitySection = "Desktop"
  var toolPage = ToolPage.actions
  var toolURLs = [URL]()
  var dropReview: String?
  var afterTools: (() -> Void)?
  @Published var shelf = [ShelfEntry]()
  func openTools(_ urls: [URL] = [], page: ToolPage = .actions) {
    guard panel == nil, !welcome, idle else { return }
    toolURLs = urls
    toolPage = page
    panel = .tools
  }
  func activateWorkspace() {
    if let window = NSApp.windows.first(where: { $0.identifier?.rawValue == "main" }) {
      if window.isMiniaturized { window.deminiaturize(nil) }
      window.makeKeyAndOrderFront(nil)
    } else { DesktopPresence.shared.reopenWorkspace() }
    NSApp.activate(ignoringOtherApps: true)
  }
  func showTools(_ urls: [URL] = [], page: ToolPage = .actions) {
    activateWorkspace()
    openTools(urls, page: page)
  }
  func updateShelf(_ files: [Item], replacing: UUID? = nil) throws {
    guard let journal else { throw Problem("Shelf storage unavailable.") }
    let entries = try files.map { try ShelfEntry($0, id: replacing ?? UUID(), excluded: storageExclusions) }
    try journal.transaction {
      var known = try journal.load(ShelfEntry.self)
      if let replacing { known.removeAll { $0.id == replacing } }
      for entry in entries {
        if known.contains(where: { $0.stamp.key == entry.stamp.key }) {
          try check(replacing == nil, "This file is already on the shelf.")
          continue
        }
        try journal.save(entry)
        known.append(entry)
      }
    }
    shelf = try journal.load(ShelfEntry.self).reversed()
  }
  @Published var panel: Panel?
  @Published var alert: String?
  @Published var notice: String?
  @Published var query = ""
  @Published var drives = [Location]() {
    didSet {
      if oldValue.filter({ $0.sync || $0.vault }).map(\.url) != drives.filter({ $0.sync || $0.vault }).map(\.url) {
        refreshIdeas()
      }
    }
  }
  var connectedFolders = [URL]() {
    didSet { if oldValue != connectedFolders { refreshIdeas() } }
  }
  @Published var receipts = [Receipt]()
  @Published var pending = [Pending]()
  @Published var cleanupReceipt: CleanupReceipt?
  @Published var summary: ScanSummary?
  @Published var scanChange: ScanHistory.Comparison?
  @Published var apps = [Installed]()
  @Published var checkingApps = false
  @Published var appsChecked = 0
  @Published var appFilter = AppFilter.all
  @Published var backgroundScan = false
  @Published var scanReading = ScanMeter.Reading()
  @Published var folderPhase: FolderPhase?
  var folderLoading: Bool { folderPhase != nil }
  var folderTarget: URL?
  var folderGeneration = 0
  var accessHint: Task<Void, Never>?
  @Published var folderIssue: String?
  @Published var personalScan = false
  @Published var macScan = false
  var scanTitle: String { macScan ? "This Mac" : personalScan ? "My files" : selectionRoot?.name ?? "Find files to review" }
  @Published var ideas = FileIdeas()
  @Published var fileFilter = "All"
  var referenceDate = Date()
  var appTask: Task<Void, Never>?, folderTask: Task<Void, Never>?, ideasTask: Task<Void, Never>?
  let snapshots: ScanSnapshots
  @Published var keepSnapshots: Bool
  @Published var restoringSnapshots = false
  @Published var savedFileDate: Date?
  @Published var savedDiskDate: Date?
  @Published var savedAppsDate: Date?
  @Published var snapshotProblem: String?
  var inventoryID: UUID?
  var snapshotRevision = 0, appGeneration = 0
  var scanRevision = 0
  @Published var compared = false
  @Published var comparedLocalOnly = false
  @Published var comparingLocal = false
  @Published var comparisonTotal: Int64 = 0
  @Published var comparingManually = false
  @Published var comparisonBytes: Int64 = 0
  var comparisonRevision = 0
  var localComparison: Task<Void, Never>?
  @Published var scanOptions = ScanOptions()
  @Published var welcome = false
  @Published var scan = Scan() {
    didSet {
      cancelLocalComparison()
      scanRevision &+= 1
      compared = false
      comparedLocalOnly = false
      refreshIdeas()
    }
  }
  @Published var selectionRoot: URL?
  @Published var selected = Set<URL>()
  @Published var duplicates = [URL: Int]() {
    didSet { if oldValue != duplicates { refreshIdeas() } }
  }
  @Published var plan = [Item]()
  @Published var destination: UUID?
  @Published var listing = [Item]()
  @Published var listingSkipped = 0
  @Published var readingLocation = false
  @Published var listingError: String?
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
  var initialMapGroup: DiskGroup?
  @Published var mapMeasurement: MapMeasurement?
  var mapTask: Task<Void, Never>?
  @Published var diskUsage = DiskUsage()
  var diskTask: Task<Void, Never>?
  var diskGeneration = 0
  @Published var capacity: Int64 = 0
  @Published var free: Int64 = 0
  let space: SpaceMonitor
  @Published var showingSpaceHistory = false
  @Published var cacheDeletions = [CacheDeletion]()
  @Published var cacheSchedule = CacheSchedule()
  @Published var editingSchedule = false
  @Published var skipped = 0
  @Published var cloudRemovals = [CloudRemoval]()
  @Published var placementControl = PlacementControl()
  @Published var roomPolicy = RoomPolicy() {
    didSet { if oldValue.ignored != roomPolicy.ignored { refreshIdeas() } }
  }
  var pins: [Receipt] { receipts.filter { $0.kind == "Offline" } }
  var roomPins: Set<URL> {
    Set(pins.flatMap { [$0.source, $0.target] } + placements.filter { !$0.finished }.map(\.source))
  }
  @Published var placements = [CloudPlacement]()
  @Published var archivePauses = [ArchivePause]()
  func archivePause(_ account: UUID) -> ArchivePause? {
    archivePauses.first { $0.account == account }
  }
  var outstandingPlacements: Int { placements.lazy.filter { !$0.finished }.count }
  func updatePlacement(_ row: CloudPlacement) {
    guard busy != nil else { return }
    if let index = placements.firstIndex(where: { $0.id == row.id }) {
      if placements[index].changed <= row.changed { placements[index] = row }
    } else { placements.insert(row, at: 0) }
  }
  @Published var trashRecords = [TrashRecord]()
  @Published var activityReset = 0
  @Published var trashRevision = 0
  @Published var emptyingTrash = false
  @Published var appArchives = [AppArchive]()
  @Published var preferences = [PreferencePlan]()
  @Published var jobs = [FolderJob]()
  @Published var suggestions = [UUID: [Item]]()
  @Published var downloadIdeas = [URL: OrganizationChange]()
  var namingDownloads: Task<Void, Never>?
  @Published var interrupted = [MoveIntent]()
  var observed = [UUID: [URL: Stamp]](), polling = false
  let offlineRoot: URL
  var journal: Journal?, control = Control(), work: Task<Void, Never>?
  var session: Vault? {
    willSet {
      if session !== newValue {
        stopStream()
        session?.setPreviewCache(bytes: 0)
        let mib = UserDefaults.standard.object(forKey: "previewMiB") as? Int ?? 32
        newValue?.setPreviewCache(bytes: max(0, min(128, mib)) * block)
      }
    }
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
    if route == .settings { return "Settings" }
    if case .page(let p) = route { return p.rawValue }
    return current?.title ?? "Locations"
  }
  var idle: Bool {
    if emptyingTrash { alert = "Wait for Finder to finish emptying Trash."; return false }
    if busy != nil {
      alert =
        "Wait for the current operation to finish or choose Cancel at the bottom of the window."
      return false
    }
    return true
  }
  // Offer a single review to existing installations as well as new ones.
  static func needsAccessSetup(_ defaults: UserDefaults) -> Bool {
    !defaults.bool(forKey: "reviewedFullDiskSetup") || defaults.bool(forKey: "needsScanWelcome")
  }

  static func saveStartupAccess(_ defaults: UserDefaults, measure: Bool, scan: Bool, scope: LaunchScan) {
    defaults.set(measure, forKey: "autoMeasureStorage")
    defaults.set(scan, forKey: "autoScanFolder")
    defaults.set(scope.rawValue, forKey: "launchScope")
    defaults.set(false, forKey: "needsScanWelcome")
    defaults.set(true, forKey: "reviewedStartupAccess")
    defaults.set(true, forKey: "reviewedFullDiskSetup")
  }

  init(state: URL? = nil) {
    snapshots = ScanSnapshots(state: state ?? fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].child("Floppy"))
    keepSnapshots = state == nil && (UserDefaults.standard.object(forKey: "keepScanSnapshots") as? Bool ?? true)
    space = SpaceMonitor(defaults: state == nil ? .standard : nil)
    if state == nil {
      let preferences = UserDefaults.standard
      welcome = Self.needsAccessSetup(preferences)
    }
    offlineRoot =
      (state ?? fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].child("Floppy"))
      .child("Offline")
    do {
      let db = try Journal(
        state ?? fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].child("Floppy"))
      journal = db
      summary = try db.load(ScanSummary.self).first
      cleanupReceipt = try db.load(CleanupReceipt.self).first
      cacheDeletions = try db.load(CacheDeletion.self)
      cloudRemovals = try db.load(CloudRemoval.self)
      placementControl = try PlacementControl.load(db)
      roomPolicy = try RoomPolicy.load(db)
      placements = try db.load(CloudPlacement.self)
      archivePauses = try db.load(ArchivePause.self)
      trashRecords = try db.load(TrashRecord.self).filter(\.canPutBack)
      appArchives = try db.load(AppArchive.self)
      preferences = try db.load(PreferencePlan.self)
      jobs = try db.load(FolderJob.self)
      if var schedule = try db.load(CacheSchedule.self).first {
        if schedule.enabled && schedule.approval == nil {
          schedule.enabled = false
          schedule.records.insert(.init(date: Date(), message: "Paused · review older cleanup rules before enabling."), at: 0)
          schedule.records = Array(schedule.records.prefix(20))
          try db.save(schedule)
        }
        cacheSchedule = schedule
      }
      if let options = try db.load(ScanOptions.self).first { scanOptions = options }
      interrupted = try db.load(MoveIntent.self)
      drives = try db.load(Location.self)
      shelf = try db.load(ShelfEntry.self).reversed()
      receipts = try db.load(Receipt.self)
      pending = try db.load(Pending.self)
    } catch { alert = error.localizedDescription }
    refresh()
  }
  func refresh() {
    trashRevision &+= 1
    refreshCapacity()
    if let id = current?.id { browse(id) }
  }
  func refreshCapacity() {
    let v = try? home.resourceValues(forKeys: [
      .volumeTotalCapacityKey, .volumeAvailableCapacityKey,
    ])
    guard let total = v?.volumeTotalCapacity, let available = v?.volumeAvailableCapacity,
      total > 0, (0...total).contains(available)
    else {
      capacity = 0
      free = 0
      return
    }
    capacity = Int64(total)
    free = Int64(available)
  }
  func reload() throws {
    guard let journal else {
      throw Problem("Local journal unavailable. Check Application Support permissions.")
    }
    let previousPins = roomPins
    let previousFolders = pinnedFolders
    shelf = try journal.load(ShelfEntry.self).reversed()
    receipts = try journal.load(Receipt.self)
    cleanupReceipt = try journal.load(CleanupReceipt.self).first
    pending = try journal.load(Pending.self)
    cacheDeletions = try journal.load(CacheDeletion.self)
    cloudRemovals = try journal.load(CloudRemoval.self)
    placementControl = try PlacementControl.load(journal)
    roomPolicy = try RoomPolicy.load(journal)
    placements = try journal.load(CloudPlacement.self)
    archivePauses = try journal.load(ArchivePause.self)
    trashRecords = try journal.load(TrashRecord.self).filter(\.canPutBack)
    appArchives = try journal.load(AppArchive.self)
    preferences = try journal.load(PreferencePlan.self)
    jobs = try journal.load(FolderJob.self)
    interrupted = try journal.load(MoveIntent.self)
    drives = try journal.load(Location.self)
    if roomPins != previousPins || pinnedFolders != previousFolders { refreshIdeas() }
  }
  func run(
    _ label: String, cancellationNotice: String = "Cancelled · completed items are in Activity.",
    _ body: @escaping (Control, Journal) throws -> String,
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
        self.comparingManually = false
        self.work = nil
        self.paused = false
        do {
          try self.reload()
          self.notice = try result.get()
          if UserDefaults.standard.bool(forKey: "operationSounds"),
             !NSWorkspace.shared.isVoiceOverEnabled {
            NSSound(named: "Pop")?.play()
          }
          done?()
        } catch is CancellationError {
          self.notice = cancellationNotice
        } catch let failure as ProviderFailure where failure.reason?.temporary == true {
          self.notice = failure.localizedDescription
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
    listingSkipped = 0
    listingError = nil
    readingLocation = false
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
    readingLocation = true
    listingTask = Task.detached {
      let result = Result { try Scan.run([d.url], inside: true) }
      await MainActor.run {
        guard !Task.isCancelled, self.current?.id == id else { return }
        self.readingLocation = false
        switch result {
        case .success(let scan):
          self.listing = scan.files
          self.listingSkipped = scan.skipped
        case .failure(let error):
          self.listingError = error.localizedDescription
        }
      }
    }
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
  func chooseScan(stay: Bool = false) {
    guard idle else { return }
    let picker = NSOpenPanel()
    picker.prompt = "Scan Folder"
    if folderPhase == .waiting || folderIssue != nil { picker.directoryURL = folderTarget }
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
      self.startScan(u, stay: stay, personal: false)
    }
    if let window {
      picker.beginSheetModal(for: window, completionHandler: finish)
    } else {
      picker.begin(completionHandler: finish)
    }
  }
  func scanPersonalFiles() {
    guard idle else { return }
    route = .page(.clean)
    startScan(home, personal: true)
  }

  func scanThisMac() {
    guard idle else { return }
    route = .page(.clean)
    let startDisk = diskTask == nil
    measureStorage()
    startScan(home, mac: true)
    if startDisk, folderLoading { linkedDiskGeneration = diskGeneration }
  }

  func startScan(_ folder: URL, stay: Bool = false, focus: CleanupGroup? = nil, personal: Bool? = nil,
                 mac: Bool? = nil) {
    guard idle else { return }
    guard !scanOptions.excludes(folder) else { alert = "This folder is excluded in Scan Options."; return }
    // Rescans after a move, Put Back or settings change must preserve scope.
    let wide = mac ?? (personal == nil && macScan && folder == selectionRoot)
    let combined = !wide && (personal ?? (personalScan && folder == selectionRoot))
    let exclusions = wide ? LaunchScan.localExclusions(home: folder, excluded: storageExclusions)
      : combined ? storageExclusions : scanOptions.excluded
    guard journal != nil else {
      alert = "Activity database unavailable."
      return
    }
    stopStartupFolder()
    if !stay && route != .page(.organize) && route != .page(.clean) { route = .page(.clean) }
    beginFolderAccess(folder)
    let generation = folderGeneration
    fileFilter = "All"
    personalScan = combined
    macScan = wide
    scanChange = nil
    query = ""
    selectionRoot = folder
    scan = Scan()
    duplicates = [:]
    selected = []
    run(wide ? "Scanning this Mac" : combined ? "Scanning personal folders" : "Scanning \(folder.name)",
        cancellationNotice: "Scan cancelled") { c, db in
      var completed = false
      defer {
        let interrupted = !completed
        DispatchQueue.main.async {
          if interrupted {
            self.endFolderAccess()
            self.scan = Scan()
            self.selectionRoot = nil
            self.personalScan = false
            self.macScan = false
          }
        }
      }
      let scope: PersonalFolders?
      do {
        try Self.checkFolderAccess(folder)
        scope = combined ? try PersonalFolders(home: folder, excluded: exclusions) : nil
      }
      catch is CancellationError { throw CancellationError() }
      catch {
        let issue = error.localizedDescription
        DispatchQueue.main.async { self.folderIssue = issue }
        throw error
      }
      DispatchQueue.main.async { self.folderPhase = .scanning }
      let rootStamp = try Stamp(folder, directory: true)
      let started = Date()
      // Publish only the completed inventory. Partial arrays repeatedly invalidated
      // the table, search index and suggestion tasks on the main actor.
      let result = try Scan.run(scope?.roots ?? [folder], inside: !combined, localOnly: combined || wide,
                                excludedFolders: exclusions, skipDependencies: wide,
                                meter: self.meter(for: generation, control: c)) { _ in
        try c.checkpoint()
      }
      try Task.checkCancellation()
      let snapshot = try ScanHistory.Snapshot(root: rootStamp, mode: wide ? "mac" : combined ? "personal" : "folder",
        exclusions: exclusions, scan: result, inaccessible: scope?.skipped.count ?? 0)
      try check(try Stamp(folder, directory: true).key == rootStamp.key, "The scan folder changed. Scan again.")
      try Task.checkCancellation()
      let metrics = ScanSummary(
        count: result.files.count, skipped: result.skipped,
        milliseconds: Int(Date().timeIntervalSince(started) * 1000))
      var comparison: ScanHistory.Comparison?
      var historyFailed = false
      do {
        var history = try db.load(ScanHistory.self).first ?? ScanHistory()
        comparison = history.record(snapshot)
        try db.transaction {
          try db.save(history)
          try db.save(metrics)
        }
      } catch { historyFailed = true }
      completed = true
      let change = comparison
      DispatchQueue.main.async {
        self.endFolderAccess()
        self.scanChange = change
        self.scan = result
        if let scope {
          if !scope.skipped.isEmpty { self.folderIssue = "Skipped folders · " + scope.skipped.joined(separator: ", ") }
        } else if !wide { self.rememberFolder(folder) }
        self.saveInventory()
        self.summary = metrics
      }
      let skipped = snapshot.skipped > 0 ? " · \(snapshot.skipped) skipped" : ""
      return "Scan complete" + skipped + (historyFailed ? " · History unavailable" : "")
    } done: {
      if focus != .copies { self.compareLocalIfRequested() }
      guard let focus, self.route == .page(.clean), self.selectionRoot == folder,
        self.query.isEmpty, self.fileFilter == "All" else { return }
      if focus == .copies && !self.scan.files.isEmpty {
        self.requestComparison()
      } else {
        self.fileFilter = focus.rawValue
      }
    }
  }
  func requestComparison() {
    guard idle, !scan.files.isEmpty,
      confirm(
        "Compare contents?",
        "Floppy reads files with matching sizes to check for exact duplicates. This may download cloud files. Nothing will be deleted.",
        "Compare")
    else { return }
    if route != .page(.clean) { route = .page(.clean) }
    query = ""
    fileFilter = "Duplicates"
    duplicates = [:]
    compared = false
    findDuplicates()
  }
  func findDuplicates() {
    cancelLocalComparison()
    comparedLocalOnly = false
    let minimum = scanOptions.minimumBytes
    let files = scan.files.filter { $0.size >= minimum }
    guard busy == nil, journal != nil else { return }
    comparingManually = true
    run("Checking exact duplicates") { c, _ in
      var last = Date.distantPast
      let groups = try Scan.duplicates(files, planned: { total in
        DispatchQueue.main.async { if self.control === c { self.comparisonTotal = total } }
      }, progress: { count, _ in
        try c.checkpoint()
        guard Date().timeIntervalSince(last) >= 0.2 else { return }
        last = Date()
        DispatchQueue.main.async {
          guard self.control === c && self.comparingManually else { return }
          self.comparisonBytes = count
          self.progress = self.comparisonStatus
        }
      })
      try c.checkpoint()
      DispatchQueue.main.async {
        self.duplicates = groups
        self.compared = true
        self.saveMatches()
      }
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
      location.connected, r.releasable, r.releaseRequested == nil,
      !drives.contains(where: { $0.sync && r.source.within($0.url) })
    else {
      alert =
        "Reconnect the original destination and check both files. Synced folders cannot be released."
      return
    }
    guard
      confirm(
        "Move original to Trash?",
        "\(r.source.path)\n\nVerified copy: \(r.target.path)\nFloppy will temporarily restore the copy and verify both files first. Confirm both are ordinary, non-sync folders. Trash can sync deletions. Only file data is verified. Keep a separate backup. Space is pending until you empty Trash.",
        "Move to Trash", destructive: true)
    else { return }
    run("Rechecking both versions") { c, db in
      try r.checkRecovery(progress: c.tick)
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
    } done: {
      self.scan.files.removeAll { $0.id == r.source }
      self.duplicates = [:]
    }
  }
  func undoOutput(_ r: Receipt) {
    guard r.createdOutput, r.outputUndone == nil,
          confirm("Undo this output?", "Move only this unmodified output to Trash.\n" + r.target.path,
                  "Move to Trash", destructive: true) else { return }
    let excluded = storageExclusions
    run("Checking output") { control, db in
      try r.undoOutput(db, excluded: excluded, progress: control.tick)
      return "Output moved to Trash · Put Back in Recently Deleted"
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
    let excluded = storageExclusions
    run("Undoing move") { c, db in
      try r.undoMove(db, excluded: excluded, progress: c.tick)
      return "Moved back · check Activity for the restored path"
    } done: {
      if let root = self.selectionRoot, r.source.within(root) || r.target.within(root) {
        self.startScan(root, stay: true)
      }
    }
  }
  var undoable: Receipt? {
    receipts.lazy.filter { ($0.kind == "Organize" || $0.trash != nil) && $0.restored == nil }
      .max { ($0.trashedAt ?? $0.time) < ($1.trashedAt ?? $1.time) }
  }
  var latestTrashBatch: [TrashRecord] {
    guard let latest = trashRecords.max(by: { $0.time < $1.time }) else { return [] }
    if let receipt = undoable, (receipt.trashedAt ?? receipt.time) >= latest.time { return [] }
    return trashRecords.filter { $0.batch == latest.batch }
  }
  func undoLastMove() {
    let batch = latestTrashBatch
    if batch.isEmpty {
      if let r = undoable { undo(r) }
    } else if confirm(
      "Put back \(batch.count == 1 ? "this item" : "\(batch.count) items") from Trash?",
      batch.prefix(5).map(\.original.path).joined(separator: "\n") + (batch.count > 5 ? "\n…" : "")
        + "\n\nExisting files and any cloud copies will stay in place.", "Put Back")
    {
      putBack(batch)
    }
  }
}
