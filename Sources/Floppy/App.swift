import AppKit
import Core
import CoreSpotlight
import ReleaseRead
import SwiftUI

final class Delegate: NSObject, NSApplicationDelegate {
  private var timer: Timer?
  @MainActor func applicationWillFinishLaunching(_ notification: Notification) {
    FloppyAppearance.load().apply()
  }

  @MainActor func applicationDidFinishLaunching(_ notification: Notification) {
    let m = Model.shared
    let presence = DesktopPresence.shared
    presence.select(presence.mode)
    if presence.mode == .menu {
      // SwiftUI can still present the primary window on a normal app launch.
      // Only dismiss that initial presentation, never a later menu-bar open.
      DispatchQueue.main.async {
        guard presence.mode == .menu else { return }
        NSApp.windows.first { $0.identifier?.rawValue == "main" }?.orderOut(nil)
      }
    }
    NSApp.servicesProvider = self
    CloudHub.shared.launch()
    m.loadApplications()
    if !m.welcome {
      m.prepareStartupFolder()
      if m.automaticStorage { m.measureStorage() }
    }
    DropTray.shared.start()
    GlobalFind.shared.configure(UserDefaults.standard.string(forKey: "findAnywhere") ?? "")
    m.checkStorage()
    ConnectionMonitor.shared.start { CloudHub.shared.networkChanged(online: $0) }
    timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
      Task { @MainActor in
        m.checkStorage()
        m.backupDue()
        m.pollJobs()
      }
    }
    m.pollJobs()
    NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.willUnmountNotification, object: nil, queue: .main
    ) { notification in
      let url = notification.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL
      Task { @MainActor in CloudHub.shared.willUnmount(url) }
    }
    for name in [
      NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification,
      NSWorkspace.didWakeNotification,
    ] {
      NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) {
        _ in Task { @MainActor in
          m.refresh()
          if name == NSWorkspace.didWakeNotification {
            CloudHub.shared.resume()
            m.checkStorage()
          }
          if name == NSWorkspace.didUnmountNotification { CloudHub.shared.poll() }
        }
      }
    }
  }
  @MainActor @objc func quickActionsInFloppy(
    _ pasteboard: NSPasteboard, userData: String?,
    error errorPointer: AutoreleasingUnsafeMutablePointer<NSString?>
  ) {
    let files = pasteboard.readObjects(forClasses: [NSURL.self],
      options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    let m = Model.shared
    guard !files.isEmpty, m.panel == nil, !m.welcome, m.busy == nil,
          !NSApp.windows.contains(where: { $0.identifier?.rawValue == "main" && $0.attachedSheet != nil })
    else { errorPointer.pointee = "Select files and finish any open Floppy review first."; return }
    m.showTools(files)
  }

  @MainActor @objc func organizeInFloppy(
    _ pasteboard: NSPasteboard, userData: String?,
    error errorPointer: AutoreleasingUnsafeMutablePointer<NSString?>
  ) {
    let files =
      pasteboard.readObjects(
        forClasses: [NSURL.self],
        options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    do {
      guard
        let window = NSApp.windows.first(where: { $0.identifier?.rawValue == "main" })
          ?? NSApp.mainWindow,
        window.attachedSheet == nil
      else { throw Problem("Open Floppy and finish any open review first.") }
      try Model.shared.previewOrganization(files)
      NSApp.activate(ignoringOtherApps: true)
      window.makeKeyAndOrderFront(nil)
    } catch {
      errorPointer.pointee = error.localizedDescription as NSString
    }
  }

  @MainActor func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
    let menu = NSMenu()
    let item = menu.addItem(withTitle: "Move to Menu Bar", action: #selector(moveToMenuBar),
                            keyEquivalent: "")
    item.target = self
    item.image = NSImage(systemSymbolName: "menubar.rectangle", accessibilityDescription: nil)
    return menu
  }

  @MainActor @objc private func moveToMenuBar() { DesktopPresence.shared.moveToMenuBar() }

  @MainActor func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool)
    -> Bool
  {
    let main = sender.windows.first { $0.identifier?.rawValue == "main" }
    guard !hasVisibleWindows || DesktopPresence.shared.mode == .menu else { return true }
    if let main {
      if main.isMiniaturized { main.deminiaturize(nil) }
      main.makeKeyAndOrderFront(nil)
      sender.activate()
    } else {
      // Menu Bar Only suppresses creation of the window at launch. A later
      // Finder reopen must create the scene even when the menu is visible.
      DesktopPresence.shared.reopenWorkspace()
    }
    return false
  }
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
  @MainActor func applicationShouldTerminate(_ sender: NSApplication)
    -> NSApplication.TerminateReply
  {
    if SharePanel.needsAttention {
      let alert = NSAlert()
      alert.messageText = "Finish sharing before quitting"
      alert.informativeText =
        "Wait for the transfer or cancel it. If a share key is displayed, keep it separately and choose Done."
      alert.addButton(withTitle: "Return to Floppy")
      alert.runModal()
      return .terminateCancel
    }
    if Model.shared.busy != nil {
      if !confirm(
        "Stop the current operation?",
        "Completed copies remain. Interrupted work may need to restart in Activity.", "Quit")
      {
        return .terminateCancel
      }
      Model.shared.cancel()
    }
    let mounted = CloudHub.shared.connected
    guard CloudHub.shared.prepareQuit() else { return .terminateCancel }
    Model.shared.stopStream()
    guard mounted else { return .terminateNow }
    // Give Finder time to remove managed links without blocking AppKit on
    // Launch Services during logout.
    var replied = false
    let reply: @MainActor @Sendable () -> Void = {
      guard !replied else { return }
      replied = true
      sender.reply(toApplicationShouldTerminate: true)
    }
    DriveLinks.queue.async {
      DispatchQueue.main.async { reply() }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { reply() }
    return .terminateLater
  }
}
// This explicit diagnostic runs in the packaged binary before loading the GUI,
// application state, scheduled jobs or account settings. No arbitrary URL inputs.
#if !LAYOUT_CHECKS
  @main
