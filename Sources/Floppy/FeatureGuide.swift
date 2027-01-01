import SwiftUI

extension Page {
  var purpose: String {
    switch self {
    case .overview: "Check disk usage, start a scan, copy files or restore a backup."
    case .clean: "Scan a folder or this Mac. Review duplicates, large files, screenshots, recordings and old downloads."
    case .organize: "Search and sort scanned files, preview names, organize folders or plan a migration."
    case .cloudDrive: "Connect Google Drive, Dropbox, OneDrive, Box or WebDAV. Manage Finder, Spotlight, offline copies and workspaces."
    case .activity: "Check transfer history, resume interrupted copies, restore files and undo moves."
    case .spaceMap: "Explore storage by size with an interactive map and a list of folders."
    case .shared: "Send or receive encrypted files and open browser recovery tools."
    case .deleted: "Review Trash and put files back in their original folders."
    case .apps: "Compare application sizes and caches, archive an app or review an uninstall."
    case .automations: "Watch Downloads, organize with rules and schedule cleanup or offline copies."
    case .agents: "Review requests and control which local assistants can access your files."
    }
  }
}

struct FeatureGuide: View {
  enum Target {
    case page(Page), tools(Model.ToolPage), desktop(DesktopUtilities.Tab), maintenance(MaintenanceScope)
    case ring, system(SystemTools.Tab), history(Int), panel(Panel), scanOptions, schedule, sample, room, cloud, settings(SettingsSection)
  }
  struct Entry: Identifiable {
    let title, detail, icon: String
    let target: Target
    let keywords: String
    var id: String { title }
    init(_ title: String, _ detail: String, _ icon: String, _ target: Target, _ keywords: String = "") {
      self.title = title
      self.detail = detail
      self.icon = icon
      self.target = target
      self.keywords = keywords
    }
    func matches(_ query: String) -> Bool {
      rank(for: query) != nil
    }
    func rank(for query: String) -> Int? {
      let terms = query.split(whereSeparator: \.isWhitespace)
      func containsTerms(_ label: String) -> Bool {
        terms.allSatisfy { label.localizedStandardContains(String($0)) }
      }
      if title.localizedCaseInsensitiveCompare(query) == .orderedSame { return 0 }
      if containsTerms(title) { return 1 }
      if containsTerms(title + " " + detail) { return 2 }
      return containsTerms(title + " " + detail + " " + keywords) ? 3 : nil
    }
  }
  struct Section: Identifiable {
    let id: String
    var entries: [Entry]
    init(_ title: String, _ entries: [Entry]) { id = title; self.entries = entries }
  }
  static let sections = [
    Section("Workspaces", Page.navigationOrder.map { Entry($0.rawValue, $0.purpose, $0.icon, .page($0)) }),
    Section("Storage & cleanup", [
      Entry("Try Sample", "Practice cleanup and recovery with invented data.", "play.circle", .sample),
      Entry("Scan Options", "Choose exclusions, duplicate checks and minimum file sizes.", "slider.horizontal.3", .scanOptions),
      Entry("Make room", "Set a space goal and compare transfer destinations.", "externaldrive", .room),
      Entry("Cloud space", "Compare available storage across connected accounts.", "icloud", .cloud),
      Entry("App caches", "Measure browser and application caches for review.", "rectangle.stack", .maintenance(.apps)),
      Entry("Developer", "Review build caches, package downloads and idle npm projects.", "hammer", .maintenance(.tools), "node_modules Xcode"),
      Entry("System Data", "Inspect backups, archives and simulators in read-only mode.", "internaldrive", .maintenance(.system)),
      Entry("Schedule Cleanup", "Review or change recurring cache cleanup.", "calendar", .schedule),
      Entry("Free space history", "Inspect individual readings on the storage graph.", "chart.xyaxis.line", .history(0)),
      Entry("Widget & alerts", "Set a low-space warning or a weekly cleanup reminder.", "bell", .history(2))
    ]),
    Section("Files & drives", [
      Entry("Action Ring", "Open Quick Actions and Desktop Utilities from any app. Tab switches rings. Use arrows and Return or press 1 to 8.", "circle.hexagongrid", .ring, "shortcut global keyboard"),
      Entry("Quick Actions", "Choose files to copy, move, rename, verify, encrypt, compress or share.", "circle.hexagongrid",
            .tools(.actions), ToolCommand.allCases.map { $0.rawValue + " " + $0.effect }.joined(separator: " ")),
      Entry("Media & PDF tools", "Choose an image, video, audio file or PDF in Quick Actions to edit, convert or redact it.", "film",
            .tools(.actions), ToolCommand.studio.effect + " " + ToolCommand.docs.effect),
      Entry("Find files", "Search by name, source or date, or recognize text in images and PDFs.", "text.viewfinder", .tools(.find), "OCR"),
      Entry("File Shelf", "Collect references to files for later use.", "tray.full", .tools(.shelf)),
      Entry("Connect a Drive", "Add a disk, network folder or private vault.", "externaldrive.badge.plus", .panel(.connect)),
      Entry("Restore Files", "Choose a recovery source and review what to restore.", "clock.arrow.circlepath", .panel(.restore))
    ]),
    Section("Mac & desktop", [
      Entry("Live status", "Read CPU, GPU, memory, storage, battery and network activity. Inspect processes.", "waveform.path.ecg", .history(3), "RAM system load cycles health"),
      Entry("Appearance and colors", "Choose separate themes for Light Mode and Dark Mode. Select System to switch automatically with macOS.", "paintpalette", .settings(.appearance), "colour contrast preferences green AMOLED automatic switch macOS light theme dark theme storage colors " + ColorTheme.allCases.map { $0.rawValue + " " + $0.description }.joined(separator: " ")),
      Entry("Menu Bar & Settings", "Choose gauges, the starting tab and the reading beside the icon.", "menubar.rectangle", .settings(.menu), "preferences"),
      Entry("Desktop settings", "Change shortcuts, launch at login, sounds and reduced motion.", "macwindow", .settings(.desktop), "VoiceOver keyboard preferences"),
      Entry("File settings", "Manage saved scans, permissions, exclusions and transfer speed.", "folder", .settings(.files), "startup scans snapshots"),
      Entry("Storage settings", "Choose 3D or flat charts, free space alerts and reminders.", "chart.pie", .settings(.storage), "disk usage graphs bars treemap widget"),
      Entry("Privacy settings", "Manage vault previews, recovery and folder watching.", "lock", .settings(.vault)),
      Entry("Diagnostics", "Check local app information or reset preferences.", "stethoscope", .settings(.diagnostics)),
      Entry("Desktop Utilities", "Control focus, the awake timer and screen cleaning.", "switch.2", .desktop(.desktop)),
      Entry("Clipboard", "Manage clipboard history and the paste queue.", "clipboard", .desktop(.clipboard)),
      Entry("Capture", "Take screenshots and sample colors.", "camera.viewfinder", .desktop(.capture)),
      Entry("Integrations", "Review desktop controls and app permissions.", "macwindow", .desktop(.access)),
      Entry("System Tools", "Explain a path or review app data, Docker, AI history, updates, health and receipts.", "wrench.and.screwdriver", .system(.explain)),
      Entry("Release Pilot", "Review release readiness and local checks.", "checklist", .panel(.releasePilot)),
      Entry("Floppy Help", "Read step-by-step guides and keyboard shortcuts.", "questionmark.circle", .panel(.help))
    ])
  ]

