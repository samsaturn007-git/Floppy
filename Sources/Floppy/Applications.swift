import Core
import SwiftUI
import Security

struct Installed: Identifiable, Codable {
  let id: URL
  var size: Int64?
  let bundle: String
  let support: [URL]
  let used: Date?
  var teamID: String?
  var name: String { id.deletingPathExtension().name }
  var running: Bool {
    NSWorkspace.shared.runningApplications.contains { $0.bundleURL?.path == id.path }
  }
  var personal: Bool { id.path.hasPrefix(fm.homeDirectoryForCurrentUser.path + "/") }
  var large: Bool { (size ?? 0) >= 500_000_000 }
  var older: Bool { used.map { $0 < Date().addingTimeInterval(-90 * 86400) } ?? false }
}

enum AppInventory {
  // A matching signing team can reveal shared ownership even when
  // a vendor uses unrelated bundle identifiers. It only adds protection.
  static func signingTeam(_ url: URL) -> String? {
    var code: SecStaticCode?
    var details: CFDictionary?
    let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
    guard SecStaticCodeCreateWithPath(url as CFURL, SecCSFlags(), &code) == errSecSuccess,
          let code, SecCodeCopySigningInformation(code, flags, &details) == errSecSuccess,
          let info = details as? [String: Any],
          let team = info[kSecCodeInfoTeamIdentifier as String] as? String, !team.isEmpty else { return nil }
    return team
  }
  static let folders = [
    URL(fileURLWithPath: "/Applications"), fm.homeDirectoryForCurrentUser.child("Applications"),
  ]
  static func discover(in folders: [URL], library: URL) throws -> [Installed] {
    var apps = [Installed]()
    var seen = Set<URL>()
    for folder in folders {
      guard (try? Stamp(folder, directory: true)) != nil,
        let entries = fm.enumerator(
          at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
          options: [.skipsHiddenFiles, .skipsPackageDescendants])
      else { continue }
      for case let url as URL in entries {
        try Task.checkCancellation()
        guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
          values.isDirectory == true, values.isSymbolicLink != true
        else { continue }
        let isApp = url.pathExtension.lowercased() == "app"
        if isApp || entries.level >= 2 { entries.skipDescendants() }
        guard isApp, seen.insert(url).inserted else { continue }
        let used = try? url.resourceValues(forKeys: [.contentAccessDateKey]).contentAccessDate
        let bundle = Bundle(url: url)?.bundleIdentifier ?? ""
        var support = AppRemoval.paths(
          bundle, name: url.deletingPathExtension().name, library: library, extended: false
        ).map(\.0)
        if AppRemoval.validID(bundle) {
          for relative in MaintenanceEntry.cachePaths(bundle).dropFirst() {
            if let cache = try? library.parent.safeChild(relative), (try? Stamp(cache, directory: true)) != nil {
              support.append(cache)
            }
          }
        }
        apps.append(Installed(id: url, size: nil, bundle: bundle, support: support, used: used, teamID: signingTeam(url)))
      }
    }
    return apps.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
  }

  // Don't follow links or count multiple names for the same allocation twice.
  static func allocated(_ root: URL) throws -> Int64? {
    var total: Int64 = 0
    var seen = Set<ino_t>()
    var info = stat()
    guard lstat(root.path, &info) == 0 else { return nil }
    if info.st_mode & S_IFMT == S_IFREG { return info.st_blocks * 512 }
    let device = info.st_dev
    var incomplete = false
    guard info.st_mode & S_IFMT == S_IFDIR,
      let entries = fm.enumerator(
        at: root, includingPropertiesForKeys: [],
        errorHandler: { _, _ in
          incomplete = true
          return true
        })
    else { return nil }
    for case let url as URL in entries {
      try Task.checkCancellation()
      guard lstat(url.path, &info) == 0 else {
        incomplete = true
        continue
      }
      if info.st_dev != device {
        if info.st_mode & S_IFMT == S_IFDIR { entries.skipDescendants() }
        continue
      }
      guard info.st_mode & S_IFMT == S_IFREG,
        info.st_nlink == 1 || seen.insert(info.st_ino).inserted
      else { continue }
      total += info.st_blocks * 512
    }
    return incomplete ? nil : total
  }
}