#endif
enum FloppyLaunch {
  @MainActor static func main() {
    if CommandLine.arguments.dropFirst().elementsEqual(["--check-cloud-search"]) {
      Task {
        do {
          try await CloudSearch.checkBundle()
          print("PASS packaged Floppy Spotlight indexing, query and cleanup")
          exit(0)
        } catch {
          print("FAIL", error.localizedDescription)
          exit(1)
        }
      }
      RunLoop.main.run()
      return
    }
    if CommandLine.arguments.count == 2
      && ["--public-multi-gib", "--public-read-worker"].contains(CommandLine.arguments[1])
    {
      do { try publicLargeCheck(worker: CommandLine.arguments[1] == "--public-read-worker") } catch
      {
        print("FAIL", error.localizedDescription)
        exit(1)
      }
      return
    }
    FloppyApp.main()
  }
}
struct FloppyApp: App {
  @NSApplicationDelegateAdaptor(Delegate.self) var delegate
  @Environment(\.openWindow) private var openWindow
  @StateObject var m = Model.shared
  @StateObject private var presence = DesktopPresence.shared
  @Local private var showSidebar = true
  var body: some Scene {
    Window("Floppy", id: "main") {
      Shell(showSidebar: $showSidebar).environmentObject(m).frame(minWidth: 760, minHeight: 540)
        .onReceive(CloudHub.shared.$accounts) { m.connectedFolders = $0.compactMap(\.source) }
        .onContinueUserActivity(CSSearchableItemActionType) { activity in
          if let id = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String {
            CloudHub.shared.openResult(id)
          }
        }
        .containerBackground(FloppyStyle.canvas, for: .window)
    }.defaultSize(width: 1080, height: 746)
      .defaultLaunchBehavior(presence.mode == .menu ? .suppressed : .automatic)
      .restorationBehavior(presence.mode == .menu ? .disabled : .automatic)
      .onChange(of: presence.workspaceRequest) {
        openWindow(id: "main")
        NSApp.activate()
      }
      .commands { WorkspaceCommands(m: m, showSidebar: $showSidebar) }
    MenuBarExtra(isInserted: Binding(
      get: { presence.mode != .dock },
      set: { inserted in
        if !inserted { presence.select(.dock) }
      })) {
      Tray().environmentObject(m)
    } label: {
      MenuBarIcon()
      if !m.newDownloads.isEmpty { Text("\(m.newDownloads.count)") }
    }.menuBarExtraStyle(.window)
    Settings {
      Preferences().environmentObject(m).tint(FloppyStyle.link)
        .containerBackground(FloppyStyle.canvas, for: .window)
    }
  }
}

