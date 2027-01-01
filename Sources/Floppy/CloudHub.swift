import AppKit
import Core
import CoreSpotlight
import SwiftUI

@MainActor final class CloudHub: ObservableObject {
  static let shared = CloudHub()
  let disk: CloudDisk
  private let preferences: UserDefaults
  init(disk: CloudDisk = .standard, preferences: UserDefaults = .standard) {
    self.disk = disk
    self.preferences = preferences
    streamReads = preferences.bool(forKey: "cloudStreamReads")
    spotlight = preferences.bool(forKey: "cloudSpotlight")
    restoreOnLaunch = preferences.bool(forKey: "cloudReconnect")
    showInSidebar = preferences.object(forKey: "cloudSidebar") as? Bool ?? true
    showOnDesktop = preferences.object(forKey: "cloudDesktop") as? Bool ?? true
  }
  @Published var restoreOnLaunch: Bool {
    didSet { preferences.set(restoreOnLaunch, forKey: "cloudReconnect") }
  }
  @Published var showInSidebar: Bool {
    didSet { preferences.set(showInSidebar, forKey: "cloudSidebar"); updateLinks() }
  }
  @Published var showOnDesktop: Bool {
    didSet { preferences.set(showOnDesktop, forKey: "cloudDesktop"); updateLinks() }
  }
  @Published private(set) var linkIssue: String?
  @Published private(set) var recovery = DriveRetry()
  @Published private(set) var lastRecovery: Date?
  private var linkGeneration = 0
  private var nextNetworkRefresh = Date.distantPast
  private var missingSince: Date?
  private var requestedEject: Date?
  private var lastHeartbeatRefresh = Date.distantPast
  private var wasRecovering = false

  func updateLinks() {
    guard disk.testKey == nil, let desktop = fm.urls(for: .desktopDirectory, in: .userDomainMask).first else { return }
    let links = DriveLinks(disk: disk, desktop: desktop, name: volume.name)
    let desktopEnabled = connected && showOnDesktop
    let sidebarEnabled = connected && showInSidebar
    linkGeneration += 1
    let generation = linkGeneration
    DriveLinks.queue.async { [weak self] in
      var issues = [String]()
      do { try links.updateSidebar(show: sidebarEnabled) }
      catch { issues.append("Finder sidebar · " + error.localizedDescription) }
      do { try links.updateDesktop(show: desktopEnabled) }
      catch { issues.append("Desktop · " + error.localizedDescription) }
      let problem = issues.isEmpty ? nil : issues.joined(separator: " ")
      DispatchQueue.main.async { [weak self] in
        if self?.linkGeneration == generation { self?.linkIssue = problem }
      }
    }
  }

  func willUnmount(_ url: URL?) {
    if busy == nil, connected, url?.standardizedFileURL.path == disk.mount.standardizedFileURL.path,
       !disk.stoppedMount {
      requestedEject = Date()
    }
  }

  func pauseRecovery() {
    guard busy == nil else { return }
    recovery = DriveRetry()
    preferences.set(true, forKey: "cloudEjected")
    wasRecovering = false
    error = nil
  }
  @Published private(set) var accounts = [DriveAccount]()
  @Published private(set) var volume =
    (try? FinderVolume(UserDefaults.standard.string(forKey: "cloudVolume") ?? "")) ?? .standard
  @Published var openAfterMount = UserDefaults.standard.object(forKey: "cloudOpen") as? Bool ?? true {
    didSet { UserDefaults.standard.set(openAfterMount, forKey: "cloudOpen") }
  }
  @Published var preferredAccount = UserDefaults.standard.string(forKey: "cloudHome") ?? "" {
    didSet { UserDefaults.standard.set(preferredAccount, forKey: "cloudHome") }
  }
  @Published var cacheDays: Int = {
    let days = UserDefaults.standard.integer(forKey: "cloudCacheDays")
    return CloudDisk.cacheDurations.contains(days) ? days : 7
  }() {
    didSet { UserDefaults.standard.set(cacheDays, forKey: "cloudCacheDays") }
  }
  @Published private(set) var connected = false {
    didSet {
      if !connected {
        activity = nil
        localReserveLow = false
        refreshing = false
      }
    }
  }
  @Published private(set) var activity: DriveActivity?
  @Published private(set) var refreshing = false
  @Published private(set) var localReserveLow = false
  @Published private(set) var online = true
  @Published private(set) var busy: String?
  @Published var error: String?
  @Published private(set) var cache: DriveCache?
  @Published private(set) var offlineCopies = [DriveOfflineCopy]()
  @Published private(set) var downloads = [CloudDisk.Download]()
  @Published private(set) var downloadingOffline = false
  @Published private(set) var offlineBudget = UserDefaults.standard.object(forKey: "cloudOfflineGiB") as? Int ?? 4
  @Published private(set) var fileCount = 0
  @Published private(set) var indexing = false
  @Published private(set) var lastIndex: Date?
  @Published private(set) var spotlight: Bool
  @Published var showingWorkspaces = false
  @Published private(set) var workspaces: [DriveWorkspace] = []
  @Published private(set) var workspaceJob: WorkspaceJob?
  @Published private(set) var cloudWorkspaces = [CloudWorkspace]()
  @Published private(set) var streamingGame = false
  @Published private(set) var runningSource: DriveRead?
  @Published var runOutput: String?
  private var gameWorker: Process?
  @Published var editing: ClipSource?
  @Published var preview: CachedPreview?
  @Published var limit = UserDefaults.standard.object(forKey: "cloudLimitGiB") as? Int ?? 8 {
    didSet { UserDefaults.standard.set(limit, forKey: "cloudLimitGiB") }
  }
  @Published private(set) var streamReads: Bool
  @Published private(set) var previousRoute: FinderRoute?
  private var excludedNames = Set<UUID>()
  private var nextPurge = Date.distantPast
  private var heartbeat: DispatchSourceFileSystemObject?
  private var worker: Process?
  private var timer: Timer?
  private var indexWork: Task<Void, Never>?
  private var listing: DriveRead?
  private var offlineDownload: DriveRead?
  private var nextRefresh = Date.distantPast
  private var polling = false
  private var nextCacheRead = Date.distantPast
  private var pendingID: String?
  private var recoveryChecks = [UUID: Date]()

  #if LAYOUT_CHECKS
    func layoutWorkspaces(_ samples: [DriveWorkspace]) {
      workspaces = samples
      if let provider = accounts.first {
        connected = true
        cloudWorkspaces = [CloudWorkspace(sample: provider.id, game: true),
                           CloudWorkspace(sample: provider.id, game: false)]
      }
    }
    func layoutSample(accounts: [DriveAccount], activity: DriveActivity?, online: Bool = true,
                      cache: DriveCache? = nil, downloads: [CloudDisk.Download] = [],
                      localReserveLow: Bool = false) {
      self.localReserveLow = localReserveLow
      self.cache = cache
      self.downloads = downloads
      self.online = online
      self.accounts = accounts
      self.connected = activity != nil
      self.activity = activity
    }
  #endif

