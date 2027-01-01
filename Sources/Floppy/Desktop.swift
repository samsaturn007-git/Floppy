import Core
import Security
import ServiceManagement
import SwiftUI

enum DeviceUnlock {
  static var supported: Bool {
    var code: SecCode?
    var staticCode: SecStaticCode?
    var info: CFDictionary?
    guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
      SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
      SecCodeCopySigningInformation(
        staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
      let values = info as? [String: Any],
      let entitlements = values[kSecCodeInfoEntitlementsDict as String] as? [String: Any]
    else { return false }
    return entitlements["com.apple.application-identifier"] != nil
      || entitlements["keychain-access-groups"] != nil
  }
  static func query(_ drive: Location) -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "local.floppy.mac.vault",
      kSecAttrAccount as String: drive.id.uuidString, kSecUseDataProtectionKeychain as String: true,
      kSecAttrSynchronizable as String: false,
    ]
  }
  static func forget(_ d: Location) throws {
    let status = SecItemDelete(query(d) as CFDictionary)
    try check(
      status == errSecSuccess || status == errSecItemNotFound,
      "Could not forget the device key. Check Keychain access.")
    UserDefaults.standard.removeObject(forKey: d.id.uuidString)
  }
  static func save(_ d: Location, kit: Kit) throws {
    guard supported,
      let acl = SecAccessControlCreateWithFlags(
        nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, .userPresence, nil)
    else { throw Problem("Device protection unavailable. Use the recovery kit.") }
    _ = try Vault(d.url, kit: kit)
    var options = query(d)
    options[kSecAttrAccessControl as String] = acl
    options[kSecValueData as String] = try JSONEncoder().encode(kit)
    try check(
      SecItemAdd(options as CFDictionary, nil) == errSecSuccess,
      "Keychain rejected this item. Keep using your kit.")
    UserDefaults.standard.set(true, forKey: d.id.uuidString)
  }
  static func retrieve(_ d: Location) throws -> Kit {
    var options = query(d)
    options[kSecReturnData as String] = true
    var object: CFTypeRef?
    guard SecItemCopyMatching(options as CFDictionary, &object) == errSecSuccess,
      let data = object as? Data
    else { throw Problem("Device unlock unavailable or cancelled. Use the recovery kit.") }
    return try JSONDecoder().decode(Kit.self, from: data)
  }
}
struct KeyControls: View {
  let drive: Location
  @EnvironmentObject var m: Model
  @Local var saved = false
  var body: some View {
    if DeviceUnlock.supported {
      Group {
        if saved && drive.id != m.unlocked {
          Button("Unlock on This Mac", systemImage: "lock.open") {
            do {
              let vault = try Vault(drive.url, kit: DeviceUnlock.retrieve(drive))
              m.session = vault
              m.unlocked = drive.id
              m.entries = vault.entries
            } catch { m.alert = error.localizedDescription }
          }
        }
        if saved {
          Button("Forget Device Key", systemImage: "key.slash") {
            do {
              try DeviceUnlock.forget(drive)
              saved = false
            } catch { m.alert = error.localizedDescription }
          }
        } else if m.unlocked == drive.id {
          Button("Remember Kit on This Mac…", systemImage: "key") {
            guard let file = choose("Store Kit in Keychain", directories: false, files: true).first
            else { return }
            do {
              try DeviceUnlock.save(drive, kit: Kit(file: file))
              saved = true
            } catch { m.alert = error.localizedDescription }
          }
        }
      }.onAppear { saved = UserDefaults.standard.bool(forKey: drive.id.uuidString) }.disabled(
        m.busy != nil)
    }
  }
}

enum DesktopMode: String, CaseIterable {
  case both = "Dock and Menu Bar"
  case menu = "Menu Bar Only"
  case dock = "Dock Only"

  init(defaults: UserDefaults) {
    let dock = defaults.object(forKey: "dock") as? Bool ?? true
    let menu = defaults.object(forKey: "showMenu") as? Bool ?? true
    // Repair old preferences that left both entry points disabled.
    self = !dock ? .menu : menu ? .both : .dock
  }

  func save(to defaults: UserDefaults) {
    defaults.set(self != .dock, forKey: "showMenu")
    defaults.set(self != .menu, forKey: "dock")
  }
}

@MainActor final class DesktopPresence: ObservableObject {
  static let shared = DesktopPresence()
  @Published private(set) var mode = DesktopMode(defaults: .standard)
  @Published private(set) var workspaceRequest = 0

  func reopenWorkspace() { workspaceRequest &+= 1 }