private struct WorkspaceKey: FocusedValueKey {
  typealias Value = Bool
}

extension FocusedValues {
  fileprivate var canFindInWorkspace: Bool? {
    get { self[WorkspaceKey.self] }
    set { self[WorkspaceKey.self] = newValue }
  }
}

private struct WorkspaceCommands: Commands {
  @ObservedObject var m: Model
  @Binding var showSidebar: Bool
  @AppStorage("commandKey") private var commandKey = "p"
  @FocusedValue(\.canFindInWorkspace) private var canFind
  private var unavailable: Bool { canFind == nil || m.panel != nil }
  private var locked: Bool { unavailable || m.busy != nil }

  var body: some Commands {
    CommandGroup(after: .windowArrangement) {
      Button("Move to Menu Bar", systemImage: "menubar.rectangle") {
        DesktopPresence.shared.moveToMenuBar()
      }
    }
    CommandGroup(after: .sidebar) {
      Button(showSidebar ? "Hide Sidebar" : "Show Sidebar", systemImage: "sidebar.left") {
        showSidebar.toggle()
      }
      .keyboardShortcut("s", modifiers: [.control, .command]).disabled(unavailable)
      Divider()
      ForEach(Page.navigationOrder) { page in
        Button(page.rawValue, systemImage: page.icon) {
          if m.route != .page(page) { m.route = .page(page) }
        }.disabled(unavailable)
      }
      if !m.drives.isEmpty {
        Menu("Locations", systemImage: "externaldrive") {
          ForEach(m.drives) { drive in
            Button(drive.title, systemImage: drive.symbol) { m.route = .drive(drive.id) }
          }
        }.disabled(unavailable)
      }
    }
    CommandGroup(after: .newItem) {
      Button("Quick Actions…", systemImage: "circle.hexagongrid") {
        m.openTools(m.picked.map(\.url))
      }.keyboardShortcut(KeyEquivalent(commandKey.first ?? "p"), modifiers: [.command, .shift]).disabled(locked)
      Button("Find Files by Text or Source…", systemImage: "text.viewfinder") {
        m.openTools(page: .find)
      }.keyboardShortcut("f", modifiers: [.command, .shift]).disabled(locked)
      Button("Desktop Utilities…", systemImage: "switch.2") { m.panel = .utilities }.disabled(locked)
      Button("Release Pilot…", systemImage: "checklist") { m.panel = .releasePilot }.disabled(unavailable)
      Button("File Shelf…", systemImage: "tray.full") { m.openTools(page: .shelf) }.disabled(locked)
      Divider()
      Button("Connect a Drive…", systemImage: "externaldrive.badge.plus") {
        m.plan = []
        m.panel = .connect
      }.keyboardShortcut("k").disabled(locked)
      Button("Scan Folder…", systemImage: "doc.text.magnifyingglass") { m.chooseScan() }
        .keyboardShortcut("o").disabled(locked)
      Button("Copy Files…", systemImage: "doc.on.doc") {
        m.prepare(choose("Review Copy", files: true, multiple: true))
      }
      .keyboardShortcut("u").disabled(locked)
      Button("Restore Files…", systemImage: "clock.arrow.circlepath") { m.panel = .restore }
        .keyboardShortcut("r", modifiers: [.command, .shift]).disabled(locked)
      Button("Paste Files for Review", systemImage: "doc.on.clipboard") {
        let files =
          NSPasteboard.general.readObjects(
            forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        if files.isEmpty { m.alert = "Copy files in Finder first." } else { m.prepare(files) }
      }.keyboardShortcut("v", modifiers: [.command, .shift]).disabled(locked)
    }
    CommandGroup(after: .pasteboard) {
      Button("Find…", systemImage: "magnifyingglass") {
        NotificationCenter.default.post(name: .findFiles, object: nil)
      }
      .keyboardShortcut("f").disabled(unavailable || canFind != true)
    }
    CommandGroup(after: .undoRedo) {
      Button(m.latestTrashBatch.isEmpty ? "Undo Last File Move" : "Undo Move to Trash…",
             systemImage: "arrow.uturn.backward") {
        m.undoLastMove()
      }.keyboardShortcut("z", modifiers: [.command, .option])
        .disabled(locked || (m.undoable == nil && m.trashRecords.isEmpty))
    }
    CommandGroup(replacing: .help) {
      Button("Floppy Help", systemImage: "questionmark.circle") { m.panel = .help }.disabled(
        unavailable)
    }
  }
}
extension Notification.Name { static let findFiles = Notification.Name("Floppy.Find") }
struct StatusView: View {
  @EnvironmentObject var m: Model
  var compact = false
  var body: some View {
    HStack {
      if m.busy != nil {
        let layout =
          compact
          ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
          : AnyLayout(HStackLayout(spacing: 12))
        layout {
          HStack {
            if m.paused {
              Image(systemName: "pause.circle.fill").foregroundStyle(FloppyStyle.amber)
            } else if m.folderPhase == .waiting && m.selectionRoot != nil {
              Image(systemName: "lock.fill").foregroundStyle(FloppyStyle.amber)
            } else if m.folderLoading && m.selectionRoot != nil {
              ScanIndicator()
            } else {
              ProgressView().controlSize(.small)
            }
            VStack(alignment: .leading, spacing: 3) {
              let title = m.selectionRoot != nil && (m.folderPhase == .checking || m.folderPhase == .waiting)
                ? m.selectionRoot?.name : m.busy
              Text(m.paused ? "Paused" : title ?? "").font(.headline).lineLimit(1).truncationMode(
                .middle)
              let status = m.selectionRoot == nil ? m.progress : m.folderPhase?.label ?? m.progress
              Text(status).font(.callout).foregroundStyle(FloppyStyle.muted)
                .lineLimit(2).truncationMode(.middle).help(status)
            }
            Spacer(minLength: 0)
          }
          HStack {
            Button(
              m.paused ? "Resume" : "Pause", systemImage: m.paused ? "play.fill" : "pause.fill"
            ) {
              m.pause()
            }
            Button("Cancel", systemImage: "xmark") { m.cancel() }
          }.fixedSize()
        }
      } else if let n = m.notice {
        Image(systemName: "info.circle.fill").foregroundStyle(FloppyStyle.jade)
        Text(n).lineLimit(2).truncationMode(.middle).help(n)
        Spacer()
        Button {
          m.notice = nil
        } label: {
          Image(systemName: "xmark").frame(width: 24, height: 24).contentShape(Rectangle())
        }.buttonStyle(.plain).help("Dismiss").accessibilityLabel("Dismiss notification")
      }
    }
  }
}
private struct FloppySidebar: View {
  let compact: Bool
  @EnvironmentObject var m: Model
  @ReducedMotion var reduce: Bool
  @Environment(\.colorSchemeContrast) var contrast
  @Namespace private var selection
  @AppStorage("pinSpaceMap") private var pinMap = false
  @AppStorage("showSidebarTools") private var toolsOpen = true
  private var activeRoute: Route? {
    if case .page(let page) = m.route { return .page(page.sidebarPage(pinMap: pinMap)) }
    return m.route
  }

