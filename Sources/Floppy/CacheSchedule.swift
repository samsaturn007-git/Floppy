import Core
import SwiftUI

struct CacheDeletion: Codable, Identifiable {
  var id = UUID()
  let date: Date
  let title: String
  let size: Int64
  let batch: UUID
}

// The cache list is fixed. npm projects require a separate per-project
// selection and a match against their saved identity and lockfile.
enum CacheTool: String, CaseIterable, Codable, Identifiable {
  case npm = ".npm/_cacache"
  case brew = "Library/Caches/Homebrew/downloads"
  case pip = "Library/Caches/pip"
  case go = "Library/Caches/go-build"
  case yarn = "Library/Caches/Yarn"
  case swiftPM = "Library/Caches/org.swift.swiftpm"
  case cocoapods = "Library/Caches/CocoaPods"
  case cargo = ".cargo/registry/cache"
  case uv = ".cache/uv"
  var id: String { rawValue }
  var title: String {
    switch self {
    case .npm: "npm packages"
    case .brew: "Homebrew downloads"
    case .pip: "pip packages"
    case .go: "Go builds"
    case .yarn: "Yarn packages"
    case .swiftPM: "Swift packages"
    case .cocoapods: "CocoaPods"
    case .cargo: "Cargo packages"
    case .uv: "uv packages"
    }
  }
  func active(_ names: Set<String>) -> Bool {
    switch self {
    case .npm, .yarn:
      return !names.isDisjoint(with: ["node", "npm", "pnpm", "npx", "yarn", "yarnpkg", "corepack"])
    case .brew: return !names.isDisjoint(with: ["brew", "ruby", "curl"])
    case .go: return !names.isDisjoint(with: ["go", "gofmt", "compile", "gopls"])
    case .swiftPM: return !names.isDisjoint(with: ["swift", "swift-build", "swift-package", "swift-frontend", "xcode", "xcodebuild"])
    case .cocoapods: return !names.isDisjoint(with: ["ruby", "pod", "xcode", "xcodebuild"])
    case .cargo: return !names.isDisjoint(with: ["cargo", "rustc", "rustup", "rust-analyzer"])
    case .pip, .uv: return names.contains { $0.hasPrefix("python") || $0.hasPrefix("pip") || $0 == "uv" }
    }
  }
  static func processes() throws -> Set<String> {
    // Use only executable names, never command arguments or environment data.
    let p = Process(), pipe = Pipe()
    p.executableURL = URL(fileURLWithPath: "/bin/ps")
    p.arguments = ["-A", "-o", "comm="]
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    try p.run()
    let result = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    try check(p.terminationStatus == 0 && !result.isEmpty, "Couldn’t verify running tools.")
    return Set(String(decoding: result, as: UTF8.self).split(separator: "\n").map {
      (($0.trimmingCharacters(in: .whitespaces) as NSString).lastPathComponent).lowercased()
    })
  }
  func review(home: URL, excluded: [URL], running: Set<String>, now: Date) throws -> MaintenanceEntry {
    try check(!active(running), "Tool in use")
    let path = try home.safeChild(rawValue)
    let snapshot = try MaintenanceEntry.Snapshot.read(path, home: home, excluded: excluded)
    try check(snapshot.size > 0 && now.timeIntervalSince(snapshot.latest) >= 7 * 86400,
              "Empty or changed in the last seven days")
    return MaintenanceEntry(id: path, title: title, bundle: nil, size: snapshot.size,
                            snapshot: snapshot, note: "Idle for at least a week")
  }
}

struct ScheduledProject: Codable, Hashable, Identifiable {
  let id: URL
  let directoryKey: String
  let manifest: Stamp
  let lockfile: Stamp

  init?(_ entry: MaintenanceEntry) {
    guard let review = entry.project else { return nil }
    id = entry.id
    directoryKey = review.tree.directory.key
    manifest = review.manifest
    lockfile = review.lockfile
  }