extension Model {
  func loadApplications(
    in folders: [URL] = AppInventory.folders,
    library: URL = fm.homeDirectoryForCurrentUser.child("Library")
  ) {
    appGeneration &+= 1
    savedAppsDate = nil
    appTask?.cancel()
    appsChecked = 0
    checkingApps = true
    appTask = Task.detached(priority: .utility) {
      do {
        var apps = try AppInventory.discover(in: folders, library: library)
        let initial = apps
        await MainActor.run { if !Task.isCancelled { self.apps = initial } }
        var last = Date()
        for i in apps.indices {
          apps[i].size = try AppInventory.allocated(apps[i].id)
          if Date().timeIntervalSince(last) > 0.15 {
            let batch = apps
            await MainActor.run {
              guard !Task.isCancelled else { return }
              self.apps = batch
              self.appsChecked = i + 1
            }
            last = Date()
          }
        }
        let result = apps
        await MainActor.run {
          guard !Task.isCancelled else { return }
          self.apps = result
          self.saveSnapshot(.apps) { result }
          self.appsChecked = result.count
          self.checkingApps = false
          self.appTask = nil
        }
      } catch { /* Only cancellation throws. The replacement scan owns the UI. */  }
    }
  }

  func stopApplications() {
    appTask?.cancel()
    appTask = nil
    checkingApps = false
  }
}

enum AppFilter: String, CaseIterable {
  case all = "All Apps"
  case large = "500 MB or More"
  case older = "Older Access"
  case running = "Running"
  case closed = "Closed"
  case personal = "Personal"
  case support = "With App Data"
  case archived = "Archived"
}
enum AppOrder: String, CaseIterable {
  case largest = "Largest First"
  case smallest = "Smallest First"
  case name = "Name"
  case recent = "Recently Accessed"
  case oldest = "Oldest Access"
}
enum AppGroup: String, CaseIterable {
  case none = "None"
  case size = "Size"
  case folder = "Folder"
  case status = "Status"
  case letter = "Initial"
}

struct AppsPage: View {
  @EnvironmentObject var m: Model
  @Local private var compareCaches = false
  @Local private var care = false
  @Local private var backup: Installed?
  @Local private var removal: Installed?
  @Local private var order = AppOrder.largest
  @Local private var grouping = AppGroup.none
  @Local private var running = Set<String>()