  var pending: Int { max(activity?.pending ?? 0, cache?.pending ?? 0) }
  var offlineBytes: Int64 { offlineCopies.reduce(0) { $0 + $1.size } }
  var offline: Bool { !online && accounts.contains { $0.provider != .folder } }
  private var savesPaused: Bool { activity?.issues?.isEmpty == false }
  var needsAttention: Bool {
    localReserveLow || !deniedNames.isEmpty || cache?.conflicts.isEmpty == false || activity?.ranges?.isEmpty == false ||
      offline || savesPaused || (activity?.retrying ?? 0) > 0 || recovery.due != nil || (!connected && pending > 0)
  }
  var shortStatus: String {
    if recovery.due != nil { return offline ? "Offline" : "Reconnecting" }
    if localReserveLow { return "Low disk space" }
    if savesPaused { return offline ? "Offline" : "Saves paused" }
    if !deniedNames.isEmpty { return "Check access" }
    if cache?.conflicts.isEmpty == false { return "Conflict" }
    if (activity?.retrying ?? 0) > 0 { return "Retrying" }
    if pending > 0 { return "\(pending) pending" }
    if activity?.ranges?.isEmpty == false { return "Check streaming" }
    if connected && !offline && activity?.space.values.contains(where: { $0.stale == true }) == true { return "Checking space" }
    if connected { return offline ? "Offline" : "Mounted" }
    return accounts.isEmpty ? "Set Up" : ""
  }
  var status: String {
    if let due = recovery.due {
      if offline { return "Waiting for network" }
      return "Retry at " + due.formatted(date: .omitted, time: .standard)
    }
    if !connected {
      if pending > 0 { return "\(pending) unsent · Mount to resume" }
      return accounts.isEmpty ? "Add an account" : "Ready to mount"
    }
    if offline { return pending > 0 ? "Offline · \(pending) pending" : "Network offline" }
    guard let activity else { return "Upload status unavailable" }
    if savesPaused {
      let action = activity.issues?.values.contains(401) == true ? "Sign in again" : "Saves paused"
      return pending > 0 ? "\(action) · \(pending) pending" : action
    }
    if activity.retrying > 0 { return "\(activity.retrying) awaiting retry · \(pending) pending" }
    if activity.uploading > 0 { return "Uploading \(activity.uploading) · \(pending) pending" }
    if pending > 0 { return "\(pending) pending" }
    if localReserveLow { return "Low disk space" }
    if !deniedNames.isEmpty { return "Check account access" }
    if cache?.conflicts.isEmpty == false { return "Review conflicting edits" }
    if activity.ranges?.isEmpty == false { return "Check streaming support" }
    return "No pending Finder saves"
  }

  var homeAccount: DriveAccount? {
    accounts.first { $0.id.uuidString == preferredAccount }
  }

  func openInFinder(root: Bool = false, account: DriveAccount? = nil) {
    guard connected else { return }
    let folder = root ? nil : (account ?? homeAccount)
    let target = folder.map { disk.mount.appendingPathComponent($0.name, isDirectory: true) } ?? disk.mount
    NSWorkspace.shared.open(target, configuration: .init()) { [weak self] _, failure in
      if failure != nil {
        Task { @MainActor in self?.error = "Couldn’t open this folder in Finder." }
      }
    }
  }

  func rename(_ newVolume: FinderVolume) {
    guard newVolume != volume, busy == nil, !indexing else { return }
    perform("Renaming Cloud Drive…") { [self] in
      let remount = connected
      // A refused eject (open file, pending upload) leaves both names unchanged.
      if remount { try await stop() }
      volume = newVolume
      UserDefaults.standard.set(newVolume.name, forKey: "cloudVolume")
      if remount { try await start(show: false) }
    }
  }

  func networkChanged(online: Bool) {
    let restored = !self.online && online
    self.online = online
    // A Wi-Fi to Ethernet/VPN handoff can stay satisfied the whole time.
    if online && (restored || Date() >= nextNetworkRefresh) { resume() }
  }

  func resume() {
    #if LAYOUT_CHECKS
      if timer == nil { return }
    #endif
    nextNetworkRefresh = Date().addingTimeInterval(10)
    if online { recovery.expedite() }
    poll()
    if connected && online && busy == nil { try? disk.refresh() }
  }

  func retrySaves(_ item: DriveAccount) {
    do {
      try disk.retrySaves(item)
      refreshing = true
    } catch { self.error = error.localizedDescription }
  }

  func refreshDrive() {
    poll()
    guard connected, !refreshing else { return }
    do {
      try disk.refresh()
      refreshing = true
    } catch { self.error = error.localizedDescription }
  }

  private var library: URL { disk.root.parent.child("Workspaces.json") }

  private func loadLibrary() throws -> [DriveWorkspace] {
    guard library.exists else { return [] }
    return try JSONDecoder().decode([DriveWorkspace].self, from: Data(contentsOf: library))
  }

  func updateLibrary(_ entry: DriveWorkspace, remove: Bool = false) throws {
    var list = try loadLibrary()
    list.removeAll { $0.id == entry.id }
    if !remove {
      try check(!list.contains { $0.location.identity == entry.location.identity },
                "This folder is already in Workspaces.")
      list.insert(entry, at: 0)
    }
    try fm.createDirectory(at: library.parent, withIntermediateDirectories: true,
                           attributes: [.posixPermissions: 0o700])
    try JSONEncoder().encode(list).write(to: library, options: .atomic)
    workspaces = list
  }

  func workspaceTask(_ action: @escaping (CloudDisk, WorkspaceJob) throws -> DriveWorkspace) {
    guard busy == nil && !indexing else { return }
    perform("Preparing workspace…") { [self] in
      let drive = disk
      let job = WorkspaceJob { [weak self] message in
        Task { @MainActor in
          if self?.workspaceJob != nil { self?.busy = message }
        }
      }
      workspaceJob = job
      defer { workspaceJob = nil }
      let entry = try await Task.detached(priority: .userInitiated) { try action(drive, job) }.value
      try updateLibrary(entry)
      if connected { refreshDrive() }
    }
  }

  private var cloudLibrary: URL { disk.root.parent.child("CloudWorkspaces.json") }

  private func cloudEntries() throws -> [CloudWorkspace] {
    guard cloudLibrary.exists else { return [] }
    return try JSONDecoder().decode([CloudWorkspace].self, from: Data(contentsOf: cloudLibrary))
  }

  func updateCloudLibrary(_ entry: CloudWorkspace, remove: Bool = false) throws {
    var list = try cloudEntries()
    list.removeAll { $0.id == entry.id }
    if !remove {
      try check(!list.contains { $0.account == entry.account && $0.folder == entry.folder && $0.launcher == entry.launcher },
                "This workspace is already in your library.")
      list.insert(entry, at: 0)
    }
    try JSONEncoder().encode(list).write(to: cloudLibrary, options: .atomic)
    cloudWorkspaces = list
  }