  func review(home: URL, excluded: [URL], now: Date) throws -> MaintenanceEntry {
    let review = try ProjectCleanup.inspect(id, home: home, excluded: excluded, now: now)
    try check(directoryKey == review.tree.directory.key && manifest == review.manifest
      && lockfile == review.lockfile, "Project or lockfile changed. Review the schedule.")
    return MaintenanceEntry(id: id, title: id.parent.name + " · node_modules", bundle: nil,
                            size: review.modules.size, snapshot: review.modules, note: "", project: review)
  }
}

// Approve one cache path for one installed copy. Rebuild the candidates at
// run time so a stale plan alone can never supply a removal path.
struct ScheduledAppCache: Codable, Identifiable, Hashable {
  let id: URL
  let app: URL
  let bundle: String
  let installation: Stamp
  var name: String { app.deletingPathExtension().name }

  static func candidates(home: URL, excluded: [URL], inventory: [Installed]) -> [Self] {
    let groups = Dictionary(grouping: inventory, by: { $0.bundle.lowercased() })
    var options = [Self]()
    for item in inventory where !Task.isCancelled {
      guard groups[item.bundle.lowercased()]?.count == 1, MaintenanceEntry.eligible(item.bundle),
        let stamp = try? Stamp(item.id, directory: true) else { continue }
      for path in MaintenanceEntry.cachePaths(item.bundle) {
        guard let url = try? home.safeChild(path), (try? Stamp(url, directory: true)) != nil,
          !url.isSync, !url.inVault, !ScanExclusions.overlaps(url, excluded)
        else { continue }
        options.append(Self(id: url, app: item.id, bundle: item.bundle, installation: stamp))
      }
    }
    let counts = Dictionary(grouping: options, by: { $0.id.path.lowercased() })
    return options.filter { counts[$0.id.path.lowercased()]?.count == 1 }
  }

  static func running(_ bundle: String) -> Bool {
    NSWorkspace.shared.runningApplications.contains {
      $0.bundleIdentifier?.caseInsensitiveCompare(bundle) == .orderedSame ||
        $0.bundleIdentifier?.lowercased().hasPrefix(bundle.lowercased() + ".") == true
    }
  }

  func reviewed(home: URL, excluded: [URL], now: Date) throws -> (MaintenanceEntry, RemovalPart) {
    let snapshot = try MaintenanceEntry.Snapshot.read(id, home: home, excluded: excluded)
    let entry = MaintenanceEntry(id: id, title: name, bundle: bundle, size: snapshot.size,
                                 snapshot: snapshot, note: "")
    try check(snapshot.size > 0 && CacheReviewLevel.standard.allows(entry, now: now), "Recent or empty cache")
    let part = try entry.removal(home: home, excluded: excluded)
    try check(try Stamp(app, directory: true) == installation, "App changed during review.")
    return (entry, part)
  }
  func removal(home: URL, excluded: [URL], now: Date) throws -> RemovalPart {
    try reviewed(home: home, excluded: excluded, now: now).1
  }
}

struct CacheSchedule: Codable, Identifiable {
  enum Frequency: String, CaseIterable, Codable {
    case weekly = "Weekly"
    case low = "Daily below 20 GB"
    var interval: TimeInterval { self == .weekly ? 7 * 86400 : 86400 }
  }
  struct Record: Codable, Identifiable {
    var id = UUID()
    let date: Date
    var message: String
  }
  var id = UUID()
  var frequency = Frequency.weekly
  var tools = Set<CacheTool>()
  var projects: [ScheduledProject]?
  var appCaches: [ScheduledAppCache]?
  var homeIdentity: String?
  var enabled = false
  var dryRun: Bool?
  var approval: String?
  var thresholdGB: Int?
  var permanent: Bool? // Missing in earlier plans, which always use Trash.

  func matchesHome(_ folder: URL) -> Bool {
    guard let homeIdentity else { return false }
    return (try? Location.fingerprint(folder)) == homeIdentity
  }
  var cadence: String { frequency == .weekly ? "Weekly" : "Daily below \(thresholdGB ?? 20) GB" }
  var next = Date.distantFuture
  var records = [Record]()

