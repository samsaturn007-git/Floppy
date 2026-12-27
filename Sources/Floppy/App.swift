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
    let reply = DispatchWorkItem { sender.reply(toApplicationShouldTerminate: true) }
    DriveLinks.queue.async {
      DispatchQueue.main.async {
        if !reply.isCancelled { reply.perform(); reply.cancel() }
      }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
      if !reply.isCancelled { reply.perform(); reply.cancel() }
    }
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
  @Environment(\.accessibilityReduceTransparency) var opaque
  @Environment(\.colorSchemeContrast) var contrast
  @Namespace private var selection

  private func sidebarItem(_ target: Route, title: String, icon: String, scene: Scenery, badge: Int = 0)
    -> some View
  {
    let active = m.route == target
    let palette = scene.palette
    return Button {
      if !active { m.route = target }
    } label: {
      HStack(spacing: 10) {
        Image(systemName: icon)
          .font(.system(size: 15, weight: .medium)).frame(width: 20)
          .symbolVariant(active ? .fill : .none)
          .foregroundStyle(contrast == .increased ? FloppyStyle.ink : palette.accent)
        Text(title).lineLimit(1).truncationMode(.middle)
          .font(.system(size: 14, weight: active ? .semibold : .regular))
        Spacer(minLength: 0)
        if badge > 0 {
          Text("\(badge)").font(.caption.bold().monospacedDigit())
            .foregroundStyle(FloppyStyle.ink).padding(.horizontal, 6).padding(.vertical, 2)
            .background(FloppyStyle.amber.opacity(0.22), in: Capsule())
        }
      }.foregroundStyle(FloppyStyle.ink)
        .padding(.horizontal, 11).frame(height: compact ? 30 : 36)
        .background {
          if active {
            RoundedRectangle(cornerRadius: 10).fill(palette.selection)
              .overlay {
                if contrast == .increased {
                  RoundedRectangle(cornerRadius: 10).strokeBorder(FloppyStyle.ink)
                }
              }.matchedGeometryEffect(id: "selection", in: selection)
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

  private func pages(_ items: [Page]) -> some View {
    ForEach(items) { page in
      sidebarItem(
        .page(page), title: page.rawValue, icon: page.icon, scene: page.scenery,
        badge: page == .activity ? m.interrupted.count + m.pending.count : 0)
    }
  }

  var body: some View {
    VStack(spacing: 0) {
      ScrollViewReader { proxy in
        ScrollView {
          VStack(alignment: .leading, spacing: compact ? 1 : 3) {
            HStack(spacing: 7) {
              Mascot(size: 28).foregroundStyle(FloppyStyle.link)
              Text("Floppy").font(.system(size: 22, weight: .semibold)).tracking(-0.7)
                .foregroundStyle(FloppyStyle.ink)
            }.padding(.leading, 7)
              .padding(.top, compact ? 10 : 19).padding(.bottom, compact ? 10 : 18)
            pages([.overview, .spaceMap, .clean, .organize, .shared])
            sectionTitle("Locations")
            pages([.cloudDrive])
            ForEach(m.drives) { d in
              sidebarItem(
                .drive(d.id), title: d.title,
                icon: d.symbol, scene: d.scenery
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
                Text("Connect a Drive…").font(.system(size: 14)).lineLimit(1)
                Spacer(minLength: 0)
              }.foregroundStyle(FloppyStyle.link)
                .padding(.horizontal, 11).frame(height: compact ? 30 : 36)
            }.buttonStyle(RowButton()).disabled(m.busy != nil).help("Connect a drive (⌘K)")
            sectionTitle("History")
            pages([.activity, .deleted])
            sectionTitle("Tools")
            pages([.apps, .automations, .agents])
          }.padding(.horizontal, 11).padding(.bottom, compact ? 6 : 14)
        }.scrollBounceBehavior(.basedOnSize).clipped()
          .onChange(of: m.route, initial: true) {
            if let target = m.route { proxy.scrollTo(target) }
          }
          .onGeometryChange(for: CGFloat.self) {
            $0.size.height
          } action: { _ in
            if let target = m.route { proxy.scrollTo(target) }
          }
      }
      Divider().padding(.horizontal, 18)
      HStack(spacing: 4) {
        SettingsLink {
          HStack(spacing: 10) {
            Image(systemName: "gearshape").font(.system(size: 15)).frame(width: 20)
            Text("Settings")
            Spacer(minLength: 0)
          }.padding(.horizontal, 11).frame(height: 32)
        }
        Button {
          m.panel = .help
        } label: {
          Image(systemName: "questionmark.circle").font(.system(size: 16)).frame(
            width: 32, height: 32)
        }.help("Floppy Help").accessibilityLabel("Floppy Help")
      }.buttonStyle(RowButton()).foregroundStyle(FloppyStyle.muted)
        .padding(.horizontal, 11).padding(.vertical, compact ? 5 : 11)
    }
    .background {
      if opaque || contrast == .increased {
        FloppyStyle.sidebar
      } else {
        Rectangle().fill(.regularMaterial).overlay(FloppyStyle.sidebar.opacity(0.94))
      }
    }
  }
}

struct Shell: View {
  @EnvironmentObject var m: Model
  @Binding var showSidebar: Bool
  @Local private var hovering = false
  @Local private var searchFocus = ToolbarSearch.Focus()
  @ReducedMotion private var reduceMotion: Bool
  @Local private var pageSearch: String?

  private var workspaceScene: Scenery {
    if case .page(let page) = m.route { return page.scenery }
    return m.current?.scenery ?? Page.overview.scenery
  }

  private var searchLabel: String? {
    switch m.route {
    case .page(.clean), .page(.organize): return m.scan.files.isEmpty ? nil : "Search files"
    case .page(.automations): return m.jobs.isEmpty ? nil : "Search folders"
    case .page(.activity): return m.receipts.isEmpty && m.trashRecords.isEmpty ? nil : "Search activity"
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
          let regularHeight = 715 + 40 * min(3, m.drives.count)
          FloppySidebar(compact: size.size.height < CGFloat(regularHeight))
        }.frame(minWidth: 216, idealWidth: 224, maxWidth: 236, maxHeight: .infinity)
      }
      detail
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
        }.help(
          "Refresh this page and storage usage")
      }
      ToolbarItem {
        Button {
          m.prepare(choose("Review Copy", files: true, multiple: true))
        } label: {
          Label("Copy Files", systemImage: "doc.on.doc").labelStyle(.titleAndIcon)
        }.glassAction(primary: m.route != .page(.overview))
          .disabled(m.busy != nil).help("Choose files to copy (⌘U)")
      }
    }
    .tint(FloppyStyle.link)
    .dropDestination(for: URL.self) { urls, _ in
      guard m.busy == nil, m.panel == nil else { return false }
      m.prepare(urls)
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
      onDismiss: { m.plan = [] }
    ) {
      Group {
        switch m.panel {
        case nil: EmptyView()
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
    .environment(\.workspaceScene, workspaceScene)
    .background(WorkspaceBackground(scene: workspaceScene))
    .overlay {
      if hovering {
        ZStack {
          RoundedRectangle(cornerRadius: 22).fill(.regularMaterial)
            .overlay(
              RoundedRectangle(cornerRadius: 22).strokeBorder(
                FloppyStyle.link, style: StrokeStyle(lineWidth: 2, dash: [8, 5])))
          VStack(spacing: 12) {
            Mascot(size: 110)
            Text("Drop files to review a copy").font(.title2.bold())
            Text("You’ll choose a destination before copying.").foregroundStyle(.secondary)
          }
        }.padding(16).allowsHitTesting(false)
          .transition(reduceMotion ? .opacity : .scale(scale: 0.98).combined(with: .opacity))
      }
    }.animation(reduceMotion ? nil : FloppyStyle.response, value: hovering)
  }
}
typealias Local<Value> = SwiftUI.State<Value>
