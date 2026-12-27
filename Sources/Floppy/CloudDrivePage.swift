import Core
import QuickLookUI
import SwiftUI

struct CloudDrivePage: View {
  @AppStorage("prefetchDriveFolders") private var warmFolders = true
  @ObservedObject private var hub = CloudHub.shared
  @Local private var adding = false
  @Local private var speedAccount: DriveAccount?
  @Local private var renaming = false
  private var locked: Bool { hub.busy != nil || hub.indexing }

  var body: some View {
    WorkspacePage {
      WorkspaceBanner(
        identity: .page(.cloudDrive),
        title: hub.accounts.isEmpty
          ? "Your files in Finder" : hub.volume.name,
        detail: hub.accounts.isEmpty ? "" : hub.connected ? "Mounted in Finder" : "Drive not mounted",
        roomy: hub.accounts.isEmpty)
      if !hub.accounts.isEmpty {
        HStack {
          Label(hub.status, systemImage: hub.needsAttention ? "exclamationmark.icloud.fill" : "icloud.fill")
            .font(.callout.weight(.semibold))
            .foregroundStyle(hub.needsAttention ? FloppyStyle.amber : FloppyStyle.link)
            .fixedSize(horizontal: false, vertical: true)
          Spacer()
          Button("Rename…", systemImage: "pencil") { renaming = true }.disabled(locked)
          if hub.connected {
            Button("Open in Finder", systemImage: "folder") { hub.openInFinder() }
              .buttonStyle(WorkspaceAction()).disabled(hub.busy != nil)
            Button("Eject", systemImage: "eject") { hub.eject() }.disabled(locked)
          } else {
            Button(hub.recovery.due != nil ? "Retry Now" : "Mount in Finder", systemImage: "externaldrive") { hub.connect() }
              .buttonStyle(WorkspaceAction()).disabled(locked)
          }
        }
      }
      if let progress = hub.busy {
        HStack {
          ProgressView().controlSize(.small)
          Text(progress)
          if hub.downloadingOffline {
            Button("Cancel Download") { hub.cancelOfflineDownload() }
          }
        }
      }
      if let error = hub.error {
        HStack(alignment: .top) {
          Image(systemName: "exclamationmark.triangle").foregroundStyle(FloppyStyle.amber)
          Text(error).fixedSize(horizontal: false, vertical: true)
          Spacer()
          Button("Dismiss") { hub.error = nil }
        }
      }
      if !hub.accounts.isEmpty && hub.recovery.due != nil {
        HStack {
          Text("Saved connections and queued uploads stay on this Mac.")
            .foregroundStyle(FloppyStyle.muted).fixedSize(horizontal: false, vertical: true)
          Spacer()
          Button("Stop Retrying") { hub.pauseRecovery() }.disabled(locked)
        }
      }
      if let cache = hub.cache, !cache.unsent.isEmpty {
        DisclosureGroup("Unsent copies (\(cache.unsent.count)) · \(bytes(cache.pendingBytes)) on this Mac") {
          Text("Save a separate copy without cancelling its upload.")
            .font(.callout).foregroundStyle(.secondary)
          copies(cache.unsent)
        }.tint(FloppyStyle.amber).padding(14).card()
      }
      accounts
      if hub.accounts.isEmpty {
        workspaces
        HStack {
          Label(hub.volume.name, systemImage: "externaldrive.badge.icloud")
            .lineLimit(1).truncationMode(.middle)
          Spacer()
          Button("Rename…", systemImage: "pencil") { renaming = true }.disabled(locked)
        }.padding(16).card()
      }
      if !hub.accounts.isEmpty {
        ResponsiveColumns {
          options
          VStack(alignment: .leading, spacing: 14) {
            cached
            offlineCopies
            if hub.connected {
              VStack(alignment: .leading, spacing: 8) {
                Label("Video", systemImage: "film").font(.headline)
                Text("Stream a movie from Finder, trim a copy or open it in another editor.")
                  .foregroundStyle(.secondary).font(.callout)
                ActionRows {
                  Button("Play Movie…", systemImage: "play.fill") { hub.chooseMovie(play: true) }
                    .buttonStyle(WorkspaceAction())
                  Button("Edit Movie…", systemImage: "scissors") { hub.chooseMovie() }
                }.disabled(hub.busy != nil)
              }.padding(16).card()
            }
          }
        }
        workspaces
      } else if !hub.offlineCopies.isEmpty {
        offlineCopies
      }
    }
    .onAppear { if !hub.accounts.isEmpty { hub.poll() } }
    .sheet(isPresented: $hub.showingWorkspaces) { WorkspacesPanel(hub: hub).sheetStyle() }
    .sheet(isPresented: $renaming) {
      RenameVolume(hub: hub, name: hub.volume.name).sheetStyle()
    }
    .sheet(item: $speedAccount) { FolderSpeedPanel(hub: hub, account: $0).sheetStyle() }
    .sheet(isPresented: $adding) { AddCloudAccount(hub: hub).sheetStyle() }
    .sheet(item: $hub.editing) { ClipEditor(url: $0.id, autoplay: $0.autoplay).sheetStyle() }
    .sheet(item: $hub.preview) { copy in
      VStack(alignment: .leading, spacing: 12) {
        Label(copy.file.name, systemImage: "internaldrive").font(.headline)
          .lineLimit(1).truncationMode(.middle)
        CachedQuickLook(file: copy.file).frame(height: 365)
        HStack {
          Text("Offline preview · The version online may be newer.").foregroundStyle(.secondary)
          Spacer()
          Button("Done") { hub.preview = nil }.keyboardShortcut(.cancelAction)
        }
      }.padding(20).frame(width: 600).sheetStyle()
    }
  }

