import AppKit
import SwiftUI

/// A nonactivating panel takes keyboard focus without switching desktops.
/// Only choosing a destination activates Floppy's main window.
private final class RingPanel: NSPanel {
  override var canBecomeKey: Bool { true }
  var handle: ((NSEvent) -> Bool)?
  var lostFocus: (() -> Void)?
  override func resignKey() {
    super.resignKey()
    lostFocus?()
  }
  override func sendEvent(_ event: NSEvent) {
    if event.type == .keyDown, handle?(event) == true { return }
    super.sendEvent(event)
  }
}

enum RingAction: String, CaseIterable {
  case actions = "Quick Actions", find = "Find files", shelf = "File Shelf", clean = "Free Up Space"
  case cloud = "Cloud Drive", restore = "Restore files", files = "Files", explore = "Explore Floppy"
  case desktop = "Desktop", clipboard = "Clipboard", capture = "Capture", integrations = "Integrations"
  case live = "Live status", map = "Space Map", apps = "Applications", system = "System Tools"

  static let quick: [Self] = [.actions, .find, .shelf, .clean, .cloud, .restore, .files, .explore]
  static let utilities: [Self] = [.desktop, .clipboard, .capture, .integrations, .live, .map, .apps, .system]
  var icon: String {
    switch self {
    case .actions: "bolt.fill"
    case .find: "magnifyingglass"
    case .shelf: "tray.full"
    case .clean: "sparkles"
    case .cloud: Page.cloudDrive.icon
    case .restore: "clock.arrow.circlepath"
    case .files: "folder"
    case .explore: "list.bullet.rectangle"
    case .desktop: "macwindow"
    case .clipboard: "clipboard"
    case .capture: "camera.viewfinder"
    case .integrations: "point.3.connected.trianglepath.dotted"
    case .live: "waveform.path.ecg"
    case .map: Page.spaceMap.icon
    case .apps: Page.apps.icon
    case .system: "wrench.and.screwdriver"
    }
  }

  @MainActor func open(_ m: Model, selection: [URL]) {
    m.activateWorkspace()
    guard m.panel == nil, !m.welcome, NSApp.modalWindow == nil,
          NSApp.windows.first(where: { $0.identifier?.rawValue == "main" })?.attachedSheet == nil else {
      AccessibilityNotification.Announcement("Finish or close the open Floppy dialog first.").post()
      return
    }
    switch self {
    case .actions: m.openTools(selection)
    case .find: m.openTools(page: .find)
    case .shelf: m.openTools(page: .shelf)
    case .clean: m.route = .page(.clean)
    case .cloud: m.route = .page(.cloudDrive)
    case .restore: if m.idle { m.panel = .restore }
    case .files: m.route = .page(.organize)
    case .explore: m.panel = .features
    case .live: m.panel = .ringStatus
    case .map: m.route = .page(.spaceMap)
    case .apps: m.route = .page(.apps)
    case .system: m.panel = .ringSystem
    case .desktop, .clipboard, .capture, .integrations:
      m.utilitySection = rawValue
      m.panel = .utilities
    }
  }
}

@MainActor final class RingSelection: ObservableObject {
  @Published var quick = true
  @Published var index = 0
  var actions: [RingAction] { quick ? RingAction.quick : RingAction.utilities }
  var current: RingAction { actions[index] }
  var title: String { quick ? "Quick Actions" : "Desktop Utilities" }
  var run: (RingAction) -> Void = { _ in }
  var close: () -> Void = {}
  var drop: ([URL]) -> Void = { _ in }

  func changePage(_ first: Bool) {
    quick = first
    index = 0
    AccessibilityNotification.Announcement(title + ". " + current.rawValue + ". 1 of 8.").post()
  }

  func key(_ event: NSEvent) -> Bool {
    // Let VoiceOver and other system commands pass through untouched.
    guard event.modifierFlags.intersection([.control, .option, .command]).isEmpty else { return false }
    switch event.keyCode {
    case 53: close()
    case 48: if !event.isARepeat { changePage(!quick) }
    case 36, 49, 76: if !event.isARepeat { run(current) }
    case 123, 124, 125, 126:
      let forward = event.keyCode == 124 || event.keyCode == 125
      index = (index + (forward ? 1 : -1) + actions.count) % actions.count
      AccessibilityNotification.Announcement(current.rawValue + ". \(index + 1) of \(actions.count)").post()
    default:
      guard let number = Int(event.charactersIgnoringModifiers ?? ""), (1...actions.count).contains(number) else { return false }
      if !event.isARepeat { run(actions[number - 1]) }
    }
    return true
  }
}

@MainActor final class ActionRing {
  static let shared = ActionRing()
  private var panel: RingPanel?