  private func sidebarItem(_ target: Route, title: String, icon: String, badge: Int = 0)
    -> some View
  {
    let active = activeRoute == target
    return Button {
      if m.route != target { m.route = target }
    } label: {
      HStack(spacing: 10) {
        Image(systemName: icon)
          .font(.system(size: 15, weight: .regular)).frame(width: 19)
          .foregroundStyle(active ? FloppyStyle.link : FloppyStyle.muted)
        Text(title).lineLimit(1).truncationMode(.middle)
          .font(.system(size: 13, weight: active ? .semibold : .regular))
        Spacer(minLength: 0)
        if badge > 0 {
          Text("\(badge)").font(.caption.bold().monospacedDigit())
            .foregroundStyle(FloppyStyle.ink).padding(.horizontal, 6).padding(.vertical, 2)
            .background(FloppyStyle.amber.opacity(0.22), in: Capsule())
        }
      }.foregroundStyle(FloppyStyle.ink)
        .padding(.horizontal, 11).frame(height: compact ? 30 : 34)
        .background {
          if active {
            RoundedRectangle(cornerRadius: 10).fill(FloppyStyle.selected)
              .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(
                contrast == .increased ? FloppyStyle.ink : FloppyStyle.link.opacity(0.10)))
              .shadow(color: .black.opacity(0.04), radius: 2, y: 1)
              .matchedGeometryEffect(id: "selection", in: selection)
          }
        }.animation(reduce ? nil : FloppyStyle.response, value: active)
    }.buttonStyle(RowButton(selected: active))
      .accessibilityAddTraits(active ? .isSelected : []).help(title).id(target)
  }

