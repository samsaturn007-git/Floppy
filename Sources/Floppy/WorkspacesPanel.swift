import AppKit
import Core
import SwiftUI
import UniformTypeIdentifiers

struct WorkspacesPanel: View {
  @ObservedObject var hub: CloudHub
  @Environment(\.dismiss) private var dismiss
  @Local private var address = ""
  @Local private var cloning = false
  @Local private var available: Set<UUID> = []
  private var locked: Bool { hub.busy != nil || hub.indexing }
  private var providers: [DriveAccount] { hub.accounts.filter { $0.provider != .folder } }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Text("Workspaces").font(.title2.bold())
        Spacer()
        Button("Clone Git…", systemImage: "arrow.down.to.line") { cloning.toggle() }
          .disabled(locked)
        Menu {
          ForEach(DriveWorkspace.Kind.allCases, id: \.self) { kind in
            Button(kind.rawValue + "…", systemImage: kind.icon) { add(kind) }
          }
        } label: {
          Label("Add Existing", systemImage: "plus")
        }
        .fixedSize().disabled(locked)
      }
      if cloning {
        HStack {
          TextField("https://github.com/owner/repository.git", text: $address)
            .textFieldStyle(.roundedBorder)
          Button("Choose Destination…") {
            let url = address.trimmingCharacters(in: .whitespacesAndNewlines)
            destination { location in
              cloning = false
              address = ""
              hub.workspaceTask { try $1.clone(url, to: location, disk: $0) }
            }
          }.disabled(address.isEmpty)
          Button("Cancel") { cloning = false }
        }.disabled(locked)
        Text(
          "Uses Git over HTTPS. For SSH or interactive sign-in, clone in Terminal and add the folder."
        )
        .font(.callout).foregroundStyle(.secondary)
      }
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          if hub.workspaces.isEmpty {
            intro(
              .game, "Play from an external SSD",
              "Add a Mac app or game folder. Choose its launcher once, then use Play.")
            intro(
              .code, "Build from a working tree",
              "Add a project with its Git history and origin, or clone straight onto your disk.")
            intro(
              .folder, "Store assets, mods and tools",
              "Add a folder, copy it to another disk or save a cloud backup.")
          }
          ForEach(hub.workspaces) { workspace in
            row(workspace, ready: available.contains(workspace.id))
          }
        }.padding(2)
      }
      if let message = hub.busy {
        HStack {
          ProgressView().controlSize(.small)
          Text(message).lineLimit(1).truncationMode(.middle)
          Spacer()
          if let job = hub.workspaceJob {
            Button("Cancel") { job.operation.cancel() }
          }
        }
      }
      if let error = hub.error {
        HStack {
          Text(error).foregroundStyle(FloppyStyle.amber).lineLimit(3).help(error)
          Spacer()
          Button("Dismiss") { hub.error = nil }
        }
      }
      HStack {
        Text(
          "Work directly on this Mac or an SSD. Cloud backups are manual.\nQuit games and stop builds before copying or unplugging a disk."
        )
        .font(.callout).foregroundStyle(.secondary)
        Spacer()
        Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
      }
    }
    .padding(20).frame(width: 680, height: 490)
    .task(id: hub.workspaces.map(\.id)) {
      let entries = hub.workspaces
      while !Task.isCancelled {
        let ready = await Task.detached(priority: .utility) {
          Set(entries.filter { $0.location.connected }.map(\.id))
        }.value
        if Task.isCancelled { return }
        available = ready
        try? await Task.sleep(for: .seconds(3))
      }
    }
  }

  private func intro(_ kind: DriveWorkspace.Kind, _ title: String, _ help: String) -> some View {
    HStack(spacing: 12) {
      Tile(icon: kind.icon, color: kind == .game ? FloppyStyle.jade : FloppyStyle.link, size: 36)
      VStack(alignment: .leading, spacing: 4) {
        Text(title).font(.headline)
        Text(help).font(.callout).foregroundStyle(.secondary).fixedSize(
          horizontal: false, vertical: true)
      }
      Spacer()
      Button("Add \(kind.rawValue)…") { add(kind) }.disabled(locked)
    }.padding(16).card()
  }

  private func row(_ item: DriveWorkspace, ready: Bool) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 12) {
        Tile(icon: item.kind.icon, color: ready ? FloppyStyle.jade : FloppyStyle.amber, size: 34)
        VStack(alignment: .leading, spacing: 3) {
          Text(item.url.name).font(.headline).lineLimit(1).truncationMode(.middle)
          Text(ready ? item.url.path : "Reconnect original disk · " + item.url.path)
            .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary).help(item.url.path)
          if let launcher = item.launcher {
            Text(launcher).lineLimit(1).truncationMode(.middle).font(.caption)
          }
        }
        Spacer()
        Group {
          switch item.kind {
          case .game:
            if item.app || item.launcher != nil {
              Button("Play", systemImage: "play.fill") { play(item) }.buttonStyle(WorkspaceAction())
            } else {
              Button("Choose App…") { pickGame(item) }
            }
          case .code:
            Button("Terminal", systemImage: "terminal") { open(item, using: "com.apple.Terminal") }
            if NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.microsoft.VSCode")
              != nil
            {
              Button("VS Code") { open(item, using: "com.microsoft.VSCode") }
            }
          case .folder:
            Button("Open", systemImage: "folder") { finder(item) }
          }
        }.disabled(!ready || locked)
        Menu {
          Group {
            Button("Show in Finder") { finder(item) }
            if item.kind == .game && !item.app { Button("Change Game App…") { pickGame(item) } }
            if item.kind == .code {
              Button("Open in Xcode") { open(item, using: "com.apple.dt.Xcode") }
              Button("Open in Editor…") { pickEditor(item) }
            }
          }.disabled(!ready)
          Divider()
          Button("Remove from Library…", role: .destructive) {
            if confirm(
              "Remove \(item.url.name)?",
              "Local files and cloud archives stay in place. This removes the library entry and its backup restore links.",
              "Remove")
            {
              attempt { try hub.updateLibrary(item, remove: true) }
            }
          }
        } label: {
          Image(systemName: "ellipsis.circle").accessibilityLabel("Workspace actions")
        }
        .menuStyle(.borderlessButton).fixedSize().disabled(locked)
      }
      HStack(spacing: 10) {
        Button("Copy to Disk…", systemImage: "externaldrive") {
          destination { folder in hub.workspaceTask { try item.copy(to: folder, disk: $0, job: $1) }
          }
        }.disabled(!ready)
        if !providers.isEmpty {
          Menu("Back Up To") {
            ForEach(providers) { account in
              Button(account.name + "…") { backup(item, to: account) }
            }
          }.fixedSize().disabled(!ready)
        }
        if let latest = item.backups.first {
          Menu("Restore a Copy") {
            ForEach(item.backups) { copy in
              Button(
                "\(copy.date.formatted()) · \(copy.providerName) · \(bytes(copy.archiveSize))…"
              ) {
                destination { folder in
                  hub.workspaceTask { try item.restore(copy, to: folder, disk: $0, job: $1) }
                }
              }
            }
          }.fixedSize()
          Spacer()
          Label(latest.date.formatted(), systemImage: "checkmark.icloud")
            .foregroundStyle(.secondary).lineLimit(1)
            .help("\(latest.providerName) · \(bytes(latest.archiveSize)) · \(latest.path)")
        } else if providers.isEmpty {
          Text("Connect a cloud provider to enable backups.").foregroundStyle(.secondary)
        }
      }.font(.callout).controlSize(.small).disabled(locked)
    }.padding(14).card()
  }

  private func attempt(_ work: () throws -> Void) {
    do { try work() } catch { hub.error = error.localizedDescription }
  }

  private func add(_ kind: DriveWorkspace.Kind) {
    let panel = NSOpenPanel()
    panel.prompt = "Add \(kind.rawValue)"
    panel.canChooseDirectories = true
    panel.canChooseFiles = kind == .game
    if kind == .game { panel.allowedContentTypes = [.applicationBundle, .folder] }
    panel.canCreateDirectories = true
    panel.message = "Use a local folder or external SSD in place. Your files stay where they are."
    guard panel.runModal() == .OK, let url = panel.url else { return }
    attempt {
      let source = try DriveWorkspace.selected(url, disk: hub.disk)
      try hub.updateLibrary(DriveWorkspace(source, kind: kind, disk: hub.disk))
    }
  }

  private func destination(_ action: (Location) -> Void) {
    guard let folder = choose("Choose Destination").first else { return }
    attempt {
      let target = try DriveWorkspace.selected(folder, disk: hub.disk)
      action(try DriveWorkspace.native(target, disk: hub.disk))
    }
  }

  private func pickGame(_ item: DriveWorkspace) {
    let panel = NSOpenPanel()
    panel.prompt = "Choose Game"
    panel.allowedContentTypes = [.applicationBundle]
    panel.directoryURL = item.url
    guard panel.runModal() == .OK, let url = panel.url else { return }
    attempt { try hub.updateLibrary(item.selecting(url, disk: hub.disk)) }
  }

  private func play(_ item: DriveWorkspace) {
    attempt {
      let app = try item.gameURL(hub.disk)
      NSWorkspace.shared.openApplication(at: app, configuration: .init()) { _, error in
        if let error { Task { @MainActor in hub.error = error.localizedDescription } }
      }
    }
  }

  private func finder(_ item: DriveWorkspace) {
    attempt {
      try item.validate(hub.disk)
      if item.app {
        reveal(item.url)
      } else {
        try check(NSWorkspace.shared.open(item.url), "Couldn’t open the folder.")
      }
    }
  }

  private func pickEditor(_ item: DriveWorkspace) {
    let panel = NSOpenPanel()
    panel.directoryURL = URL(fileURLWithPath: "/Applications")
    panel.allowedContentTypes = [.applicationBundle]
    panel.prompt = "Choose Editor"
    if panel.runModal() == .OK, let app = panel.url { open(item, application: app) }
  }

  private func open(_ item: DriveWorkspace, using id: String) {
    guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
    else {
      hub.error = "Install this app or choose another editor."
      return
    }
    open(item, application: app)
  }

  private func open(_ item: DriveWorkspace, application: URL) {
    attempt {
      try item.validate(hub.disk)
      NSWorkspace.shared.open([item.url], withApplicationAt: application, configuration: .init()) {
        _, error in
        if let error { Task { @MainActor in hub.error = error.localizedDescription } }
      }
    }
  }

  private func backup(_ item: DriveWorkspace, to account: DriveAccount) {
    let alert = NSAlert()
    alert.messageText = "Back up \(item.url.name) to \(account.name)?"
    alert.informativeText =
      "Close games and stop builds. Hidden files, Git history and secrets are included. Floppy adds no encryption. Each backup creates a separate archive. Keep your originals.\n\nFloppy needs temporary space beside the original. For large games, you can choose another disk."
    alert.addButton(withTitle: "Back Up")
    alert.addButton(withTitle: "Use Temporary Folder…")
    alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
    switch alert.runModal() {
    case .alertFirstButtonReturn: save(item, to: account, scratch: nil)
    case .alertSecondButtonReturn:
      destination { save(item, to: account, scratch: $0) }
    default: break
    }
  }

  private func save(_ item: DriveWorkspace, to account: DriveAccount, scratch: Location?) {
    hub.workspaceTask { disk, job in
      var saved = item
      saved.backups.insert(
        try item.backup(to: account, disk: disk, job: job, scratch: scratch), at: 0)
      return saved
    }
  }
}