  func dismiss() {
    let old = panel
    panel = nil
    old?.lostFocus = nil
    old?.orderOut(nil)
    old?.contentView = nil
  }

  static func frame(around point: CGPoint, inside bounds: CGRect) -> CGRect {
    let width = min(bounds.width, ActionRingView.width), height = min(bounds.height, ActionRingView.height)
    return CGRect(x: min(max(point.x - width / 2, bounds.minX), bounds.maxX - width),
                  y: min(max(point.y - height / 2, bounds.minY), bounds.maxY - height),
                  width: width, height: height)
  }

  func toggle() {
    if panel?.isVisible == true { dismiss(); return }
    let point = NSEvent.mouseLocation
    guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) ?? NSScreen.main else { return }
    let frame = Self.frame(around: point, inside: screen.visibleFrame)
    let window = RingPanel(contentRect: frame, styleMask: [.nonactivatingPanel, .borderless],
                           backing: .buffered, defer: false)
    let selection = RingSelection()
    let usePicked = NSApp.isActive && NSApp.keyWindow?.identifier?.rawValue == "main"
    selection.close = { [weak self] in self?.dismiss() }
    selection.run = { [weak self] action in
      self?.dismiss()
      action.open(.shared, selection: usePicked && action == .actions ? Model.shared.picked.map(\.url) : [])
    }
    selection.drop = { [weak self] urls in
      self?.dismiss()
      Model.shared.showTools(urls)
    }
    window.isReleasedWhenClosed = false
    window.level = .popUpMenu
    window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
    window.backgroundColor = .clear
    window.isOpaque = false
    window.hasShadow = true
    window.hidesOnDeactivate = false
    window.title = "Floppy Action Ring"
    window.handle = { selection.key($0) }
    window.lostFocus = selection.close
    let scale = min(frame.width / ActionRingView.width, frame.height / ActionRingView.height)
    window.contentView = NSHostingView(rootView: ActionRingView(selection: selection)
      .scaleEffect(scale).frame(width: frame.width, height: frame.height))
    panel = window
    window.makeKeyAndOrderFront(nil)
    window.orderFrontRegardless()
    AccessibilityNotification.Announcement("Floppy Action Ring. Quick Actions. Use arrows, Return to open, Tab for Desktop Utilities, Escape to close.").post()
  }
}

struct ActionRingView: View {
  static let width: CGFloat = 438, height: CGFloat = 486
  @ObservedObject var selection: RingSelection
  @ReducedMotion private var reduce: Bool
  @Environment(\.colorSchemeContrast) private var contrast
  private var scheme: ColorScheme { ThemeSelection.shared.scheme }
  @Environment(\.accessibilityReduceTransparency) private var opaque
  @Local private var shown = false
  @Local private var rotation: Double = 0
  private var solid: Bool { opaque || contrast == .increased }
  @Local private var targeted = false
  @AccessibilityFocusState private var focused: RingAction?

  private func node(_ action: RingAction, _ index: Int) -> some View {
    let angle = Double(index) * .pi / 4
    let selected = index == selection.index
    return Button { selection.run(action) } label: {
      VStack(spacing: 6) {
        Image(systemName: action.icon).font(.system(size: 21, weight: .medium))
          .foregroundStyle(selected ? .white : FloppyStyle.link)
          .symbolVariant(selected ? .fill : .none)
        Text(action.rawValue).font(.system(size: 12, weight: .medium))
          .lineLimit(1).minimumScaleFactor(0.78)
      }
      .frame(width: 98, height: 68)
      .overlay(alignment: .topTrailing) {
        Text(String(index + 1)).font(.caption2.weight(.semibold).monospacedDigit())
          .foregroundStyle(selected ? .white : FloppyStyle.muted).padding(.top, 8).padding(.trailing, 10)
      }
      .foregroundStyle(selected ? .white : FloppyStyle.ink)
      .background {
        if selected {
          RoundedRectangle(cornerRadius: 21, style: .continuous).fill(FloppyStyle.colors.gradient)
            .overlay {
              if !solid {
                RoundedRectangle(cornerRadius: 21, style: .continuous)
                  .fill(FloppyStyle.reflection(scheme, primary: true))
              }
            }
        }
      }
      .glassPlate(21, tint: selected ? FloppyStyle.accent : FloppyStyle.surface, interactive: true)
      .shadow(color: selected && !solid ? FloppyStyle.colors.graph.opacity(0.28) : .clear, radius: 9, y: 3)
      .overlay {
        if selected {
          RoundedRectangle(cornerRadius: 21, style: .continuous)
            .strokeBorder(contrast == .increased ? FloppyStyle.ink : FloppyStyle.colors.highlight,
                          lineWidth: contrast == .increased ? 3 : 1.5)
        }
      }
      .contentShape(RoundedRectangle(cornerRadius: 21))
    }.buttonStyle(.plain)
      .onHover { inside in if inside { selection.index = index } }
      .accessibilityLabel(action.rawValue)
      .accessibilitySortPriority(Double(8 - index))
      .accessibilityValue("Shortcut \(index + 1)")
      .accessibilityAddTraits(selected ? .isSelected : [])
      .accessibilityFocused($focused, equals: action)
      .scaleEffect(selected && !reduce ? 1.055 : 1)
      .offset(x: 151 * sin(angle), y: -151 * cos(angle))
  }

