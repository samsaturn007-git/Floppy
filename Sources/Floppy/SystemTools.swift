import Core
import SwiftUI
import ServiceManagement

struct SystemTools: View {
  enum Tab: String, CaseIterable, Identifiable {
    var id: String { rawValue }
    case explain = "Explain", storage = "Storage", docker = "Docker", ai = "AI history"
    case updates = "Updates", health = "Health", receipts = "Receipts"
  }
  @EnvironmentObject private var m: Model
  @Environment(\.dismiss) private var dismiss
  @Local var tab: Tab = .explain
  var initialURL: URL?
  @Local var group: SystemLocation.Group = .developer
  @Local var findings = [SystemFinding]()
  @Local var docker: DockerReview?
  @Local var updates = [BrewUpdate]()
  @Local var health = [HealthReading]()
  @Local var history = [SystemReceipt]()
  @Local var audit: HistoryAudit?
  @Local private var reviewed = false
  @Local private var path = ""
  @Local private var search = ""
  @Local private var status = ""
  @Local private var loading = false
  @Local private var changing = false
  @Local private var task: Task<Void, Never>?
  @Local private var showLive = false
  @Local private var apps = [Installed]()
  @Local private var rule = false

  var body: some View {
    VStack(alignment: .leading, spacing: 13) {
      HStack {
        UtilityTitle(title: "System Tools", icon: "slider.horizontal.3")
        Spacer()
        Button("Live status", systemImage: "waveform.path.ecg") { showLive = true }.glassAction()
          .disabled(changing)
      }
      Picker("System Tools", selection: $tab) {
        ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
      }.utilitySelector().disabled(loading)
      Group {
        switch tab {
        case .explain: explain
        case .storage: storage
        case .docker: containers
        case .ai: conversations
        case .updates: updateList
        case .health: protection
        case .receipts: receipts
        }
      }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .disabled(loading)
      HStack {
        if loading { ScanIndicator() }
        Text(status).font(.callout).foregroundStyle(.secondary).lineLimit(3).help(status).textSelection(.enabled)
        Spacer()
        if loading && !changing {
          Button("Stop") { task?.cancel(); loading = false; status = "Stopped." }
        }
        Button("Done") { dismiss() }.keyboardShortcut(.cancelAction).glassAction(primary: true).disabled(changing)
      }.frame(minHeight: 36)
    }.padding(20).frame(width: 674, height: 504).interactiveDismissDisabled(changing)
      .sheet(isPresented: $showLive) { SpaceHistoryView(monitor: m.space, tab: 3).sheetStyle() }
      .sheet(isPresented: $rule) { CacheScheduleView().sheetStyle() }
      .onAppear {
        if let initialURL { inspect(initialURL) }
        else if tab == .explain, let finding = findings.first { path = finding.id.path }
        if tab == .receipts && history.isEmpty { loadHistory() }
        if tab == .updates { loadApps() }
      }
      .onChange(of: tab) {
        status = ""; search = ""; findings = []; audit = nil; reviewed = false
        if tab == .receipts { loadHistory() }
        if tab == .updates && apps.isEmpty { loadApps() }
      }
      .onDisappear { if !changing { task?.cancel() } }
  }

  private func run<T>(_ message: String, write: Bool = false, _ job: @escaping () throws -> T,
                      done: @escaping (T) -> Void) {
    guard !loading else { return }
    loading = true
    changing = write
    status = message
    task = Task { @MainActor in
      let worker = Task.detached(priority: .background) { try job() }
      let result = await withTaskCancellationHandler { await worker.result } onCancel: { worker.cancel() }
      guard !Task.isCancelled else { return }
      loading = false
      changing = false
      status = ""
      switch result {
      case .success(let value): done(value)
      case .failure(let error): status = error.localizedDescription
      }
    }
  }