  func due(at now: Date, free: Int64, capacity: Int64) -> Bool {
    enabled && (!tools.isEmpty || projects?.isEmpty == false || appCaches?.isEmpty == false)
      && next <= now && capacity > 0 && (0...capacity).contains(free)
      && (frequency == .weekly || free < Int64(min(100, max(1, thresholdGB ?? 20))) * 1_000_000_000)
  }
  mutating func activate(_ tools: Set<CacheTool>, frequency: Frequency, now: Date,
                         home: URL = fm.homeDirectoryForCurrentUser, projects: [ScheduledProject] = [],
                         appCaches: [ScheduledAppCache] = [], dryRun: Bool = true,
                         thresholdGB: Int = 20, exclusions: Set<String> = []) {
    self.permanent = false
    self.dryRun = dryRun
    self.thresholdGB = thresholdGB
    homeIdentity = try? Location.fingerprint(home)
    self.projects = projects
    self.appCaches = appCaches
    self.tools = tools
    self.frequency = frequency
    enabled = homeIdentity != nil && (!tools.isEmpty || !projects.isEmpty || !appCaches.isEmpty)
    next = now.addingTimeInterval(frequency.interval)
    approval = signature(exclusions)
    enabled = enabled && approved(exclusions)
  }
  mutating func reserve(at now: Date) {
    next = now.addingTimeInterval(frequency.interval)
    records.insert(Record(date: now, message: "Started · check Activity if interrupted"), at: 0)
    records = Array(records.prefix(20))
  }
}

extension Model {
  @discardableResult func saveSchedule(_ schedule: CacheSchedule) -> Bool {
    guard let journal else { alert = "Activity database unavailable."; return false }
    do {
      try journal.save(schedule)
      cacheSchedule = schedule
      return true
    } catch { alert = error.localizedDescription; return false }
  }

  func disableSchedule() {
    var plan = cacheSchedule
    plan.enabled = false
    if saveSchedule(plan), busy == "Scheduled cache cleanup" { cancel() }
  }

  func runScheduledCaches(now: Date = Date()) {
    guard !welcome, busy == nil, panel == nil, !editingSchedule, !emptyingTrash, !folderLoading, !comparingLocal,
      cacheSchedule.due(at: now, free: free, capacity: capacity) else { return }
    var plan = cacheSchedule
    guard plan.matchesHome(home), plan.approved(storageExclusions) else {
      plan.enabled = false
      plan.records.insert(.init(date: now, message: "Stopped · rules or exclusions changed. Review and enable again."), at: 0)
      plan.records = Array(plan.records.prefix(20))
      saveSchedule(plan)
      return
    }
    guard CacheConditions.current(self).ready else { return }
    plan.reserve(at: now)
    // Save the next due date before starting. Waking from sleep or restarting
    // after a partial batch must never repeat a run.
    // Reserve once across app processes. A stale copy must never overwrite
    // a newer approval or run a job already reserved by another window.
    guard let journal else { return }
    do {
      try journal.transaction {
        guard let saved = try journal.entry(CacheSchedule.self, id: plan.id),
              saved.enabled, saved.next == cacheSchedule.next, saved.approval == plan.approval,
              saved.approved(storageExclusions) else { throw Problem("Schedule changed. Reopen the plan.") }
        try journal.save(plan)
      }
      cacheSchedule = plan
    } catch { alert = error.localizedDescription; return }
    let home = home, excluded = protectedLocations, tools = plan.tools
    let batch = plan.records[0].id, projects = plan.projects ?? [], caches = plan.appCaches ?? []
    run("Scheduled cache cleanup") { c, db in
      let result = CacheSchedule.execute(tools, home: home, excluded: excluded, now: now,
                                         batch: batch, control: c, db: db, projects: projects, appCaches: caches,
                                         dryRun: plan.dryRun != false, eligible: {
        DispatchQueue.main.sync {
          guard let saved = try? db.entry(CacheSchedule.self, id: plan.id) else { return false }
          return saved.enabled && saved.matchesHome(home) && saved.records.first?.id == batch
            && saved.approval == plan.approval && saved.approved(self.storageExclusions)
            && self.cacheSchedule.enabled && CacheConditions.current(self).ready
            && (plan.frequency == .weekly || (home.free >= 0 && home.free < Int64(plan.thresholdGB ?? 20) * 1_000_000_000))
        }
      })
      DispatchQueue.main.async {
        do {
          try db.transaction {
            guard var latest = try db.entry(CacheSchedule.self, id: plan.id),
                  latest.records.first?.id == batch else { return }
            latest.records[0].message = result
            try db.save(latest)
            self.cacheSchedule = latest
          }
        } catch { self.alert = "Couldn’t save the schedule result. Check Recently Deleted." }
      }
      return result
    }
  }
}