  private func updateRunning() {
    running = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleURL?.path })
  }

  private var matches: [Installed] {
    let archives = Set(m.appArchives.map(\.original))
    return m.apps.filter { app in
      guard
        m.query.isEmpty || app.name.localizedCaseInsensitiveContains(m.query)
          || app.bundle.localizedCaseInsensitiveContains(m.query)
      else { return false }
      switch m.appFilter {
      case .all: return true
      case .large: return app.large
      case .older: return app.older
      case .running: return running.contains(app.id.path)
      case .closed: return !running.contains(app.id.path)
      case .personal: return app.personal
      case .support: return !app.support.isEmpty
      case .archived: return archives.contains(app.id)
      }
    }.sorted { a, b in
      switch order {
      case .largest where a.size != b.size: return (a.size ?? -1) > (b.size ?? -1)
      case .smallest where a.size != b.size: return (a.size ?? .max) < (b.size ?? .max)
      case .recent where a.used != b.used:
        return (a.used ?? .distantPast) > (b.used ?? .distantPast)
      case .oldest where a.used != b.used:
        return (a.used ?? .distantFuture) < (b.used ?? .distantFuture)
      default: return a.name.localizedStandardCompare(b.name) == .orderedAscending
      }
    }
  }
  private func group(_ a: Installed) -> String {
    switch grouping {
    case .none: return ""
    case .folder: return (a.id.parent.path as NSString).abbreviatingWithTildeInPath
    case .size: return a.size.map(sizeBand) ?? "Size unavailable"
    case .status: return running.contains(a.id.path) ? "Running" : "Closed"
    case .letter: return String(a.name.prefix(1)).uppercased()
    }
  }

  var body: some View {
    let rows = matches
    VStack(alignment: .leading, spacing: 12) {
      if let date = m.savedAppsDate {
        Label("Saved app sizes · " + date.formatted() + " · Rescan to check for changes", systemImage: "clock.arrow.circlepath")
          .font(.callout).foregroundStyle(FloppyStyle.muted)
      }
      let sizes = rows.compactMap(\.size)
      let count = "\(rows.count) \(rows.count == 1 ? "app" : "apps")"
      let largest = sizes.max() ?? 0
      WorkspaceBanner(
        identity: .page(.apps),
        title: m.checkingApps || sizes.isEmpty ? "Applications" : bytes(sizes.reduce(0, +)) + " in apps",
        detail: m.checkingApps
          ? (m.apps.isEmpty ? "Finding apps…" : "Measured \(m.appsChecked) of \(m.apps.count) apps")
          : sizes.isEmpty ? "App sizes exclude related data."
          : (sizes.count == rows.count ? count : "\(sizes.count) of \(count) measured")
            + " · App data excluded")
      HStack {
        Button("Compare Caches…", systemImage: "chart.bar.xaxis") { compareCaches = true }
          .help("Compare cache sizes across installed apps and review closed apps")
        Button("System Tools…", systemImage: "wrench.and.screwdriver") { care = true }
        Spacer()
        if m.checkingApps {
          ScanIndicator(
            fraction: m.apps.isEmpty || m.appsChecked == 0
              ? nil : Double(m.appsChecked) / Double(m.apps.count))
        }
        if m.checkingApps || !m.apps.isEmpty {
          Button(
            m.checkingApps ? "Stop" : "Rescan",
            systemImage: m.checkingApps ? "stop" : "arrow.clockwise"
          ) {
            if m.checkingApps { m.stopApplications() } else { m.loadApplications() }
          }
        }
        Button("Storage Settings", systemImage: "gearshape") {
          NSWorkspace.shared.open(
            URL(string: "x-apple.systempreferences:com.apple.settings.Storage")!)
        }.labelStyle(.iconOnly).help("Storage Settings")
      }
      HStack {
        ListOptions(filter: $m.appFilter, order: $order, grouping: $grouping)
        Spacer()
        if rows.count != m.apps.count {
          Text("\(rows.count) of \(m.apps.count)").foregroundStyle(.secondary).monospacedDigit()
        }
      }
      if !m.appArchives.isEmpty { ArchivedApps() }
      List {
        ForEach(ResultSection.make(rows, by: grouping == .none ? nil : group)) { section in
          Section {
            ForEach(section.rows) { a in
              DisclosureGroup {
                AppDetails(a: a, backup: $backup, removal: $removal)
              } label: {
                HStack(spacing: 10) {
                  Image(nsImage: NSWorkspace.shared.icon(forFile: a.id.path)).resizable()
                    .frame(width: 32, height: 32)
                  MatchHighlight(a.name, query: m.query).font(.headline).lineLimit(1)
                    .truncationMode(.middle).help(a.id.path)
                  if running.contains(a.id.path) {
                    Text("Running").font(.caption.weight(.medium)).foregroundStyle(FloppyStyle.link)
                      .padding(.horizontal, 7).padding(.vertical, 3)
                      .background(FloppyStyle.jade.opacity(0.11), in: Capsule())
                  }
                  Spacer()
                  VStack(alignment: .trailing, spacing: 4) {
                    Text(a.size.map(bytes) ?? (m.checkingApps ? "Measuring…" : "Unknown"))
                      .monospacedDigit().font(.headline).foregroundStyle(FloppyStyle.ink)
                    if let size = a.size, largest > 0 {
                      UsageBar(fraction: Double(size) / Double(largest), color: FloppyStyle.jade)
                    }
                  }.frame(width: 98, alignment: .trailing)
                  Button("Show in Finder", systemImage: "folder") { reveal(a.id) }
                    .labelStyle(.iconOnly).help("Show in Finder").accessibilityLabel("Show " + a.name + " in Finder")
                }.padding(.vertical, 4)
              }
            }
          } header: {
            if !section.id.isEmpty { Text(section.id + " · " + String(section.rows.count)) }
          }
        }
      }.listSurface().overlay {
        if rows.isEmpty {
          if m.checkingApps {
            Label("Checking applications…", systemImage: "app.dashed")
              .foregroundStyle(FloppyStyle.muted)
          } else if m.apps.isEmpty {
            VStack(spacing: 10) {
              Tile(icon: Page.apps.icon, color: FloppyStyle.jade, size: 42)
              Text("No readable applications found").font(.headline)
              Button("Rescan", systemImage: "arrow.clockwise") { m.loadApplications() }
                .buttonStyle(WorkspaceAction())
            }
          } else {
            VStack(spacing: 10) {
              Label("No matching applications", systemImage: "magnifyingglass").font(.headline)
              Button("Show All Apps") {
                m.query = ""
                m.appFilter = .all
              }.buttonStyle(WorkspaceAction(primary: false))
            }
          }
        }
      }
    }.padding(22).searchScope("Search apps", available: !m.apps.isEmpty)
      .sheet(isPresented: $care) { SystemTools(tab: .updates).sheetStyle() }
      .sheet(isPresented: $compareCaches) { MaintenanceView().sheetStyle() }
      .sheet(item: $removal) { app in RemovalReview(app: app).sheetStyle() }
      .sheet(item: $backup) { app in BackupView(application: app).sheetStyle() }
      .onAppear { updateRunning() }
      .onChange(of: m.restoringSnapshots, initial: true) {
        if m.apps.isEmpty && !m.checkingApps && !m.welcome && !m.restoringSnapshots && m.savedAppsDate == nil { m.loadApplications() }
      }
      .onReceive(
        NSWorkspace.shared.notificationCenter.publisher(
          for: NSWorkspace.didLaunchApplicationNotification)
      ) { _ in updateRunning() }
      .onReceive(
        NSWorkspace.shared.notificationCenter.publisher(
          for: NSWorkspace.didTerminateApplicationNotification)
      ) { _ in updateRunning() }
  }
}