  private var workspaces: some View {
      HStack(spacing: 12) {
        Tile(icon: "gamecontroller.fill", color: FloppyStyle.jade, size: 36)
        VStack(alignment: .leading, spacing: 3) {
          Text("Games & projects").font(.headline)
          Text("Stream a Mac game or run a coding project directly from a cloud folder.")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        Spacer()
        Button("Workspaces", systemImage: "square.grid.2x2") { hub.showingWorkspaces = true }
          .buttonStyle(WorkspaceAction())
      }.padding(.horizontal, 16).padding(.vertical, 11).card()
  }

  private func sourceGroup(_ title: String, _ providers: String, icon: String, color: Color)
    -> some View
  {
    HStack(alignment: .top, spacing: 12) {
      Tile(icon: icon, color: color, size: 34)
      VStack(alignment: .leading, spacing: 4) {
        Text(title).font(.headline)
        Text(providers).foregroundStyle(FloppyStyle.muted).fixedSize(horizontal: false, vertical: true)
      }
    }.frame(maxWidth: .infinity, alignment: .leading)
  }

  private var accounts: some View {
    VStack(alignment: .leading, spacing: 10) {
      if hub.accounts.isEmpty {
        PanelHeading(
          title: "Connect a cloud account",
          detail:
            "Open files on demand without syncing an entire drive. Floppy uploads changes as you save.",
          icon: "externaldrive.badge.icloud", color: Page.cloudDrive.scenery.palette.accent)
        Divider().padding(.vertical, 4)
        ResponsiveColumns {
          sourceGroup("Cloud services", "Google Drive, Dropbox, OneDrive and Box",
                      icon: "cloud.fill", color: Page.shared.scenery.palette.accent)
          sourceGroup("Servers and folders", "Nextcloud, WebDAV and local sync folders",
                      icon: "server.rack", color: FloppyStyle.jade)
        }
        .padding(.bottom, 8)
        Button("Add Account…", systemImage: "plus") { adding = true }
          .buttonStyle(WorkspaceAction()).controlSize(.large)
          .disabled(locked)
      } else {
        HStack {
          Text("Accounts").font(.system(size: 17, weight: .semibold))
          Spacer()
          if hub.connected {
            Button(hub.refreshing ? "Refreshing…" : "Refresh Drive", systemImage: "arrow.clockwise")
            {
              hub.refreshDrive()
            }.disabled(hub.refreshing || hub.busy != nil)
              .help("Check folders on next access, refresh account space and retry failed uploads.")
          }
          Button("Add Account…", systemImage: "plus") { adding = true }.disabled(locked)
        }
        Text("Changes sync both ways, including deletions.").foregroundStyle(FloppyStyle.muted)
        syncStatus
      }
      ForEach(hub.accounts) { item in
        Divider()
        HStack {
          Tile(icon: item.provider.symbol, color: item.provider.tint, size: 34)
          VStack(alignment: .leading, spacing: 4) {
            Text(item.name).font(.headline).lineLimit(1).truncationMode(.middle)
            if item.name != item.provider.rawValue {
              Text(item.provider.rawValue).foregroundStyle(.secondary)
            }
            if hub.connected, hub.online || item.provider == .folder,
              let quota = hub.activity?.space[item.remote]
            {
              capacity(quota, local: item.provider == .folder)
            }
          }
          Spacer()
          if hub.connected {
            Button("Open") { hub.openInFinder(account: item) }
              .disabled(hub.busy != nil).accessibilityLabel("Open \(item.name) in Finder")
          }
          Menu {
            Button("Open by Default", systemImage: "house") { hub.preferredAccount = item.id.uuidString }
              .disabled(hub.homeAccount == item)
            if hub.connected {
              Button("Copy Finder Path", systemImage: "doc.on.doc") {
                let path = hub.disk.mount.appendingPathComponent(item.name, isDirectory: true).path
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(path, forType: .string)
              }
              if item.provider == .google {
                Button("Folder Speed…", systemImage: "speedometer") { speedAccount = item }
                  .disabled(hub.offline)
              }
            }
            Divider()
            Button("Disconnect…", role: .destructive) { hub.remove(item) }
          } label: {
            Label("Account options", systemImage: "ellipsis.circle")
          }
          .menuStyle(.borderlessButton).fixedSize().labelStyle(.iconOnly).disabled(locked)
        }
      }
      if hub.connected, let time = hub.lastRecovery {
        Label("Reconnected at " + time.formatted(date: .omitted, time: .standard), systemImage: "checkmark.circle")
          .font(.callout).foregroundStyle(FloppyStyle.jade)
      }
      if hub.connected, let stats = hub.activity?.preload {
        HStack(spacing: 7) {
          if stats.paused { Image(systemName: "pause.circle").foregroundStyle(FloppyStyle.amber) }
          else if stats.pending > 0 { ScanIndicator() }
          else { Image(systemName: "checkmark.circle.fill").foregroundStyle(FloppyStyle.jade) }
          Text("Google Drive · \(stats.loaded.formatted()) listings preloaded"
               + (stats.paused ? " · Paused" : stats.pending > 0 ? " · \(stats.pending) in progress" : ""))
            .monospacedDigit().font(.callout)
        }.foregroundStyle(FloppyStyle.muted)
          .help("Total since mount across Google accounts. Older listings can expire.")
      }
      if hub.connected {
        Text("Close files before adding accounts. Floppy will remount the drive.")
          .font(.callout).foregroundStyle(.secondary)
      }
    }.padding(16).card()
  }

  @ViewBuilder private var syncStatus: some View {
    if hub.offline || (hub.activity?.retrying ?? 0) > 0 {
      Text(
        "Keep Floppy running. Check your connection, account access and free space. Failed saves retry automatically. Look under Unsent copies to save a separate copy."
      )
      .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    } else if hub.connected {
      Text(
        "Saves queue after two seconds of inactivity. Changes from other devices can take longer."
      )
      .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
  }

  @ViewBuilder private func capacity(_ quota: DriveActivity.Space, local: Bool) -> some View {
    if quota.stale == true {
      Label("Checking space again soon", systemImage: "arrow.triangle.2.circlepath")
        .font(.callout).foregroundStyle(FloppyStyle.amber)
    }
    if let free = quota.free {
      let available = max(0, free)
      let total = quota.total.flatMap { $0 > 0 ? $0 : nil }
      let label =
        (available == 0
          ? "Storage full" : bytes(available) + " free" + (total.map { " of " + bytes($0) } ?? ""))
        + (local ? " on source disk" : "")
      Text((quota.stale == true ? "Last known · " : "") + label).font(.callout)
        .foregroundStyle(available == 0 ? FloppyStyle.amber : FloppyStyle.muted)
      if let total {
        let used = 1 - min(1, Double(available) / Double(total))
        UsageBar(fraction: used, color: available == 0 ? FloppyStyle.amber : Page.cloudDrive.scenery.palette.accent)
          .frame(maxWidth: 260).padding(.vertical, 3)
          .accessibilityElement().accessibilityLabel("Storage used")
          .accessibilityValue(used.formatted(.percent))
      }
    } else {
      Text("Space unavailable").font(.callout).foregroundStyle(.secondary)
    }
  }

  private var options: some View {
    VStack(alignment: .leading, spacing: 12) {
      Label("Finder & Spotlight", systemImage: "sidebar.left").font(.headline)
      Toggle("Show in Finder Favorites", isOn: $hub.showInSidebar)
      Toggle("Show drive alias on Desktop", isOn: $hub.showOnDesktop)
      if let issue = hub.linkIssue {
        Text(issue).font(.callout).foregroundStyle(FloppyStyle.amber).fixedSize(horizontal: false, vertical: true)
      }
      if hub.connected {
        Button("Restore Shortcuts", systemImage: "arrow.clockwise") { hub.updateLinks() }
          .disabled(locked || (!hub.showInSidebar && !hub.showOnDesktop))
      }
      Toggle("Restore mounted drive at launch", isOn: $hub.restoreOnLaunch)
      if hub.restoreOnLaunch { LoginOption() }
      Text("Floppy retries interruptions while open. Eject pauses reconnection until your next manual mount.")
        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      Divider()
      if hub.connected {
        Label(hub.volume.name, systemImage: "externaldrive.fill")
          .lineLimit(1).truncationMode(.middle).font(.headline)
          .foregroundStyle(FloppyStyle.link)
          .padding(.horizontal, 12).padding(.vertical, 8)
          .background(FloppyStyle.link.opacity(0.10), in: RoundedRectangle(cornerRadius: 9))
          .onDrag { NSItemProvider(object: hub.disk.mount as NSURL) }
          .accessibilityHint("Drag to Favorites in the Finder sidebar")
        if hub.homeAccount != nil {
          Button("Open Drive Root", systemImage: "folder") { hub.openInFinder(root: true) }
            .disabled(hub.busy != nil)
        }
      }
      Picker("Open in Finder", selection: $hub.preferredAccount) {
        Text("Drive root").tag("")
        ForEach(hub.accounts) { account in
          Text(account.name).tag(account.id.uuidString)
        }
      }.disabled(locked)
      Toggle("Open Finder after a manual mount", isOn: $hub.openAfterMount)
      if hub.accounts.contains(where: { $0.provider == .google }) {
        Toggle("Preload Google Drive folder names", isOn: $warmFolders)
        Text("From the next mount, load names up to two levels ahead as you browse. Uses extra network requests. File contents stay on demand.")
          .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      }
      Divider()
      Text(
        "Apps running as you can access mounted files. Eject when uploads finish."
      )
      .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
      Divider()
      Toggle(
        "Find cloud filenames in Spotlight",
        isOn: Binding(get: { hub.spotlight }, set: hub.setSpotlight)
      )
      .disabled(locked)
      Text(
        "Every three hours while connected, Spotlight indexes filenames and account labels locally. File contents stay out of the index."
      )
      .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
      if hub.spotlight {
        HStack {
          if hub.indexing {
            ProgressView().controlSize(.small)
            Text("Reading filenames…")
          } else if let last = hub.lastIndex {
            Text("\(hub.fileCount) files · \(last.formatted())").lineLimit(1)
          } else {
            Text("Refreshes when mounted")
          }
          Spacer()
          if hub.indexing {
            Button("Stop") { hub.cancelRefresh() }
          } else {
            Button("Refresh Index") { hub.refreshNames() }.disabled(locked || !hub.connected)
          }
        }
      }
    }.toggleStyle(.switch).controlSize(.small).padding(16).card()
  }

  private var cached: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Label("Local cache", systemImage: "internaldrive").font(.headline)
        Spacer()
        Picker("Target", selection: $hub.limit) {
          ForEach([1, 2, 4, 8, 16, 32, 64, 128], id: \.self) { Text("\($0) GiB") }
        }.fixedSize().disabled(hub.connected || locked)
      }
      if let c = hub.cache {
        Text("\(bytes(c.bytesUsed)) cached on this Mac").foregroundStyle(FloppyStyle.muted)
        ProgressView(value: min(1, Double(c.bytesUsed) / Double(max(1, hub.limit) << 30)))
          .tint(FloppyStyle.jade).accessibilityLabel("Cache used")
        if c.pendingBytes > 0 {
          Text("\(bytes(c.pendingBytes)) held for pending uploads")
            .font(.callout).foregroundStyle(FloppyStyle.amber)
        }
      }
      Picker("Keep unused cache for", selection: $hub.cacheDays) {
        ForEach(CloudDisk.cacheDurations, id: \.self) { days in
          Text(days == 1 ? "1 day" : "\(days) days").tag(days)
        }
      }.disabled(hub.connected || locked)
      Toggle("Stream reads without keeping new cache copies", isOn: $hub.streamReads)
        .toggleStyle(.switch).controlSize(.small).disabled(hub.connected || locked)
      Text(
        "Unused copies can expire sooner if space runs low. Streaming saves space on new reads. Pending saves can exceed the target and stay until uploaded. Eject to change cache settings."
      )
      .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      if let c = hub.cache, !c.recent.isEmpty {
        DisclosureGroup("Recently cached (\(c.recent.count))") {
          Text("These copies can be cleared automatically. Use Keep Offline for files you want to retain.")
            .font(.callout).foregroundStyle(.secondary)
          copies(c.recent)
        }
      }
    }.padding(16).frame(maxWidth: .infinity, alignment: .leading).card()
  }

  private var offlineCopies: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Label("Offline copies", systemImage: "arrow.down.circle").font(.headline)
        Spacer()
        Picker("Budget", selection: Binding(get: { hub.offlineBudget }, set: hub.setOfflineBudget)) {
          ForEach([1, 2, 4, 8, 16, 32, 64, 128], id: \.self) { Text("\($0) GiB") }
        }.fixedSize().disabled(locked)
      }
      Text("\(bytes(hub.offlineBytes)) stored on this Mac")
        .foregroundStyle(FloppyStyle.muted)
      Text("Read-only snapshots stay available after ejecting. Download a new copy to get later edits.")
        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      if !hub.accounts.isEmpty {
        Button("Keep Offline…", systemImage: "arrow.down") { hub.keepOffline() }
          .disabled(locked || !hub.connected || !hub.online
                    || !hub.accounts.contains { $0.provider != .folder })
      }
      if !hub.offlineCopies.isEmpty {
        DisclosureGroup("Saved files (\(hub.offlineCopies.count))") {
          ForEach(hub.offlineCopies) { copy in
            HStack {
              Text(copy.path).lineLimit(1).truncationMode(.middle).help(copy.path)
              Spacer()
              Text(bytes(copy.size)).foregroundStyle(.secondary)
              Button("Open") { hub.openOffline(copy) }
              Button("Remove Offline Copy", systemImage: "trash", role: .destructive) {
                hub.removeOffline(copy)
              }.labelStyle(.iconOnly).disabled(locked)
            }
          }
        }
      }
    }.padding(16).frame(maxWidth: .infinity, alignment: .leading).card()
  }

  private func copies(_ entries: [DriveCache.Entry]) -> some View {
    LazyVStack {
      ForEach(entries) { item in
        HStack {
          Text(item.id).lineLimit(1).truncationMode(.middle).help(item.id)
          Spacer()
          Text(bytes(item.size)).foregroundStyle(.secondary)
          Button("Quick Look", systemImage: "eye") { hub.previewOffline(item) }
            .labelStyle(.iconOnly).help("Preview offline").disabled(hub.busy != nil)
          Button("Save As…") { hub.saveOffline(item) }.disabled(hub.busy != nil)
        }
      }
    }
  }
}

