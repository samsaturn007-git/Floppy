import AppKit
import Core
import SwiftUI

enum MenuMark {
  static let template: NSImage = {
    let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { bounds in
      guard let context = NSGraphicsContext.current?.cgContext,
        let mask = Mascot.artwork.cgImage(forProposedRect: nil, context: nil, hints: nil)
      else { return false }
      context.interpolationQuality = .high
      context.clip(to: bounds, mask: mask)
      context.setFillColor(NSColor.black.cgColor)
      context.fill(bounds)
      return true
    }
    image.isTemplate = true
    return image
  }()
}

struct MenuBarIcon: View {
  var body: some View {
    Image(nsImage: MenuMark.template)
      .renderingMode(.template)
      .accessibilityLabel("Floppy")
  }
}

private enum TrayTab: String, CaseIterable {
  case shortcuts = "Shortcuts", activity = "Activity", system = "This Mac"
  var symbol: String {
    switch self { case .shortcuts: "square.grid.2x2"; case .activity: "clock"; case .system: "waveform.path.ecg" }
  }
}

private struct TrayTabs: View {
  @Binding var page: TrayTab
  let pending: Int
  @Namespace private var motion
  @ReducedMotion private var reduce
  @FocusState private var focus: TrayTab?
  @Environment(\.layoutDirection) private var direction

  var body: some View {
    HStack(spacing: 2) {
      ForEach(TrayTab.allCases, id: \.self) { tab in
        Button { withAnimation(reduce ? nil : FloppyStyle.response) { page = tab } } label: {
          HStack(spacing: 5) {
            Image(systemName: tab.symbol)
            Text(tab.rawValue).lineLimit(1).minimumScaleFactor(0.8)
            if tab == .activity && pending > 0 {
              Circle().fill(FloppyStyle.amber).frame(width: 6, height: 6)
            }
          }.font(.body.weight(.medium))
            .foregroundStyle(page == tab ? FloppyStyle.link : FloppyStyle.muted)
            .frame(maxWidth: .infinity, minHeight: 32).contentShape(Capsule())
            .background {
              if page == tab {
                Capsule().fill(FloppyStyle.selected).glassPlate(16, tint: FloppyStyle.selected)
                  .matchedGeometryEffect(id: "activeMenuTab", in: motion)
              }
            }
        }.buttonStyle(RowButton(radius: 16, selected: tab == page))
          .accessibilityLabel(tab.rawValue)
          .accessibilityValue(tab == .activity && pending > 0 ? "\(pending) pending" : "")
          .accessibilityAddTraits(tab == page ? .isSelected : [])
          .focused($focus, equals: tab)
      }
    }.padding(4).background(FloppyStyle.ink.opacity(0.065), in: Capsule())
      .accessibilityElement(children: .contain).accessibilityLabel("Floppy menu")
      .onMoveCommand { move in
        let tabs = TrayTab.allCases
        guard move == .left || move == .right, let index = tabs.firstIndex(of: focus ?? page) else { return }
        let forward = (move == .right) == (direction == .leftToRight)
        withAnimation(reduce ? nil : FloppyStyle.response) {
          page = tabs[(index + (forward ? 1 : -1) + tabs.count) % tabs.count]
        }
        focus = page
      }
  }
}

private struct MenuActivityEntry: Identifiable {
  let id: UUID
  let date: Date
  let name, symbol: String
  let size: Int64?

  @MainActor static func latest(_ m: Model) -> [Self] {
    // Keep a bounded list while merging journals. The panel does not expose
    // filenames, paths, account names or clipboard contents.
    var result = [Self]()
    func add(_ item: Self) {
      if result.count == 6 && item.date <= result[5].date { return }
      let i = result.firstIndex { $0.date < item.date } ?? result.count
      result.insert(item, at: i)
      if result.count > 6 { result.removeLast() }
    }
    for item in m.receipts {
      add(Self(id: item.id, date: item.outputUndone ?? item.time,
        name: item.outputUndone == nil ? item.kind : "Output undone", symbol: "checkmark.seal", size: item.after.size))
    }
    for item in m.trashRecords {
      add(Self(id: item.id, date: item.restored ?? item.time, name: item.restored == nil ? "Moved to Trash" : "Put back",
        symbol: item.restored == nil ? "trash" : "arrow.uturn.backward", size: item.measuredBytes))
    }
    for item in m.cacheDeletions {
      add(Self(id: item.id, date: item.date, name: "Cache removed", symbol: "archivebox", size: item.size))
    }
    for item in m.placements {
      add(Self(id: item.id, date: item.changed, name: item.issue == nil ? "Cloud · " + item.phase.rawValue : "Check transfer",
               symbol: "icloud.and.arrow.up", size: item.stamp.size))
    }
    for item in m.cloudRemovals {
      add(Self(id: item.id, date: item.date, name: item.confirmed ? "Cloud removal" : "Check cloud removal",
               symbol: "icloud.slash", size: item.size))
    }
    return result
  }
}