  private func sectionTitle(_ title: String) -> some View {
    Text(title).font(.callout.weight(.semibold)).foregroundStyle(FloppyStyle.muted)
      .padding(.leading, 11).padding(.top, compact ? 7 : 16).padding(.bottom, compact ? 1 : 4)
      .accessibilityAddTraits(.isHeader)
  }

  private func utility(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      HStack(spacing: 10) {
        Image(systemName: icon).font(.system(size: 15)).frame(width: 19)
          .foregroundStyle(FloppyStyle.muted)
        Text(title).font(.system(size: 13)).lineLimit(1)
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 11).frame(height: compact ? 30 : 34)
    }.buttonStyle(RowButton()).disabled(m.busy != nil || m.emptyingTrash)
  }

  private func pages(_ items: [Page]) -> some View {
    ForEach(items) { page in
      sidebarItem(
        .page(page), title: page.rawValue, icon: page.icon,
        badge: page == .activity ? m.interrupted.count + m.pending.count + m.outstandingPlacements : 0)
    }
  }

  var body: some View {
    VStack(spacing: 0) {
      ScrollViewReader { proxy in
        ScrollView {
          VStack(alignment: .leading, spacing: compact ? 0 : 1) {
            HStack(spacing: 7) {
              Mascot(size: 29).foregroundStyle(FloppyStyle.link)
              Text("Floppy").font(.system(size: 21, weight: .semibold)).tracking(-0.7)
                .foregroundStyle(FloppyStyle.ink)
            }.padding(.leading, 7)
              .padding(.top, compact ? 10 : 19).padding(.bottom, compact ? 10 : 18)
            pages(Page.primary)
            if pinMap { pages([.spaceMap]) }
            sectionTitle("Locations")
            ForEach(m.drives) { d in
              sidebarItem(
                .drive(d.id), title: d.title,
                icon: d.symbol
              )
              .contextMenu {
                Button("Disconnect", systemImage: "eject") { m.disconnect(d) }
              }
            }
            Button {
              m.plan = []
              m.panel = .connect
            } label: {
              HStack(spacing: 10) {
                Image(systemName: "plus.circle").font(.system(size: 15, weight: .medium)).frame(
                  width: 20)
                Text("Connect Drive…").font(.system(size: 13)).lineLimit(1)
                Spacer(minLength: 0)
              }.foregroundStyle(FloppyStyle.link)
                .padding(.horizontal, 11).frame(height: compact ? 30 : 34)
            }.buttonStyle(RowButton()).disabled(m.busy != nil).help("Connect a drive (⌘K)")
            DisclosureGroup(isExpanded: $toolsOpen) {
              utility("Quick Actions", icon: "circle.hexagongrid") {
                m.openTools(m.picked.map(\.url))
              }
              utility("Desktop Utilities", icon: "switch.2") { m.panel = .utilities }
              pages(Page.tools)
            } label: {
              Text("Tools").font(.callout.weight(.semibold)).foregroundStyle(FloppyStyle.muted)
            }.padding(.top, compact ? 6 : 14)
          }.padding(.horizontal, 9).padding(.bottom, compact ? 6 : 14)
        }.scrollBounceBehavior(.basedOnSize).clipped()
          .onChange(of: activeRoute, initial: true) {
            if case .page(let page) = activeRoute, Page.tools.contains(page) { toolsOpen = true }
            if let target = activeRoute { DispatchQueue.main.async { proxy.scrollTo(target) } }
          }
          .onGeometryChange(for: CGFloat.self) {
            $0.size.height
          } action: { _ in
            if let target = activeRoute { proxy.scrollTo(target) }
          }
      }
      Divider().padding(.horizontal, 14)
      HStack(spacing: 2) {
        Button { m.route = .page(.deleted) } label: {
          shortcut("Trash", icon: "trash")
        }.help("Recently Deleted")
        SettingsLink { shortcut("Settings", icon: "gearshape") }
        Button { m.panel = .help } label: {
          shortcut("Help", icon: "questionmark.circle")
        }.help("Floppy Help").accessibilityLabel("Floppy Help")
      }.buttonStyle(RowButton()).foregroundStyle(FloppyStyle.muted)
        .padding(.horizontal, 7).padding(.vertical, compact ? 5 : 10)
    }
    .glassPlate(19, tint: FloppyStyle.sidebar)
    .padding(.vertical, 8).padding(.leading, 9).padding(.trailing, 6)
  }

  private func shortcut(_ label: String, icon: String) -> some View {
    VStack(spacing: 4) {
      Image(systemName: icon).font(.system(size: 15))
      Text(label).font(.system(size: 11, weight: .medium))
    }.frame(maxWidth: .infinity, minHeight: 43)
  }
}