private struct CachedQuickLook: NSViewRepresentable {
  let file: URL
  func makeNSView(context: Context) -> QLPreviewView {
    let view = QLPreviewView(frame: .zero, style: .normal)!
    view.previewItem = file as NSURL
    return view
  }
  func updateNSView(_ view: QLPreviewView, context: Context) {}
  static func dismantleNSView(_ view: QLPreviewView, coordinator: ()) {
    view.previewItem = nil
    view.close()
  }
}

struct AddCloudAccount: View {
  @ObservedObject var hub: CloudHub
  @Environment(\.dismiss) private var dismiss
  @FocusState private var addressFocused: Bool
  @Local private var server: DriveProvider?
  @Local private var manual = false
  @Local private var name = ""
  @Local private var customizeName = false
  @Local private var endpoint = ""
  @Local private var user = ""
  @Local private var password = ""
  @Local private var error: String?
  @Local private var work: Task<Void, Never>?
  @Local private var cancelling = false

  init(hub: CloudHub, server: DriveProvider? = nil, manual: Bool = false) {
    self.hub = hub
    _server = State(initialValue: server)
    _manual = State(initialValue: manual)
  }

  private var needsPassword: Bool { server == .webDAV || manual }

  private func connect(_ provider: DriveProvider, folder: URL? = nil) {
    guard work == nil else { return }
    error = nil
    let custom = name.trimmingCharacters(in: .whitespacesAndNewlines)
    let label = DriveAccount.suggestedName(
      folder?.name ?? provider.rawValue, accounts: hub.accounts)
    let item = DriveAccount(
      name: custom.isEmpty ? label : custom, provider: provider, source: folder)
    work = Task {
      defer {
        work = nil
        cancelling = false
        password = ""
      }
      do {
        try await hub.add(
          item, endpoint: endpoint, user: user, password: password, nextcloudBrowser: !manual)
        dismiss()
      } catch {
        if !Task.isCancelled { self.error = error.localizedDescription }
      }
    }
  }

