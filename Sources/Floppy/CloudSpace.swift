import Core
import SwiftUI

/// Metadata stays in this sheet. No Spotlight indexing or content reads on open.
struct CloudSpace: View {
  @ObservedObject var hub: CloudHub
  @EnvironmentObject private var model: Model
  @Environment(\.dismiss) private var dismiss
  @Local var accountID: UUID?
  @Local var files = [DriveFile]()
  @Local var clean = [DriveCache.Download]()
  @Local var selected: String?
  @Local private var checked: Date?
  @Local private var status: String?
  @Local private var query = ""
  @Local private var operation: DriveRead?
  @Local private var revision = 0
  @Local private var filter = 0
  var fixture = false

  #if LAYOUT_CHECKS
    static func sample(hub: CloudHub, files: [DriveFile], downloads: [DriveCache.Download]) -> Self {
      var view = Self(hub: hub)
      view.fixture = true
      view._accountID = Local(initialValue: files.first?.account)
      view._files = Local(initialValue: files)
      view._selected = Local(initialValue: files.first?.id)
      view._clean = Local(initialValue: downloads)
      view._checked = Local(initialValue: Date())
      return view
    }
  #endif

  private var accounts: [DriveAccount] { hub.accounts.filter { $0.provider != .folder } }
  private var account: DriveAccount? { accounts.first { $0.id == accountID } }
  private var busy: Bool { operation != nil || hub.busy != nil || model.busy != nil || hub.indexing }
  private var pins: [DriveOfflineCopy] { hub.offlineCopies.filter { $0.account == accountID } }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text("Cloud space").font(.title2.weight(.semibold))
        if busy { ProgressView().controlSize(.small) }
        Spacer()
        if let account {
          Picker("Account", selection: Binding(get: { account.id }, set: { key in
            accountID = key
            files = []; checked = nil; query = ""; selected = nil; status = nil
          })) {
            ForEach(accounts) { Text($0.name + " · " + $0.provider.rawValue).tag($0.id) }
          }.frame(width: 283).disabled(busy)
        }
        Button("Check files", systemImage: "arrow.clockwise") { loadOnline() }
          .disabled(busy || !hub.online || account == nil)
      }
      if let account {
        let groups = Dictionary(grouping: files, by: \.size)
        let cached = Dictionary(grouping: clean, by: \.id)
        HStack {
          Picker("Show", selection: $filter) {
            Text("Online files").tag(0)
            Text("Local downloads").tag(1)
            Text("Same size").tag(2)
          }.labelsHidden().pickerStyle(.segmented).fixedSize()
          TextField("Find a file", text: $query).textFieldStyle(.roundedBorder)
        }
        HStack(alignment: .top, spacing: 14) {
          ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
              if filter == 1 {
                localRows(account)
              } else {
                Text(checked.map { "\(files.count) listed · " + $0.formatted() }
                  ?? "Check files to list names and sizes. File contents stay online.").roomDetail()
                ForEach(files.filter { file in
                  matches(file.relative) && (filter != 2 || (groups[file.size]?.count ?? 0) > 1)
                }) { file in
                  let entry = cached[account.name + "/" + file.relative]?.first
                  Button {
                    selected = file.id
                    status = nil
                  } label: {
                    HStack(spacing: 10) {
                      Image(systemName: "doc").foregroundStyle(FloppyStyle.link)
                      VStack(alignment: .leading, spacing: 3) {
                        Text(file.name).font(.headline).lineLimit(1).truncationMode(.middle)
                        if let slash = file.relative.lastIndex(of: "/") {
                          Text(String(file.relative[..<slash])).font(.caption).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                        }
                        Text(availability(file, entry: entry)).font(.caption).foregroundStyle(.secondary)
                      }
                      Spacer()
                      Text(bytes(file.size)).monospacedDigit()
                    }.padding(9).contentShape(Rectangle())
                  }.buttonStyle(RowButton(radius: 10, selected: selected == file.id))
                    .help(file.relative).disabled(busy)
                }
              }
            }.padding(.trailing, 6)
          }.scrollWhenNeeded()
          Divider()
          ScrollView {
            VStack(alignment: .leading, spacing: 10) {
              Text(account.name).font(.headline)
              Text(account.provider.rawValue + " · " + account.id.uuidString.prefix(8)).roomDetail().help(account.id.uuidString)
              if let space = hub.activity?.space[account.remote], let free = space.free, free >= 0, space.stale != true,
                 let measured = space.measured, abs(measured.timeIntervalSinceNow) <= 330 {
                Text(bytes(free) + " available online").font(.callout)
              }
              let offline = Int64(hub.offlineBudget) << 30
              let remaining = hub.downloads.reduce(max(0, offline - hub.offlineBytes)) { max(0, $0 - $1.source.Size) }
              Text(bytes(remaining) + " left in the Mac offline budget, after pins and partial downloads.").roomDetail()
              Divider()
              if filter != 1, let file = files.first(where: { $0.id == selected && matches($0.relative) }),
                 filter == 0 || (groups[file.size]?.count ?? 0) > 1 {
                inspector(file, account: account, candidates: groups[file.size] ?? [], remaining: remaining)
              } else {
                Text("Remove download releases local cache only. Online removal has a separate review and affects connected devices.").roomDetail()
                Text("For iCloud and sync folders, use the provider’s controls in Finder.").roomDetail()
              }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 6)
          }.scrollWhenNeeded().frame(width: 270)
        }
      } else {
        Spacer()
        Text("Connect a cloud account to compare online files and downloads.").font(.headline)
        Text("Use Finder for iCloud and local sync folders.").foregroundStyle(.secondary)
        Spacer()
      }
      Divider()
      HStack {
        if let operation {
          Button("Stop") { operation.cancel() }
        } else {
          Button("Cloud Drive…") { dismiss(); model.route = .page(.cloudDrive) }
        }
        Spacer()
        Text(status ?? hub.error ?? hub.busy ?? "Online changes can affect all your devices.")
          .font(.callout).lineLimit(2).foregroundStyle(.secondary)
        Button("Done") { operation?.cancel(); dismiss() }.keyboardShortcut(.cancelAction)
      }
    }.padding(20).frame(width: 728, height: 476)
      .task(id: revision) {
        guard !fixture else { return }
        if account == nil { accountID = accounts.first?.id }
        let disk = hub.disk
        do { clean = try await Task.detached(priority: .utility) { try disk.cleanDownloads() }.value }
        catch { clean = []; status = "Download inventory unavailable. Check Cloud Drive." }
      }
      .onChange(of: hub.busy) { old, new in
        if old != nil && new == nil {
          revision += 1
          if old == "Checking online removal…" { files = []; checked = nil; selected = nil; status = hub.error ?? model.notice }
        }
      }
      .onDisappear { operation?.cancel() }
  }

  private func matches(_ path: String) -> Bool { query.isEmpty || path.localizedCaseInsensitiveContains(query) }

  private func availability(_ file: DriveFile, entry: DriveCache.Download?) -> String {
    let path = (account?.name ?? "") + "/" + file.relative
    if hub.cache?.conflicts.contains(where: { $0.original == path || $0.copy == path }) == true { return "Conflict · keep both" }
    if hub.cache?.unsent.contains(where: { $0.id == path }) == true { return "Local edit pending" }
    if pins.contains(where: { $0.path == file.relative }) { return "Offline snapshot" }
    if hub.downloads.contains(where: { $0.account == file.account && $0.relative == file.relative }) { return "Partial download" }
    if let entry { return entry.complete ? "Cached · unpinned" : "Partly cached" }
    return "Online · no verified pin"
  }

  @ViewBuilder private func localRows(_ account: DriveAccount) -> some View {
    let cached = clean.filter { $0.id.hasPrefix(account.name + "/") && matches($0.id) }
    Text("Clean cache · \(cached.count)").font(.headline)
    ForEach(cached) { entry in
      HStack {
        VStack(alignment: .leading) {
          Text(entry.id).lineLimit(1).truncationMode(.middle)
          Text(bytes(entry.allocated) + (entry.complete ? " · cached" : " · partial cache")).roomDetail()
        }
        Spacer()
        Button("Remove download…") {
          if confirm("Remove this download from this Mac?", entry.id + "\nOnline files stay in place. Reopening needs a connection.",
                     "Remove Download", destructive: true) { hub.release([entry], model: model) }
        }.disabled(busy || !hub.connected || hub.pending > 0)
      }
    }
    Divider()
    Text("Offline snapshots · \(pins.count)").font(.headline)
    ForEach(pins.filter { matches($0.path) }) { copy in
      HStack {
        Text(copy.path).lineLimit(1).truncationMode(.middle)
        Spacer()
        Button("Open") { hub.openOffline(copy) }
        Button("Unpin…") { hub.removeOffline(copy) }.disabled(busy)
      }
    }
    ForEach(hub.downloads.filter { $0.account == account.id && matches($0.relative) }) { item in
      HStack {
        Text(item.filename + " · partial").lineLimit(1)
        Spacer()
        Button("Resume") { hub.resumeDownload(item) }.disabled(busy || !hub.connected || !hub.online)
      }
    }
  }

  @ViewBuilder private func inspector(_ file: DriveFile, account: DriveAccount, candidates: [DriveFile], remaining: Int64) -> some View {
    Text(file.relative).font(.callout.weight(.medium)).textSelection(.enabled)
    let canPin = remaining >= file.size && hub.disk.root.free - (1 << 30) >= file.size
    if let pin = pins.first(where: { $0.path == file.relative }) {
      Button("Open snapshot") { hub.openOffline(pin) }
    } else {
      Button("Keep offline…") {
        guard confirm("Download a verified snapshot?", "\(file.relative)\nUses \(bytes(file.size)) on this Mac. Leave 1 GiB free. Later online edits stay separate.",
                      "Keep Offline") else { return }
        hub.keepOffline(file, in: account)
      }.disabled(busy || !hub.connected || !hub.online || !canPin)
      if !canPin { Text("Insufficient offline budget or disk headroom.").roomDetail() }
    }
    Button("Show in Finder") {
      reveal(hub.disk.mount.appendingPathComponent(account.name + "/" + file.relative, isDirectory: false))
    }.disabled(!hub.connected)
    Divider()
    if file.relative.lowercased().hasPrefix("floppy archive/") {
      Text("Protected archive. Use Activity to restore a verified copy.").roomDetail()
    } else if candidates.count > 1 {
      Text("Compare the contents with a keeper before reviewing online removal.").roomDetail()
      Menu("Compare with…") {
        ForEach(candidates.filter { $0.id != file.id }) { other in
          Button(other.relative) { review(file, account: account, keeper: other) }
        }
      }.disabled(busy || !hub.online || !hub.connected || hub.pending > 0)
    } else {
      Button("Review online removal…") { review(file, account: account, keeper: nil) }
        .disabled(busy || !hub.online || hub.pending > 0)
    }
    Text("Shared files may belong to someone else. Removing them may free no quota.").roomDetail()
  }

  private func loadOnline() {
    guard let account, !busy else { return }
    let disk = hub.disk, task = DriveRead()
    operation = task
    status = "Checking names and sizes…"
    files = []; selected = nil; checked = nil
    Task {
      defer { operation = nil }
      do {
        let values = try await Task.detached(priority: .utility) {
          let entries = try disk.listing(account, operation: task)
          var seen = Set<String>()
          return try entries.compactMap { entry -> DriveFile? in
            guard DriveFile.allowed(entry.Path), entry.Size >= 0 else { return nil }
            try check(seen.insert(entry.Path).inserted, "Ambiguous names. Review this account at the provider.")
            return DriveFile(account: account.id, relative: entry.Path, size: entry.Size)
          }.sorted { $0.size == $1.size ? $0.relative < $1.relative : $0.size > $1.size }
        }.value
        try task.checkCancellation()
        guard self.account == account else { return }
        files = values
        checked = Date()
        status = nil
      } catch { status = error is CancellationError ? "Stopped" : error.localizedDescription }
    }
  }

  private func review(_ file: DriveFile, account: DriveAccount, keeper: DriveFile?) {
    guard !busy else { return }
    if let keeper, !confirm("Check both online files?", "\(file.relative)\n\(keeper.relative)\nRead about \(bytes(RoomEstimate.add(file.size, keeper.size))) over the network. Neither file changes.", "Compare") { return }
    let disk = hub.disk, task = DriveRead()
    operation = task
    status = "Checking version and ownership…"
    Task {
      defer { operation = nil }
      do {
        let (info, proof) = try await Task.detached(priority: .utility) {
          let reviewed = try disk.reviewRemoval(file, account: account, operation: task)
          let proof = try keeper.map {
            try disk.verifyKeeper($0, for: file, account: account, approval: reviewed, operation: task)
          }
          return (reviewed, proof)
        }.value
        try task.checkCancellation()
        guard self.account == account, selected == file.id, hub.pending == 0, hub.busy == nil else { return }
        guard ["trash", "delete"].contains(info.Action) else {
          status = info.Ownership + ". Check ownership and version at the provider."
          return
        }
        let destructive = info.Action == "delete"
        let label = destructive ? "Delete Permanently" : "Move to Provider Trash"
        let detail = account.provider.rawValue + " · " + account.name + "\n" + account.id.uuidString + "\n" + file.relative + " · " + bytes(file.size)
          + "\n" + info.Ownership + "\n"
          + (keeper.map { "Identical contents verified. Keep " + $0.relative + ".\n" } ?? "")
          + "This ejects Cloud Drive. The change syncs to other devices and may remove access for collaborators. Quota may not return immediately. "
          + (destructive ? "Assume this cannot be undone. Server retention may vary." : "Use the provider’s Trash for recovery before it expires.")
        status = nil
        guard confirm(label + "?", detail, label, destructive: true) else { return }
        if destructive && !confirm("Confirm permanent online deletion", file.relative + "\nThis will not use Mac Trash. Other devices may lose the file.",
                                   "Delete Permanently", destructive: true) { return }
        hub.removeReviewed(file, from: account, approval: info, keeper: proof, model: model)
      } catch { status = error is CancellationError ? "Stopped" : error.localizedDescription }
    }
  }
}