struct CacheScheduleView: View {
  @EnvironmentObject var m: Model
  @Environment(\.dismiss) private var dismiss
  @Local private var dryRun = true
  @Local private var limit = 20
  @Local private var preview = ""
  @Local private var previewing = false
  @Local private var frequency = CacheSchedule.Frequency.weekly
  @Local private var chosen = Set<CacheTool>()
  @Local private var estimates = [CacheTool: Int64]()
  @Local private var measuring = true
  private enum Section { case tools, apps, projects }
  @Local private var section = Section.tools
  @Local private var caches = [ScheduledAppCache]()
  @Local private var approvedCaches = Set<ScheduledAppCache>()
  @Local private var projects = [ScheduledProject]()
  @Local private var selected = Set<ScheduledProject>()
  @Local private var projectSizes = [URL: Int64]()

  private var count: Int { chosen.count + selected.count + approvedCaches.count }
  private func estimate() {
    guard let db = m.journal else { return }
    let home = m.home, exclusions = m.protectedLocations, tools = chosen, apps = approvedCaches, projects = selected
    previewing = true
    Task {
      let result = await Task.detached(priority: .background) {
        CacheSchedule.execute(tools, home: home, excluded: exclusions, now: Date(), batch: UUID(),
          control: Control(), db: db, projects: Array(projects), appCaches: Array(apps))
      }.value
      if tools == chosen && apps == approvedCaches && projects == selected { preview = result }
      previewing = false
    }
  }
  private var detail: String {
    switch section {
    case .tools: "Floppy skips active tools and caches changed in the last seven days. Rebuilding may require downloads."
    case .apps: "Floppy skips open apps, changed installations and caches modified in the last seven days. Sizes are checked when due."
    case .projects: "Approve individual node_modules folders idle for 30 days. A change to the lockfile or manifest requires a new review."
    }
  }

