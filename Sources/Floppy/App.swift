import AppKit
import Core
import ReleaseRead
import SwiftUI

final class Delegate: NSObject, NSApplicationDelegate {
  private var timer: Timer?
  @MainActor func applicationDidFinishLaunching(_ notification: Notification) {
    let m = Model.shared
    if UserDefaults.standard.object(forKey: "dock") as? Bool == false {
      NSApp.setActivationPolicy(.accessory)
    }
    DropTray.shared.start()
    ConnectionMonitor.shared.start()
    timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
      Task { @MainActor in
        m.backupDue()
        m.pollJobs()
      }
    }
    m.pollJobs()
    for name in [
      NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification,
      NSWorkspace.didWakeNotification,
    ] {
      NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) {
        _ in Task { @MainActor in m.refresh() }
      }
    }
  }
  @MainActor func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool)
    -> Bool
  {
    if !hasVisibleWindows {
      sender.windows.first(where: { $0.identifier?.rawValue == "main" })?.makeKeyAndOrderFront(nil)
    }
    return true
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
    Model.shared.stopStream()
    return .terminateNow
  }
}
// This explicit diagnostic runs in the packaged binary before loading the GUI,
// application state, scheduled jobs or account settings. No arbitrary URL inputs.
#if !LAYOUT_CHECKS
  @main
#endif
enum FloppyLaunch {
  @MainActor static func main() {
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
  @StateObject var m = Model.shared
  @AppStorage("showMenu") var showMenu = true
  @Local private var showSidebar = true
  var body: some Scene {
    Window("Floppy", id: "main") {
      Shell(showSidebar: $showSidebar).environmentObject(m).frame(minWidth: 760, minHeight: 540)
    }.defaultSize(width: 1080, height: 746)
      .commands {
        CommandGroup(after: .sidebar) {
          Button(showSidebar ? "Hide Sidebar" : "Show Sidebar") { showSidebar.toggle() }
            .keyboardShortcut("s", modifiers: [.control, .command])
        }
        CommandGroup(after: .newItem) {
          Button("Connect a Drive…") {
            m.plan = []
            m.panel = .connect
          }.keyboardShortcut("k")
          Button("Scan Folder…") { m.chooseScan() }.keyboardShortcut("o")
          Button("Copy Files…") { m.prepare(choose("Review", files: true, multiple: true)) }
            .keyboardShortcut("u")
          Button("Paste Files for Review") {
            let files =
              NSPasteboard.general.readObjects(
                forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
            if files.isEmpty { m.alert = "Copy files in Finder first." } else { m.prepare(files) }
          }.keyboardShortcut("v", modifiers: [.command, .shift])
          Button("Find…") { NotificationCenter.default.post(name: .findFiles, object: nil) }
            .keyboardShortcut("f")
        }
        CommandGroup(replacing: .undoRedo) {
          Button("Undo Last File Move") { if let r = m.undoable { m.undo(r) } }.keyboardShortcut(
            "z"
          ).disabled(m.undoable == nil)
        }
        CommandGroup(replacing: .help) { Button("Floppy Help") { m.panel = .help } }
      }
    MenuBarExtra("Floppy", systemImage: "externaldrive", isInserted: $showMenu) {
      Tray().environmentObject(m)
    }.menuBarExtraStyle(.window)
    Settings { Preferences().environmentObject(m) }
  }
}
extension Notification.Name { static let findFiles = Notification.Name("Floppy.Find") }
struct Tray: View {
  @EnvironmentObject var m: Model
  @Environment(\.openWindow) var open
  func show() {
    open(id: "main")
    NSApp.activate(ignoringOtherApps: true)
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(spacing: 12) {
        Mascot(size: 58)
        VStack(alignment: .leading, spacing: 3) {
          Text("Floppy").font(.system(size: 21, weight: .bold, design: .rounded))
          Text(m.capacity > 0 ? "\(bytes(m.free)) available" : "Storage unavailable")
            .foregroundStyle(.secondary)
        }
      }
      Divider()
      if m.busy != nil { StatusView() }
      if !m.jobs.isEmpty {
        Button("Review suggestions (\(m.suggestions.values.reduce(0){$0+$1.count}))") {
          show()
          m.route = .page(.automations)
        }
      }
      Button("Open Floppy") { show() }.buttonStyle(.borderedProminent)
      Button("Choose Files to Copy…") {
        show()
        m.prepare(choose("Review", files: true, multiple: true))
      }
      if let d = m.drives.first {
        Button("Open Drive") {
          show()
          m.route = .drive(d.id)
        }
      }
      Divider()
      SettingsLink { Text("Settings…") }
      Button("Quit Floppy") { NSApp.terminate(nil) }
    }.padding(20).frame(width: 310).dropDestination(for: URL.self) { urls, _ in
      show()
      m.prepare(urls)
      return true
    }
  }
}
struct StatusView: View {
  @EnvironmentObject var m: Model
  var body: some View {
    HStack {
      if m.busy != nil {
        ProgressView().controlSize(.small)
        VStack(alignment: .leading) {
          Text(m.paused ? "Paused" : m.busy ?? "").bold()
          Text(m.progress).font(.caption).foregroundStyle(.secondary)
            .lineLimit(2).truncationMode(.middle).help(m.progress)
        }
        Spacer()
        Button(m.paused ? "Resume" : "Pause") { m.pause() }
        Button("Cancel") { m.cancel() }
      } else if let n = m.notice {
        Image(systemName: "info.circle.fill").foregroundStyle(Color.accentColor)
        Text(n).lineLimit(2)
        Spacer()
        Button {
          m.notice = nil
        } label: {
          Image(systemName: "xmark")
        }.buttonStyle(.plain).help("Dismiss").accessibilityLabel("Dismiss notification")
      }
    }
  }
}
private struct FloppySidebar: View {
  let compact: Bool
  @EnvironmentObject var m: Model

