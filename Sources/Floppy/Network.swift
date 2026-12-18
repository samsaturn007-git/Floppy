import Core
import NetFS
import Network
import SwiftUI

final class ConnectionMonitor: @unchecked Sendable {
  static let shared = ConnectionMonitor()
  private let monitor = NWPathMonitor()
  private let guardLock = NSLock()
  private var costly = false
  var expensive: Bool { guardLock.withLock { costly } }
  func start(onChange: @escaping @MainActor @Sendable (Bool) -> Void = { _ in }) {
    monitor.pathUpdateHandler = { [weak self] path in
      self?.guardLock.withLock { self?.costly = path.isExpensive || path.isConstrained }
      let online = path.status == .satisfied
      Task { @MainActor in onChange(online) }
    }
    monitor.start(queue: DispatchQueue(label: "local.floppy.network"))
  }
}
struct NetworkFolder: View {
  @EnvironmentObject var m: Model
  @Local var address = ""
  @Local var busy = false
  @Local var error = ""
  @Local var request: AsyncRequestID?
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      PanelHeading(
        title: "Connect a server",
        detail:
          "Use an existing SMB share or HTTPS WebDAV server. macOS handles sign-in and mounts the drive in Finder. Choose one folder after connecting.",
        icon: "network")
      TextField("smb://server/share or https://server/dav/", text: $address).disabled(busy)
      Text(
        "The server owner can read ordinary files. Your existing quotas and costs apply. Disconnecting in Floppy leaves the mount in Finder."
      ).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      if !error.isEmpty { Text(error).foregroundStyle(.orange) }
      HStack {
        Button("Back", systemImage: "chevron.left") {
          if let request { NetFSMountURLCancel(request) }
          m.panel = m.panel == .restoreNetwork ? .restoreSource : .connect
        }.keyboardShortcut(.cancelAction)
        Spacer()
        if busy { ProgressView().controlSize(.small) }
        Button("Connect…", systemImage: "network") { mount() }.glassAction(primary: true)
          .keyboardShortcut(.defaultAction).disabled(
            busy || address.isEmpty)
      }
    }.padding(26).frame(width: 470)
  }
  func mount() {
    guard let url = URL(string: address), let host = url.host, !host.isEmpty,
      ["smb", "https"].contains(url.scheme?.lowercased() ?? ""), url.user == nil,
      url.password == nil, url.query == nil, url.fragment == nil
    else {
      error = "Enter an SMB or HTTPS URL with no credentials, query or fragment."
      return
    }
    busy = true
    let origin = m.panel
    let status = NetFSMountURLAsync(url as CFURL, nil, nil, nil, nil, nil, &request, .main) {
      code, _, paths in
      busy = false
      request = nil
      guard m.panel == origin else { return }
      guard code == 0, let locations = paths as? [String], let path = locations.first else {
        error =
          "macOS could not mount this server (\(code)). If already mounted, choose Folder or disk."
        return
      }
      let picker = NSOpenPanel()
      picker.directoryURL = URL(fileURLWithPath: path)
      picker.canChooseDirectories = true
      picker.canChooseFiles = false
      picker.prompt = "Connect Folder"
      guard picker.runModal() == .OK, let chosen = picker.url else { return }
      do {
        try check(
          chosen.within(URL(fileURLWithPath: path)) && !chosen.inVault,
          "Select an ordinary folder inside the mounted share.")
        let d = try Location(chosen)
        if let existing = m.drives.first(where: { $0.identity == d.identity }) {
          try m.add(existing)
        } else {
          try m.add(d)
        }
      } catch { self.error = error.localizedDescription }
    }
    if status != 0 {
      busy = false
      error = "Could not start the connection (\(status))."
    }
  }
}