  private func select(_ provider: DriveProvider?) {
    endpoint = ""
    user = ""
    password = ""
    manual = false
    error = nil
    customizeName = false
    server = provider
  }

  private var choices: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(
        "Floppy needs full Google Drive access to show your existing folders in Finder and sync files you open, create, edit, move or delete."
      )
      .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      Grid(horizontalSpacing: 14, verticalSpacing: 12) {
        GridRow {
          BrowserSignInButton(service: .google) { connect(.google) }
            .accessibilityHint("Connect Google Drive")
          BrowserSignInButton(service: .microsoft) { connect(.microsoft) }
            .accessibilityHint("Connect OneDrive")
        }
        GridRow {
          BrowserSignInButton(service: .dropbox) { connect(.dropbox) }
          BrowserSignInButton(service: .box) { connect(.box) }
        }
      }.frame(maxWidth: .infinity)
      Text(
        "Microsoft, Dropbox and Box show Floppy for macOS. Box sign-in uses Floppy’s token service. Files sync directly with Box."
      )
      .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      Divider()
      HStack {
        Button("Nextcloud…") { select(.nextcloud) }
        Button("WebDAV…") { select(.webDAV) }
        Spacer()
        Button("Local or Sync Folder…", systemImage: "folder") {
          let sync = fm.homeDirectoryForCurrentUser.child("Library/CloudStorage")
          if let folder = choose("Use Folder", initialDirectory: sync.exists ? sync : nil).first {
            connect(.folder, folder: folder)
          }
        }
      }
    }
  }

  private func credentials(_ provider: DriveProvider) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      if provider == .nextcloud {
        Text(
          "Paste your server address or the address of Files in Nextcloud."
        )
        .fixedSize(horizontal: false, vertical: true)
        TextField("cloud.example.com", text: $endpoint).focused($addressFocused).accessibilityLabel(
          "Nextcloud server")
        Toggle("Use an app password", isOn: $manual)
          .onChange(of: manual) {
            password = ""
            error = nil
          }
      } else {
        Text("Enter your WebDAV folder address and sign-in details.")
        TextField("https://server.example/dav/files/", text: $endpoint).focused($addressFocused)
          .accessibilityLabel(
            "WebDAV address")
      }
      if needsPassword {
        TextField("Username", text: $user)
        SecureField("App password", text: $password)
      } else {
        Text("Sign in and grant access in your browser.").foregroundStyle(.secondary)
      }
    }.task {
      await Task.yield()
      if !Task.isCancelled { addressFocused = true }
    }.onChange(of: endpoint) {
      password = ""
      error = nil
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text(server.map { "Connect to " + $0.rawValue } ?? "Add an account").font(.title2.bold())
      if work != nil {
        HStack(spacing: 12) {
          ProgressView().controlSize(.small)
          Text(cancelling ? "Cancelling…" : hub.busy ?? "Connecting…").fixedSize(
            horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 12)
      } else {
        if let server { credentials(server) } else { choices }
        DisclosureGroup(isExpanded: $customizeName) {
          if customizeName {
            TextField("Finder folder name (optional)", text: $name)
              .onChange(of: name) { error = nil }
              .padding(.top, 4)
          }
        } label: {
          Text(name.isEmpty ? "Customize Finder folder name" : "Finder folder · " + name)
            .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
        }
        .help("Floppy uses the provider or folder name and numbers extra accounts automatically.")
        Divider()
        Text(
          "Connecting mounts the drive in Finder. Apps running as you can access mounted files. Edits and deletions sync to the cloud. Cached files stay on this Mac."
        )
        .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
        if let error {
          Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
        }
      }
      HStack {
        if server != nil && work == nil { Button("Back") { select(nil) } }
        if server == nil { FloppyPrivacyLink() }
        Spacer()
        Button("Cancel") {
          if let work {
            cancelling = true
            work.cancel()
          } else {
            dismiss()
          }
        }.keyboardShortcut(.cancelAction).disabled(cancelling || hub.finishingSignIn)
        if work != nil, let url = hub.signInURL, !cancelling {
          Button("Reopen Browser") { NSWorkspace.shared.open(url) }
        } else if let server, work == nil {
          Button(needsPassword ? "Connect" : "Sign in with Nextcloud") { connect(server) }
            .keyboardShortcut(.defaultAction)
            .disabled(endpoint.isEmpty || (needsPassword && (user.isEmpty || password.isEmpty)))
        }
      }
    }.padding(22).frame(width: 480).interactiveDismissDisabled(work != nil)
      .onDisappear { work?.cancel() }
  }
}