  @ViewBuilder private var appOptions: some View {
    if caches.isEmpty {
      if measuring { ProgressView("Checking apps…") }
      else { ContentUnavailableView("No eligible caches", systemImage: "app.dashed") }
    }
    ForEach(caches) { cache in
      Toggle(isOn: Binding(get: { approvedCaches.contains(cache) }, set: { value in
        if value { approvedCaches.insert(cache) } else { approvedCaches.remove(cache) }
      })) {
        VStack(alignment: .leading) {
          Text(cache.name).font(.headline)
          Text(cache.id.path).lineLimit(2).truncationMode(.middle).help(cache.id.path)
            .font(.callout).foregroundStyle(.secondary)
        }
      }
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 11) {
      HStack {
        Text("Scheduled cache cleanup").font(.title2.bold())
        Spacer()
        if m.cacheSchedule.enabled {
          Button("Turn Off") { m.disableSchedule(); if !m.cacheSchedule.enabled { dismiss() } }
        }
      }
      HStack {
        Picker("Frequency", selection: $frequency) {
          Text("Weekly").tag(CacheSchedule.Frequency.weekly)
          Text("Daily below").tag(CacheSchedule.Frequency.low)
        }.pickerStyle(.segmented).labelsHidden()
        Picker("Limit", selection: $limit) {
          ForEach(SpaceMonitor.thresholds, id: \.self) { Text("\($0) GB").tag($0) }
        }.disabled(frequency == .weekly).labelsHidden().frame(width: 90)
        Toggle("Dry run only", isOn: $dryRun)
          .onChange(of: dryRun) {
            if !dryRun { chosen = [.go]; approvedCaches = []; selected = []; section = .tools }
          }
      }
      Text("While open, on AC after 5 idle minutes. Reviews postpone runs. Scan exclusions apply.")
        .font(.callout).foregroundStyle(.secondary)
      Picker("Cleanup targets", selection: $section) {
        Text("Tool caches (\(chosen.count))").tag(Section.tools)
        Text("App caches (\(approvedCaches.count))").tag(Section.apps)
        Text("npm projects (\(selected.count))").tag(Section.projects)
      }.labelsHidden().pickerStyle(.segmented)
      .disabled(!dryRun)
      Text(dryRun ? detail : "Only verified Go package archives idle for 7 days move to Trash. Up to 100 per run. Rebuild with Go.")
        .fixedSize(horizontal: false, vertical: true).foregroundStyle(FloppyStyle.muted)
      ScrollView {
        VStack(alignment: .leading, spacing: 11) {
          if section == .apps {
            appOptions
          } else if section == .projects {
            if projects.isEmpty {
              if measuring { ProgressView("Checking projects…") }
              else {
                ContentUnavailableView("No eligible projects", systemImage: "folder.badge.gearshape",
                  description: Text("Scan a local npm project in Free Up Space, then open this schedule again."))
              }
            }
            ForEach(projects) { project in
              Toggle(isOn: Binding(get: { selected.contains(project) }, set: { value in
                if value { selected.insert(project) } else { selected.remove(project) }
              })) {
                VStack(alignment: .leading) {
                  Text(project.id.path).lineLimit(2).truncationMode(.middle).help(project.id.path)
                  Text(projectSizes[project.id].map(bytes) ?? "Saved project · checked when due")
                    .font(.callout).foregroundStyle(.secondary)
                }
              }
            }
          } else {
            ForEach(CacheTool.allCases.filter { dryRun || $0 == .go }) { tool in
              HStack(spacing: 12) {
                Toggle(tool.title, isOn: Binding(get: { chosen.contains(tool) }, set: { value in
                  if value { chosen.insert(tool) } else { chosen.remove(tool) }
                })).labelsHidden()
                VStack(alignment: .leading, spacing: 2) {
                  Text(tool.title).font(.headline)
                  Text("~/" + tool.rawValue).foregroundStyle(.secondary).font(.callout)
                }
                Spacer()
                Text(measuring ? "Checking…" : estimates[tool].map(bytes) ?? "Skip now")
                  .font(.callout).foregroundStyle(.secondary).monospacedDigit()
              }
            }
          }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(15)
      }.scrollWhenNeeded().frame(height: m.cacheSchedule.records.isEmpty ? 164 : 112).card().id(section)
      if !m.cacheSchedule.records.isEmpty {
        ScrollView {
          VStack(alignment: .leading, spacing: 6) {
            ForEach(m.cacheSchedule.records) { run in
              Text(run.date.formatted(date: .abbreviated, time: .shortened) + " · " + run.message)
                .font(.callout).foregroundStyle(.secondary)
            }
          }.frame(maxWidth: .infinity, alignment: .leading)
        }.scrollWhenNeeded().frame(height: 48)
      }
      HStack {
        Button(previewing ? "Checking…" : "Dry Run Now") { estimate() }
          .disabled(measuring || previewing || count == 0 || m.busy != nil)
        Text(preview.isEmpty ? (m.cacheSchedule.enabled
             ? "Next check " + m.cacheSchedule.next.formatted(date: .abbreviated, time: .shortened)
             : "Preview runs now and leaves all files in place.") : preview)
          .font(.callout).foregroundStyle(.secondary).lineLimit(2)
      }
      HStack {
        let size = chosen.reduce(Int64(0)) { $0 + (estimates[$1] ?? 0) }
        let extra = selected.reduce(Int64(0)) { $0 + (projectSizes[$1.id] ?? 0) }
        Text(approvedCaches.isEmpty
             ? "\(chosen.count + selected.count) selected · \(bytes(size + extra)) measured"
             : "\(chosen.count + selected.count + approvedCaches.count) selected · checked when due").font(.callout)
        Spacer()
        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
        Button(m.cacheSchedule.enabled ? "Update Plan…" : "Enable…") {
          let apps = caches.filter { approvedCaches.contains($0) }
          let paths = CacheTool.allCases.filter { chosen.contains($0) }.map { "~/" + $0.rawValue }
            + apps.map { $0.name + " · " + $0.id.path }
          let approved = projects.filter { selected.contains($0) }
          var plan = m.cacheSchedule
          plan.activate(chosen, frequency: frequency, now: Date(), home: m.home, projects: approved,
                        appCaches: apps, dryRun: dryRun, thresholdGB: limit, exclusions: m.storageExclusions)
          guard plan.enabled else { m.alert = "Unable to verify the rule. Review the selected paths."; return }
          let first = plan.next.formatted(date: .abbreviated, time: .shortened)
          let question = dryRun ? "Schedule a dry run?" : "Allow automatic moves to Trash?"
          let when = frequency == .weekly ? "Weekly" : "Daily below \(limit) GB"
          let effect = dryRun ? "Measure only. No files will move." : "Only verified Go archives will move to Trash. Use Put Back to recover them."
          guard confirm(question, effect + "\n\(when) starting \(first). Requires AC and five idle minutes.\n\n"
            + (paths + approved.map { $0.id.path }).joined(separator: "\n"), "Approve Schedule", destructive: !dryRun) else { return }
          if m.saveSchedule(plan) { dismiss() }
        }.disabled((chosen.isEmpty && selected.isEmpty && approvedCaches.isEmpty) || measuring || m.busy != nil)
      }
    }.padding(20).frame(width: 610)
      .onChange(of: chosen) { preview = "" }
      .onChange(of: selected) { preview = "" }
      .onChange(of: approvedCaches) { preview = "" }
      .onAppear {
        limit = m.cacheSchedule.thresholdGB ?? 20
        dryRun = m.cacheSchedule.dryRun != false || !m.cacheSchedule.approved(m.storageExclusions)
        m.editingSchedule = true
        projects = m.cacheSchedule.projects ?? []
        selected = Set(projects)
        chosen = m.cacheSchedule.tools
        caches = m.cacheSchedule.appCaches ?? []
        approvedCaches = Set(caches)
        if chosen.isEmpty && !caches.isEmpty { section = .apps }
        else if chosen.isEmpty && !selected.isEmpty { section = .projects }
        frequency = m.cacheSchedule.frequency
      }
      .onDisappear { m.editingSchedule = false }
      .task {
        #if !LAYOUT_CHECKS
        let home = m.home, excluded = m.protectedLocations, files = m.scan.files
        let worker = Task.detached(priority: .utility) {
          var values = [CacheTool: Int64]()
          let apps = (try? AppInventory.discover(in: AppInventory.folders, library: home.child("Library"))) ?? []
          let available = ScheduledAppCache.candidates(home: home, excluded: excluded, inventory: apps)
          let rows = (try? MaintenanceEntry.idleProjects(home: home, files: files, excluded: excluded, now: Date())) ?? []
          guard let running = try? CacheTool.processes() else { return (values, rows, available) }
          for tool in CacheTool.allCases where !Task.isCancelled {
            values[tool] = try? tool.review(home: home, excluded: excluded, running: running, now: Date()).size
          }
          return (values, rows, available)
        }
        let result = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
        guard !Task.isCancelled else { return }
        estimates = result.0
        for cache in result.2 {
          if let i = caches.firstIndex(where: { $0.id.path == cache.id.path }) {
            if caches[i] != cache { approvedCaches.remove(caches[i]); caches[i] = cache }
          } else { caches.append(cache) }
        }
        for entry in result.1 {
          guard let project = ScheduledProject(entry) else { continue }
          if let i = projects.firstIndex(where: { $0.id == project.id }) {
            if projects[i] != project { selected.remove(projects[i]); projects[i] = project }
          } else { projects.append(project) }
          projectSizes[entry.id] = entry.size
        }
        #endif
        measuring = false
      }
  }
}
