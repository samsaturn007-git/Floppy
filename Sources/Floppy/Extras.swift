import Core
import SwiftUI

struct Sharing: View {
  @EnvironmentObject var m: Model
  @Local var files = [URL]()
  @Local var encrypted = false

  private func chooseFiles() {
    let result = choose("Choose", directories: false, files: true, multiple: true)
    if result.contains(where: {
      m.insideVault($0) || $0.pathExtension.lowercased() == "floppykit"
    }) {
      m.alert = "Export readable copies from the vault first."
    } else if !result.isEmpty {
      files = result
      m.query = ""
    }
  }

  var body: some View {
    WorkspacePage {
      SharingBanner(roomy: files.isEmpty)
      ResponsiveColumns {
        VStack(alignment: .leading, spacing: 10) {
          PanelHeading(
            title: "Encrypted file",
            detail: "Send or receive one file up to 4 GiB. Share the key in a separate message.",
            icon: "lock.shield.fill")
          Button("Encrypted Sharing…", systemImage: "lock") { encrypted = true }
            .buttonStyle(WorkspaceAction()).controlSize(.large).padding(.leading, 58)
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading).card()
        VStack(alignment: .leading, spacing: 10) {
          PanelHeading(
            title: "Readable copy",
            detail:
              "Share with a Mac app. Recipients can keep the files. You can’t revoke access.",
            icon: "square.and.arrow.up", color: Page.shared.scenery.palette.accent)
          Button("Choose Files…", systemImage: "doc.on.doc") { chooseFiles() }
            .buttonStyle(WorkspaceAction(primary: false)).controlSize(.large).padding(.leading, 58)
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading).card()
      }
      if !files.isEmpty {
        VStack(alignment: .leading, spacing: 12) {
          let matches = files.filter {
            m.query.isEmpty || $0.name.localizedCaseInsensitiveContains(m.query)
          }
          List(matches, id: \.self) { u in
            HStack {
              Image(systemName: "doc").foregroundStyle(FloppyStyle.jade)
              MatchHighlight(u.path, query: m.query).lineLimit(1).truncationMode(.middle).help(
                u.path)
            }
          }.frame(height: 125).listSurface().overlay {
            if matches.isEmpty { NoMatches(items: "files", query: $m.query) }
          }
          if matches.count != files.count {
            Text("Sharing includes all \(files.count) files, even those hidden by search.")
              .font(.callout).foregroundStyle(FloppyStyle.amber)
          }
          ActionRows {
            ShareLink(items: files) {
              Label(
                files.count == 1 ? "Share 1 File" : "Share All \(files.count) Files",
                systemImage: "square.and.arrow.up")
            }
            Button("Show in Finder", systemImage: "folder") {
              NSWorkspace.shared.activateFileViewerSelecting(files)
            }
            Button("Clear", systemImage: "xmark") { files = [] }
          }
        }.padding(16).card()
      }
      if let reader = Bundle.main.url(forResource: "Floppy-Recovery", withExtension: "html") {
        ResponsiveColumns {
          PanelHeading(
            title: "Recover files on another computer",
            detail:
              "Open a vault in a browser on a trusted computer. Keep the recovery kit separate from the reader.",
            icon: "safari", color: FloppyStyle.amber)
          ReaderButton(url: reader)
        }.padding(14).card()
      }
    }
    .searchScope("Search chosen files", available: !files.isEmpty)
    .sheet(isPresented: $encrypted) { SharePanel().sheetStyle() }
  }
}
private struct SharingBanner: View {
  @Environment(\.smallWorkspace) private var compact
  let roomy: Bool
  var body: some View {
    if !compact { WorkspaceBanner(identity: .page(.shared), title: "Send or receive files", roomy: roomy) }
    else { Text("Send or receive files").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader) }
  }
}
private struct ReaderButton: View {
  @Environment(\.smallWorkspace) private var small
  let url: URL

  var body: some View {
    Button("Show Offline Reader", systemImage: "folder") { reveal(url) }
      .buttonStyle(WorkspaceAction(primary: false)).fixedSize()
      .padding(.leading, small ? 58 : 0)
  }
}