  // Keep the spoken first result, Return target and displayed order identical.
  // A command's hidden search keywords should never outrank a visible match.
  static func results(for search: String) -> [Section] {
    let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !query.isEmpty else { return sections }
    let matches = sections.compactMap { section -> (Int, Section)? in
      let entries = section.entries.compactMap { entry in
        entry.rank(for: query).map { ($0, entry) }
      }.sorted { $0.0 < $1.0 }
      guard let best = entries.first else { return nil }
      return (best.0, Section(section.id, entries.map(\.1)))
    }
    return matches.sorted { $0.0 < $1.0 }.map(\.1)
  }

  @EnvironmentObject private var m: Model
  @Local private var search = ""
  @Local private var sheet: Entry?
  @FocusState private var typing: Bool
  @AccessibilityFocusState private var reading: Bool

  private func open(_ entry: Entry) {
    func leave(_ next: @escaping () -> Void) {
      m.afterTools = next
      m.panel = nil
    }
    switch entry.target {
    case .ring: leave { ActionRing.shared.toggle() }
    case .page(let page): leave { m.route = .page(page) }
    case .panel(let panel): leave { m.panel = panel }
    case .tools(let page): leave { m.openTools(m.picked.map(\.url), page: page) }
    case .settings(let section): leave { m.showSettings(section) }
    default: sheet = entry
    }
  }