  private func hint(_ text: String) -> some View {
    Text(text).foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
  }
  private func inspect(_ url: URL) {
    let home = m.home, excluded = m.protectedLocations
    path = url.path
    findings = []
    run("Checking ownership and allocated space…") {
      try SystemFinding.explain(url, home: home, excluded: excluded, running: try? CacheTool.processes())
    } done: { findings = [$0] }
  }
  private var explain: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        TextField("Drop a local file or enter a path", text: $path)
          .textFieldStyle(.roundedBorder).onSubmit { inspectPath() }
        Button("Choose…") { if let url = choose("Explain", files: true).first { inspect(url) } }
        Button("Explain") { inspectPath() }.buttonStyle(.borderedProminent).disabled(path.isEmpty)
      }
      if let item = findings.first {
        ScrollView {
          VStack(alignment: .leading, spacing: 14) {
            HStack {
              Tile(icon: "doc.text.magnifyingglass", color: FloppyStyle.jade, size: 38)
              VStack(alignment: .leading) {
                Text(item.owner).font(.title3.bold())
                hint(item.evidence)
              }
              Spacer()
              Text(item.size.map(bytes) ?? "Unknown").monospacedDigit().font(.headline)
            }
            Divider()
            Text(item.id.path).textSelection(.enabled)
            hint("Last modified · " + (item.date?.formatted() ?? "Unavailable"))
            Text(item.reason).fixedSize(horizontal: false, vertical: true)
            HStack {
              Button("Reveal in Finder", systemImage: "folder") { reveal(item.id) }
              Button("Ignore") { findings = []; path = ""; status = "Dismissed. No files changed." }
            }
          }.padding(16).card()
        }.scrollWhenNeeded()
      } else {
        ContentUnavailableView("Drop a file or folder", systemImage: "doc.text.magnifyingglass",
          description: Text("Check its likely owner, disk allocation and recovery options. Nothing moves."))
          .frame(maxWidth: .infinity, maxHeight: .infinity).card()
      }
    }.contentShape(Rectangle()).dropDestination(for: URL.self) { urls, _ in
      guard !loading, urls.count == 1, let url = urls.first, url.isFileURL else { return false }
      inspect(url)
      return true
    }
  }
  private func inspectPath() {
    let value = (path as NSString).expandingTildeInPath
    guard value.hasPrefix("/") else { status = "Enter an absolute path or start with ~/."; return }
    inspect(URL(fileURLWithPath: value))
  }

  private var storage: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Picker("Group", selection: $group) {
          ForEach(SystemLocation.Group.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }.onChange(of: group) { findings = []; status = ""; search = "" }
        Button("Inspect", systemImage: "magnifyingglass") { loadLocations() }
        Button("Schedule…") { rule = true }
      }
      hint("Read-only estimates. Access may be requested. Missing and excluded paths can be omitted. Reveal individual items to review in the owning app.")
      TextField("Filter by name or path", text: $search).textFieldStyle(.roundedBorder)
      List(findings.filter { search.isEmpty || ($0.owner + $0.id.path).localizedCaseInsensitiveContains(search) }) { row in
        VStack(alignment: .leading, spacing: 4) {
          HStack {
            Text(row.owner).font(.headline).lineLimit(1)
            Spacer()
            Text(row.size.map(bytes) ?? "Unknown").monospacedDigit()
            Button("Reveal", systemImage: "folder") { reveal(row.id) }.labelStyle(.iconOnly)
          }
          Text(row.id.path).font(.callout).lineLimit(1).truncationMode(.middle).help(row.id.path).textSelection(.enabled)
          hint(row.reason)
          if let date = row.date { Text("Modified " + date.formatted()).font(.caption).foregroundStyle(.secondary) }
        }.padding(.vertical, 5)
      }.listSurface().overlay {
        if findings.isEmpty && !loading { hint("Choose Inspect to measure \(group.rawValue).") }
      }
    }
  }
  private func loadLocations() {
    let group = group, home = m.home, excluded = m.protectedLocations
    run("Measuring \(group.rawValue)…") {
      try SystemFinding.inventory(group, home: home, excluded: excluded)
    } done: {
      findings = $0
      status = $0.isEmpty ? "No accessible matches. Check permissions or choose another group." : "\($0.count) locations · no cleanups selected"
    }
  }

  private var conversations: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Button("Choose history…", systemImage: "doc.text") { auditFile() }
        Button("Models & sessions") { group = .ai; tab = .storage }
        Spacer()
        if audit != nil { Button("Clear") { audit = nil; reviewed = false; status = "" } }
      }
      hint("Optional local check for credentials, paths and email addresses. Select one UTF-8 conversation up to 4 MiB. Matches can be missed. Every entry stays masked.")
      if let audit {
        Text("\(audit.warnings) flagged " + (audit.warnings == 1 ? "entry" : "entries") + " · masked copy").font(.headline)
        ScrollView {
          Text(audit.sanitized).font(.system(.callout, design: .monospaced))
            .frame(maxWidth: .infinity, alignment: .leading).padding(12)
        }.scrollWhenNeeded().card()
        HStack {
          Toggle("I reviewed this masked copy", isOn: $reviewed)
          Spacer()
          Button("Export masked copy…") {
            guard let folder = choose("Export").first else { return }
            do { reveal(try audit.export(folder, reviewed: reviewed, excluded: m.protectedLocations)) }
            catch { status = error.localizedDescription }
          }.disabled(!reviewed)
        }
      } else {
        ContentUnavailableView("Private history review", systemImage: "text.bubble",
          description: Text("The audit keeps no original text or matches in Activity. Closing this review clears its results.")).card()
      }
    }
  }
  private func auditFile() {
    guard let file = choose("Review", directories: false, files: true).first,
          confirm("Audit this file locally?", file.path + "\nOnly a masked summary can be exported.", "Audit", cancelDefault: true) else { return }
    let excluded = m.protectedLocations
    audit = nil; reviewed = false
    run("Checking selected history…") {
      try HistoryAudit.audit(file, consent: true, excluded: excluded)
    } done: { audit = $0 }
  }

  private var containers: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Button("Inspect local Docker") {
          let home = m.home
          docker = nil
          run("Asking the local Docker daemon…") {
            try DockerReview.inspect(socket: DockerReview.localSocket(home: home))
          } done: { docker = $0; status = "\($0.items.count) entries · \($0.socket)" }
        }
        Button("Docker Desktop") { openApp("com.docker.docker") }
      }
      hint("Docker estimates can include shared layers. Floppy never removes volumes, backing disks or entire build caches.")
      List(docker?.items ?? []) { row in
        VStack(alignment: .leading, spacing: 4) {
          HStack {
            Text(row.kind.rawValue + " · " + row.label).lineLimit(1).font(.headline).help(row.label)
            Spacer()
            Text(row.size).monospacedDigit()
            if row.command != nil {
              Button("Review…") { reviewDocker(row) }.disabled(m.busy != nil)
            }
          }
          Text(row.key).font(.caption.monospaced()).textSelection(.enabled).lineLimit(1).truncationMode(.middle)
          hint(row.detail)
        }.padding(.vertical, 4)
      }.listSurface()
    }
  }
  private func reviewDocker(_ row: DockerItem) {
    guard let plan = docker, let args = row.command, let db = m.journal, m.idle else { return }
    let command = (["docker", "--host", plan.socket] + args).joined(separator: " ")
    guard confirm("Review \(row.kind.rawValue.lowercased())?", row.label + "\n" + command + "\n" + row.detail, "Continue", cancelDefault: true),
          confirm("Remove this Docker object permanently?", row.key + "\nDocker manages this change. No Put Back.", "Remove", destructive: true)
    else { return }
    let home = m.home
    docker = nil
    run("Rechecking Docker before removal…", write: true) {
      try SystemReceipt.perform("Docker · " + row.kind.rawValue + " · " + row.key, db: db) {
        try check(try DockerReview.localSocket(home: home) == plan.socket, "Local Docker endpoint changed.")
        try plan.remove(row, approved: true)
      }
    } done: { status = "Docker confirmed removal. Inspect again to refresh sizes." }
  }

  private func loadApps() {
    let home = m.home
    #if !LAYOUT_CHECKS
    run("Checking installed apps…") {
      try AppInventory.discover(in: AppInventory.folders, library: home.child("Library"))
    } done: { apps = $0 }
    #endif
  }
  private var updateList: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Button("Check Homebrew…", systemImage: "arrow.clockwise") {
          guard confirm("Check Homebrew?", "This runs brew outdated using the configured package sources. Homebrew can contact them. Repository auto-update is disabled.", "Check", cancelDefault: true) else { return }
          updates = []
          run("Checking available versions…") { try BrewUpdate.list() }
            done: { updates = $0; status = "\($0.count) eligible updates in the current Homebrew catalog." }
        }
        Button("App Store") { openApp("com.apple.AppStore") }
        Button("macOS") { openSettings("com.apple.Software-Update-Settings.extension") }
      }
      hint("Use the original channel. For a vendor installation, open the app and choose Check for Updates. Check Homebrew first for casks.")
      TextField("Filter apps and packages", text: $search).textFieldStyle(.roundedBorder)
      List {
        ForEach(updates.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }) { row in
          HStack {
            VStack(alignment: .leading) {
              Text(row.id).font(.headline)
              Text(row.installed + " → " + row.available).monospacedDigit()
            }
            Spacer()
            Button("Update…") { upgrade(row) }.disabled(m.busy != nil)
          }.padding(.vertical, 4)
        }
        ForEach(apps.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }) { app in
          HStack {
            VStack(alignment: .leading) {
              Text(app.name).font(.headline)
              hint(AppCare.channel(app))
            }
            Spacer()
            Button("Verify signature") {
              run("Verifying \(app.name)…") { try AppArchive.assess(app.id) }
                done: { status = "Signature intact at check time. This does not assess app safety." }
            }
            Button("Open…") {
              if AppCare.channel(app) == "App Store" { openApp("com.apple.AppStore") }
              else if confirm("Open \(app.name)?", app.id.path + "\nUse its own update controls.", "Open", cancelDefault: true) {
                NSWorkspace.shared.open(app.id)
              }
            }
          }.padding(.vertical, 4)
        }
      }.listSurface()
    }
  }
  private func upgrade(_ row: BrewUpdate) {
    guard let db = m.journal, m.idle, confirm("Update \(row.name) with Homebrew?",
      "brew " + row.arguments.joined(separator: " ") + "\n" + row.installed + " → " + row.available +
        "\nQuit affected apps. Homebrew may download, run installers and change dependencies. No Put Back. Check the vendor for rollback.",
      "Update", cancelDefault: true) else { return }
    updates = []
    run("Updating \(row.name) and verifying the version…", write: true) {
      try SystemReceipt.perform("Homebrew · " + row.name, db: db) { try row.apply() }
    } done: { status = "Verified \(row.name) \(row.available). Check Homebrew again for remaining updates." }
  }

  private func openSettings(_ pane: String) {
    if let url = URL(string: "x-apple.systempreferences:" + pane), NSWorkspace.shared.open(url) { return }
    status = "Open System Settings to review this permission."
  }
  private func openApp(_ id: String) {
    guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id), NSWorkspace.shared.open(url)
    else { status = "This application is unavailable."; return }
  }
  private var protection: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Button("Check status") {
          run("Reading system status…") { HealthReading.inspect() } done: { health = $0 }
        }
        Button("Login Items") { SMAppService.openSystemSettingsLoginItems() }
        Button("Privacy & Security") { openSettings("com.apple.preference.security") }
        Button("Disk Utility") { openApp("com.apple.DiskUtility") }
      }
      hint("Read-only checks. Use Disk Utility for First Aid after a backup. For broken app windows or settings, quit the app and use Applications → Reset or Repair.")
      List(health) { item in
        VStack(alignment: .leading, spacing: 4) {
          HStack { Text(item.id).font(.headline); Spacer(); Text(item.value).monospacedDigit() }
          hint(item.detail)
        }.padding(.vertical, 5)
      }.listSurface().overlay {
        if health.isEmpty { hint("Check status without changing permissions or protections.") }
      }
      Button("Inspect login agents, shared data and possible leftovers") { group = .apps; tab = .storage }
        .buttonStyle(.link)
    }
  }
  private func loadHistory() {
    guard let db = m.journal else { status = "Activity unavailable."; return }
    run("Checking receipts…") { try SystemReceipt.history(db) } done: { history = $0 }
  }
  private var receipts: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Button("Export summary…") {
          guard let folder = choose("Export").first else { return }
          let text = SystemReceipt.exportText(history), excluded = m.protectedLocations
          run("Saving summary…", write: true) {
            try LocalReview.save(text, folder: folder, name: "Floppy receipts.tsv", excluded: excluded)
          } done: { reveal($0) }
        }.disabled(history.isEmpty)
        Button("Recently Deleted") { dismiss(); m.route = .page(.deleted) }
        Spacer()
        Button("Refresh") { loadHistory() }
      }
      hint("The export contains dates, outcomes and recorded bytes. Recoverable items stay in Trash until emptied. Tool-managed operations have no Put Back.")
      List(history) { receipt in
        VStack(alignment: .leading, spacing: 4) {
          Text(receipt.row).font(.callout.weight(.medium)).textSelection(.enabled)
          if !receipt.detail.isEmpty { hint(receipt.detail) }
        }.padding(.vertical, 4)
      }.listSurface().overlay {
        if history.isEmpty && !loading { hint("No system or file receipts yet.") }
      }
    }
  }
}