struct Shell: View {
  @EnvironmentObject var m: Model
  @Binding var showSidebar: Bool
  @Local private var hovering = false
  @Local private var searchFocus = ToolbarSearch.Focus()
  @ReducedMotion private var reduceMotion: Bool
  @Local private var pageSearch: String?

  private var showingScan: Bool {
    guard m.folderLoading else { return false }
    switch m.route {
    case .page(.clean), .page(.organize): return true
    case .page(.overview): return m.selectionRoot != nil
    default: return false
    }
  }

  private var searchLabel: String? {
    switch m.route {
    case .page(.clean), .page(.organize): return m.scan.files.isEmpty ? nil : "Search files"
    case .page(.automations): return m.jobs.isEmpty ? nil : "Search folders"
    case .page(.activity): return m.receipts.isEmpty && m.trashRecords.isEmpty && m.placements.isEmpty && m.cloudRemovals.isEmpty ? nil : "Search activity"
    case .page(.deleted):
      let deleted =
        !m.trashRecords.isEmpty || m.entries.contains { $0.deleted != nil }
        || m.receipts.contains { $0.trash != nil && $0.restored == nil }
      return deleted ? "Search deleted files" : nil
    case .drive:
      if m.current?.vault == true {
        return m.current?.id == m.unlocked && m.entries.contains { $0.deleted == nil }
          ? "Search vault" : nil
      }
      return m.listing.isEmpty ? nil : "Search drive"
    default: return pageSearch
    }
  }