struct Tray: View {
  @EnvironmentObject var m: Model
  @ObservedObject private var hub = CloudHub.shared
  @ObservedObject private var presence = DesktopPresence.shared
  @ObservedObject private var utilities = DesktopSession.shared
  @Environment(\.openWindow) var open
  @Local private var targeted = false
  @Local var reviewingDownloads = false
  #if LAYOUT_CHECKS
  var showSystemFixture = false
  var showActivityFixture = false
  #endif
  @Local private var approvals = 0
  @Local private var page = TrayTab.shortcuts
  @Local private var tabScroll = ScrollPosition(edge: .top)
  @AppStorage("menuStartsWithSystem") private var system = false
  @AppStorage("menuStartTab") private var preferredTab: TrayTab?
  @AppStorage("menuHistory") private var history = true
  @AppStorage("menuActions") private var actions = true

  private func show(_ action: @escaping () -> Void = {}) {
    open(id: "main")
    NSApp.activate(ignoringOtherApps: true)
    // Wait for the window to become key before presenting a file picker.
    DispatchQueue.main.async {
      let window = NSApp.windows.first { $0.identifier?.rawValue == "main" }
      if window?.isMiniaturized == true { window?.deminiaturize(nil) }
      window?.makeKeyAndOrderFront(nil)
      guard window?.attachedSheet == nil else { return }
      action()
    }
  }

