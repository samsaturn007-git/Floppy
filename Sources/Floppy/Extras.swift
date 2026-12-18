import Core
import SwiftUI

struct Installed: Identifiable {
  let id: URL
  let size: Int64
  let bundle: String
  let support: [URL]
  let used: Date?
  var running: Bool {
    NSWorkspace.shared.runningApplications.contains { $0.bundleURL?.path == id.path }
  }
}
struct AppsPage: View {
  @EnvironmentObject var m: Model
  @Local var backup: Installed?
  @Local var apps = [Installed]()
  @Local var scanning = false
  @Local var task: Task<Void, Never>?
  func load() {
    scanning = true
    task = Task.detached {
      var results = [Installed]()
      let library = fm.homeDirectoryForCurrentUser.child("Library")
      let directories = [
        URL(fileURLWithPath: "/Applications"), fm.homeDirectoryForCurrentUser.child("Applications"),
      ]
      for dir in directories {
        let list = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        for app in list where app.pathExtension == "app" {
          var size: Int64 = 0
          guard
            let enumerator = fm.enumerator(
              at: app, includingPropertiesForKeys: [.fileAllocatedSizeKey])
          else { continue }
          while let u = enumerator.nextObject() as? URL {
            if Task.isCancelled { return }
            size += Int64(
              (try? u.resourceValues(forKeys: [.fileAllocatedSizeKey]).fileAllocatedSize) ?? 0)
          }
          let bundle = Bundle(url: app)?.bundleIdentifier ?? ""
          let urls =
            bundle.isEmpty
            ? []
            : [
              "Preferences/" + bundle + ".plist", "Caches/" + bundle,
              "Application Support/" + bundle, "Containers/" + bundle,
            ].map { library.child($0) }.filter { $0.exists }
          let used = try? app.resourceValues(forKeys: [.contentAccessDateKey]).contentAccessDate
          results.append(Installed(id: app, size: size, bundle: bundle, support: urls, used: used))
        }
      }
      let done = results.sorted { $0.size > $1.size }
      await MainActor.run {
        apps = done
        scanning = false
      }
    }
  }
  var scanButton: some View {
    Group {
      Button(scanning ? "Cancel" : "Check Applications") {
        if scanning {
          task?.cancel()
          scanning = false
        } else {
          load()
        }
      }.buttonStyle(.borderedProminent)
      if scanning { ProgressView().controlSize(.small) }
    }
  }
  var storageButton: some View {
    Button("Storage Settings") {
      NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.settings.Storage")!)
    }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      if apps.isEmpty && m.appArchives.isEmpty {
        StartPanel(
          title: scanning ? "Checking applications…" : "Review application storage",
          detail:
            "Compare app sizes and locate possible support files in your Applications folders. Shared data and system apps stay untouched.",
          icon: "square.grid.2x2.fill", color: FloppyStyle.violet
        ) {
          scanButton
          storageButton
        }
      } else {
        PanelHeading(
          title: "Application storage",
          detail:
            "Quit apps first and use their own uninstaller when available. Shared data and system apps stay untouched.",
          icon: "square.grid.2x2.fill", color: FloppyStyle.violet
        ).padding(18).card()
        HStack {
          scanButton
          Spacer()
          storageButton
        }
        if !m.appArchives.isEmpty { ArchivedApps() }
        List(
          apps.filter { m.query.isEmpty || $0.id.name.localizedCaseInsensitiveContains(m.query) }
        ) { a in
          DisclosureGroup {
            Text(a.bundle)
            HStack {
              Button("Archive Copy…") { m.archiveApp(a) }.disabled(!a.eligible || m.busy != nil)
              if a.canUninstall,
                let copy = m.appArchives.first(where: {
                  $0.original == a.id && $0.trashed == nil && $0.archive.exists
                })
              {
                Button("Uninstall…", role: .destructive) {
                  m.removeApp(a, copy: copy) { apps.removeAll { $0.id == a.id } }
                }.disabled(m.busy != nil)
              }
            }
            if PreferencePlan.valid(a.bundle) {
              Button("Layout Backups…") { backup = a }.disabled(m.busy != nil)
            }
            Text(
              "Accessed " + (a.used?.formatted() ?? "unknown") + " · access is not launch history"
            ).foregroundStyle(.secondary)
            ForEach(a.support, id: \.self) { u in
              Button(u.path) { reveal(u) }.buttonStyle(.link).lineLimit(2)
                .truncationMode(.middle).help(u.path)
            }
          } label: {
            HStack {
              Image(nsImage: NSWorkspace.shared.icon(forFile: a.id.path)).resizable().frame(
                width: 30, height: 30)
              Text(a.id.deletingPathExtension().name).bold()
              if a.size > 200_000_000, let used = a.used,
                used < Date().addingTimeInterval(-90 * 86400)
              {
                Text("Review").foregroundStyle(.secondary)
              }
              if a.running { Text("Running").foregroundStyle(.secondary) }
              Spacer()
              Text(bytes(a.size))
              Button("Reveal") { reveal(a.id) }
            }
          }
        }
      }
    }.padding(22).sheet(item: $backup) { app in BackupView(application: app) }.onDisappear {
      task?.cancel()
    }
  }
}
struct Sharing: View {
  @EnvironmentObject var m: Model
  @Local var files = [URL]()
  @Local var encrypted = false
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        VStack(alignment: .leading, spacing: 16) {
          PanelHeading(
            title: "Share an encrypted copy",
            detail:
              "Send or receive a file up to 4 GiB. Keep progress files for resumable transfers and send the key separately.",
            icon: "lock.shield.fill", color: FloppyStyle.violet)
          Button("Encrypted Sharing…") { encrypted = true }.buttonStyle(.borderedProminent)
            .controlSize(.large)
        }.padding(22).card()
        VStack(alignment: .leading, spacing: 16) {
          PanelHeading(
            title: "Share a readable copy",
            detail:
              "Choose ordinary files or export from an unlocked vault first. The selected app controls delivery, access and expiry. Floppy cannot revoke downloaded copies.",
            icon: "square.and.arrow.up")
          Button("Choose Files…") {
            let result = choose("Choose", directories: false, files: true, multiple: true)
            if result.contains(where: {
              m.insideVault($0) || $0.pathExtension.lowercased() == "floppykit"
            }) {
              m.alert = "Export readable copies from the vault first."
            } else if !result.isEmpty {
              files = result
            }
          }
          .controlSize(.large)
          if !files.isEmpty {
            List(
              files.filter { m.query.isEmpty || $0.name.localizedCaseInsensitiveContains(m.query) },
              id: \.self
            ) { u in Text(u.path) }.frame(height: 125)
            HStack {
              ShareLink(items: files) {
                Label("Share \(files.count) files", systemImage: "square.and.arrow.up")
              }
              Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(files) }
              Button("Clear") { files = [] }
            }
          }
        }.padding(22).card()
        if let reader = Bundle.main.url(forResource: "Floppy-Recovery", withExtension: "html") {
          VStack(alignment: .leading, spacing: 16) {
            PanelHeading(
              title: "Offline recovery",
              detail:
                "Copy this single HTML file to a trusted computer for local, read-only vault recovery. Keep the kit separate.",
              icon: "safari", color: FloppyStyle.mint)
            Button("Show Offline Browser Reader") { reveal(reader) }.controlSize(.large)
          }.padding(22).card()
        }
      }.padding(26).frame(maxWidth: 900)
    }.sheet(isPresented: $encrypted) { SharePanel() }
  }
}
struct Preferences: View {
  @EnvironmentObject var m: Model
  @AppStorage("pauseCostly") var pauseCostly = false
  @AppStorage("speed") var speed = 0
  @AppStorage("showMenu") var show = true
  @AppStorage("watchRoot") var watch = ""
  var body: some View {
    Form {
      HStack(spacing: 12) {
        Mascot(size: 50)
        VStack(alignment: .leading) {
          Text("Floppy").font(.system(size: 20, weight: .bold, design: .rounded))
          Text("Storage and recovery").foregroundStyle(.secondary)
        }
      }
      Section("General") {
        Toggle("Show Floppy in the menu bar", isOn: $show).onChange(of: show) {
          if !show {
            UserDefaults.standard.set(true, forKey: "dock")
            NSApp.setActivationPolicy(.regular)
          }
        }
        DesktopOptions()
        Picker("Transfer limit", selection: $speed) {
          Text("Automatic").tag(0)
          Text("Gentle · 4 MiB/s").tag(4)
          Text("10 MiB/s").tag(10)
          Text("25 MiB/s").tag(25)
          Text("50 MiB/s").tag(50)
        }
        Toggle("Pause network copies on expensive or constrained connections", isOn: $pauseCostly)
        Text("Applies to the next copy or verification.").foregroundStyle(.secondary)
      }
      Section("Privacy & recovery") {
        Text(
          "Vault keys stay in memory while unlocked. Lock on display sleep is enabled. Keep recovery kits on separate storage."
        )
        if m.session != nil { Button("Lock Vault") { m.lock() }.disabled(m.busy != nil) }
        if !watch.isEmpty { Button("Stop Watching Folder") { watch = "" } }
        Button("Show Local Activity Database") {
          reveal(fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].child("Floppy"))
        }
      }
      Section("Diagnostics · local only") {
        let text =
          "Floppy \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "development") experimental · macOS \(ProcessInfo.processInfo.operatingSystemVersionString) · \(m.drives.count) locations · \(m.receipts.count) receipts · \(m.pending.count) pending"
          + (m.summary.map { " · " + $0.report } ?? "")
        Text(text).textSelection(.enabled)
        Button("Copy Diagnostics") {
          NSPasteboard.general.clearContents()
          NSPasteboard.general.setString(text, forType: .string)
        }
        Button("Reset Preferences") {
          UserDefaults.standard.set(false, forKey: "tray")
          UserDefaults.standard.set(true, forKey: "dock")
          pauseCostly = false
          speed = 0
          show = true
          watch = ""
        }
      }
    }.formStyle(.grouped).frame(width: 490, height: 485)
  }
}
struct Help: View {
  @Environment(\.dismiss) var dismiss
  @Local var query = ""
  let sections = [
    "Getting started — Choose Free up space and select a folder. Select items and review a copy. Drag files onto the window or press ⌘U. Use ⌘F for names, paths, dates, types or >100 for sizes over 100 MB.",
    "Space — A copy keeps the original. Only an eligible verified copy on another disk offers Trash Original in Activity after Test Recovery. Finder controls emptying Trash. Availability can change with snapshots and other apps.",
    "Permissions — Select only folders you want to check. If access fails, review Files and Folders under Privacy & Security. Hidden files, packages, aliases, links and protected library data may be skipped.",
    "Migration — In Free Up Space, use Plan a Migration before scanning or choose a folder directly. After a verified ordinary copy, create or repair a Finder alias in Activity. A shortcut needs the connected drive.",
    "Recovery — Expand a receipt under Activity to restore. Existing names are numbered. For a vault, open the folder and select its kit. Export to another disk. The standalone floppy-recover tool works without the app.",
    "Vault preview — Keep your originals. No independent security review yet. Files and names are encrypted. Sizes, timing and folder location may be visible. Exports, system history and caches can remain after locking. Use one writer and wait for sync to finish.",
    "Folder pins — In an ordinary connected folder choose Manage then Pin Folder Offline. Use Automations to pause, check or remove. Files must be unchanged across two checks. Future versions use separate names. Local edits are preserved.",
    "Rules — In Automations add a rule for an ordinary folder. Only loose files are eligible. Test the matches first. Review mode is the default. Use Activity to undo each file move.",
    "Agents — Create a client grant only for a trusted local program. Use a separate grant for each program. Inspect each proposed action in Agents. Revoke grants to block future requests.",
    "Browser recovery — In Shared, reveal the local HTML reader. Open it on a trusted device and select the complete vault folder and recovery kit. The reader is limited to 128 MiB per file.",
    "Applications — Quit first. Archive Copy keeps a verified signed bundle. Always retain separate backups. Layout backups use an unlocked vault and a limited set of approved display settings.",
    "Finder preview — Choose Finder beside an active vault file. Stop the temporary read-only mount when done. Local users and system caches may retain copies.",
    "Encrypted sharing — Open Shared to send one file locally or through WebDAV, S3 or Google Cloud Storage. Give the recipient independent read access and send the key separately. No expiry or remote revocation.",
    "Activity — Ordinary receipts include paths, sizes and digests in Application Support. Resume rechecks the saved bytes of an ordinary copy. A cancelled copy can leave partial data at the destination. Forget moves a matching partial to Trash. Vault imports need a fresh review. No analytics are sent.",
  ]
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack {
        Mascot(size: 46)
        Text("Floppy Help").font(.title.bold())
      }
      TextField("Search help", text: $query)
      ScrollView {
        VStack(alignment: .leading, spacing: 15) {
          ForEach(
            sections.filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) },
            id: \.self
          ) { s in
            let parts = s.components(separatedBy: " — ")
            VStack(alignment: .leading, spacing: 5) {
              Text(parts[0]).font(.headline)
              Text(parts.dropFirst().joined(separator: " — ")).foregroundStyle(FloppyStyle.muted)
                .fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(14).card(14)
          }
        }
      }
      Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
    }.padding(24).frame(width: 520, height: 510)
  }
}