  private var orbit: some View {
    let color = FloppyStyle.colors
    let radius: CGFloat = 91
    return ZStack {
      if !solid {
        Circle().fill(.radialGradient(colors: [color.graph.opacity(0.27), .clear],
                                      center: .center, startRadius: 0, endRadius: 80))
          .frame(width: 160, height: 160).offset(y: -111)
          .rotationEffect(.degrees(rotation))
      }
      Circle().stroke(color.link.opacity(solid ? 0.58 : 0.32),
                      style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [0.5, 2 * .pi * radius / 64 - 0.5]))
        .frame(width: radius * 2)
      Circle().trim(from: 0.697, to: 0.803)
        .stroke(color.link, style: StrokeStyle(lineWidth: solid ? 5 : 3, lineCap: .round))
        .frame(width: radius * 2)
        .overlay {
          Circle().fill(color.link).frame(width: 9, height: 9)
            .overlay(Circle().strokeBorder(FloppyStyle.surface, lineWidth: 2))
            .offset(y: -radius)
        }
        .rotationEffect(.degrees(rotation))
    }
    .allowsHitTesting(false).accessibilityHidden(true)
    .onChange(of: selection.index, initial: true) {
      // Wrap across button eight and one along the shortest arc.
      let target = Double(selection.index) * 45
      let delta = (target - rotation).remainder(dividingBy: 360)
      withAnimation(reduce || !shown ? nil : .snappy(duration: 0.22)) { rotation += delta }
    }
  }

  var body: some View {
    VStack(spacing: 6) {
      GlassTabs(title: "Actions", first: Binding(get: { selection.quick }, set: selection.changePage),
                leading: ("Quick Actions", "bolt"), trailing: ("Desktop Utilities", "switch.2"))
        .accessibilitySortPriority(10)
      ZStack {
        orbit
        Button(action: selection.close) {
          VStack(spacing: 7) {
            Image(systemName: selection.current.icon).font(.system(size: 30, weight: .medium))
              .foregroundStyle(FloppyStyle.link).contentTransition(reduce ? .identity : .symbolEffect(.replace))
            Text(targeted ? "Drop files" : selection.current.rawValue).font(.headline)
              .lineLimit(1).minimumScaleFactor(0.8).frame(width: 126)
            Label("Close", systemImage: "xmark").font(.callout).foregroundStyle(FloppyStyle.muted)
          }.frame(width: 152, height: 152)
            .background {
              if !solid {
                Circle().fill(.radialGradient(colors: [FloppyStyle.colors.highlight.opacity(0.21), .clear],
                                              center: .topLeading, startRadius: 4, endRadius: 142))
                  .overlay(Circle().strokeBorder(FloppyStyle.rim(scheme), lineWidth: 1.5).padding(5))
              }
            }
            .glassDisc(tint: FloppyStyle.selected, interactive: true)
            .contentShape(Circle())
        }.buttonStyle(.plain).accessibilityLabel("Close Action Ring")
        ForEach(Array(selection.actions.enumerated()), id: \.element) { index, item in
          node(item, index)
        }
      }.frame(width: 408, height: 382)
        .animation(reduce ? nil : .snappy(duration: 0.2), value: selection.index)
        .animation(reduce ? nil : .easeInOut(duration: 0.16), value: selection.quick)
      Text("Arrows to select   ·   Return to open   ·   Tab to switch   ·   Esc to close")
        .font(.system(size: 11.5, weight: .medium)).foregroundStyle(FloppyStyle.muted)
        .lineLimit(1).minimumScaleFactor(0.88)
    }.padding(14).frame(width: Self.width, height: Self.height)
      .floatingGlass(40)
      .dropDestination(for: URL.self) { urls, _ in
        guard !urls.isEmpty else { return false }
        selection.drop(urls)
        return true
      } isTargeted: { targeted = $0 }
      .scaleEffect(shown || reduce ? 1 : 0.93)
      .opacity(shown || reduce ? 1 : 0.1)
      .onAppear {
        withAnimation(reduce ? nil : .snappy(duration: 0.22)) { shown = true }
        focused = selection.current
      }
      .onChange(of: selection.quick) { focused = selection.current }
  }
}