private struct AppDetails: View {
  @EnvironmentObject var m: Model
  let a: Installed
  @Binding var backup: Installed?
  @Binding var removal: Installed?
  @Local private var sizes: [URL: Int64] = [:]
  @Local private var loading = false
  @Local private var checked = false
  @Local private var measurement: Task<Void, Never>?
  @Local private var reset = false
  @Local private var selectedPath: URL?

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(a.id.path).textSelection(.enabled)
      if !a.bundle.isEmpty { Text(a.bundle).foregroundStyle(.secondary) }
      Text("Accessed " + (a.used?.formatted() ?? "unknown") + " · access is not launch history")
        .foregroundStyle(.secondary)
      Text("Updates · " + AppCare.channel(a) + "   ·   " + (Bundle(url: a.id)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Version unknown"))
        .foregroundStyle(.secondary)
      let helpers = AppCare.helpers(a)
      if !helpers.isEmpty {
        Text("Running · " + helpers.joined(separator: ", ") + ". Quit the app and helpers before making changes.")
          .foregroundStyle(FloppyStyle.amber)
      }
      if AppCare.service(a, library: m.home.child("Library")) {
        Text("Login item or service detected. Use the vendor’s uninstaller.").foregroundStyle(FloppyStyle.amber)
      }
      if let related = AppCare.sibling(a, in: m.apps) {
        Text("\(related.name) may share this vendor’s data. Related files are protected.").foregroundStyle(.secondary)
      }
      ActionRows {
        Button("Archive Copy…", systemImage: "archivebox") { m.archiveApp(a) }
          .disabled(!a.eligible || m.busy != nil)
        if a.removable && helpers.isEmpty {
          Button("Reset or Repair…", systemImage: "wrench") { reset = true }.disabled(m.busy != nil)
          Button("Uninstall & Review Data…", systemImage: "trash", role: .destructive) {
            removal = a
          }
          .disabled(m.busy != nil)
        }
        if a.canUninstall,
          let copy = m.appArchives.first(where: {
            $0.original == a.id && $0.trashed == nil && $0.archive.exists
          })
        {
          Button("Remove Archived App Only…", systemImage: "trash", role: .destructive) {
            m.removeApp(a, copy: copy) { m.loadApplications() }
          }.disabled(m.busy != nil)
        }
        if PreferencePlan.valid(a.bundle) {
          Button("Layout Backups…", systemImage: "clock.arrow.circlepath") { backup = a }
            .disabled(m.busy != nil)
        }
      }
      if !a.support.isEmpty {
        HStack {
          Text("Related data").font(.headline)
          Spacer()
          if loading { ProgressView().controlSize(.small) }
          Button("Measure Data") {
            loading = true
            let urls = a.support
            measurement = Task.detached(priority: .utility) {
              let result = urls.reduce(into: [URL: Int64]()) { output, url in
                output[url] = try? AppInventory.allocated(url)
              }
              await MainActor.run {
                guard !Task.isCancelled else { return }
                sizes = result
                checked = true
                loading = false
              }
            }
          }.disabled(loading).help("macOS may ask for access to app data")
        }
        if checked {
          AppDataBreakdown(app: a, sizes: sizes)
        }
        ForEach(a.support, id: \.self) { u in
          HStack {
            Button(u.pathComponents.contains("Caches") ? "Caches" : u.parent.name) {
              selectedPath = selectedPath == u ? nil : u
            }.buttonStyle(.link).help(u.path).accessibilityLabel("Show path for " + u.name)
            Spacer()
            if checked { Text(sizes[u].map(bytes) ?? "Unavailable").monospacedDigit() }
            Button("Reveal in Finder", systemImage: "folder") { reveal(u) }.labelStyle(.iconOnly)
          }
          if selectedPath == u {
            Text(u.path).font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
          }
        }
        Text(
          "Quit the app to review removal. Protected apps and background services may require the vendor’s uninstaller."
        )
        .foregroundStyle(.secondary).font(.callout)
      }
    }.padding(.vertical, 8)
      .sheet(isPresented: $reset) { RemovalReview(app: a, reset: true).sheetStyle() }
      .onDisappear {
        measurement?.cancel()
        loading = false
      }
  }
}