  // Keep the sidebar in its own split pane when detail pages change scroll containers.
  var body: some View {
    HSplitView {
      if showSidebar {
        GeometryReader { size in
          // Leave space for the first few locations before the list needs to scroll.
          let regularHeight = 680 + 36 * min(3, m.drives.count)
          FloppySidebar(compact: size.size.height < CGFloat(regularHeight))
        }.frame(minWidth: 201, idealWidth: 211, maxWidth: 230, maxHeight: .infinity)
      }
      detail
        .opacity(showingScan ? 0 : 1)
        .allowsHitTesting(!showingScan)
        .accessibilityHidden(showingScan)
        .overlay {
          // Animate only the scanner. The underlying page must switch and
          // resize immediately, even if a scan closes during navigation.
          ZStack {
            if showingScan {
              FolderScanView()
                .background(WorkspaceBackground())
                .transition(.asymmetric(insertion: .identity, removal: .opacity))
            }
          }
          .animation(reduceMotion || showingScan ? nil : .easeOut(duration: 0.18), value: showingScan)
          .id(m.route)
        }
    }
    .background(WorkspaceBackground())
    .onChange(of: m.busy) {
      if let phase = m.busy ?? m.notice { AccessibilityNotification.Announcement(phase).post() }
    }
    .task(id: m.notice) {
      guard let message = m.notice, message == "Scan complete" || message == "Scan cancelled" else { return }
      do { try await Task.sleep(for: .seconds(2)) } catch { return }
      if !Task.isCancelled && m.notice == message { m.notice = nil }
    }
    .onPreferenceChange(SearchScope.self) { pageSearch = $0 }
    .onChange(of: searchLabel) { if searchLabel == nil { m.query = "" } }
    .focusedSceneValue(
      \.canFindInWorkspace,
      searchLabel != nil || (m.route == .page(.overview) && !m.scan.files.isEmpty)
    )
    .navigationTitle(m.title)
    .toolbarBackground(FloppyStyle.canvas, for: .windowToolbar)
    .toolbarBackgroundVisibility(.visible, for: .windowToolbar)
    .toolbar {
      ToolbarItem(placement: .navigation) {
        Button(showSidebar ? "Hide Sidebar" : "Show Sidebar", systemImage: "sidebar.left") {
          showSidebar.toggle()
        }
      }

      if m.canGoBack && m.route != .page(.spaceMap) {
        ToolbarItem(placement: .navigation) {
          Button("Back", systemImage: "chevron.backward") { m.goBack() }
            .keyboardShortcut("[", modifiers: .command).help("Back")
        }
      }
      if let searchLabel {
        ToolbarItem {
          ToolbarSearch(prompt: searchLabel, text: $m.query, focus: searchFocus)
            .frame(width: 192)
        }.sharedBackgroundVisibility(.hidden)
      }
      ToolbarItem {
        Button("Refresh", systemImage: "arrow.clockwise") {
          m.refreshPage()
          if m.route == .page(.cloudDrive) {
            CloudHub.shared.refreshDrive()
          }
        }.disabled(showingScan).help("Refresh this page and storage usage")
      }
      ToolbarItem {
        Button {
          m.prepare(choose("Review Copy", files: true, multiple: true))
        } label: {
          Label("Copy Files", systemImage: "doc.on.doc")
        }.disabled(m.busy != nil).help("Choose files to copy (⌘U)")
      }
    }
    .tint(FloppyStyle.link)
    .dropDestination(for: URL.self) { urls, _ in
      guard m.busy == nil, m.panel == nil else { return false }
      m.openTools(urls)
      return true
    } isTargeted: {
      hovering = $0 && m.busy == nil && m.panel == nil
    }
    .onReceive(
      NSWorkspace.shared.notificationCenter.publisher(
        for: NSWorkspace.sessionDidResignActiveNotification)
    ) { _ in
      if m.session != nil {
        m.cancel()
        m.lock()
      }
    }
    .onReceive(NotificationCenter.default.publisher(for: .findFiles)) { _ in
      if searchLabel != nil {
        searchFocus.activate()
      } else if m.route == .page(.overview), !m.scan.files.isEmpty {
        m.route = .page(.clean)
        searchFocus.activate()
      }
    }
    .onReceive(
      NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.screensDidSleepNotification)
    ) { _ in
      if m.session != nil {
        m.cancel()
        m.lock()
      }
    }
    .sheet(isPresented: $m.welcome) { ScanWelcome().sheetStyle() }
    .sheet(
      isPresented: Binding(get: { m.panel != nil }, set: { if !$0 { m.panel = nil } }),
      onDismiss: {
        m.plan = []
        m.toolURLs = []
        let next = m.afterTools
        m.afterTools = nil
        next?()
      }
    ) {
      Group {
        switch m.panel {
        case nil: EmptyView()
        case .utilities: DesktopUtilities(session: .shared)
        case .releasePilot: ReleasePilot(hub: .shared)
        case .tools: FileTools(urls: m.toolURLs, page: m.toolPage)
        case .network, .restoreNetwork: NetworkFolder()
        case .restoreCloud: SharePanel(cloud: true, receiving: true) { m.panel = .restoreSource }
        case .restoreSource: Connect(restoring: true)
        case .cloud: SharePanel(cloud: true) { m.panel = .connect }
        case .rule: RuleSetup()
        case .connect: Connect()
        case .review: Review()
        case .finderOrganize:
          if let root = m.plan.first?.url.parent {
            Tidy(files: m.plan, root: root, ideas: m.downloadIdeas)
          }
        case .restore:
          if m.drives.isEmpty && m.receipts.isEmpty {
            Connect(restoring: true)
          } else {
            RestorePicker()
          }
        case .create: CreateVault()
        case .help: Help()
        }
      }.sheetStyle()
    }
    .alert(
      "Floppy", isPresented: Binding(get: { m.alert != nil }, set: { if !$0 { m.alert = nil } })
    ) {
      Button("OK") { m.alert = nil }
    } message: {
      Text(m.alert ?? "")
    }
  }

  private func workspaceTabs(_ pages: [Page], title: String) -> some View {
    HStack {
      Picker(title, selection: $m.route) {
        ForEach(pages) { page in
          Text(page == .organize ? "Organize" : page == .activity ? "History" : page.rawValue)
            .tag(Optional(Route.page(page)))
        }
      }.pickerStyle(.segmented).labelsHidden().fixedSize()
      Spacer()
      if title == "Activity" {
        Button("Restore Files…", systemImage: "arrow.uturn.backward") { m.panel = .restore }
          .disabled(m.busy != nil)
      } else {
        Button("Tools…", systemImage: "circle.hexagongrid") { m.openTools(m.picked.map(\.url)) }
          .disabled(m.busy != nil).help("Quick Actions, Find and Shelf")
      }
    }.padding(.horizontal, 20).padding(.top, 12)
  }
  private var detail: some View {
    VStack(spacing: 0) {
      if let stream = m.stream {
        HStack {
          Label(
            m.mounted ? "Read-only Finder preview" : "Connecting Finder…",
            systemImage: "externaldrive")
          Text(stream.file.name).lineLimit(1).truncationMode(.middle)
          Spacer()
          if m.mounted { Button("Show") { NSWorkspace.shared.open(stream.folder) } }
          Button("Stop") { m.stopStream() }
        }.padding(12).background(FloppyStyle.sidebar)
      }

      if m.route == .page(.organize) || m.route == .page(.shared) {
        workspaceTabs([.organize, .shared], title: "Files")
      } else if m.route == .page(.activity) || m.route == .page(.deleted) {
        workspaceTabs([.activity, .deleted], title: "Activity")
      }
      switch m.route {
      case .page(.clean), .page(.organize): FileBrowser(organize: m.route == .page(.organize))
      case .page(.spaceMap): SpaceMap(group: m.initialMapGroup)
      case .page(.cloudDrive): CloudDrivePage()
      case .page(.apps): AppsPage()
      case .page(.agents): AgentAccess()
      case .page(.automations): AutomationsPage()
      case .page(.shared): Sharing()
      case .page(.activity): History()
      case .page(.deleted): Deleted()
      case .drive: if let d = m.current { DriveView(d: d).id(d.id) }
      default: Overview()
      }
      if m.busy != nil || m.notice != nil {
        Divider()
        StatusView().padding(.horizontal, 24).padding(.vertical, 10).background(FloppyStyle.sidebar)
      }
    }
    .frame(minWidth: 490, maxWidth: .infinity, maxHeight: .infinity)
    .clipped()
    .overlay {
      if hovering {
        ZStack {
          Color.clear.glassPlate(22)
            .overlay(
              RoundedRectangle(cornerRadius: 22).strokeBorder(
                FloppyStyle.link, style: StrokeStyle(lineWidth: 2, dash: [8, 5])))
          VStack(spacing: 12) {
            Mascot(size: 110).foregroundStyle(FloppyStyle.link)
            Text("Drop for Quick Actions").font(.title2.bold())
            Text("Review files, add to the shelf or choose an action.").foregroundStyle(.secondary)
          }
        }.padding(16).allowsHitTesting(false)
          .transition(reduceMotion ? .opacity : .scale(scale: 0.98).combined(with: .opacity))
      }
    }.animation(reduceMotion ? nil : FloppyStyle.response, value: hovering)
  }
}
typealias Local<Value> = SwiftUI.State<Value>