  func playCloud(_ game: CloudWorkspace, openFolder: Bool) {
    guard !streamingGame, busy == nil else { return }
    let drive = disk
    perform("Opening game stream…") { [self] in
      defer { streamingGame = drive.gameDisk.mounted }
      let (process, app) = try await Task.detached { try drive.streamGame(game) }.value
      gameWorker = process
      // A game can block startup on a system privacy dialog. Keep the
      // session controls usable while Launch Services waits for the player.
      Task {
        do {
          _ = try await CloudWorkspace.launchGame(app, folder: drive.streamedFolder, openFolder: openFolder)
        } catch {
          guard gameWorker === process && drive.gameDisk.mounted else { return }
          self.error = error.localizedDescription + " Quit the game and end the stream before retrying with App Only."
        }
      }
    }
  }

  func endStream() {
    let drive = disk.gameDisk
    perform("Closing game stream…") { [self] in
      defer { streamingGame = drive.mounted }
      try check(!NSWorkspace.shared.runningApplications.contains {
        $0.bundleURL?.standardizedFileURL.pathComponents.starts(with: drive.mount.standardizedFileURL.pathComponents) == true
      }, "Quit the game before ending its stream.")
      try await Task.detached {
        try drive.detachStoppedMount()
        try drive.eject()
      }.value
      gameWorker = nil
    }
  }

  func runCloud(_ entry: CloudWorkspace, source: URL) {
    let drive = disk
    perform("Running " + source.name + "…") { [self] in
      let operation = DriveRead()
      runningSource = operation
      runOutput = nil
      defer { runningSource = nil }
      runOutput = try await Task.detached {
        try entry.run(source, disk: drive, operation: operation)
      }.value
    }
  }

  func launch(allowRestore: Bool = true) {
    streamingGame = disk.gameDisk.mounted
    do { cloudWorkspaces = try cloudEntries() }
    catch { self.error = "Couldn’t read cloud workspaces. " + error.localizedDescription }
    do { workspaces = try loadLibrary() }
    catch { self.error = "Couldn’t read Workspaces. " + error.localizedDescription }
    do {
      accounts = try disk.accounts()
      previousRoute = try disk.route(for: accounts)
      if let route = previousRoute { streamReads = route.stream }
      if disk.testKey == nil && disk.mounted {
        let drive = disk, previous = accounts
        Task.detached(priority: .utility) { drive.rememberSubjects(previous) }
      }
      do {
        offlineCopies = try disk.recoverOfflineCopies()
        downloads = try disk.downloads()
      }
      catch { self.error = error.localizedDescription }
      connected = disk.mounted
      if homeAccount == nil && disk.testKey == nil { preferredAccount = "" }
      guard !accounts.isEmpty else { return }
      if connected {
        recovery.mounted()
        if !disk.stoppedMount { updateLinks() }
      }
      monitor()
      if connected && disk.legacyMount {
        error = "This older mount can be accessed by other Mac users. After uploads finish, eject and remount to use a private connection."
      } else if connected && disk.showsRawServer {
        error = "Finder is showing an older connection. After uploads finish, eject and remount to use your drive name."
      }
      if allowRestore && !connected {
        restoreIfNeeded()
      } else if connected && busy == nil && !disk.stoppedMount {
        refreshNames()
      }
    } catch { self.error = error.localizedDescription }
  }

  func restoreIfNeeded() {
    guard restoreOnLaunch, !connected, recovery.due == nil,
      !preferences.bool(forKey: "cloudEjected") else { return }
    connect(show: false)
  }

  private func observeReport() {
    guard heartbeat == nil else { return }
    let fd = open(disk.root.path, O_EVTONLY | O_CLOEXEC | O_NOFOLLOW)
    guard fd >= 0 else { return }
    let events = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
    events.setCancelHandler { close(fd) }
    events.setEventHandler { [weak self] in
      guard let self, connected, busy == nil else { return }
      if let state = disk.activity(), state != activity {
        if state.pending != activity?.pending { nextCacheRead = .distantPast }
        activity = state
        purgeDeniedNames()
      }
    }
    heartbeat = events
    events.resume()
  }

  var searchableAccounts: [DriveAccount] {
    spotlight ? accounts.filter { !deniedNames.contains($0.id) } : []
  }
  private var deniedNames: Set<UUID> {
    Set(accounts.compactMap { item in
      let key = item.id.uuidString
      return activity?.denied?[key] == true || activity?.issues?[key] == 401 ? item.id : nil
    })
  }

  private func purgeDeniedNames() {
    guard spotlight, busy == nil else { return }
    let denied = deniedNames
    excludedNames.formIntersection(denied)
    guard !denied.isSubset(of: excludedNames), nextPurge <= Date() else { return }
    if indexing { cancelRefresh(); return }
    let search = CloudSearch(disk: disk)
    // perform polls again on failure. Back off if Spotlight is unavailable.
    nextPurge = Date().addingTimeInterval(60)
    perform("Removing unavailable filenames…") { [self] in
      fileCount = try await search.exclude(denied)
      excludedNames.formUnion(denied)
      nextPurge = .distantPast
      nextRefresh = Date().addingTimeInterval(900)
    }
  }

  func cancelFolders() {
    do { try disk.cancelListing() } catch { self.error = error.localizedDescription }
  }

  func changeLabel(_ account: DriveAccount, to name: String) {
    guard !indexing else { return }
    let drive = disk
    perform("Saving account label…") { [self] in
      accounts = try await Task.detached { try drive.label(account, as: name) }.value
      nextRefresh = .distantPast
    }
  }

  func changeRoute(model: Model) {
    guard let journal = model.journal, model.idle, model.outstandingPlacements == 0,
      !indexing, busy == nil, pending == 0, downloads.isEmpty, !streamingGame else {
      error = "Finish saves, transfers and downloads first."
      return
    }
    let reviewed = accounts, drive = disk, streaming = streamReads, remount = connected
    let label = volume, days = cacheDays, size = limit
    let action = streaming ? "Cache new reads" : "Stream new reads"
    let impact = reviewed.map { $0.name }.joined(separator: ", ")
    guard confirm(action + "?", "Close files in all accounts. Floppy will briefly mount \(impact) read-only to check your shortcuts. "
      + (remount ? "All accounts will disconnect and reopen together." : "The drive will stay ejected after the check.")
      + " Offline snapshots and paths stay the same. Switch back here at any time.", action),
      accounts == reviewed, remount == connected, !indexing, busy == nil, model.idle else { return }
    perform("Checking Finder access…") { [self] in
      if remount { try await stop() }
      do {
        let receipt = try await Task.detached(priority: .utility) {
          try drive.switchFinder(accounts: reviewed, from: streaming, limit: size, volume: label,
                                 days: days, journal: journal)
        }.value
        previousRoute = receipt
        streamReads = receipt.stream
        preferences.set(streamReads, forKey: "cloudStreamReads")
      } catch {
        if remount && !drive.mounted { try? await start(show: false) }
        throw error
      }
      if remount { try await start(show: false) }
    }
  }