private extension DriveProvider {
  var symbol: String {
    switch self {
    case .folder: "folder.fill"
    case .webDAV, .nextcloud: "server.rack"
    case .box: "shippingbox.fill"
    default: "cloud.fill"
    }
  }

  var tint: Color {
    switch self {
    case .google: Page.cloudDrive.scenery.palette.accent
    case .folder: FloppyStyle.jade
    case .microsoft, .nextcloud: Page.shared.scenery.palette.accent
    case .webDAV: FloppyStyle.slate
    case .dropbox, .box: Scenery.prism.palette.accent
    }
  }
}

private struct RenameVolume: View {
  @ObservedObject var hub: CloudHub
  @Local var name: String
  @Environment(\.dismiss) private var dismiss

  private var candidate: FinderVolume? { try? FinderVolume(name) }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Label("Rename Cloud Drive", systemImage: "externaldrive.badge.icloud").font(.title2.bold())
      TextField("Finder volume name", text: $name)
        .textFieldStyle(.roundedBorder).controlSize(.large)
      if candidate == nil {
        Text("Include a letter or number. Spaces, hyphens and underscores are allowed. Limit the name to 64 bytes.")
          .foregroundStyle(FloppyStyle.amber)
      } else {
        Text("This changes the name in Finder. Account folders, cloud files and existing shortcuts stay in place.")
          .foregroundStyle(.secondary)
      }
      if hub.connected {
        Text("Close open files first. Floppy will eject and reconnect the drive. Pending uploads prevent ejection.")
          .foregroundStyle(.secondary)
      }
      HStack {
        Button("Use Default") { name = FinderVolume.standard.name }
        Spacer()
        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
        Button(hub.connected ? "Rename & Remount" : "Rename") {
          guard let candidate else { return }
          hub.rename(candidate)
          dismiss()
        }.keyboardShortcut(.defaultAction)
          .disabled(candidate == nil || candidate == hub.volume || hub.busy != nil || hub.indexing)
      }
    }.padding(22).frame(width: 440)
  }
}