  private func item(
    _ title: String, _ icon: String, shortcut: String = "",
    action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      row(title, icon, shortcut: shortcut)
    }.buttonStyle(RowButton()).help(title)
  }

  private func row(_ title: String, _ icon: String, shortcut: String = "", submenu: Bool = false)
    -> some View
  {
    HStack(spacing: 10) {
      Image(systemName: icon).symbolRenderingMode(.monochrome).frame(width: 20)
        .foregroundStyle(FloppyStyle.link)
      Text(title).lineLimit(1).truncationMode(.middle)
      Spacer(minLength: 5)
      if submenu {
        Image(systemName: "chevron.right").font(.callout).foregroundStyle(FloppyStyle.muted)
          .accessibilityHidden(true)
      } else if !shortcut.isEmpty {
        Text(shortcut).font(.callout).foregroundStyle(FloppyStyle.muted).accessibilityHidden(true)
      }
    }.padding(.horizontal, 10).frame(height: 30)
  }

  @ViewBuilder private var locations: some View {
    if m.drives.count == 1, let drive = m.drives.first {
      item("Open " + drive.title, drive.symbol) { show { m.route = .drive(drive.id) } }
    } else if !m.drives.isEmpty {
      Menu {
        ForEach(m.drives.sorted { $0.favorite == true && $1.favorite != true }) { drive in
          Button(drive.title, systemImage: drive.symbol) { show { m.route = .drive(drive.id) } }
        }
      } label: {
        row("Open Location", "externaldrive", submenu: true)
      }.menuStyle(.button).menuIndicator(.hidden).buttonStyle(RowButton())
    }
  }

  var body: some View {
    Group {
      if reviewingDownloads { downloads } else { main }
    }
    .floatingGlass(20)
    .preferredColorScheme(ThemeSelection.shared.scheme)
  }

  private var downloads: some View {
    VStack(alignment: .leading, spacing: 9) {
      HStack {
        Button("Back", systemImage: "chevron.left") { reviewingDownloads = false }
          .labelStyle(.iconOnly).help("Back to Floppy")
        Text("New downloads").font(.headline)
        Spacer()
        Text("\(m.newDownloads.count)").monospacedDigit().foregroundStyle(.secondary)
      }
      Divider()
      if m.newDownloads.isEmpty {
        Label("All caught up", systemImage: "checkmark.circle").padding(.vertical, 10)
      } else {
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 10) {
            ForEach(m.newDownloads) { file in
              let idea = m.downloadIdeas[file.id]
              VStack(alignment: .leading, spacing: 6) {
                Text(file.name).lineLimit(1).truncationMode(.middle).help(file.name)
                Label(idea?.relative ?? "Preparing suggestion…", systemImage: "folder")
                  .foregroundStyle(FloppyStyle.link).textSelection(.enabled)
                  .fixedSize(horizontal: false, vertical: true)
                HStack {
                  Button("Skip") { m.skipDownload(file) }
                  Spacer()
                  Button("Edit…") { show { m.reviewDownloads([file]) } }
                  Button("Move") {
                    if let idea, let job = m.downloadsJob {
                      m.applyOrganization([idea], in: job.location)
                    }
                  }.disabled(idea?.valid != true).buttonStyle(WorkspaceAction())
                }
              }.padding(10).card(12)
            }
          }
        }.frame(height: min(305, CGFloat(m.newDownloads.count) * 115))
          .scrollWhenNeeded()
        Text("Conflicts get a number. Undo in Activity.").font(.caption).foregroundStyle(.secondary)
        Button("Review All…", systemImage: "eye") {
          show { m.reviewDownloads(m.newDownloads) }
        }
      }
      if m.busy != nil { StatusView(compact: true) }
      if m.alert != nil {
        Button("Open Floppy to review a problem") { show() }
      }
    }.disabled(m.busy != nil || m.panel != nil)
      .padding(16).frame(width: 392)
  }

  private var pending: Int { m.pending.count + m.interrupted.count + m.outstandingPlacements + hub.pending }
  private var hasWork: Bool {
    m.busy != nil || m.folderLoading || m.diskUsage.current != nil || m.checkingApps || m.comparingLocal || m.mapMeasurement != nil
  }
  private var header: some View {
    Button { show() } label: {
      HStack(spacing: 12) {
        Mascot(size: 34).foregroundStyle(.white)
          .frame(width: 49, height: 49).background(FloppyStyle.colors.gradient, in: RoundedRectangle(cornerRadius: 15))
          .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(.white.opacity(0.3)))
          .shadow(color: FloppyStyle.accent.opacity(0.2), radius: 5, y: 2)
        VStack(alignment: .leading, spacing: 5) {
          HStack(alignment: .firstTextBaseline) {
            Text("Floppy").font(FloppyStyle.display(20))
            Spacer()
            if m.capacity > 0 {
              Text((Double(max(0, m.capacity - m.free)) / Double(m.capacity))
                .formatted(.percent.precision(.fractionLength(0))) + " used")
                .font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(FloppyStyle.muted)
            }
          }
          if m.capacity > 0 {
            CapacityBar(slices: m.diskUsage.capacitySlices(used: max(0, m.capacity - m.free)),
                        capacity: m.capacity, free: m.free, busy: m.diskUsage.current != nil)
              .frame(height: 7).accessibilityHidden(true)
          }
          Text(m.capacity > 0 ? "\(bytes(m.free)) free of \(bytes(m.capacity))" : "Storage unavailable")
            .font(.callout).monospacedDigit().foregroundStyle(FloppyStyle.muted)
        }
        Image(systemName: "arrow.up.right").font(.callout.bold()).frame(width: 26,height: 26)
          .background(FloppyStyle.ink.opacity(0.06), in: Circle())
      }.padding(.horizontal, 6).padding(.vertical, 4)
    }.buttonStyle(RowButton(radius: 14)).help("Open Floppy").accessibilityLabel("Open Floppy")
      .accessibilityValue(m.capacity > 0 ? "\(bytes(m.free)) free of \(bytes(m.capacity))" : "Storage unavailable")
  }

  private var main: some View {
    VStack(alignment: .leading, spacing: 8) {
      header
      TrayTabs(page: $page, pending: pending)
      ScrollView {
        VStack(alignment: .leading, spacing: 7) {
          if page == .activity {
            activity
          } else {
            if hasWork && page == .shortcuts { workPanel }
            MacDashboard(shortcuts: Binding(get: { page == .shortcuts },
                                           set: { page = $0 ? .shortcuts : .system }))
            if page == .shortcuts { shortcutList }
          }
        }.padding(.horizontal, 4).padding(.vertical, 3)
      }.scrollWhenNeeded()
        .scrollPosition($tabScroll)
        .onChange(of: page) { _, tab in
          tabScroll.scrollTo(edge: .top)
          AccessibilityNotification.Announcement(tab.rawValue + (tab == .activity ? ". \(pending) pending." : "")).post()
        }
      Divider()
      HStack {
        Button {
          show { m.showSettings(.menu) }
        } label: {
          Label("Menu Bar Settings…", systemImage: "gearshape").padding(7)
        }.buttonStyle(RowButton())
        Spacer()
        Button("Explore Floppy", systemImage: "magnifyingglass") { show { m.panel = .features } }
          .labelStyle(.iconOnly).glassAction().disabled(m.panel != nil || m.welcome)
          .help("Explore Floppy · Command Shift K")
        Button("Quit Floppy", systemImage: "power") { NSApp.terminate(nil) }.glassAction()
      }
    }
    .padding(12).frame(width: 392, height: 536)
    .onAppear {
      page = initialPage
      #if LAYOUT_CHECKS
      if showSystemFixture { page = .system }
      if showActivityFixture { page = .activity }
      #endif
      m.refreshCapacity()
    }
    .onChange(of: initialPage) { page = initialPage }
    .task {
      while !Task.isCancelled {
        if let journal = m.journal {
          let pending = await Task.detached(priority: .utility) {
            let now = Date()
            return (try? journal.load(AgentProposal.self).filter { $0.awaitingApproval(at: now) }.count) ?? 0
          }.value
          if !Task.isCancelled { approvals = pending }
        }
        do { try await Task.sleep(for: .seconds(5)) } catch { break }
      }
    }
    .overlay {
      if targeted {
        Label("Drop for Quick Actions", systemImage: "doc.on.doc")
          .font(.headline).frame(maxWidth: .infinity, maxHeight: .infinity)
          .background(.regularMaterial).allowsHitTesting(false)
      }
    }
    .dropDestination(for: URL.self) { urls, _ in
      guard m.busy == nil, m.panel == nil else { return false }
      show { m.openTools(urls) }
      return true
    } isTargeted: {
      targeted = $0 && m.busy == nil && m.panel == nil
    }
  }

  private var initialPage: TrayTab { preferredTab ?? (system ? .system : .shortcuts) }

  private func workLine(_ title: String, _ message: String, _ fraction: Double?) -> some View {
    HStack(spacing: 10) {
      ScanIndicator(fraction: fraction)
      VStack(alignment: .leading, spacing: 4) {
        Text(title).font(.headline)
        Text(message).font(.callout.monospacedDigit()).foregroundStyle(FloppyStyle.muted).lineLimit(2)
        if let fraction { UsageBar(fraction: fraction, color: FloppyStyle.colors.graph) }
      }.frame(maxWidth: .infinity, alignment: .leading)
    }.accessibilityElement(children: .combine)
  }

  private var workPanel: some View {
    VStack(alignment: .leading, spacing: 10) {
      if m.busy != nil { StatusView(compact: true) }
      if m.folderLoading && (m.busy == nil || m.selectionRoot == nil) {
        workLine("Scanning files", m.folderPhase == .scanning ? m.scanReading.status : m.folderPhase?.label ?? "Getting ready", m.scanReading.fraction)
          .accessibilityValue(m.scanReading.spoken)
      }
      if m.diskUsage.current != nil { workLine("Measuring storage", m.diskUsage.progressText, m.diskUsage.fraction) }
      if let map = m.mapMeasurement { workLine("Space Map", map.status, map.fraction) }
      if m.comparingLocal { workLine("Comparing files", m.comparisonStatus, m.comparisonFraction) }
      if m.checkingApps {
        workLine("Checking apps", "\(m.appsChecked) checked", m.apps.isEmpty ? nil : Double(m.appsChecked) / Double(m.apps.count))
      }
    }.padding(12).glassPlate(16, tint: FloppyStyle.selected)
  }

  private func openActivity() {
    show { m.query = ""; m.activityReset &+= 1; m.route = .page(.activity) }
  }

  @ViewBuilder private var activity: some View {
    if hasWork { workPanel }
    HStack {
      VStack(alignment: .leading, spacing: 3) {
        Text(pending == 0 ? "No pending transfers" : "\(pending) pending")
          .font(.headline).accessibilityAddTraits(.isHeader)
        Text(approvals == 0 ? "No agent requests" : approvals == 1 ? "1 agent request" : "\(approvals) agent requests")
          .foregroundStyle(FloppyStyle.muted).font(.callout)
      }
      Spacer()
      Button("All Activity", systemImage: "arrow.up.right", action: openActivity)
        .glassAction(primary: true).disabled(m.panel != nil)
    }.padding(12).card(15)
    if approvals > 0 {
      item("Review Agent Requests", Page.agents.icon) { show { m.query = ""; m.route = .page(.agents) } }
    }
    if !m.newDownloads.isEmpty {
      item("Review Downloads", "tray.and.arrow.down", shortcut: "\(m.newDownloads.count)") { reviewingDownloads = true }
    }
    if !m.folderLoading, m.selectionRoot != nil {
      Button {
        show { m.route = .page(.clean) }
      } label: {
        HStack {
          Image(systemName: "doc.text.magnifyingglass").foregroundStyle(FloppyStyle.link)
          VStack(alignment: .leading, spacing: 2) {
            Text(m.savedFileDate == nil ? "File scan" : "Saved scan").font(.headline)
            Text(m.scan.files.count.formatted() + (m.scan.files.count == 1 ? " file" : " files") + " · \(m.scan.skipped.formatted()) skipped").font(.callout)
              .foregroundStyle(FloppyStyle.muted)
          }
          Spacer()
          Image(systemName: "chevron.right").foregroundStyle(FloppyStyle.muted)
        }.padding(10)
      }.buttonStyle(RowButton()).help("Open scan results")
    }
    recentActivity
    let week = SpaceWindow(m.space.history, days: 7)
    Button {
      show { m.route = .page(.overview); m.showingSpaceHistory = true }
    } label: {
      VStack(alignment: .leading, spacing: 7) {
        HStack {
          Label("Free space history", systemImage: "chart.xyaxis.line").font(.headline).foregroundStyle(FloppyStyle.link)
          Spacer()
          Image(systemName: "arrow.up.right").font(.callout)
        }
        if !week.points.isEmpty {
          SpaceGraph(window: week, compact: true).frame(height: 36).accessibilityHidden(true)
          HStack {
            Text(week.coverage)
            Spacer()
            Text(week.change).monospacedDigit()
          }.font(.callout).foregroundStyle(FloppyStyle.muted)
        }
      }.padding(12)
    }.buttonStyle(RowButton()).accessibilityLabel("Free space history").accessibilityValue(week.summary)
  }

  private var recentActivity: some View {
    let rows = MenuActivityEntry.latest(m)
    return VStack(alignment: .leading, spacing: 9) {
      Text("Recent activity").font(.headline).accessibilityAddTraits(.isHeader)
      if rows.isEmpty {
        Text("Copies, moves and cleanup will appear here.").font(.callout).foregroundStyle(FloppyStyle.muted)
          .fixedSize(horizontal: false, vertical: true)
      }
      ForEach(rows) { row in
        Divider()
        HStack(spacing: 9) {
          Image(systemName: row.symbol).frame(width: 26, height: 26).foregroundStyle(FloppyStyle.link)
            .background(FloppyStyle.selected, in: RoundedRectangle(cornerRadius: 8))
          VStack(alignment: .leading, spacing: 2) {
            Text(row.name).font(.body.weight(.medium)).lineLimit(1)
            Text(row.date.formatted(date: .abbreviated, time: .shortened))
              .font(.caption).foregroundStyle(FloppyStyle.muted)
          }
          Spacer()
          if let size = row.size { Text(bytes(size)).monospacedDigit() }
        }.accessibilityElement(children: .combine)
      }
    }.padding(13).frame(maxWidth: .infinity, alignment: .leading).card(16)
  }

  private func tile(_ title: String, _ icon: String, _ tint: Color, _ action: @escaping () -> Void) -> some View {
    Button(action: action) {
      HStack(spacing: 8) {
        Image(systemName: icon).font(.system(size: 16, weight: .medium)).foregroundStyle(tint)
          .frame(width: 30, height: 30).background(tint.opacity(0.11), in: RoundedRectangle(cornerRadius: 9))
        Text(title).font(.body.weight(.medium)).lineLimit(1).minimumScaleFactor(0.83)
        Spacer(minLength: 0)
      }.padding(8).glassPlate(14, interactive: true).contentShape(RoundedRectangle(cornerRadius: 14))
    }.buttonStyle(RowButton(radius: 14))
  }

  private var tiles: some View {
    VStack(spacing: 7) {
      HStack(spacing: 7) {
        tile("Quick Actions", "bolt.fill", FloppyStyle.link) { show { m.openTools() } }
        tile("Desktop Utilities", "switch.2", LoadHistory.Metric.ram.color) { show { m.panel = .utilities } }
      }
      if actions {
        HStack(spacing: 7) {
          tile("Scan Folder…", Page.clean.icon, LoadHistory.Metric.gpu.color) { show { m.chooseScan() } }
          tile("Free Up Space", "sparkles", FloppyStyle.link) { show { m.route = .page(.clean) } }
        }
      }
    }.disabled(m.busy != nil || m.panel != nil || m.welcome)
  }

  @ViewBuilder private var shortcutList: some View {
      tiles
      if history {
        Button {
          show { m.route = .page(.overview); m.showingSpaceHistory = true }
        } label: {
          HStack(spacing: 15) {
            VStack(alignment: .leading, spacing: 3) {
              Text("Free space").font(.headline)
              Text(bytes(m.free)).monospacedDigit().foregroundStyle(FloppyStyle.muted)
            }
            HourTrend(monitor: m.space)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(FloppyStyle.muted)
          }.padding(10)
        }.buttonStyle(RowButton()).help("Free space and cleanup activity")
          .accessibilityHint("Open free space history and cleanup activity.")
      }
      if utilities.history.state != .off || utilities.awakeUntil != nil {
        Menu {
          Button("Desktop Utilities…") { show { m.panel = .utilities } }
            .disabled(m.busy != nil || m.panel != nil || m.welcome)
          if utilities.history.state == .collecting {
            Button("Pause history") { utilities.history.pause() }
          } else if utilities.history.state == .paused {
            Button("Resume history") { utilities.startHistory() }
          }
          if !utilities.history.queue.isEmpty {
            Button("Copy Next (\(utilities.history.queue.count))") { utilities.copy() }
          }
          if utilities.history.state != .off {
            Button("Turn off & clear") { utilities.history.stop() }
          }
          if utilities.awakeUntil != nil {
            Button("End awake timer") { utilities.stopAwake() }
          }
        } label: {
          row("Utility controls", "switch.2", submenu: true)
        }.menuStyle(.button).menuIndicator(.hidden).buttonStyle(RowButton())
      }
      Group {
        HStack(spacing: 2) {
          Button {
            show { m.route = .page(.cloudDrive) }
          } label: {
            row(hub.accounts.isEmpty ? "Cloud Drive" : hub.volume.name, Page.cloudDrive.icon,
                shortcut: hub.busy == nil ? hub.shortStatus : "Working…")
          }.buttonStyle(RowButton()).help(hub.status).accessibilityValue(hub.status)
          if hub.connected {
            Button {
              hub.openInFinder()
            } label: {
              Image(systemName: "folder").frame(width: 32, height: 28)
            }.buttonStyle(RowButton()).disabled(hub.busy != nil)
              .accessibilityLabel("Open Cloud Drive in Finder").help("Open Cloud Drive in Finder")
            Button {
              hub.eject()
            } label: {
              Image(systemName: "eject").frame(width: 28, height: 28)
            }.buttonStyle(RowButton()).disabled(hub.busy != nil || hub.indexing)
              .accessibilityLabel("Eject Cloud Drive").help("Eject Cloud Drive")
          } else if !hub.accounts.isEmpty {
            Button {
              show {
              m.route = .page(.cloudDrive)
              hub.connect()
            }
            } label: {
              Image(systemName: "power").frame(width: 32, height: 28)
            }.buttonStyle(RowButton()).disabled(hub.busy != nil)
              .accessibilityLabel("Mount Cloud Drive").help("Mount Cloud Drive")
          }
        }
        if !hub.workspaces.isEmpty || !hub.cloudWorkspaces.isEmpty || hub.streamingGame {
          item("Workspaces", "gamecontroller") {
            show {
              m.route = .page(.cloudDrive)
              hub.showingWorkspaces = true
            }
          }
        }
        if hub.error != nil {
          item("Review Cloud Drive Issue", "exclamationmark.triangle") {
            show { m.route = .page(.cloudDrive) }
          }
        }
        if m.busy == nil && actions {
          item("Copy Files…", "doc.on.doc", shortcut: "⌘U") {
            show { m.prepare(choose("Review Copy", files: true, multiple: true)) }
          }
          item("Connect a Drive…", "externaldrive.badge.plus", shortcut: "⌘K") {
            show {
              m.plan = []
              m.panel = .connect
            }
          }
          item("Restore Files…", "clock.arrow.circlepath", shortcut: "⇧⌘R") {
            show { m.panel = .restore }
          }
        }
        if actions { locations }
        if !m.newDownloads.isEmpty {
          item("Review Downloads (\(m.newDownloads.count))", "tray.and.arrow.down") {
            reviewingDownloads = true
          }
        } else if !m.jobs.isEmpty {
          let suggestions = m.suggestions.values.reduce(0) { $0 + $1.count }
          item(
            suggestions == 0 ? "Automations" : "Review suggestions (\(suggestions))",
            Page.automations.icon
          ) {
            show { m.route = .page(.automations) }
          }
        }
        if approvals > 0 {
          item("Review Agent Requests (\(approvals))", Page.agents.icon) {
            show {
              m.query = ""
              m.route = .page(.agents)
            }
          }
        }
      }.disabled(m.panel != nil)
      Divider().padding(.vertical, 4)
      if presence.mode == .menu {
        item("Show in Dock", "dock.rectangle") {
          presence.select(.both)
          show()
        }
      } else {
        item("Move to Menu Bar", "menubar.rectangle") { presence.moveToMenuBar() }
      }
  }
}