  private func monitor() {
    if accounts.isEmpty {
      timer?.invalidate()
      timer = nil
      return
    }
    observeReport()
    guard timer == nil else { return }
    let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
      Task { @MainActor in self?.poll(background: true) }
    }
    self.timer = timer
    RunLoop.main.add(timer, forMode: .common)
    poll()
  }

  func poll(background: Bool = false) {
    #if LAYOUT_CHECKS
      // The layout harness has synthetic accounts and must never inspect the user's mount.
      if timer == nil { return }
    #endif
    guard busy == nil else { return }
    if streamingGame && !disk.gameDisk.mounted {
      streamingGame = false
      gameWorker = nil
    }
    let now = Date()
    let mounted = disk.mounted
    let stopped = mounted && worker?.isRunning != true && disk.stoppedMount
    var readCache = !background
    if connected && (stopped || !mounted) {
      // Finder's unmount notification may arrive before the helper exits.
      // Never start a second process over the same write-back cache.
      if !stopped {
        if missingSince == nil { missingSince = now }
        if worker?.isRunning == true || disk.ownerRunning || now.timeIntervalSince(missingSince ?? now) < 1 { return }
      }
      let ejected = !stopped && (requestedEject.map { now.timeIntervalSince($0) < 12 } == true
        || (worker?.terminationReason == .exit && worker?.terminationStatus == 0))
      missingSince = nil
      requestedEject = nil
      connected = false
      worker = nil
      cancelRefresh()
      updateLinks()
      readCache = true
      if ejected {
        pauseRecovery()
      } else {
        recovery.interrupted(now: now)
        if stopped {
          // A dead server can leave Finder blocked even when the Mac is offline.
          // Recheck the owner, socket and file system ID immediately before detach.
          let drive = disk
          perform("Releasing stopped drive…") {
            try await Task.detached { try drive.detachStoppedMount() }.value
          }
        }
      }
    } else if mounted && !stopped {
      missingSince = nil
      if !connected {
        connected = true
        recovery.mounted()
        updateLinks()
      }
    }
    if busy == nil && !connected && !accounts.isEmpty && !indexing && recovery.ready(online: !offline)
      && worker?.isRunning != true && !disk.ownerRunning {
      connect(show: false)
      return
    }
    if connected {
      // Check local storage even if the provider still has plenty of quota.
      let free = disk.cache.free
      let low = free >= 0 && free <= (1 << 30) + (1 << 20)
      if low != localReserveLow { localReserveLow = low }
      let live = disk.activity()
      // A stale heartbeat may just mean sleep. Wake the existing helper
      // without killing it or detaching an active writer.
      if live == nil && online && now.timeIntervalSince(lastHeartbeatRefresh) > 30 {
        lastHeartbeatRefresh = now
        try? disk.refresh()
      }
      if live != activity {
        if live?.pending != activity?.pending { readCache = true }
        activity = live
      }
      purgeDeniedNames()
      if refreshing && (!disk.refreshRequest.exists || live == nil) { refreshing = false }
    }
    // Reconcile once per checkpoint on an eligible connection. Automatic
    // recovery can continue a bound session, but never start a new upload.
    if disk.testKey == nil && connected && online && !indexing && !refreshing && !stopped
      && activity?.pending == 0 && pending == 0 && !ConnectionMonitor.shared.expensive {
      let model = Model.shared
      if model.busy == nil && !model.emptyingTrash && !model.welcome,
         let row = model.placements.first(where: {
           $0.canRecheck(model.archivePauses, now: now)
             && recoveryChecks[$0.id] != $0.changed && matchingAccount($0) != nil
         }) {
        recoveryChecks[row.id] = row.changed
        resumePlacement(row, model: model, automatic: true)
        return
      }
    }
    if connected && spotlight && nextRefresh < Date() && !indexing { refreshNames() }
    guard
      readCache
        || (connected && nextCacheRead < Date()
          && ((disk.testKey == nil && Model.shared.route == .page(.cloudDrive))
            || (cache?.pending ?? 0) > 0))
    else { return }
    guard !polling else {
      nextCacheRead = .distantPast
      return
    }
    polling = true
    nextCacheRead = Date().addingTimeInterval(12)
    let root = disk.cache
    Task {
      do {
        cache = try await Task.detached(priority: .utility) { try DriveCache(root: root) }.value
      } catch {
        cache = nil
        self.error = error.localizedDescription
      }
      polling = false
      if nextCacheRead == .distantPast { poll() }
    }
  }

  private func perform(_ label: String, _ action: @escaping () async throws -> Void) {
    guard busy == nil else { return }
    busy = label
    error = nil
    Task {
      do { try await action() }
      catch is CancellationError {
        self.pendingID = nil
      } catch {
        self.error = error.localizedDescription
        self.pendingID = nil
      }
      busy = nil
      monitor()
      poll()
      if let id = pendingID, connected { openResult(id) }
    }
  }

  private func confirmMount() -> Bool {
    confirm(
      "Mount Cloud Drive on this Mac?",
      "Floppy needs its saved Keychain key to unlock the connection. Apps running as you can access mounted files. Edits and deletions sync to the cloud. Floppy retries interruptions until you eject. Manage Finder and Desktop shortcuts under Finder & Spotlight.",
      "Mount Drive")
  }

  func connect(show: Bool = true) {
    guard !connected, !accounts.isEmpty, busy == nil, !show || confirmMount() else { return }
    wasRecovering = recovery.due != nil
    perform(wasRecovering ? "Reconnecting to Finder…" : "Connecting to Finder…") { [self] in try await start(show: show) }
  }
  private func start(show: Bool) async throws {
    let drive = disk
    let size = limit
    let streaming = streamReads
    let label = volume
    let days = cacheDays
    do {
      worker = try await Task.detached {
        try drive.start(limit: size, streamReads: streaming, volume: label, cacheDays: days, interactive: show)
      }.value
    } catch {
      if error is DriveKeyUnavailable {
        recovery = DriveRetry() // user action needed, never repeat a Keychain prompt
      } else {
        recovery.interrupted()
      }
      throw error
    }
    lastRecovery = wasRecovering ? Date() : nil
    wasRecovering = false
    recovery.mounted()
    preferences.set(false, forKey: "cloudEjected")
    missingSince = nil
    requestedEject = nil
    connected = true
    if drive.testKey == nil {
      let previous = accounts
      Task.detached(priority: .utility) { drive.rememberSubjects(previous) }
    }
    updateLinks()
    nextRefresh = .distantPast
    if show && openAfterMount && pendingID == nil { openInFinder() }
  }

  func eject() {
    guard !indexing else {
      error = "Wait for Spotlight to finish refreshing."
      return
    }
    perform("Ejecting…") { [self] in
      try await stop()
      recovery = DriveRetry()
      preferences.set(true, forKey: "cloudEjected")
    }
  }
  private func stop(repairing account: DriveAccount? = nil) async throws {
    try check(!disk.gameDisk.mounted, "Quit the game and choose End Stream in Workspaces first.")
    let drive = disk
    let p = worker
    try await Task.detached {
      if let account { try drive.suspendForSignIn(account) } else { try drive.eject() }
      p?.waitUntilExit()
    }.value
    connected = false
    worker = nil
    updateLinks()
    if recovery.wanted { recovery.interrupted() }
  }

  @Published private(set) var signInURL: URL?

  @Published private(set) var finishingSignIn = false

  private func showBrowser(_ url: URL) -> Bool {
    guard busy != nil else { return false }
    signInURL = url
    busy = "Finish signing in to \(signingInTo) in your browser."
    return NSWorkspace.shared.open(url)
  }
  private var signingInTo = ""

  func add(
    _ item: DriveAccount, endpoint: String, user: String, password: String,
    nextcloudBrowser: Bool, renewing: Bool = false
  ) async throws {
    guard busy == nil, !indexing else {
      throw Problem("Finish the current Cloud Drive task, then try again.")
    }
    try Task.checkCancellation()
    try check(!disk.gameDisk.mounted, "End the game stream before changing accounts.")
    if renewing {
      try check(accounts.contains(item) && item.provider != .folder, "The account has changed. Reopen Cloud Drive.")
    } else { try item.validate(accounts) }
    let drive = disk
    let provider = item.provider
    // Reject an unconfigured build before interrupting any mounted accounts.
    if provider == .google { _ = try GoogleOAuth.bundled() }
    let wasMounted = connected
    signingInTo = provider.rawValue
    busy = "Connecting to \(provider.rawValue)…"
    error = nil
    signInURL = nil
    defer {
      busy = nil
      signInURL = nil
      finishingSignIn = false
      signingInTo = ""
      if !accounts.isEmpty {
        monitor()
        poll()
      }
    }

    var address = endpoint
    var username = user.trimmingCharacters(in: .whitespacesAndNewlines)
    var key = password
    if provider == .nextcloud && nextcloudBrowser {
      let client = try NextcloudLogin(server: endpoint)
      let grant = try await client.authorize { [weak self] url in
        await self?.showBrowser(url) ?? false
      }
      address = grant.endpoint.absoluteString
      username = grant.username
      key = grant.appPassword
      signInURL = nil
    } else if provider.backend == "webdav" {
      let url: URL
      if provider == .nextcloud && !endpoint.contains("/remote.php/") {
        url = try NextcloudLogin.serverRoot(endpoint)
      } else {
        url = try NextcloudLogin.address(endpoint)
      }
      address =
        try provider == .nextcloud
        ? NextcloudLogin.filesURL(url, user: username).absoluteString : url.absoluteString
    }
    try Task.checkCancellation()
    let login = BrowserLogin { [weak self] url in
      DispatchQueue.main.sync { self?.showBrowser(url) ?? false }
    }
    // The mount can refresh OAuth tokens. Stop that writer before changing the same config.
    if connected { try await stop(repairing: renewing ? item : nil) }
    do {
      let updated = try await withTaskCancellationHandler {
        try await Task.detached { [self, address, username, key] in
          let verify: @Sendable () -> Void = { [weak self] in
            Task { @MainActor [weak self] in
              guard let self, !self.finishingSignIn, self.signingInTo == provider.rawValue else {
                return
              }
              self.signInURL = nil
              self.busy = "Checking access to \(provider.rawValue)…"
            }
          }
          if renewing {
            return try drive.renew(item, endpoint: address, user: username, password: key, login: login, verifying: verify)
          }
          return try drive.add(item, endpoint: address, user: username, password: key, login: login, verifying: verify)
        }.value
      } onCancel: {
        login.cancel()
      }
      accounts = updated
      previousRoute = try? drive.route(for: updated)
    } catch {
      signInURL = nil
      if wasMounted {
        finishingSignIn = true
        busy = "Reconnecting your drives…"
        do { try await start(show: false) } catch {
          self.error = "Reconnect Cloud Drive. " + error.localizedDescription
        }
      }
      if provider.browserSignIn { NSApp.activate(ignoringOtherApps: true) }
      throw error
    }
    signInURL = nil
    finishingSignIn = true
    if renewing {
      if drive.testKey == nil, let journal = Model.shared.journal {
        do {
          try drive.withAccountLock(item.id) {
            try CloudPlacement.signedIn(account: item.id, in: journal)
          }
          try Model.shared.reload()
        } catch { self.error = "Sign-in succeeded. Check interrupted transfers in Activity." }
      }
      if !wasMounted && preferences.bool(forKey: "cloudEjected") { return }
    }
    busy = "Mounting \(volume.name)…"
    do { try await start(show: true) } catch {
      // The account was saved and verified. A mount retry must not register it twice.
      self.error =
        "\(item.name) is connected. Choose Mount in Finder to try again. "
        + error.localizedDescription
    }
  }
  func remove(_ item: DriveAccount) {
    guard let active = try? disk.downloads(), !active.contains(where: { $0.account == item.id }) else {
      error = "Finish or discard this account’s partial downloads in Offline copies first."
      return
    }
    if disk.testKey == nil {
      guard let rows = try? Model.shared.journal?.load(CloudPlacement.self),
            !rows.contains(where: { !$0.finished && $0.account == item.id }) else {
        error = "Check unfinished transfers in Activity before disconnecting this account."
        return
      }
    }
    guard !disk.gameDisk.mounted else { error = "End the game stream before disconnecting."; return }
    guard !indexing,
      confirm(
        "Disconnect \(item.name)?",
        "This ejects Cloud Drive, removes this connection and clears its cached copies from this Mac. Files at the provider stay in place. You can also revoke access in the provider’s settings.",
        "Disconnect", destructive: true)
    else { return }
    let drive = disk
    perform("Disconnecting…") { [self] in
      let reconnect = connected
      if connected { try await stop() }
      if spotlight {
        try await CloudSearch(disk: drive).clear()
        fileCount = 0
      }
      accounts = try await Task.detached { try drive.remove(item) }.value
      previousRoute = nil
      if homeAccount == nil && disk.testKey == nil { preferredAccount = "" }
      if accounts.isEmpty {
        recovery = DriveRetry()
      } else if reconnect {
        try await start(show: false)
      }
    }
  }
  func setSpotlight(_ value: Bool) {
    guard !indexing else { return }
    if value {
      spotlight = true
      preferences.set(true, forKey: "cloudSpotlight")
      refreshNames()
    } else {
      perform("Removing Spotlight entries…") { [self] in
        try await CloudSearch(disk: disk).clear()
        spotlight = false
        preferences.set(false, forKey: "cloudSpotlight")
        fileCount = 0
        lastIndex = nil
      }
    }
  }
  func cancelRefresh() {
    indexWork?.cancel()
    listing?.cancel()
  }
  func refreshNames() {
    guard connected, !indexing, spotlight, busy == nil else { return }
    indexing = true
    let search = CloudSearch(disk: disk)
    let sources = accounts
    let operation = DriveRead()
    listing = operation
    indexWork = Task {
      defer {
        indexing = false
        listing = nil
        indexWork = nil
      }
      do {
        let result = try await Task.detached(priority: .utility) {
          try CloudDisk.withoutKeychainPrompts { try search.refreshAvailable(sources, operation: operation) }
        }.value
        try Task.checkCancellation()
        let denied = deniedNames.union(result.denied)
        let allowed = result.files.filter { !denied.contains($0.account) }
        if !denied.isEmpty { _ = try await search.exclude(denied) }
        if result.unavailable.count < sources.count {
          try await search.publish(allowed, accounts: sources)
          lastIndex = Date()
        }
        fileCount = allowed.count
        if !denied.isEmpty {
          self.error = "Spotlight · Access denied. Removed affected filenames. Check your sign-in and folder permissions."
          nextRefresh = Date().addingTimeInterval(900)
        } else if result.unavailable.isEmpty {
          nextRefresh = Date().addingTimeInterval(3 * 3600)
          if self.error?.hasPrefix("Spotlight · ") == true { self.error = nil }
        } else {
          self.error = "Spotlight · Couldn’t refresh " + result.unavailable.joined(separator: ", ")
            + ". Previous names are kept. Retrying in 15 minutes."
          nextRefresh = Date().addingTimeInterval(900)
        }
      } catch is CancellationError {
        nextRefresh = Date().addingTimeInterval(3 * 3600)
      } catch {
        self.error = "Spotlight · " + error.localizedDescription
        nextRefresh = Date().addingTimeInterval(900)
      }
    }
  }

  func openResult(_ id: String) {
    guard spotlight, id.hasPrefix("floppy-drive-") else { return }
    Model.shared.route = .page(.cloudDrive)
    pendingID = id
    guard busy == nil else { return }
    if !connected {
      connect()
      if busy == nil { pendingID = nil }
      return
    }
    pendingID = nil
    let denied = deniedNames
    let search = CloudSearch(disk: disk)
    let sources = accounts
    perform("Opening file…") {
      let url = try await Task.detached {
        guard let file = try search.load().first(where: { $0.id == id }), !denied.contains(file.account) else {
          throw Problem("This result has expired. Refresh Spotlight.")
        }
        return try file.resolve(in: search.disk, accounts: sources)
      }.value
      _ = try await NSWorkspace.shared.open(url, configuration: .init())
    }
  }

  func chooseMovie(play: Bool = false) {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.movie, .video]
    panel.directoryURL = disk.mount
    panel.prompt = play ? "Play Movie" : "Edit Movie"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    guard disk.mounted, url.within(disk.mount), !url.inVault else {
      error = "Choose a movie on the mounted Floppy drive."
      return
    }
    editing = ClipSource(id: url, autoplay: play)
  }

  func previewOffline(_ entry: DriveCache.Entry) {
    let drive = disk
    perform("Preparing offline preview…") { [self] in
      preview = try await Task.detached { try CachedPreview(entry, disk: drive) }.value
    }
  }

  func acknowledge(_ conflict: DriveConflict) {
    guard busy == nil else { return }
    let drive = disk
    perform("Updating conflict history…") { [self] in
      cache = try await Task.detached {
        try drive.acknowledge(conflict)
        return try DriveCache(root: drive.cache)
      }.value
    }
  }

  func saveOffline(_ entry: DriveCache.Entry) {
    let panel = NSSavePanel()
    panel.nameFieldStringValue = entry.file.name
    guard panel.runModal() == .OK, let url = panel.url else { return }
    let drive = disk
    perform("Saving a cached copy…") {
      try await Task.detached { try drive.saveCopy(entry, to: url) }.value
    }
  }

  func setOfflineBudget(_ size: Int) {
    guard busy == nil else { return }
    let available = downloads.reduce(Int64(size) << 30) { max(-1, $0 - $1.source.Size) }
    guard available >= offlineBytes else {
      error = "Remove saved or partial copies before lowering the offline budget."
      return
    }
    offlineBudget = size
    UserDefaults.standard.set(size, forKey: "cloudOfflineGiB")
  }

  func keepOffline() {
    guard connected, online, busy == nil,
      let url = choose("Keep Offline", directories: false, files: true,
                       initialDirectory: disk.mount).first, busy == nil, connected
    else { return }
    download { try $0.keepOffline(url, limit: $1, operation: $2) }
  }

  func resumeDownload(_ job: CloudDisk.Download) {
    guard connected, online, busy == nil else { return }
    download { try $0.resumeDownload(job, limit: $1, operation: $2) }
  }

  func discardDownload(_ job: CloudDisk.Download) {
    guard busy == nil, confirm("Discard the partial download of \(job.filename)?",
      "The original in \(job.name) stays online.", "Discard Download", destructive: true) else { return }
    let drive = disk
    perform("Discarding partial download…") { [self] in
      try await Task.detached { try drive.discardDownload(job) }.value
      downloads = try drive.downloads()
    }
  }

  private func download(_ action: @escaping (CloudDisk, Int64, DriveRead) throws -> Void) {
    let drive = disk
    let budget = Int64(offlineBudget) << 30
    let operation = DriveRead()
    downloadingOffline = true
    offlineDownload = operation
    perform("Downloading and verifying…") { [self] in
      defer {
        downloadingOffline = false
        offlineDownload = nil
        do {
          downloads = try drive.downloads()
          offlineCopies = try drive.offlineCopies()
        } catch { self.error = error.localizedDescription }
      }
      try await Task.detached { try action(drive, budget, operation) }.value
    }
  }

  func cancelOfflineDownload() { offlineDownload?.cancel() }

  func openOffline(_ copy: DriveOfflineCopy) {
    do {
      try check(NSWorkspace.shared.open(disk.offlineFile(copy)), "Couldn’t open the offline copy.")
    } catch { self.error = error.localizedDescription }
  }

  func removeOffline(_ copy: DriveOfflineCopy) {
    guard confirm(
      "Remove this offline copy?", "This removes the downloaded snapshot from this Mac."
        + (copy.digest == nil ? " Floppy first reads " + bytes(copy.size) + " from the cloud to check this older copy." : ""),
      "Remove Offline Copy", destructive: true)
    else { return }
    let drive = disk
    perform("Removing offline copy…") { [self] in
      try await Task.detached { try drive.removeOfflineCopy(copy) }.value
      offlineCopies = try drive.offlineCopies()
    }
  }

  func offload(_ items: [Item], to account: DriveAccount, model: Model, plan: RoomReview? = nil, explicitRoot: URL? = nil,
               approve: ((String, String) -> Bool)? = nil) {
    guard model.archivePause(account.id)?.blocks(automatic: false) != true else {
      model.notice = "This account requested a pause. Check Activity for the next attempt."
      return
    }
    let total = CloudFit.total(items)
    func currentRoot() -> URL? { explicitRoot ?? model.selectionRoot }
    func currentScope() -> String { currentRoot().flatMap { try? RoomPolicy.scope($0) } ?? "" }
    let scope = currentScope()
    let rules = model.roomPolicy
    let pinned = model.roomPins
    let protectedPaths = protectedForPlanning(model)
    let initial = choices(items, model: model, scope: scope, manual: plan == nil, move: plan?.move == true)
      .first { $0.account == account }
    func available() -> Bool {
      guard model.idle, model.journal != nil, currentScope() == scope, !scope.isEmpty,
            model.roomPolicy == rules, plan == nil || plan?.scope == scope,
            protectedForPlanning(model) == protectedPaths,
            !items.contains(where: { model.roomPins.contains($0.url) }) else { return false }
      return choices(items, model: model, scope: scope, manual: plan == nil, move: plan?.move == true)
        .contains { $0.account == account && $0.allowed && (plan?.matches($0) ?? true)
          && $0.fit.free == initial?.fit.free && $0.queued == initial?.queued }
    }
    guard let root = currentRoot(), available() else {
      model.notice = "Check Cloud Drive and available space before transferring files."
      return
    }
    let reviewedPolicy = model.storageExclusions
    let subject = items.count == 1 ? items[0].name : "\(items.count) files"
    let title = "Send \(subject) to \(account.name)?"
    guard let journal = model.journal else { return }
    do { try PlacementControl.require(account.provider.rawValue, move: plan?.move == true, in: journal) }
    catch { model.notice = error.localizedDescription; return }
    let movesEnabled = (try? PlacementControl.load(journal).stage(account.provider.rawValue)) == .move
    let canMove = movesEnabled && !items.contains { model.duplicates[$0.url] != nil }
    let info = "\(account.provider.rawValue) · \(bytes(total)) with \(bytes(CloudFit.reserve(total))) in reserve. "
      + "Floppy uploads to a new folder in Floppy Archive and downloads the files again to verify them. Copy keeps the originals."
      + (canMove ? "\n\nMove leaves Finder shortcuts and puts verified originals in Trash. Shortcuts need Cloud Drive mounted. Space stays in use until you empty Trash. Restore from Recently Deleted."
         : !movesEnabled ? "\n\nThis provider allows verified copies only. Your originals stay here."
         : "\n\nThis selection includes exact duplicates. Review keepers in Free Up Space before moving them.")
    let move: Bool
    if let plan {
      guard !plan.move || canMove else {
        model.notice = "Check duplicate keepers before moving these files."
        return
      }
      move = plan.move
    } else if let approve {
      guard approve(title, info) else { return }
      move = false
    } else {
      let alert = NSAlert()
      alert.messageText = title
      alert.informativeText = info
      alert.addButton(withTitle: "Copy & Verify")
      alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
      if canMove { alert.addButton(withTitle: "Move & Keep Shortcuts").hasDestructiveAction = true }
      switch alert.runModal() {
      case .alertFirstButtonReturn: move = false
      case .alertThirdButtonReturn where canMove: move = true
      default: return
      }
    }
    guard available(), currentRoot() == root, model.storageExclusions == reviewedPolicy,
          !move || !items.contains(where: { model.duplicates[$0.url] != nil }) else {
      model.notice = "The folder or account changed. Review the selection again."
      return
    }
    let batch = plan?.batch ?? UUID()
    let protected = model.protectedLocations
    let keepers = Set(model.duplicates.keys)
    transfer(account, model: model, recovering: false, rescan: move ? root : nil,
             review: plan) { db in
      try check(try RoomPolicy.load(db) == rules && RoomPolicy.scope(root) == scope,
                "Folder or account policy changed. Review the plan again.")
      if let plan {
        guard let disk = RoomVolume.read(root, policy: rules), disk.id == plan.volume
        else { throw Problem("Reconnect the original disk and review again.") }
        for file in items {
          if let reason = RoomSource.reason(file, device: disk.device, excluded: ScanExclusions(protectedPaths),
              pinned: pinned, keepers: keepers, ignored: rules.ignored) {
            throw Problem(file.name + " · " + reason)
          }
        }
      }
      let names = Set(items.map { $0.name.lowercased() })
      try check(names.count == items.count, "Select files with different names for this upload.")
      let rows = try items.map {
        try CloudPlacement(file: $0, root: root, batch: batch, account: account.id, accountName: account.name,
                           provider: account.provider.rawValue, move: move, protected: protected, planningScope: plan?.scope)
      }
      try db.transaction {
        try PlacementControl.require(account.provider.rawValue, move: move, in: db)
        let active = try db.load(CloudPlacement.self).filter { !$0.finished }
        let keys = Set(items.map { $0.stamp.key })
        try check(keys.count == items.count && !active.contains { keys.contains($0.stamp.key) },
                  "A selected file is already queued. Review Activity.")
        for row in rows { try db.save(row) }
      }
      return rows
    }
  }

  func matchingAccount(_ row: CloudPlacement) -> DriveAccount? {
    accounts.first { $0.id == row.account && $0.name == row.accountName && $0.provider.rawValue == row.provider }
  }

  func resumePlacement(_ row: CloudPlacement, model: Model, automatic: Bool = false) {
    if automatic && !row.canRecheck(model.archivePauses) { return }
    if row.phase != .retiring && model.archivePause(row.account)?.blocks(automatic: automatic) == true {
      if !automatic { model.notice = "Wait for the account pause to end in Activity." }
      return
    }
    guard !row.finished, model.idle, model.journal != nil, busy == nil, !indexing,
          connected, online, let account = matchingAccount(row) else {
      model.notice = "Reconnect the original account and finish other transfers first."
      return
    }
    if row.resumable && !automatic {
      guard confirm("Resume \(row.source.name) in \(account.name)?",
        "Floppy checks the online copy first. An expired upload or a server without part support may need the entire file again. Your original stays here.",
        "Resume Upload") else { return }
    }
    if !row.mayHaveUploaded {
      guard fits(size: row.stamp.size).contains(where: { $0.account == account && $0.fits }) else {
        model.notice = "Check available space and pending saves in Cloud Drive."
        return
      }
      guard confirm("Copy \(row.source.name) to \(account.name)?",
        "Floppy will upload and verify \(bytes(row.stamp.size)). The original will stay here.",
        "Copy & Verify") else { return }
    }
    guard model.idle, busy == nil, matchingAccount(row) == account else { return }
    transfer(account, model: model, recovering: true, automatic: automatic, rescan: nil) { _ in [row] }
  }

  private func transfer(_ account: DriveAccount, model: Model, recovering: Bool, automatic: Bool = false, rescan: URL?, review: RoomReview? = nil,
                        prepare: @escaping (Journal) throws -> [CloudPlacement]) {
    let drive = disk
    let protected = model.protectedLocations
    let plannedPolicy = model.roomPolicy
    let blocked = protectedForPlanning(model)
    busy = "Checking files in \(account.name)…"
    model.run("Verifying cloud copies") { control, db in
      defer {
        Task { @MainActor in
          self.busy = nil
          self.nextRefresh = .distantPast
          self.refreshDrive()
        }
      }
      control.networkJob = true
      return try drive.withArchiveLock(account: account) { archive in
        if !recovering { try ArchivePause.check(account.id, in: db) }
        let rows = try prepare(db)
        if !recovering {
          DispatchQueue.main.async { model.placements.insert(contentsOf: rows, at: 0) }
        }
        var remaining = rows.reduce(Int64(0)) { RoomEstimate.add($0, $1.stamp.size) }
        let own = Set(rows.map(\.id))
        var moved = 0
        for var row in rows {
          try Task.checkCancellation()
          let reviewed = row
          func validateSource() throws {
            let rules = try RoomPolicy.load(db)
            let scope = try RoomPolicy.scope(reviewed.root)
            try check(rules == plannedPolicy && rules.permits(account.id, scope: scope, manual: reviewed.planningScope == nil)
                      && (reviewed.planningScope == nil || reviewed.planningScope == scope),
                      "Folder or destination policy changed. Keep the original and review again.")
            let file = try Item(reviewed.source)
            try check(RoomChoice.compatible([file], account: account, policy: rules)
                      && !ScanExclusions(blocked).covers(file.url.path) && RoomSource.closed(file.url),
                      "Close the file and check its name, size and folder permissions.")
            if reviewed.planningScope != nil {
              try check(!rules.ignored.contains(RoomPolicy.token(file.url)) && !RoomSource.insideProject(file.url),
                        "This file is excluded from the plan.")
            }
          }
          try row.execute(in: db, backend: archive, protected: protected, recovering: recovering,
                          automatic: automatic, preflight: {
            try validateSource()
            let report = try drive.freshSpace(account, progress: control.tick)
            let fit = CloudFit.ranked([account], size: remaining, report: report).first
            let reserved = RoomEstimate.reserved(try db.load(CloudPlacement.self), account: account.id, excluding: own)
            if let review, reviewed.id == rows.first?.id {
              try check(fit?.free == review.free && reserved == review.queued,
                        "Quota or queue changed. Your original stays here. Review Activity.")
            }
            try check(try drive.mounted && drive.accounts().contains(account) && fit?.fits == true
                      && RoomEstimate.fits(remaining, free: fit?.free ?? 0, queued: reserved)
                      && DriveCache(root: drive.cache).pending == 0,
                      "Check the connection, pending saves and available space. Resume in Activity.")
            try validateSource()
          }, beforeRetiring: { target in
            if review?.reopen == true {
              let approved = DispatchQueue.main.sync {
                Self.reviewReopen(source: reviewed.source, target: target, account: account.name)
              }
              if !approved { return false }
            }
            try validateSource()
            try check(try drive.mounted && drive.activity()?.pending == 0 && DriveCache(root: drive.cache).pending == 0,
                      "Wait for Finder saves. Your original was kept.")
            return true
          }, progress: control.tick) { update in
            DispatchQueue.main.async { model.updatePlacement(update) }
          }
          if row.trashID != nil { moved += 1 }
          remaining -= row.stamp.size
        }
        if rows.first?.phase == .retiring { return "Checked the move · see Recently Deleted" }
        if moved > 0 { return "\(rows.count) verified · \(moved) in Trash · space still in use" }
        return "\(rows.count) verified · originals kept"
      }
    } done: {
      model.refreshCapacity()
      if let rescan { model.startScan(rescan, stay: true) }
    }
  }

  private static func reviewReopen(source: URL, target: URL, account: String) -> Bool {
    reveal(target)
    let alert = NSAlert()
    alert.messageText = "Check the verified copy in Finder"
    alert.informativeText = "Open \(target.path) in \(account). After you check it, you can replace \(source.path) with a shortcut and move the original to Trash."
    alert.addButton(withTitle: "Keep Both").keyEquivalent = "\r"
    alert.addButton(withTitle: "Move Original to Trash").hasDestructiveAction = true
    return alert.runModal() == .alertSecondButtonReturn
  }

  func removeReviewed(_ file: DriveFile, from account: DriveAccount,
                      approval: CloudDisk.RemovalReview, keeper: CloudDisk.KeeperProof?, model: Model) {
    guard accounts.contains(account), online, pending == 0, busy == nil, !indexing, model.idle,
          let db = model.journal else { return }
    let drive = disk
    perform("Checking online removal…") { [self] in
      defer { try? model.reload() }
      if connected {
        try await stop()
        recovery = DriveRetry()
        preferences.set(true, forKey: "cloudEjected")
      }
      try await Task.detached {
        try drive.removeReviewed(file, account: account, approval: approval, journal: db, keeper: keeper)
      }.value
      model.notice = "Online removal confirmed · check the provider for quota and recovery"
    }
  }

  func keepOffline(_ file: DriveFile, in account: DriveAccount) {
    guard account.id == file.account, accounts.contains(account), connected, online, busy == nil,
          DriveFile.allowed(file.relative) else { return }
    let url = disk.mount.appendingPathComponent(account.name + "/" + file.relative, isDirectory: false)
    download { try $0.keepOffline(url, limit: $1, operation: $2) }
  }

  func release(_ files: [DriveCache.Download], model: Model) {
    guard !files.isEmpty, connected, pending == 0, busy == nil, model.idle else { return }
    let drive = disk, reviewed = accounts
    perform("Removing local downloads…") { [self] in
      defer { nextCacheRead = .distantPast; model.refreshCapacity() }
      try await Task.detached { try drive.releaseDownloads(files, accounts: reviewed) }.value
      cache = try DriveCache(root: drive.cache)
      model.notice = "Local downloads removed · online files kept"
    }
  }

  func restorePlacement(_ row: CloudPlacement, model: Model) {
    guard row.finished, model.idle, model.journal != nil, busy == nil, !indexing, online,
          let account = matchingAccount(row), let folder = choose("Restore Here").first,
          confirm("Restore \(row.source.name) from \(account.name)?",
                  "Download and verify \(bytes(row.stamp.size)) in \(folder.path). Occupied names are numbered. The online copy stays in place.",
                  "Restore Copy"),
          model.idle, busy == nil, !indexing, online, matchingAccount(row) == account else { return }
    let drive = disk
    let protected = model.protectedLocations
    busy = "Restoring from \(account.name)…"
    model.run("Restoring cloud copy") { control, db in
      defer { Task { @MainActor in self.busy = nil } }
      control.networkJob = true
      return try drive.withArchiveLock(account: account) { backend in
        try check(try db.entry(CloudPlacement.self, id: row.id) == row, "The transfer record changed.")
        try ArchivePause.check(account.id, in: db)
        let receipt = try backend.restore(row, into: folder, protected: protected, progress: control.tick)
        try db.save(receipt)
        return "Verified restore · " + receipt.target.name
      }
    }
  }

  func stopTracking(_ row: CloudPlacement, model: Model) {
    guard model.idle, busy == nil, let db = model.journal, !row.finished,
          confirm("Stop tracking \(row.source.name)?",
            "Remove the transfer from Activity. Files on this Mac, in Trash and at the provider will stay in place. Check both locations before starting a new copy.",
            "Stop Tracking", destructive: true) else { return }
    do {
      try disk.withAccountLock(row.account) {
        try db.transaction {
          try check(try db.entry(CloudPlacement.self, id: row.id) == row, "The transfer changed. Refresh Activity.")
          try db.remove(row.id)
        }
        disk.forgetSession(row)
      }
      try model.reload()
    } catch { model.alert = error.localizedDescription }
  }

  func prepareQuit() -> Bool {
    if disk.gameDisk.mounted {
      Model.shared.route = .page(.cloudDrive)
      showingWorkspaces = true
      error = "Quit the game and choose End Stream before closing Floppy."
      return false
    }
    guard !connected && busy == nil && editing == nil && !indexing else {
      Model.shared.route = .page(.cloudDrive)
      if connected && busy == nil && editing == nil && !indexing {
        do {
          try disk.eject()
          connected = false
          updateLinks()
          return true
        } catch { self.error = error.localizedDescription }
      }
      let alert = NSAlert()
      alert.messageText = "Finish Cloud Drive activity before quitting"
      alert.informativeText =
        error ?? "Close the editor and wait for account activity and saves to finish."
      alert.runModal()
      return false
    }
    return true
  }
}