struct FolderSpeedPanel: View {
  @ObservedObject var hub: CloudHub
  let account: DriveAccount
  @Environment(\.dismiss) private var dismiss
  @Local var sample: DriveSpeed?
  @Local private var running = false
  @Local private var error: String?
  @Local private var run = 0

  private func duration(_ time: Double) -> String {
    time < 0.1 ? "<0.1 ms" : String(format: "%.1f ms", time)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      PanelHeading(title: "Folder speed", detail: account.name + " · Current Finder mount",
                   icon: "speedometer", color: Page.cloudDrive.scenery.palette.accent)
      if let sample {
        VStack(alignment: .leading, spacing: 12) {
          if sample.nested.isEmpty {
            Text("No nested folders found in this sample.").font(.headline)
          } else {
            HStack {
              Text("\(sample.nested.filter { $0 < 100 }.count) of \(sample.nested.count) under 100 ms")
                .font(.title3.bold()).foregroundStyle(FloppyStyle.link)
              Spacer()
              Text("Nested folders").foregroundStyle(FloppyStyle.muted)
            }
          }
          Divider()
          let scale = max(1, sample.root, DriveSpeed.median(sample.branches) ?? 0,
                          DriveSpeed.median(sample.nested) ?? 0, DriveSpeed.median(sample.repeats) ?? 0)
          timing("Account root", [sample.root], scale, FloppyStyle.slate)
          timing("Top level", sample.branches, scale, CleanupGroup.large.color)
          timing("Nested", sample.nested, scale, CleanupGroup.copies.color)
          timing("Reopened", sample.repeats, scale, FloppyStyle.jade)
          if let slowest = sample.nested.max() {
            Text("Median listing times · Slowest nested folder \(duration(slowest))")
              .font(.callout).foregroundStyle(FloppyStyle.muted)
          }
        }.padding(16).card()
      } else if running {
        ProgressView("Reading folder names…").frame(maxWidth: .infinity, minHeight: 100)
      } else {
        Text("Check up to four top-level folders and two nested folders in each. Floppy reads names and attributes only. No files are opened or changed.")
          .fixedSize(horizontal: false, vertical: true)
      }
      Text("Previously loaded folders may be faster. Timings exclude Finder drawing, thumbnails and downloads.")
        .font(.callout).foregroundStyle(FloppyStyle.muted).fixedSize(horizontal: false, vertical: true)
      if let error { Label(error, systemImage: "exclamationmark.circle").foregroundStyle(FloppyStyle.amber) }
      HStack {
        Spacer()
        Button(running ? "Stop" : "Done") { dismiss() }.keyboardShortcut(.cancelAction)
        if !running {
          Button(sample == nil ? "Run Check" : "Check Again", systemImage: "speedometer") { run += 1 }
            .buttonStyle(WorkspaceAction()).disabled(!hub.connected || hub.busy != nil || hub.offline)
        }
      }
    }.padding(22).frame(width: 490)
      .task(id: run) {
        guard run > 0 else { return }
        error = nil
        sample = nil
        running = true
        let disk = hub.disk, target = account
        let task = Task.detached(priority: .userInitiated) { try DriveSpeed.measure(disk, account: target) }
        do {
          let result = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
          guard !Task.isCancelled else { return }
          sample = result
        } catch {
          guard !Task.isCancelled else { return }
          self.error = "Couldn’t finish reading folders. Check your connection and try again."
        }
        running = false
      }
  }

  private func timing(_ title: String, _ times: [Double], _ scale: Double, _ color: Color) -> some View {
    let median = DriveSpeed.median(times)
    return HStack {
      Text(title).frame(width: 100, alignment: .leading)
      GeometryReader { size in
        Capsule().fill(color.opacity(0.11))
        if let median {
          Capsule().fill(color).frame(width: max(3, size.size.width * median / scale))
        }
      }.frame(height: 8).accessibilityHidden(true)
      Text(median.map(duration) ?? "—").monospacedDigit().frame(width: 92, alignment: .trailing)
    }.accessibilityElement(children: .combine)
  }
}