  private func sidebarItem(_ target: Route, title: String, icon: String, badge: Int = 0)
    -> some View
  {
    let active = m.route == target
    return Button {
      if !active { m.route = target }
    } label: {
      HStack(spacing: 9) {
        Image(systemName: icon).font(.system(size: 15, weight: .medium)).frame(width: 20)
          .foregroundStyle(active ? .white : FloppyStyle.muted)
        Text(title).lineLimit(1).truncationMode(.middle)
          .font(.system(size: 14, weight: active ? .semibold : .regular))
        Spacer(minLength: 0)
        if badge > 0 {
          Text("\(badge)").font(.caption.bold()).padding(.horizontal, 6).padding(.vertical, 2)
            .background(.primary.opacity(0.12), in: Capsule())
        }
      }.foregroundStyle(active ? Color.white : FloppyStyle.ink)
        .padding(.horizontal, 10).frame(height: compact ? 29 : 35)
        .background {
          if active {
            RoundedRectangle(cornerRadius: 11).fill(FloppyStyle.blue.gradient)
              .shadow(color: FloppyStyle.blue.opacity(0.25), radius: 4, y: 2)
          }
        }.contentShape(Rectangle())
    }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : []).id(target)
  }

  private func sectionTitle(_ title: String) -> some View {
    Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(FloppyStyle.muted)
      .padding(.leading, 11).padding(.top, compact ? 5 : 12).padding(.bottom, compact ? 1 : 3)
      .accessibilityAddTraits(.isHeader)
  }

  private func group(_ title: String, _ pages: [Page]) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      sectionTitle(title)
      ForEach(pages) { page in
        sidebarItem(
          .page(page), title: page.rawValue, icon: page.icon,
          badge: page == .activity ? m.interrupted.count + m.pending.count : 0)
      }
    }
  }

  var body: some View {
    VStack(spacing: 0) {
      ScrollViewReader { proxy in
        ScrollView {
          VStack(alignment: .leading, spacing: compact ? 2 : 5) {
            HStack(spacing: 9) {
              Mascot(size: compact ? 35 : 45)
              Text("Floppy").font(.system(size: 24, weight: .bold, design: .rounded))
            }.padding(.leading, 5).padding(.vertical, compact ? 3 : 6)
            group("Workspace", [.overview, .clean, .organize, .apps])
            group("Tools", [.shared, .automations, .agents])
            group("History", [.activity, .deleted])
            sectionTitle("Locations")
            ForEach(m.drives) { d in
              sidebarItem(
                .drive(d.id), title: d.title,
                icon: d.vault ? "lock.shield" : d.sync ? "cloud" : "externaldrive"
              )
              .contextMenu { Button("Disconnect") { m.disconnect(d) } }
            }
            Button {
              m.plan = []
              m.panel = .connect
            } label: {
              Label("Connect Drive", systemImage: "plus.circle")
            }.buttonStyle(.plain).foregroundStyle(FloppyStyle.link).padding(.leading, 11).padding(
              .vertical, 5)
          }.padding(.horizontal, 12).padding(.bottom, compact ? 6 : 15)
        }.clipped()
          .onChange(of: m.route, initial: true) {
            if let target = m.route { proxy.scrollTo(target) }
          }
          .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { _ in
            if let target = m.route { proxy.scrollTo(target) }
          }
      }
      Divider().padding(.horizontal, 15)
      HStack {
        SettingsLink { Label("Settings", systemImage: "gearshape") }
        Spacer()
        Button {
          m.panel = .help
        } label: {
          Image(systemName: "questionmark.circle")
        }.help("Floppy Help")
      }.buttonStyle(.plain).foregroundStyle(.secondary).padding(.horizontal, 19).padding(
        .vertical, compact ? 11 : 19)
    }
    .background(FloppyStyle.surface)
  }
}