  func select(_ value: DesktopMode) {
    let policy: NSApplication.ActivationPolicy = value == .menu ? .accessory : .regular
    guard NSApp.activationPolicy() == policy || NSApp.setActivationPolicy(policy) else { return }
    value.save(to: .standard)
    mode = value
  }

  func moveToMenuBar() {
    Model.shared.leaveScan(closing: true)
    select(.menu)
    guard mode == .menu else { return }
    // Keep any review or sheet intact, including unsaved changes.
    for window in NSApp.windows where window.isVisible && window.canBecomeMain {
      window.orderOut(nil)
    }
  }
}

struct DesktopOptions: View {
  @AppStorage("tray") var tray = false
  @AppStorage("optionDrag") private var optionDrag = false
  @AppStorage("commandKey") private var commandKey = "p"
  @ObservedObject private var presence = DesktopPresence.shared
  var body: some View {
    Picker(selection: Binding(get: { presence.mode }, set: presence.select)) {
      ForEach(DesktopMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
    } label: {
      Label("Show Floppy in", systemImage: "menubar.rectangle")
    }
    Text(presence.mode == .menu
         ? "Floppy starts in the menu bar. Click the Floppy icon to reopen the window or quit."
         : "Closing the window keeps Floppy running. Choose Move to Menu Bar from the Dock to hide both the window and Dock icon.")
      .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    Toggle(
      "Show drop tray at the top of the screen", systemImage: "tray.and.arrow.down", isOn: $tray)
    Toggle("Hold Option during a file drag for Quick Actions", isOn: $optionDrag)
    Picker("Quick Actions in Floppy", selection: $commandKey) {
      ForEach(["p", "j", "l"], id: \.self) { key in Text("⇧⌘" + key.uppercased()) }
    }
    FindShortcut()
    LoginOption()
  }
}

struct LoginOption: View {
  @Local private var login = SMAppService.mainApp.status == .enabled
  @Local private var message = ""
  var body: some View {
    Toggle(
      "Launch at login", systemImage: "power",
      isOn: Binding(
        get: { login },
        set: { value in
          do {
            if value {
              try SMAppService.mainApp.register()
            } else {
              try SMAppService.mainApp.unregister()
            }
            login = SMAppService.mainApp.status == .enabled
            message = value && !login ? "Approve Floppy in Login Items." : ""
          } catch { message = error.localizedDescription }
        }))
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
      login = SMAppService.mainApp.status == .enabled
      if login { message = "" }
    }
    if !message.isEmpty {
      Text(message)
      Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }
    }
  }
}

