import Carbon.HIToolbox
import SwiftUI

/// Register one optional shortcut. No global keyboard observer or input permission.
@MainActor final class GlobalFind: ObservableObject {
  static let shared = GlobalFind()
  static let keys = ["f": kVK_ANSI_F, "j": kVK_ANSI_J, "p": kVK_ANSI_P]
  private var hotKey: EventHotKeyRef?
  private var handler: EventHandlerRef?
  @Published private(set) var problem: String?

  func configure(_ key: String) {
    if let hotKey { UnregisterEventHotKey(hotKey); self.hotKey = nil }
    problem = nil
    guard let code = Self.keys[key] else { return }
    if handler == nil {
      var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
      let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
        guard let event else { return OSStatus(eventNotHandledErr) }
        var key = EventHotKeyID()
        guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                nil, MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr,
              key.signature == 0x464C5059 && key.id == 1 else { return OSStatus(eventNotHandledErr) }
        Task { @MainActor in
          guard GlobalFind.shared.hotKey != nil else { return }
          Model.shared.showTools(page: .find)
        }
        return noErr
      }, 1, &type, nil, &handler)
      guard status == noErr else { problem = "Use Find in the File menu."; return }
    }
    let status = RegisterEventHotKey(UInt32(code), UInt32(controlKey | optionKey | cmdKey),
      EventHotKeyID(signature: 0x464C5059, id: 1), GetApplicationEventTarget(),
      OptionBits(kEventHotKeyExclusive), &hotKey)
    if status != noErr { problem = "Shortcut unavailable. Choose another combination." }
  }
}

struct FindShortcut: View {
  @ObservedObject private var registration = GlobalFind.shared
  @AppStorage("findAnywhere") private var key = ""
  var body: some View {
    Picker("Find from other apps", selection: $key) {
      Text("Off").tag("")
      ForEach(GlobalFind.keys.keys.sorted(), id: \.self) { value in Text("⌃⌥⌘" + value.uppercased()) }
    }.onChange(of: key) { registration.configure(key) }
    if let problem = registration.problem { Text(problem).foregroundStyle(.secondary) }
  }
}