struct Preferences: View {
  @EnvironmentObject var m: Model
  enum Tab: String, CaseIterable {
    case desktop = "Desktop"
    case files = "Files"
    case vault = "Privacy & recovery"
    case diagnostics = "Diagnostics"
  }
  @Local var tab = Tab.desktop
  @AppStorage("appearance") private var appearance = FloppyAppearance.system
  @AppStorage("pauseCostly") var pauseCostly = false
  @AppStorage("speed") var speed = 0
  @AppStorage("previewMiB") var previewMiB = 32
  @AppStorage("autoMeasureStorage") var autoMeasureStorage = true
  @AppStorage("autoScanFolder") var autoScan = true
  @AppStorage("launchScope") var launchScope = LaunchScan.last
  @AppStorage("operationSounds") var operationSounds = false
  @AppStorage("reduceFloppyMotion") var reduceMotion = false
  @Local private var scanOptions = false
  @AppStorage("watchRoot") var watch = ""
  var body: some View {
    VStack(spacing: 12) {
      WorkspaceBanner(identity: .settings, title: tab.rawValue)
        .padding(.horizontal, 20).padding(.top, 18)
      Picker("Settings", selection: $tab) {
        ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
      }.pickerStyle(.segmented).labelsHidden().padding(.horizontal, 20)
      Form {
        switch tab {
        case .desktop:
          Section("Appearance & startup") {
            Picker(selection: $appearance) {
              ForEach(FloppyAppearance.allCases, id: \.self) { style in
                Text(style.rawValue).tag(style)
              }
            } label: {
              Label("Appearance", systemImage: "circle.lefthalf.filled")
            }
            DesktopOptions()
            Toggle("Play a sound when work finishes", systemImage: "speaker.wave.2", isOn: $operationSounds)
            Toggle("Reduce motion in Floppy", systemImage: "figure.walk.motion", isOn: $reduceMotion)
          }
          Section("Free space") { MonitorOptions(monitor: m.space) }
        case .files:
          Section("Scanning") {
            Toggle("Measure Mac storage at launch", systemImage: "chart.pie", isOn: $autoMeasureStorage)
            Text("Overview checks local file sizes in the background. macOS may ask for folder access.").foregroundStyle(.secondary)
            Toggle("Scan files at launch", systemImage: "folder", isOn: $autoScan)
            if autoScan {
              Picker("Review", selection: $launchScope) {
                ForEach(LaunchScan.allCases, id: \.self) { Text($0.rawValue).tag($0) }
              }.pickerStyle(.segmented)
              Text(launchScope.detail).foregroundStyle(.secondary)
            }
            Button("Comparisons & Exclusions…", systemImage: "slider.horizontal.3") { scanOptions = true }
              .sheet(isPresented: $scanOptions) { ScanOptionsView() }
          }
          Section("Transfers") {
            Picker(selection: $speed) {
              Text("Automatic").tag(0)
              Text("Gentle · 4 MiB/s").tag(4)
              Text("10 MiB/s").tag(10)
              Text("25 MiB/s").tag(25)
              Text("50 MiB/s").tag(50)
            } label: {
              Label("Speed limit", systemImage: "speedometer")
            }
            Toggle(
              "Pause transfers on metered or limited networks", systemImage: "wifi",
              isOn: $pauseCostly)
            Text("Applies to the next copy or verification.").foregroundStyle(.secondary)
          }
        case .vault:
          Section("Vault previews") {
            Picker(selection: $previewMiB) {
              Text("Off").tag(0)
              ForEach([16, 32, 64, 128], id: \.self) { Text("\($0) MiB").tag($0) }
            } label: {
              Label("Memory cache", systemImage: "memorychip")
            }
            Text(
              "Floppy keeps recently viewed encrypted blocks in memory until the vault locks. Older blocks leave first. Finder manages its own cache."
            )
            .foregroundStyle(.secondary)
          }
          Section("Privacy & recovery") {
            Text(
              "Vault keys stay in memory while unlocked. Lock on display sleep is enabled. Keep recovery kits on separate storage."
            )
            if m.session != nil {
              Button("Lock Vault", systemImage: "lock") { m.lock() }.disabled(m.busy != nil)
            }
            if !watch.isEmpty {
              Button("Stop Watching Folder", systemImage: "eye.slash") { watch = "" }
            }
            Button("Show Activity Folder", systemImage: "folder") {
              reveal(
                fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].child("Floppy"))
            }
          }
        case .diagnostics:
          Section("Diagnostics · local only") {
            let text =
              "Floppy \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "development") experimental · macOS \(ProcessInfo.processInfo.operatingSystemVersionString) · \(m.drives.count) locations · \(m.receipts.count) receipts · \(m.pending.count) pending"
              + (m.summary.map { " · " + $0.report } ?? "")
            Text(text).textSelection(.enabled)
            Button("Copy Diagnostics", systemImage: "doc.on.doc") {
              NSPasteboard.general.clearContents()
              NSPasteboard.general.setString(text, forType: .string)
            }
            Button("Reset Preferences…", systemImage: "arrow.counterclockwise") {
              guard
                confirm(
                  "Reset Floppy preferences?",
                  "Restore system appearance, the Dock and menu bar icons, hide the drop tray, stop watching the current folder, enable startup scans and reset transfer and cache settings. Files and connected locations stay in place.",
                  "Reset Preferences")
              else { return }
              UserDefaults.standard.set(false, forKey: "tray")
              m.space.reset()
              if m.cacheSchedule.enabled { m.disableSchedule() }
              DesktopPresence.shared.select(.both)
              appearance = .system
              autoMeasureStorage = true
              launchScope = .last
              autoScan = true
              operationSounds = false
              reduceMotion = false
              pauseCostly = false
              speed = 0
              previewMiB = 32
              watch = ""
            }
          }
        }
      }.formStyle(.grouped).scrollBounceBehavior(.basedOnSize).toggleStyle(.switch)
        .scrollContentBackground(.hidden).id(tab)
    }.background(WorkspaceBackground(scene: .ribbons)).frame(width: 520, height: 520)
      .onChange(of: appearance) { appearance.apply() }
      .onChange(of: autoMeasureStorage) {
        if autoMeasureStorage { m.measureStorage() }
        else if m.diskTask != nil { m.stopStorage() }
      }
      .onChange(of: autoScan) {
        if autoScan {
          m.rememberFolder(m.selectionRoot)
          m.prepareStartupFolder()
        } else {
          m.stopStartupFolder()
          m.rememberFolder(nil)
        }
      }
      .onChange(of: previewMiB) { m.session?.setPreviewCache(bytes: previewMiB * block) }
  }
}
struct Help: View {
  @Environment(\.dismiss) var dismiss
  @Local var query = ""
  let sections = [
    "Cleanup review — Open Free Up Space and choose a category or All Files. Review Trash shows the paths and protects a matching copy after comparison. Try Sample Cleanup to practice without affecting your files.",
    "Cache review — Open Caches & System Data. Conservative requires 30 days of inactivity and Standard needs seven days. Advanced allows recent caches for manual review. Inspect each path and close the tool first.",
    "Storage history — Choose the line chart on Overview. View hourly readings, enable a floating widget or choose an alert threshold. Turning history off clears saved readings.",
    "Getting started — Drop files on the window for Quick Actions, or choose Copy Files (⌘U). Choose where to save them, review the list, then select Copy & Verify. Floppy keeps the originals.",
    "Navigation — Use View to open any page or connected location. Press ⌃⌘S to show or hide the sidebar. In Edit, use ⌥⌘Z to undo the last file move. Use ⌘Z to undo typing.",
    "Find a file — Choose Scan Folder in Overview. Press ⌘F and enter a name, path, date or type. Add >100 for files larger than 100 MB. Press Space to preview a selected file.",
    "Cloud Drive — Choose Add Account to mount Google Drive or another provider in Finder. Save inside an account folder. Apps running as you can access mounted files. Edits and deletions affect your provider.",
    "Menu bar — Right-click the Dock icon and choose Move to Menu Bar. Click the bird to reopen Floppy, restore the Dock icon or quit.",
    "Finder drive — Choose Cloud Drive → Rename to name the volume. Drag its name under Finder & Spotlight to Finder Favorites. Choose an account to open by default.",
    "Cloud saves — Check the upload queue in Overview or the menu bar. Refresh Drive checks for changes and retries failed uploads. Use Unsent copies → Save As to keep a complete cached edit. Wait for pending saves before ejecting.",
    "Video and Spotlight — In Cloud Drive, choose Play Movie to stream or Edit Movie to trim a new clip. Enable Spotlight for filename search and updates every three hours.",
    "Offline copies — Choose Keep Offline in Cloud Drive to save a read-only snapshot within your budget. Open it from Saved files after ejecting. To reduce local disk use while online, eject the drive and enable streaming under Local cache.",
    "Cleanup — In Free Up Space, select files and choose Move. Offloading to a cloud account verifies the upload, leaves a shortcut in the original folder and moves the original to Trash. Open the shortcut with Cloud Drive mounted. Use Recently Deleted to put the original back before emptying Trash.",
    "Organize — Choose Preview Changes or select files in a single local folder in Finder and choose Services → Organize with Floppy. Suggest Names reads selected PDFs, images and text on this Mac. Edit any name or folder and uncheck files to leave them in place.",
    "Downloads — In Automations, choose Watch Downloads. Review new files in the menu bar, edit the suggestion or choose Skip to keep a file in place. Pause or remove the job in Automations.",
    "Space — A copy keeps the original. Only an eligible verified copy on another disk offers Trash Original in Activity after confirmation. Floppy checks recovery and verifies both files before moving the original. Finder controls emptying Trash. Availability can change with snapshots and other apps.",
    "Permissions — Select only folders you want to check. If access fails, review Files and Folders under Privacy & Security. Hidden files, packages, aliases, links and protected library data may be skipped.",
    "Migration — In Free Up Space, use Plan a Migration or choose a folder directly. After a verified ordinary copy, create or repair a Finder alias in Activity. A shortcut needs the connected drive.",
    "Recovery — Expand a receipt under Activity to restore. Existing names are numbered. For a vault, open the folder and select its kit. Export to another disk. The standalone floppy-recover tool works without the app.",
    "Vault preview — Keep your originals. No independent security review yet. Files and names are encrypted. Sizes, timing and folder location may be visible. Exports, system history and caches can remain after locking. Use one writer and wait for sync to finish.",
    "Folder pins — In an ordinary connected folder choose Manage then Pin Folder Offline. Use Automations to pause, check or remove. Files must be unchanged across two checks. Future versions use separate names. Local edits are preserved.",
    "Rules — In Automations add a rule for an ordinary folder. Only loose files are eligible. Preview the matches first. Review mode is the default. Use Activity to undo each file move.",
    "Agents — Create a client grant only for a trusted local program. Use a separate grant for each program. Inspect each proposed action in Agents. Revoke grants to block future requests.",
    "Browser recovery — In Sharing, reveal the local HTML reader. Open it on a trusted device and select the complete vault folder and recovery kit. The reader is limited to 128 MiB per file.",
    "Applications — Quit first. Choose Uninstall & Review Data to inspect matched items before moving them to Trash. Shared groups and privileged services stay in place. Archive Copy keeps a verified signed bundle. Always retain separate backups. Layout backups use an unlocked vault and a limited set of approved display settings.",
    "Finder preview — Choose Finder beside an active vault file. Stop the temporary read-only mount when done. Local users and system caches may retain copies.",
    "Encrypted sharing — Open Sharing to send one file locally or through WebDAV, S3 or Google Cloud Storage. Give the recipient independent read access and send the key separately. No expiry or remote revocation.",
    "Activity — Ordinary receipts include paths, sizes and digests in Application Support. Resume rechecks the saved bytes of an ordinary copy. A cancelled copy can leave partial data at the destination. Forget moves a matching partial to Trash. Vault imports need a fresh review. No analytics are sent.",
  ] + FloppyGuides.all.map { $0.title + " — " + $0.text }
  @Local private var expanded: Set<String> = ["Getting started"]
  private var matches: [String] {
    sections.filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack {
        Mascot(size: 42)
        Text("Floppy Help").font(.title.weight(.semibold))
      }
      PanelSearch(prompt: "Search help", query: $query)
      ScrollView {
        VStack(alignment: .leading, spacing: 0) {
          ForEach(matches, id: \.self) { section in
            let parts = section.components(separatedBy: " — ")
            let title = parts[0]
            let open = Binding(
              get: { expanded.contains(title) },
              set: { value in
                if value { expanded.insert(title) } else { expanded.remove(title) }
              })
            DisclosureGroup(isExpanded: open) {
              MatchHighlight(parts.dropFirst().joined(separator: " — "), query: query)
                .foregroundStyle(FloppyStyle.muted).lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
            } label: {
              Button {
                open.wrappedValue.toggle()
              } label: {
                MatchHighlight(title, query: query).font(.headline)
                  .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
              }.buttonStyle(.plain)
            }.padding(.vertical, 12).padding(.horizontal, 14)
            if section != matches.last { Divider().padding(.leading, 34) }
          }
        }.card(12).padding(2)
      }
      .overlay {
        if matches.isEmpty {
          ContentUnavailableView(
            "No matching topics", systemImage: "magnifyingglass",
            description: Text("Try a shorter word, such as “copy” or “vault”."))
        }
      }
      .onChange(of: query) {
        expanded =
          query.isEmpty
          ? ["Getting started"] : Set(matches.map { $0.components(separatedBy: " — ")[0] })
      }
      HStack {
        Spacer()
        Button("Done") { dismiss() }.buttonStyle(.bordered).keyboardShortcut(.defaultAction)
      }
    }.padding(24).frame(width: 520, height: 510)
  }
}