  @ViewBuilder private func destination(_ entry: Entry) -> some View {
    switch entry.target {
    case .history(let tab): SpaceHistoryView(monitor: m.space, tab: tab)
    case .system(let tab): SystemTools(tab: tab)
    case .maintenance(let scope): MaintenanceView(initialScope: scope)
    case .desktop(let tab): DesktopUtilities(session: .shared, tab: tab)
    case .scanOptions: ScanOptionsView()
    case .sample: CleanupWalkthrough()
    case .schedule: CacheScheduleView()
    case .room: RoomPlanner(hub: .shared)
    case .cloud: CloudSpace(hub: .shared)
    default: EmptyView()
    }
  }

  private func blocked(_ target: Target) -> Bool {
    switch target {
    case .ring, .page, .settings, .history, .sample, .panel(.help): false
    default: m.busy != nil || m.emptyingTrash
    }
  }

  var body: some View {
    let groups = Self.results(for: search)
    let count = groups.reduce(0) { $0 + $1.entries.count }
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        UtilityTitle(title: "Explore Floppy", icon: "list.bullet.rectangle")
        Spacer()
        Text(count == 1 ? "1 feature" : "\(count) features").monospacedDigit().foregroundStyle(FloppyStyle.muted)
      }
      TextField("Search features, like duplicates or battery", text: $search)
        .textFieldStyle(.roundedBorder).controlSize(.large).focused($typing).accessibilityFocused($reading)
        .accessibilityLabel("Search Floppy features")
        .accessibilityHint("Press Return for the first match, or navigate the results by heading or button.")
        .onSubmit {
          if let first = groups.first?.entries.first, !blocked(first.target) { open(first) }
        }
      ScrollView {
        VStack(alignment: .leading, spacing: 4) {
          ForEach(groups) { group in
            Text(group.id).font(.headline).foregroundStyle(FloppyStyle.link)
              .padding(.horizontal, 10).padding(.top, 10).accessibilityAddTraits(.isHeader)
            ForEach(group.entries) { entry in
              Button { open(entry) } label: {
                HStack(spacing: 11) {
                  Tile(icon: entry.icon, color: FloppyStyle.jade, size: 32)
                  VStack(alignment: .leading, spacing: 3) {
                    Text(entry.title).fontWeight(.semibold)
                    Text(entry.detail).font(.callout).foregroundStyle(FloppyStyle.muted)
                      .fixedSize(horizontal: false, vertical: true)
                  }
                  Spacer()
                  Image(systemName: "chevron.forward").foregroundStyle(.secondary).accessibilityHidden(true)
                }.padding(9)
              }.buttonStyle(RowButton()).disabled(blocked(entry.target))
                .accessibilityLabel(entry.title + ". " + entry.detail)
            }
          }
        }.padding(6)
      }.scrollWhenNeeded().id(search).card().overlay {
        if groups.isEmpty { NoMatches(items: "features", query: $search) }
      }
      HStack {
        VStack(alignment: .leading, spacing: 3) {
          Text("Return opens the first match. Escape closes this guide.")
          Text("Command Shift I reads the current status with VoiceOver.")
        }.font(.callout).foregroundStyle(FloppyStyle.muted)
        Spacer()
        Button("Done") { m.panel = nil }.keyboardShortcut(.cancelAction).glassAction()
      }
    }.frame(width: 558, height: 456).padding(20)
      .sheet(item: $sheet) { destination($0).sheetStyle() }
      .onAppear { typing = true; reading = true }
      .task(id: search) {
        guard !search.isEmpty else { return }
        do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
        let first = groups.first?.entries.first?.title
        let matches = count == 1 ? "1 match" : "\(count) matches"
        AccessibilityNotification.Announcement(matches + (first.map { ". First result, " + $0 } ?? "")).post()
      }
  }
}
