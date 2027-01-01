import Carbon.HIToolbox
import SwiftUI

/// Carbon registers only the selected combinations. No global event tap,
/// observation of ordinary typing, or Accessibility permission is needed.
@MainActor final class GlobalFind: ObservableObject {
  static let shared = GlobalFind()
  static let keys = ["f": kVK_ANSI_F, "j": kVK_ANSI_J, "p": kVK_ANSI_P]
  enum RingKey: String, CaseIterable {
    case space = "Control Shift Space", option = "Option Shift Space"
    case r = "Control Shift R", a = "Control Shift A", off = "Off"
    var code: Int {
      switch self {
      case .space, .option, .off: kVK_Space
      case .r: kVK_ANSI_R
      case .a: kVK_ANSI_A
      }
    }
    var modifiers: Int { shiftKey | (self == .option ? optionKey : controlKey) }
    static var saved: Self { Self(rawValue: UserDefaults.standard.string(forKey: "ringShortcut") ?? "") ?? .space }
  }

  private var registered = [UInt32: EventHotKeyRef]()
  private var handler: EventHandlerRef?
  @Published private(set) var problem: String?
  @Published private(set) var ringProblem: String?
  var toggleRing: (() -> Void)?

  func configure(_ key: String) {
    problem = register(1, code: Self.keys[key], modifiers: controlKey | optionKey | cmdKey)
  }
  func configureRing(_ key: RingKey) {
    ringProblem = register(2, code: key == .off ? nil : key.code, modifiers: key.modifiers)
  }

  private func register(_ id: UInt32, code: Int?, modifiers: Int) -> String? {
    if let ref = registered.removeValue(forKey: id) { UnregisterEventHotKey(ref) }
    guard let code else { return nil }
    if handler == nil {
      var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
      let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
        guard let event else { return OSStatus(eventNotHandledErr) }
        var key = EventHotKeyID()
        guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                nil, MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr,
              key.signature == 0x464C5059 && (key.id == 1 || key.id == 2) else { return OSStatus(eventNotHandledErr) }
        let id = key.id
        Task { @MainActor in
          let instance = GlobalFind.shared
          guard instance.registered[id] != nil else { return }
          if id == 2 { instance.toggleRing?() }
          else { Model.shared.showTools(page: .find) }
        }
        return noErr
      }, 1, &type, nil, &handler)
      guard status == noErr else { return "Couldn’t install the shortcut. Use the File menu." }
    }
    var ref: EventHotKeyRef?
    let status = RegisterEventHotKey(UInt32(code), UInt32(modifiers),
      EventHotKeyID(signature: 0x464C5059, id: id), GetApplicationEventTarget(),
      OptionBits(kEventHotKeyExclusive), &ref)
    guard status == noErr, let ref else { return "Shortcut unavailable. Choose another combination." }
    registered[id] = ref
    return nil
  }
}

struct FindShortcut: View {
  @ObservedObject private var registration = GlobalFind.shared
  @AppStorage("findAnywhere") private var key = ""
  @AppStorage("ringShortcut") private var ring = GlobalFind.RingKey.space
  var body: some View {
    Picker("Action Ring from any app", selection: $ring) {
      ForEach(GlobalFind.RingKey.allCases, id: \.self) { Text($0.rawValue).tag($0) }
    }.onChange(of: ring) { registration.configureRing(ring) }
    if let problem = registration.ringProblem {
      Text(problem).foregroundStyle(FloppyStyle.amber)
    } else if ring != .off {
      Text("While Floppy is running, press the shortcut to open or close the ring. Tab switches between Quick Actions and Desktop Utilities.").foregroundStyle(.secondary)
    }
    Picker("Find from other apps", selection: $key) {
      Text("Off").tag("")
      ForEach(GlobalFind.keys.keys.sorted(), id: \.self) { value in Text("⌃⌥⌘" + value.uppercased()) }
    }.onChange(of: key) { registration.configure(key) }
    if let problem = registration.problem { Text(problem).foregroundStyle(.secondary) }
  }
}