struct MenuPreferences: View {
  @ObservedObject private var presence = DesktopPresence.shared
  @AppStorage("menuStartsWithSystem") private var system = false
  @AppStorage("menuStartTab") private var preferredTab: TrayTab?
  @AppStorage("menuValue") private var value = MenuValue.none
  @AppStorage("menuDownloadBadge") private var badge = true
  @AppStorage("menuHistory") private var history = true
  @AppStorage("menuActions") private var actions = true
  @AppStorage("menuCPU") private var cpu = true
  @AppStorage("menuGPU") private var gpu = true
  @AppStorage("menuRAM") private var ram = true
  @AppStorage("menuPower") private var power = false
  @AppStorage("menuInterval") private var interval = 2

  static func reset() {
    for key in ["menuStartTab", "menuValue", "menuStartsWithSystem", "menuDownloadBadge", "menuHistory", "menuActions", "menuCPU",
                "menuGPU", "menuRAM", "menuPower", "menuInterval"] {
      UserDefaults.standard.removeObject(forKey: key)
    }
  }

  var body: some View {
    Section("Menu bar") {
      Picker("Show Floppy in", selection: Binding(get: { presence.mode }, set: presence.select)) {
        ForEach(DesktopMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
      }
      Picker("Beside the icon", selection: $value) {
        ForEach(MenuValue.allCases, id: \.self) { Text($0.rawValue).tag($0) }
      }
      if value != .none {
        Text("The icon reading updates every five seconds, even with the menu closed.").foregroundStyle(.secondary)
      }
      Toggle("Show download count beside the icon", isOn: $badge)
      Picker("Open on", selection: Binding(get: { preferredTab ?? (system ? TrayTab.system : .shortcuts) },
                                              set: { preferredTab = $0 })) {
        ForEach(TrayTab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
      }.pickerStyle(.segmented)
      Picker("Refresh while open", selection: $interval) {
        ForEach([1, 2, 5], id: \.self) { n in Text(n == 1 ? "Every second" : "Every \(n) seconds").tag(n) }
      }
    }
    Section("Show in Shortcuts") {
      Toggle("CPU load", isOn: $cpu)
      Toggle("GPU load", isOn: $gpu)
      Toggle("RAM usage", isOn: $ram)
      Toggle("Battery charge", isOn: $power)
      Toggle("Free space history", isOn: $history)
      Toggle("File and drive shortcuts", isOn: $actions)
      Text("This Mac always includes all available readings. Live samples are kept in memory only.")
        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
  }
}

private struct MacDashboard: View {
  @EnvironmentObject private var m: Model
  @Binding var shortcuts: Bool
  @AppStorage("menuCPU") private var cpu = true
  @AppStorage("menuGPU") private var gpu = true
  @AppStorage("menuRAM") private var ram = true
  @AppStorage("menuPower") private var power = false
  @AppStorage("menuInterval") private var interval = 2
  @ReducedMotion private var reduce
  @Local private var history = LoadHistory()
  @Local private var reading: SystemReading?
  @Local private var previous: SystemReading?
  @Local private var paused = false
  @FocusState private var gaugesFocused: Bool
  @Local private var gaugesHovered = false
  private var busy: Bool { previous == nil && !paused }
  private var showGauges: Bool { !shortcuts || cpu || gpu || ram || power }
  private var cpuValue: Double? { previous.flatMap { reading?.cpu(since: $0) } }
  private func rate(_ path: KeyPath<SystemReading, UInt64?>) -> String? {
    previous.flatMap { reading?.rate(path, since: $0) }.map { bytes($0) + "/s" }
  }
  private func gauge(_ title: String, _ fraction: Double?, _ color: Color) -> some View {
    let value = fraction?.formatted(.percent.precision(.fractionLength(0)))
    return VStack(spacing: 5) {
      ZStack {
        Circle().fill(.linearGradient(colors: [color.opacity(0.16), FloppyStyle.canvas.opacity(0.35)],
                                      startPoint: .topLeading, endPoint: .bottomTrailing))
          .glassDisc(tint: FloppyStyle.surface)
        Circle().stroke(color.opacity(0.14), lineWidth: 5)
        if shortcuts && (gaugesFocused || gaugesHovered) {
          Circle().stroke(FloppyStyle.link.opacity(gaugesFocused ? 1 : 0.55), lineWidth: gaugesFocused ? 2 : 1)
            .padding(-5)
        }
        if let fraction {
          Circle().trim(from: 0, to: min(1, max(0, fraction)))
            .stroke(AngularGradient(colors: [color, color.mix(with: FloppyStyle.colors.highlight, by: 0.38, in: .device), color],
                                    center: .center), style: StrokeStyle(lineWidth: 5, lineCap: .round))
            .rotationEffect(.degrees(-90))
            .animation(reduce ? nil : .easeInOut(duration: 0.38), value: fraction)
        }
        Text(value ?? "—").font(FloppyStyle.amount(14)).monospacedDigit()
          .contentTransition(reduce ? .identity : .numericText()).animation(reduce ? nil : .easeOut(duration: 0.2), value: value)
      }.frame(width: 51, height: 51)
      Text(title).font(.callout.weight(.medium)).foregroundStyle(FloppyStyle.muted)
    }.frame(maxWidth: .infinity)
      .accessibilityElement(children: .ignore).accessibilityLabel(title)
      .accessibilityValue(value ?? (busy ? "Measuring" : "Unavailable"))
  }

  private var gauges: some View {
    HStack(spacing: 4) {
      if !shortcuts || cpu { gauge("CPU", cpuValue, LoadHistory.Metric.cpu.color) }
      if !shortcuts || gpu { gauge("GPU", reading?.gpu, LoadHistory.Metric.gpu.color) }
      if !shortcuts || ram { gauge("RAM", reading?.memoryFraction, LoadHistory.Metric.ram.color) }
      if !shortcuts || power {
        let battery = reading?.battery.map { Double($0) / 100 }
        let normal = FloppyStyle.link
        gauge("Battery", battery, (battery ?? 1) < 0.2 ? FloppyStyle.amber : normal)
      }
    }.padding(.vertical, 10).padding(.horizontal, 4)
  }

  private func line(_ title: String, _ value: String?) -> some View {
    HStack(alignment: .firstTextBaseline) {
      Text(title).foregroundStyle(FloppyStyle.muted)
      Spacer(minLength: 6)
      Text(value ?? (busy ? "Measuring…" : "Unavailable")).monospacedDigit()
        .lineLimit(nil).fixedSize(horizontal: false, vertical: true)
        .multilineTextAlignment(.trailing).textSelection(.enabled)
    }.fixedSize(horizontal: false, vertical: true).accessibilityElement(children: .combine)
  }

  private func heading(_ title: String, _ symbol: String) -> some View {
    Label(title, systemImage: symbol).font(.headline).foregroundStyle(FloppyStyle.link)
      .padding(.top, 4).accessibilityAddTraits(.isHeader)
  }

  private var details: some View {
    VStack(alignment: .leading, spacing: 8) {
      heading("System load", "speedometer")
      line("1 / 5 / 15 min", reading?.loadSummary)
        .accessibilityLabel("Load averages for 1, 5 and 15 minutes")
        .accessibilityValue(reading?.loadSummary ?? "Unavailable")
      line("Processor", SystemInfo.chip)
      line("Logical cores", String(ProcessInfo.processInfo.activeProcessorCount))
      line("Thermal state", reading?.thermal)
      line("Uptime", reading.map { "\(Int($0.when) / 3600) h \(Int($0.when) / 60 % 60) min" })
      let os = ProcessInfo.processInfo.operatingSystemVersion
      line("macOS", "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)")
        .help(ProcessInfo.processInfo.operatingSystemVersionString)
      Divider()
      heading("Memory & storage", "memorychip")
      line("RAM estimate", reading?.activeMemory.map { bytes($0) + " of " + bytes(SystemReading.memory) })
      line("Wired", reading?.wired.map(bytes))
      line("Compressed", reading?.compressed.map(bytes))
      line("Free storage", reading?.available.map { bytes($0) + (m.capacity > 0 ? " of " + bytes(m.capacity) : "") })
      line("Disk read", rate(\.diskRead))
      line("Disk write", rate(\.diskWritten))
      Divider()
      heading("Power & battery", "battery.75percent")
      line("Power source", reading?.power)
      line("Battery condition", reading?.condition)
      line("Charge cycles", reading?.cycles.map(String.init))
      line("Estimated health", reading?.health.map { "\($0)% of design capacity" })
      line("Low Power Mode", ProcessInfo.processInfo.isLowPowerModeEnabled ? "On" : "Off")
      Divider()
      heading("Network", "network")
      line("Received", rate(\.received))
      line("Sent", rate(\.sent))
      Text("RAM includes active, wired and compressed memory. GPU shows the busiest reporting device. Battery estimates may differ from macOS. VPN traffic may count twice.")
        .font(.callout).foregroundStyle(FloppyStyle.muted).fixedSize(horizontal: false, vertical: true)
      Button("Open System Information", systemImage: "arrow.up.right.square") {
        if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.SystemProfiler") {
          NSWorkspace.shared.open(app)
        }
      }.buttonStyle(.link)
    }.padding(14).card(16)
  }

  var body: some View {
    VStack(spacing: 8) {
      if shortcuts && showGauges {
        Button { shortcuts = false } label: { gauges }
          .buttonStyle(.plain).focused($gaugesFocused).focusEffectDisabled()
          .onHover { gaugesHovered = $0 }.accessibilityLabel("System details")
          .accessibilityValue(summary).help("Open all readings for this Mac")
      } else if !shortcuts {
        HStack {
          Text("System readings").font(.headline).accessibilityAddTraits(.isHeader)
        Spacer()
        Button("Read system summary with VoiceOver", systemImage: "speaker.wave.2") {
          AccessibilityNotification.Announcement(spokenSummary).post()
        }.labelStyle(.iconOnly).help("Read system summary with VoiceOver")
        Button(paused ? "Resume" : "Pause", systemImage: paused ? "play" : "pause") { paused.toggle() }.glassAction()
          .accessibilityHint("Pause or resume live readings.")
        }.padding(.horizontal, 5)
        gauges
        LoadTrend(history: history, paused: paused)
        details
      }
    }
    .task(id: "\(paused)-\(interval)-\(showGauges)") {
      guard showGauges, !paused else { return }
      previous = nil
      reading = nil
      while !Task.isCancelled {
        let sample = await Task.detached(priority: .utility) { SystemReading.read() }.value
        guard !Task.isCancelled else { return }
        history.add(sample, since: reading)
        previous = reading
        reading = sample
        let delay = previous == nil ? 0.6 : Double(min(5, max(1, interval)))
        do { try await Task.sleep(for: .seconds(delay)) } catch { return }
      }
    }
  }

  private var summary: String {
    let values: [(Bool, String, Double?)] = [(cpu, "CPU", cpuValue), (gpu, "GPU", reading?.gpu),
      (ram, "RAM", reading?.memoryFraction), (power, "Battery", reading?.battery.map { Double($0) / 100 })]
    return values.compactMap { show, name, value in
      guard !shortcuts || show else { return nil }
      return name + " " + (value?.formatted(.percent.precision(.fractionLength(0))) ?? (busy ? "measuring" : "unavailable"))
    }.joined(separator: ", ")
  }

  private var spokenSummary: String {
    var parts = [summary]
    if let average = reading?.load.first { parts.append(String(format: "One minute load average %.2f", average)) }
    if let free = reading?.available { parts.append(bytes(free) + " free") }
    if let cycles = reading?.cycles { parts.append("\(cycles) battery cycles") }
    if let health = reading?.health { parts.append("Estimated battery health \(health) percent") }
    return parts.joined(separator: ". ")
  }
}

enum MenuValue: String, CaseIterable {
  case none = "Icon only", cpu = "CPU", gpu = "GPU", memory = "RAM", charge = "Battery", free = "Free space"

  func text(_ sample: SystemReading, since prior: SystemReading?) -> String {
    let value: Double?
    switch self {
    case .none: return ""
    case .cpu: value = prior.flatMap { sample.cpu(since: $0) }
    case .gpu: value = sample.gpu
    case .memory: value = sample.memoryFraction
    case .charge: value = sample.battery.map { Double($0) / 100 }
    case .free: return (sample.available.map(bytes) ?? "—") + " free"
    }
    return rawValue + " " + (value?.formatted(.percent.precision(.fractionLength(0))) ?? "—")
  }
}

@MainActor final class MenuValueMonitor: ObservableObject {
  @Published private(set) var title = ""
  private var task: Task<Void, Never>?

  func configure(_ value: MenuValue) {
    task?.cancel()
    title = ""
    guard value != .none else { return }
    task = Task { [weak self] in
      var prior: SystemReading?
      while !Task.isCancelled {
        let sample = await Task.detached(priority: .background) { SystemReading.read() }.value
        guard !Task.isCancelled, let self else { break }
        let text = value.text(sample, since: prior)
        if title != text { title = text }
        let first = prior == nil && value == .cpu
        prior = sample
        do { try await Task.sleep(for: .seconds(first ? 1 : 5)) } catch { break }
      }
    }
  }
}