@MainActor final class DropTray {
  static let shared = DropTray()
  private var timer: Timer?, panel: NSPanel?, entered: Date?, ignored = false, optionPanel = false
  func start() {
    guard timer == nil else { return }
    timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
      Task { @MainActor in self.update() }
    }
  }
  func dismiss() {
    panel?.orderOut(nil)
    panel = nil
    optionPanel = false
    entered = nil
  }
  static func frame(at point: NSPoint, in bounds: NSRect) -> NSRect {
    let width = min(bounds.width, 352), height = min(bounds.height, 300)
    return NSRect(x: max(bounds.minX, min(point.x - width / 2, bounds.maxX - width)),
                  y: max(bounds.minY, min(point.y - height / 2, bounds.maxY - height)),
                  width: width, height: height)
  }
  func update() {
    let tray = UserDefaults.standard.bool(forKey: "tray")
    let option = UserDefaults.standard.bool(forKey: "optionDrag") && NSEvent.modifierFlags.contains(.option)
    guard tray || option, NSEvent.pressedMouseButtons & 1 != 0 else {
      ignored = false
      dismiss()
      return
    }
    if !CGEventSource.buttonState(.combinedSessionState, button: .left)
      || CGEventSource.keyState(.combinedSessionState, key: 53)
    {
      ignored = true
      dismiss()
      return
    }
    guard !ignored else { return }
    let point = NSEvent.mouseLocation
    guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) else { return }
    let rect = screen.visibleFrame
    if optionPanel != option && panel != nil { dismiss() }
    if option {
      if let panel {
        if !panel.frame.insetBy(dx: -18, dy: -18).contains(point) { ignored = true; dismiss() }
        return
      }
      guard Model.shared.panel == nil, Model.shared.busy == nil, !Model.shared.welcome,
        NSPasteboard(name: .drag).types?.contains(.fileURL) == true else { return }
      let frame = Self.frame(at: point, in: rect)
      let view = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                         backing: .buffered, defer: false)
      view.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
      view.level = .floating
      view.backgroundColor = .clear
      view.isOpaque = false
      view.hasShadow = true
      view.contentView = NSHostingView(rootView: OptionDropWheel())
      view.orderFrontRegardless()
      optionPanel = true
      panel = view
      return
    }
    let zone = NSRect(
      x: rect.midX - 240, y: rect.maxY - 48, width: 480, height: screen.frame.maxY - rect.maxY + 48)
    guard zone.contains(point) || (panel?.frame.insetBy(dx: -25, dy: -25).contains(point) ?? false)
    else {
      dismiss()
      return
    }
    guard panel == nil, Model.shared.busy == nil, Model.shared.panel == nil else { return }
    if entered == nil {
      entered = Date()
      return
    }
    guard Date().timeIntervalSince(entered!) >= 0.35,
      NSPasteboard(name: .drag).types?.contains(.fileURL) == true
    else { return }
    let frame = NSRect(x: rect.midX - 240, y: rect.maxY - 108, width: 480, height: 102)
    let view = NSPanel(
      contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
      defer: false)
    view.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    view.level = .floating
    view.backgroundColor = .clear
    view.isOpaque = false
    view.hasShadow = true
    view.contentView = NSHostingView(rootView: DropDestinations().environmentObject(Model.shared))
    view.orderFrontRegardless()
    panel = view
  }
}
struct DropDestinations: View {
  @EnvironmentObject var m: Model
  @Environment(\.openWindow) var openWindow
  @ReducedMotion private var reduce: Bool
  @Environment(\.accessibilityReduceTransparency) private var opaque
  @Environment(\.colorSchemeContrast) private var contrast
  @Local var hover = ""
  var body: some View {
    HStack(spacing: 10) {
      destination(nil)
      ForEach(
        m.drives.filter { $0.connected }.sorted { $0.favorite == true && $1.favorite != true }
          .prefix(3)
      ) { drive in destination(drive) }
    }.padding(10)
      .glassEffect(
        opaque || contrast == .increased ? .identity : .regular,
        in: RoundedRectangle(cornerRadius: 24)
      )
      .background(
        opaque || contrast == .increased ? FloppyStyle.surface : .clear,
        in: RoundedRectangle(cornerRadius: 24))
  }
  func destination(_ drive: Location?) -> some View {
    let key = drive?.id.uuidString ?? "choose"
    return VStack {
      Image(systemName: drive?.symbol ?? "folder.badge.plus").font(.title2).foregroundStyle(
        FloppyStyle.link)
      Text(drive?.title ?? "Choose…").lineLimit(1).truncationMode(.middle).foregroundStyle(
        FloppyStyle.ink
      ).padding(.horizontal, 5)
      Text("Review copy").font(.caption).foregroundStyle(FloppyStyle.muted)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity).background(
      FloppyStyle.jade.opacity(hover == key ? 0.22 : 0.05), in: RoundedRectangle(cornerRadius: 12)
    )
    .scaleEffect(!reduce && hover == key ? 1.035 : 1)
    .animation(reduce ? nil : FloppyStyle.response, value: hover)
    .dropDestination(for: URL.self) { urls, _ in
      DropTray.shared.dismiss()
      openWindow(id: "main")
      NSApp.activate(ignoringOtherApps: true)
      m.prepare(urls, preferred: drive?.id)
      return true
    } isTargeted: {
      if $0 { hover = key } else if hover == key { hover = "" }
    }
  }
}

struct OptionDropWheel: View {
  @Local private var hover = ""
  private let actions = ["Actions", "Copy to", "Move to", "Rename", "ZIP", "Duplicate"]
  var body: some View {
    ZStack {
      Circle().fill(.regularMaterial).frame(width: 274, height: 274)
      Label("Cancel", systemImage: "xmark").font(.headline)
        .frame(width: 100, height: 96).contentShape(Circle())
        .dropDestination(for: URL.self) { _, _ in DropTray.shared.dismiss(); return true }
      ForEach(Array(actions.enumerated()), id: \.offset) { index, name in
        let angle = Double(index) * .pi / 3
        VStack(spacing: 4) {
          Text(name).font(.headline)
          Text("Review").font(.caption)
        }.frame(width: 94, height: 62)
          .background(hover == name ? FloppyStyle.selected : FloppyStyle.surface,
                      in: RoundedRectangle(cornerRadius: 14))
          .dropDestination(for: URL.self) { urls, _ in
            DropTray.shared.dismiss()
            Model.shared.dropReview = name
            Model.shared.showTools(urls)
            return true
          } isTargeted: { active in
            if active { hover = name } else if hover == name { hover = "" }
          }
          .offset(x: 122 * sin(angle), y: -112 * cos(angle))
      }
    }.frame(width: 352, height: 300)
  }
}