struct Shell: View {
  @EnvironmentObject var m: Model
  @Binding var showSidebar: Bool
  @Local private var hovering = false
  @FocusState private var searching: Bool

  // Keep the sidebar in its own split pane when detail pages change scroll containers.
  var body: some View {
    HSplitView {
      if showSidebar {
        GeometryReader { size in
          // Leave space for the first few locations before the list needs to scroll.
          let regularHeight = 640 + 40 * min(3, m.drives.count)
          FloppySidebar(compact: size.size.height < CGFloat(regularHeight))
        }.frame(minWidth: 196, idealWidth: 214, maxWidth: 236, maxHeight: .infinity)
      }
      detail
    }
    .navigationTitle(m.title)
    .toolbarBackground(FloppyStyle.canvas, for: .windowToolbar)
    .toolbarBackgroundVisibility(.visible, for: .windowToolbar)
    .toolbar {
      ToolbarItem(placement: .navigation) {
        Button(showSidebar ? "Hide Sidebar" : "Show Sidebar", systemImage: "sidebar.left") {
          showSidebar.toggle()
        }
      }

      if m.route != .page(.overview) {
        ToolbarItem {
          HStack {
            Image(systemName: "magnifyingglass")
            TextField("Search " + m.title, text: $m.query).textFieldStyle(.plain).focused(
              $searching
            ).frame(
              width: 158)
            if !m.query.isEmpty {
              Button {
                m.query = ""
              } label: {
                Image(systemName: "xmark.circle.fill")
              }.buttonStyle(.plain).accessibilityLabel("Clear search")
            }
          }.padding(.horizontal, 7)
        }
      }
      ToolbarItem {
        Button("Refresh", systemImage: "arrow.clockwise") { m.refresh() }.help(
          "Refresh storage and locations")
      }
      ToolbarItem {
        Button {
          m.prepare(choose("Review Copy", files: true, multiple: true))
        } label: {
          Label("Copy Files", systemImage: "plus").labelStyle(.titleAndIcon)
        }.buttonStyle(.borderedProminent).tint(FloppyStyle.blue)
          .disabled(m.busy != nil).help("Choose files to copy (⌘U)")
      }
    }
    .tint(FloppyStyle.blue)
    .dropDestination(for: URL.self) { urls, _ in
      m.prepare(urls)
      return true
    } isTargeted: {
      hovering = $0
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
      if m.route == .page(.overview) { m.route = .page(.clean) }
      DispatchQueue.main.async { searching = true }
    }
    .onReceive(
      NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.screensDidSleepNotification)
    ) { _ in
      if m.session != nil {
        m.cancel()
        m.lock()
      }
    }
    .sheet(
      isPresented: Binding(get: { m.panel != nil }, set: { if !$0 { m.panel = nil } }),
      onDismiss: { m.plan = [] }
    ) {
      switch m.panel {
      case nil: EmptyView()
      case .network: NetworkFolder()
      case .cloud: SharePanel(cloud: true)
      case .rule: RuleSetup()
      case .connect: Connect()
      case .review: Review()
      case .restore: RestorePicker()
      case .create: CreateVault()
      case .help: Help()
      }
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
        }.padding(12).background(.bar)
      }

      switch m.route {
      case .page(.clean), .page(.organize): FileBrowser(organize: m.route == .page(.organize))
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
        StatusView().padding(.horizontal, 24).padding(.vertical, 10).background(.bar)
      }
    }
    .frame(minWidth: 490, maxWidth: .infinity, maxHeight: .infinity)
    .clipped()
    .background(FloppyStyle.canvas)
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
      }
    }
  }
}
typealias Local<Value> = SwiftUI.State<Value>