struct AppDataBreakdown: View {
  @Local private var highlight: String?
  let app: Installed
  let sizes: [URL: Int64]
  private struct Part: Identifiable {
    let id: String, bytesUsed: Int64, color: Color
  }
  var body: some View {
    let cache = sizes.filter { $0.key.pathComponents.contains("Caches") }.values.reduce(0, +)
    let data = sizes.values.reduce(0, +) - cache
    let parts = [
      Part(id: "Application", bytesUsed: app.size ?? 0, color: FloppyStyle.jade),
      Part(id: "Caches", bytesUsed: cache, color: FloppyStyle.amber),
      Part(id: "Other data", bytesUsed: data, color: CleanupGroup.copies.color),
    ].filter { $0.bytesUsed > 0 }
    let total = parts.reduce(Int64(0)) { $0 + $1.bytesUsed }
    VStack(alignment: .leading, spacing: 9) {
      HStack {
        Text(bytes(total) + " measured").font(.headline)
        if app.size == nil || sizes.count != app.support.count {
          Text("Partial results").font(.callout).foregroundStyle(.secondary)
        }
      }
      GeometryReader { frame in
        HStack(spacing: 0) {
          ForEach(parts) { part in
            Rectangle().fill(part.color)
              .frame(width: frame.size.width * CGFloat(part.bytesUsed) / CGFloat(max(1, total)))
              .opacity(highlight == nil || highlight == part.id ? 1 : 0.26)
              .onHover { inside in highlight = inside ? part.id : nil }
              .help(part.id + " · " + bytes(part.bytesUsed))
          }
        }.clipShape(Capsule())
      }.frame(height: 9).accessibilityHidden(true)
      HStack(spacing: 14) {
        ForEach(parts) { part in
          VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
              Circle().fill(part.color).frame(width: 8, height: 8)
              Text(part.id)
            }.font(.callout)
            Text(bytes(part.bytesUsed)).monospacedDigit().font(.headline)
          }.accessibilityElement(children: .combine)
            .foregroundStyle(highlight == part.id ? FloppyStyle.link : FloppyStyle.ink)
            .onHover { inside in highlight = inside ? part.id : nil }
        }
      }
    }.padding(12).card()
  }
}
