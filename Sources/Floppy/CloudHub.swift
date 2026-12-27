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
    restoreOnLaunch = preferences.object(forKey: "cloudReconnect") as? Bool ?? true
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
        refreshing = false
      }
    }
  }
  @Published private(set) var activity: DriveActivity?
  @Published private(set) var refreshing = false
  @Published private(set) var online = true
  @Published private(set) var busy: String?
  @Published var error: String?
  @Published private(set) var cache: DriveCache?
  @Published private(set) var offlineCopies = [DriveOfflineCopy]()
  @Published private(set) var downloadingOffline = false
  @Published private(set) var offlineBudget = UserDefaults.standard.object(forKey: "cloudOfflineGiB") as? Int ?? 4
  @Published private(set) var fileCount = 0
  @Published private(set) var indexing = false
  @Published private(set) var lastIndex: Date?
  @Published private(set) var spotlight = UserDefaults.standard.bool(forKey: "cloudSpotlight")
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
  @Published var streamReads = UserDefaults.standard.bool(forKey: "cloudStreamReads") {
    didSet { UserDefaults.standard.set(streamReads, forKey: "cloudStreamReads") }
  }
  private var worker: Process?
  private var timer: Timer?
  private var indexWork: Task<Void, Never>?
  private var listing: DriveRead?
  private var offlineDownload: DriveRead?
  private var nextRefresh = Date.distantPast
  private var polling = false
  private var nextCacheRead = Date.distantPast
  private var pendingID: String?

  #if LAYOUT_CHECKS
    func layoutWorkspaces(_ samples: [DriveWorkspace]) {
      workspaces = samples
      if let provider = accounts.first {
        connected = true
        cloudWorkspaces = [CloudWorkspace(sample: provider.id, game: true),
                           CloudWorkspace(sample: provider.id, game: false)]
      }
    }
    func layoutSample(accounts: [DriveAccount], activity: DriveActivity?) {
      self.accounts = accounts
      self.connected = activity != nil
      self.activity = activity
    }
  #endif

  var pending: Int { max(activity?.pending ?? 0, cache?.pending ?? 0) }
  var offlineBytes: Int64 { offlineCopies.reduce(0) { $0 + $1.size } }
  var offline: Bool { !online && accounts.contains { $0.provider != .folder } }
  var needsAttention: Bool {
    offline || (activity?.retrying ?? 0) > 0 || recovery.due != nil || (!connected && pending > 0)
  }
  var shortStatus: String {
    if recovery.due != nil { return offline ? "Offline" : "Reconnecting" }
    if (activity?.retrying ?? 0) > 0 { return "Retrying" }
    if pending > 0 { return "\(pending) pending" }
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
    if activity.retrying > 0 { return "\(activity.retrying) awaiting retry · \(pending) pending" }
    if activity.uploading > 0 { return "Uploading \(activity.uploading) · \(pending) pending" }
    if pending > 0 { return "\(pending) pending" }
    return "No uploads queued"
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

  func launch() {
    streamingGame = disk.gameDisk.mounted
    do { cloudWorkspaces = try cloudEntries() }
    catch { self.error = "Couldn’t read cloud workspaces. " + error.localizedDescription }
    do { workspaces = try loadLibrary() }
    catch { self.error = "Couldn’t read Workspaces. " + error.localizedDescription }
    do {
      accounts = try disk.accounts()
      do { offlineCopies = try disk.recoverOfflineCopies() }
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
      if !connected && recovery.due == nil && restoreOnLaunch && !preferences.bool(forKey: "cloudEjected") {
        connect(show: false)
      } else if connected && busy == nil && !disk.stoppedMount {
        refreshNames()
      }
    } catch { self.error = error.localizedDescription }
  }

  private func monitor() {
    if accounts.isEmpty {
      timer?.invalidate()
      timer = nil
      return
    }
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
      if refreshing && (!disk.refreshRequest.exists || live == nil) { refreshing = false }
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
      "Apps running as you can access mounted files. Edits and deletions sync to the cloud. Floppy retries interruptions until you eject. Manage Finder and Desktop shortcuts under Finder & Spotlight.",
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
        try drive.start(limit: size, streamReads: streaming, volume: label, cacheDays: days)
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
  private func stop() async throws {
    try check(!disk.gameDisk.mounted, "Quit the game and choose End Stream in Workspaces first.")
    let drive = disk
    let p = worker
    try await Task.detached {
      try drive.eject()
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
    nextcloudBrowser: Bool
  ) async throws {
    guard busy == nil, !indexing else {
      throw Problem("Finish the current Cloud Drive task, then try again.")
    }
    try Task.checkCancellation()
    try check(!disk.gameDisk.mounted, "End the game stream before changing accounts.")
    try item.validate(accounts)
    let drive = disk
    let provider = item.provider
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
    if connected { try await stop() }
    do {
      let updated = try await withTaskCancellationHandler {
        try await Task.detached { [self, address, username, key] in
          try drive.add(item, endpoint: address, user: username, password: key, login: login) {
            Task { @MainActor [weak self] in
              guard let self, !self.finishingSignIn, self.signingInTo == provider.rawValue else {
                return
              }
              self.signInURL = nil
              self.busy = "Checking access to \(provider.rawValue)…"
            }
          }
        }.value
      } onCancel: {
        login.cancel()
      }
      accounts = updated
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
    busy = "Mounting \(volume.name)…"
    do { try await start(show: true) } catch {
      // The account was saved and verified. A mount retry must not register it twice.
      self.error =
        "\(item.name) is connected. Choose Mount in Finder to try again. "
        + error.localizedDescription
    }
  }
  func remove(_ item: DriveAccount) {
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
      UserDefaults.standard.set(true, forKey: "cloudSpotlight")
      refreshNames()
    } else {
      perform("Removing Spotlight entries…") { [self] in
        try await CloudSearch(disk: disk).clear()
        spotlight = false
        UserDefaults.standard.set(false, forKey: "cloudSpotlight")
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
          try search.refreshAvailable(sources, operation: operation)
        }.value
        try Task.checkCancellation()
        if result.unavailable.count < sources.count {
          try await search.publish(result.files, accounts: sources)
          lastIndex = Date()
        }
        fileCount = result.files.count
        if result.unavailable.isEmpty {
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
    let search = CloudSearch(disk: disk)
    let sources = accounts
    perform("Opening file…") {
      let url = try await Task.detached {
        guard let file = try search.load().first(where: { $0.id == id }) else {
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
    guard Int64(size) << 30 >= offlineBytes else {
      error = "Remove offline copies before lowering the budget below \(bytes(offlineBytes))."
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
    let drive = disk
    let budget = Int64(offlineBudget) << 30
    let operation = DriveRead()
    downloadingOffline = true
    offlineDownload = operation
    perform("Downloading offline copy…") { [self] in
      defer {
        downloadingOffline = false
        offlineDownload = nil
      }
      try await Task.detached {
        try drive.keepOffline(url, limit: budget, operation: operation)
      }.value
      offlineCopies = try drive.offlineCopies()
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
      "Remove this offline copy?", "This removes the downloaded snapshot from this Mac.",
      "Remove Offline Copy", destructive: true)
    else { return }
    let drive = disk
    perform("Removing offline copy…") { [self] in
      try await Task.detached { try drive.removeOfflineCopy(copy) }.value
      offlineCopies = try drive.offlineCopies()
    }
  }

  func offload(_ items: [Item], to account: DriveAccount, model: Model) {
    guard model.idle, model.journal != nil, busy == nil, !indexing, !items.isEmpty,
      let root = model.selectionRoot, account.provider != .folder, accounts.contains(account),
      confirm(
        "Move \(items.count) files to \(account.name)?",
        "Floppy verifies each upload, leaves a Finder shortcut with the original name, and moves the original to Trash. Open the shortcut while Cloud Drive is mounted. Empty Trash to reclaim the space, or use Recently Deleted to put the original back.",
        "Offload & Keep Shortcut", destructive: true), model.idle, busy == nil
    else { return }
    let drive = disk
    let batch = UUID()
    let sync = model.drives.filter(\.sync).map(\.url)
    let size = limit
    let streaming = streamReads
    let label = volume
    let days = cacheDays
    busy = "Moving files to \(account.name)…"
    model.run("Verifying cloud copies") { control, db in
      var started: Process?
      defer {
        let process = started
        Task { @MainActor in
          if let process {
            self.worker = process
            self.recovery.mounted()
            self.preferences.set(false, forKey: "cloudEjected")
            self.connected = true
            self.updateLinks()
          }
          self.busy = nil
          self.nextRefresh = .distantPast
          self.refreshDrive()
        }
      }
      let parts = try RemovalPart.files(items, root: root, knownSync: sync)
      let names = Set(items.map { $0.name.lowercased() })
      try check(names.count == items.count, "Select files with different names for this upload.")
      if !drive.mounted {
        try control.tick(0, "Mounting Cloud Drive")
        started = try drive.start(limit: size, streamReads: streaming, volume: label, cacheDays: days)
      }
      for (part, file) in zip(parts, items) {
        let cloud = try drive.upload(file, to: account, batch: batch, progress: control.tick)
        let target = try drive.shortcutTarget(cloud, size: file.size, progress: control.tick)
        try TrashRecord.move(part, title: file.name, batch: batch, db: db,
                             cloudPath: cloud, shortcutTo: target)
      }
      return "\(parts.count) Finder shortcuts created · originals in Trash"
    } done: {
      model.startScan(root, stay: true)
    }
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
