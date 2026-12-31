import Core
import SwiftUI

struct RoomEntryPoint: View {
  @EnvironmentObject private var m: Model
  @ObservedObject private var hub = CloudHub.shared
  var banner = false
  @Local private var showPlan = false
  @Local private var showCloud = false

  var body: some View {
    Group {
      if banner {
        VStack(spacing: 5) {
          Button("Make room…") { showPlan = true }
            .buttonStyle(WorkspaceAction(primary: true)).disabled(m.busy != nil || m.folderLoading)
          Button("Cloud space") { showCloud = true }
            .buttonStyle(.plain).font(.callout.weight(.medium)).foregroundStyle(.white)
            .padding(.horizontal, 8).padding(.vertical, 4).background(.black.opacity(0.62), in: Capsule())
        }.fixedSize()
      } else {
        card
      }
    }
    .sheet(isPresented: $showPlan) { RoomPlanner(hub: hub).sheetStyle() }
    .sheet(isPresented: $showCloud) { CloudSpace(hub: hub).sheetStyle() }
  }

  private var card: some View {
    HStack(spacing: 12) {
      Tile(icon: "internaldrive", color: FloppyStyle.jade, size: 34)
      VStack(alignment: .leading, spacing: 2) {
        Text(m.ideas.candidateDisk?.name ?? "This Mac").font(.headline).lineLimit(1)
        Text(m.ideas.candidateDisk.map { bytes($0.free) + " free" }
          ?? (m.capacity > 0 ? bytes(m.free) + " free" : "Set a free space target"))
          .font(.callout).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
      }
      Spacer(minLength: 0)
      Button("Cloud space") { showCloud = true }.buttonStyle(.link)
      Button("Make room…") { showPlan = true }.buttonStyle(WorkspaceAction(primary: true))
        .disabled(m.busy != nil || m.folderLoading)
    }.padding(12).card(14)
  }
}

struct RoomPlanner: View {
  @EnvironmentObject private var m: Model
  @Environment(\.dismiss) private var dismiss
  @ObservedObject var hub: CloudHub
  @Local var inventory = RoomInventory()
  @Local var selected = Set<URL>()
  @Local var downloads = Set<String>()
  @Local var expanded = Set<URL>()
  @Local var destination: UUID?
  @Local var volume = ""
  @Local var target = ""
  @Local var move = false
  @Local private var reopen = true
  @Local private var focused: URL?
  @Local private var includeExcluded = false
  @Local private var showPolicy = false
  @Local private var revision = 0
  @Local private var loading = false
  @Local private var message: String?
  @Local private var mbps = ""
  var fixture = false

  #if LAYOUT_CHECKS
    static func sample(hub: CloudHub, inventory: RoomInventory, disk: RoomVolume, destination: UUID) -> Self {
      var view = Self(hub: hub)
      let (downloads, selected) = inventory.suggested(for: disk)
      view.fixture = true
      view._inventory = Local(initialValue: inventory)
      view._downloads = Local(initialValue: downloads)
      view._selected = Local(initialValue: selected)
      view._expanded = Local(initialValue: Set(inventory.groups.map(\.id)))
      view._volume = Local(initialValue: disk.id)
      view._target = Local(initialValue: "30")
      view._destination = Local(initialValue: destination)
      view._move = Local(initialValue: true)
      return view
    }
  #endif


  private var disk: RoomVolume? { inventory.volumes.first { $0.id == volume } }
  private var files: [Item] {
    guard disk?.device == inventory.scanDevice else { return [] }
    return inventory.eligible.filter { selected.contains($0.id) }.map(\.file)
  }
  private var choices: [RoomChoice] { hub.choices(files, model: m, scope: inventory.scope, move: move) }
  private var choice: RoomChoice? { choices.first { $0.id == destination } }
  private var local: [DriveCache.Download] {
    inventory.downloads.filter { $0.stamp.device == disk?.device && downloads.contains($0.id) }
  }
  private var blocked: Bool { loading || m.busy != nil || m.folderLoading || m.comparingLocal || hub.busy != nil }
  private var targetBytes: Int64? {
    guard let number = Double(target.replacingOccurrences(of: ",", with: ".")), number.isFinite,
          number > 0, number < Double(Int64.max) / 1e9 else { return nil }
    return Int64((number * 1e9).rounded())
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text("Make room").font(.title2.weight(.semibold))
        if loading || hub.refreshing || hub.busy != nil { ProgressView().controlSize(.small) }
        Spacer()
        Button("Check again", systemImage: "arrow.clockwise") {
          hub.refreshDrive()
          revision += 1
        }.disabled(blocked || hub.refreshing)
        Button("Account policy…") { showPolicy = true }.disabled(blocked)
      }
      if let disk {
        volumeLine(disk)
        let options = choices
        let possible = options.contains { $0.allowed && (destination == nil || $0.id == destination) }
        let estimate = inventory.estimate(disk, local: downloads, sources: selected, move: move && possible)
        estimateBar(estimate)
        HStack(alignment: .top, spacing: 14) {
          sources(disk).frame(maxWidth: .infinity)
          Divider()
          destinations(estimate, options: options).frame(width: 286)
        }
        Divider()
        footer(disk, estimate: estimate)
      } else {
        Spacer()
        Text(loading ? "Checking writable volumes…" : "No writable local disk is available.")
        Spacer()
        Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
      }
    }.padding(18).frame(width: 730, height: 506)
      .task(id: revision) { if !fixture { await refresh() } }
      .onChange(of: hub.busy) { previous, current in
        if previous != nil && current == nil { revision += 1 }
      }
      .onChange(of: m.scanRevision) { revision += 1 }
      .onChange(of: m.duplicates) { revision += 1 }
      .onChange(of: m.roomPolicy.ignored) { revision += 1 }
      .sheet(isPresented: $showPolicy) {
        RoomPolicyPanel(hub: hub, root: inventory.root, scope: inventory.scope).sheetStyle()
      }
  }

  private func volumeLine(_ disk: RoomVolume) -> some View {
    HStack(spacing: 10) {
      Picker("Disk", selection: Binding(get: { volume }, set: { id in
        m.changeRoomPolicy { $0.preferredVolume = id }
        selectVolume(id)
      })) {
        ForEach(inventory.volumes) { item in
          Text(item.space.name + " · " + bytes(item.space.free) + " free").tag(item.id)
        }
      }.labelsHidden().frame(width: 213).disabled(blocked)
      Text(disk.apfs ? "Shared APFS space" : "One volume").font(.caption).foregroundStyle(.secondary)
        .help("Sibling volumes may use the same storage. Their free bytes are never added together.")
      Spacer()
      TextField("GB", text: $target).textFieldStyle(.roundedBorder).frame(width: 64)
        .multilineTextAlignment(.trailing).accessibilityLabel("Target free space in GB")
        .onSubmit { applyTarget(disk) }
      Text("GB free")
      Button("Plan") { applyTarget(disk) }.disabled(blocked)
    }
  }

  private func estimateBar(_ estimate: RoomEstimate) -> some View {
    HStack(spacing: 10) {
      metric("Free now", estimate.free)
      metric("After downloads", estimate.afterDownloads)
      metric("Pending in Trash", estimate.pending)
      metric("After Trash release", estimate.afterTrash)
      if estimate.shortfall > 0 {
        metric("Still needed", estimate.shortfall, color: FloppyStyle.amber)
      } else {
        metric("Target", estimate.target, color: FloppyStyle.jade)
      }
    }.padding(10).card(12)
      .help("Estimates use private allocations. Copies alone free nothing. Floppy never empties Trash automatically.")
  }

  private func metric(_ title: String, _ value: Int64, color: Color = FloppyStyle.ink) -> some View {
    VStack(alignment: .leading, spacing: 3) {
      Text(title).font(.caption).foregroundStyle(.secondary)
      Text(value == 0 ? "0 GB" : bytes(value)).font(.title3.weight(.semibold)).foregroundStyle(color).monospacedDigit().lineLimit(1)
    }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
  }

  private func sources(_ disk: RoomVolume) -> some View {
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 9) {
        let clean = inventory.downloads.filter { $0.stamp.device == disk.device }
        if !clean.isEmpty {
          Label("Remove downloads", systemImage: "arrow.down.circle").font(.headline)
          Text("Clean local cache only. Online files and offline pins stay in place.").roomDetail()
          ForEach(clean) { entry in
            Toggle(isOn: contains($downloads, entry.id)) {
              HStack {
                Text(entry.id).lineLimit(1).truncationMode(.middle).help(entry.id)
                Spacer()
                Text(bytes(entry.allocated)).monospacedDigit()
              }
            }.toggleStyle(.checkbox)
          }
          Divider()
        }
        if let issue = inventory.cacheError { Text(issue).roomDetail() }
        HStack {
          Label("Projects & folders", systemImage: "folder").font(.headline)
          Spacer()
          Button("Change folder…") { chooseFolder(disk) }.buttonStyle(.link)
        }
        if let root = inventory.root, disk.device == inventory.scanDevice {
          Text(root.path).font(.callout).lineLimit(1).truncationMode(.middle).help(root.path)
          let delta = m.scanChange.map { " · " + ScanHistory.Comparison.signed($0.delta) + " since last scan" } ?? ""
          Text("\(inventory.scanned) scanned · \(inventory.skipped) skipped · \(m.storageExclusions.count) exclusions" + delta).roomDetail()
          if inventory.eligible.isEmpty {
            Text("No eligible exports. Look for local media or archives of 100 MB or more, unchanged for 90 days.").roomDetail()
          }
          Toggle("Show excluded files and reasons", isOn: $includeExcluded).toggleStyle(.checkbox)
            .font(.callout)
          ForEach(inventory.groups.filter { includeExcluded || !$0.eligible.isEmpty }) { group in
            groupRows(group)
          }
        } else {
          Text("Choose a folder on this disk to look for finished work.").roomDetail()
        }
      }.padding(.trailing, 6)
    }.scrollBounceBehavior(.basedOnSize)
  }

  private func groupRows(_ group: RoomInventory.Group) -> some View {
    let ids = Set(group.eligible.map(\.id))
    return VStack(alignment: .leading, spacing: 7) {
      Divider()
      HStack {
        Toggle("Select \(group.id.name)", isOn: Binding(get: { !ids.isEmpty && ids.isSubset(of: selected) },
          set: { if $0 { selected.formUnion(ids) } else { selected.subtract(ids) } }))
          .toggleStyle(.checkbox).labelsHidden().disabled(ids.isEmpty)
        Button {
          if !expanded.insert(group.id).inserted { expanded.remove(group.id) }
        } label: {
          HStack {
            Image(systemName: expanded.contains(group.id) ? "chevron.down" : "chevron.right").font(.caption)
            Text(group.id.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
            Spacer()
            Text("\(selected.intersection(ids).count)/\(ids.count) · \(bytes(group.size))").font(.callout)
          }.contentShape(Rectangle())
        }.buttonStyle(.plain).help(group.id.path)
      }
      if expanded.contains(group.id) {
        ForEach(group.entries.filter { includeExcluded || $0.reason == nil }) { entry in
          fileRow(entry).padding(.leading, 14)
        }
      }
    }
  }

  private func fileRow(_ entry: RoomInventory.Entry) -> some View {
    let file = entry.file
    return VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 7) {
        Toggle("Select \(file.name)", isOn: contains($selected, file.url)).toggleStyle(.checkbox)
          .labelsHidden().disabled(entry.reason != nil)
        Button {
          focused = focused == file.url ? nil : file.url
        } label: {
          Text(file.name).lineLimit(1).truncationMode(.middle)
        }.buttonStyle(.link).help(file.url.path)
        Spacer()
        Text(bytes(file.size)).monospacedDigit().font(.callout)
        Menu {
          Button("Show in Finder") { reveal(file.url) }
          if entry.reason == nil {
            Button("Quick Look") { Preview.shared.show(file.url) }
            Button("Keep here") { selected.remove(file.url) }
            Button("Never suggest") {
              selected.remove(file.url)
              m.changeRoomPolicy { $0.ignored.insert(RoomPolicy.token(file.url)) }
            }
          } else if entry.reason == "Never suggest" {
            Button("Suggest again") { m.changeRoomPolicy { $0.ignored.remove(RoomPolicy.token(file.url)) } }
          }
        } label: { Image(systemName: "ellipsis.circle") }.menuStyle(.borderlessButton).fixedSize()
          .accessibilityLabel("Options for " + file.name)
      }
      Text(entry.reason ?? ((file.used == nil ? "Last use unknown" : "Last used " + file.date.formatted(date: .abbreviated, time: .omitted))
                            + " · up to " + bytes(entry.bytes) + " on disk")).roomDetail()
      if focused == entry.id {
        Text(entry.id.path).font(.caption).textSelection(.enabled)
        if entry.reason == nil { CapturePreview(file: file) }
      }
    }.padding(.vertical, 2)
  }

  private func contains<T: Hashable>(_ set: Binding<Set<T>>, _ item: T) -> Binding<Bool> {
    Binding(get: { set.wrappedValue.contains(item) }, set: { value in
      if value { set.wrappedValue.insert(item) } else { set.wrappedValue.remove(item) }
    })
  }

  private func destinations(_ estimate: RoomEstimate, options: [RoomChoice]) -> some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 10) {
        HStack {
          Text("Change drive").font(.headline)
          Spacer()
          Button("Manage…") { dismiss(); m.route = .page(.cloudDrive) }.buttonStyle(.link)
        }
        if files.isEmpty {
          Text("Select local files to compare accounts.").roomDetail()
        } else {
          if options.isEmpty { Text("Connect a cloud account or use an external disk.").roomDetail() }
          ForEach(options) { option in
            if option.allowed {
              Button { destination = option.id } label: { accountRow(option, best: options.first) }
                .buttonStyle(RowButton(radius: 10, selected: destination == option.id)).card(10)
                .accessibilityElement(children: .combine).accessibilityValue(destination == option.id ? "Selected" : "")
                .help(option.account.provider.rawValue + " · " + option.account.id.uuidString)
            } else {
              accountRow(option, best: options.first).card(10)
            }
          }
          Button("Copy to an external disk…", systemImage: "externaldrive") { copyToDisk() }
            .buttonStyle(.link).disabled(blocked)
          Divider()
          transferDetails(estimate)
        }
      }.padding(.trailing, 6)
    }
  }

  private func accountRow(_ option: RoomChoice, best: RoomChoice?) -> some View {
    let chosen = destination == option.id
    let checked = option.measured.map { $0.formatted(date: .omitted, time: .standard) } ?? "unknown"
    return HStack(alignment: .top, spacing: 8) {
      Image(systemName: option.allowed ? (chosen ? "checkmark.circle.fill" : "circle") : "minus.circle")
        .foregroundStyle(chosen && option.allowed ? FloppyStyle.jade : FloppyStyle.muted)
      VStack(alignment: .leading, spacing: 3) {
        Text(option.account.name + " · " + option.account.provider.rawValue).font(.callout.weight(.semibold))
        Text(option.reasons).font(.caption).foregroundStyle(option.allowed ? FloppyStyle.muted : FloppyStyle.ink)
          .fixedSize(horizontal: false, vertical: true)
        if let free = option.fit.free {
          if option.queued > 0 {
            Text(bytes(free) + " free · " + bytes(option.queued) + " queued").roomDetail()
          }
          Text(bytes(option.available ?? 0) + " available · " + checked).roomDetail()
        }
        if option.allowed, let best, best.id != option.id { Text(option.behind(best)).roomDetail() }
      }
      Spacer(minLength: 0)
    }.padding(8).contentShape(Rectangle())
  }

  private func transferDetails(_ estimate: RoomEstimate) -> some View {
    VStack(alignment: .leading, spacing: 7) {
      Text("Upload + full readback").font(.headline)
      Text("About " + bytes(estimate.traffic) + " of traffic · " + bytes(CloudFit.reserve(estimate.upload)) + " held in reserve.").roomDetail()
      HStack {
        TextField("Mbps", text: $mbps).textFieldStyle(.roundedBorder).frame(width: 64)
          .accessibilityLabel("Estimated connection rate in megabits per second")
        if let rate = Double(mbps), rate.isFinite, rate >= 0.01 {
          let minutes = ceil(Double(estimate.traffic) / 7_500_000 / rate)
          Text("≈ \(minutes.formatted()) min at this rate").roomDetail()
        } else if let seconds = choice?.seconds {
          Text("≈ \(ceil(seconds / 60).formatted()) min based on past transfers").roomDetail()
        } else { Text("Enter current Mbps to estimate time.").roomDetail() }
      }
      Text("Verification streams in chunks. Finder may cache up to " + bytes(min(estimate.upload, Int64(hub.limit) << 30))
           + ". A full offline snapshot needs " + bytes(estimate.upload) + " locally.").roomDetail()
      if ConnectionMonitor.shared.expensive { Label("Metered connection", systemImage: "wifi.exclamationmark") }
    }
  }

  private func footer(_ disk: RoomVolume, estimate: RoomEstimate) -> some View {
    VStack(alignment: .leading, spacing: 7) {
      if let issue = message ?? hub.error { Text(issue).foregroundStyle(FloppyStyle.amber).font(.callout).lineLimit(2) }
      HStack {
        Picker("Action", selection: $move) {
          Text("Copy & Verify").tag(false)
          Text("Move & Keep Shortcut").tag(true)
        }.pickerStyle(.segmented).labelsHidden().fixedSize()
        if move { Toggle("Test reopen first", isOn: $reopen).toggleStyle(.checkbox) }
        Spacer()
        if !selected.isEmpty {
          Text("\(selected.count) " + (selected.count == 1 ? "file" : "files") + " · " + bytes(estimate.traffic) + " traffic")
            .monospacedDigit().font(.callout).lineLimit(1)
        }
      }
      HStack {
        Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
        Button("Keep here") { selected = []; downloads = []; destination = nil; move = false }
        Spacer()
        if !downloads.isEmpty {
          Button("Remove downloads…") { removeLocal() }.disabled(blocked || !hub.connected || hub.pending > 0)
        }
        Button("Review transfer…") { review(disk) }.buttonStyle(WorkspaceAction(primary: true))
          .disabled(blocked || files.isEmpty || choice?.allowed != true || targetBytes != disk.target)
      }
    }
  }

  private func refresh() async {
    loading = true
    let root = m.selectionRoot, scan = m.scan, rules = m.roomPolicy, drive = hub.disk
    let protected = hub.protectedForPlanning(m), pins = m.roomPins, keepers = Set(m.duplicates.keys)
    let chosen = volume, wasEmpty = inventory.volumes.isEmpty
    let work = Task.detached(priority: .utility) {
      var result = RoomInventory()
      result.volumes = RoomVolume.volumes(root, policy: rules)
      if let root, let current = RoomVolume.read(root, policy: rules),
         let scope = try? RoomPolicy.scope(root) {
        result.scanDevice = current.device
        result.scope = scope
        result.root = root
        result.scanned = scan.files.count
        result.skipped = scan.skipped
        result.groups = try RoomInventory.groups(scan.files, device: current.device,
          protected: protected, pins: pins, keepers: keepers, policy: rules)
      }
      do { result.downloads = try drive.cleanDownloads() }
      catch { result.cacheError = "Couldn’t check local downloads. Check Cloud Drive." }
      return result
    }
    do {
      let next = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
      guard !Task.isCancelled else { return }
      let newScope = next.scope != inventory.scope
      inventory = next
      if let disk = next.volumes.first(where: { $0.id == chosen }) ?? next.volumes.first {
        if wasEmpty || newScope || disk.id != volume {
          selectVolume(disk.id)
        } else {
          selected.formIntersection(next.eligible.map(\.id))
          downloads.formIntersection(next.downloads.map(\.id))
        }
      }
      loading = false
    } catch {
      if !Task.isCancelled { message = error.localizedDescription; loading = false }
    }
  }

  private func selectVolume(_ key: String) {
    guard let disk = inventory.volumes.first(where: { $0.id == key }) else { return }
    volume = key
    target = String(Double(disk.target) / 1e9)
    if target.hasSuffix(".0") { target.removeLast(2) }
    (downloads, selected) = inventory.suggested(for: disk)
    if let first = inventory.groups.first { expanded = [first.id] }
    destination = nil
    move = false
    focused = nil
    message = nil
  }

  private func applyTarget(_ disk: RoomVolume) {
    guard let value = targetBytes, value > 0, value <= disk.space.total else {
      message = "Enter a free space target between zero and " + bytes(disk.space.total) + "."
      return
    }
    m.changeRoomPolicy { $0.targets[disk.id] = value; $0.preferredVolume = disk.id }
    guard m.roomPolicy.targets[disk.id] == value else {
      message = "Couldn’t save this target. Reopen the plan and try again."
      return
    }
    if let index = inventory.volumes.firstIndex(where: { $0.id == disk.id }) {
      inventory.volumes[index] = RoomVolume(id: disk.id, device: disk.device, url: disk.url, space: disk.space,
                                           target: value, apfs: disk.apfs)
      selectVolume(disk.id)
    }
  }

  private func chooseFolder(_ disk: RoomVolume) {
    guard let url = choose("Scan Folder", initialDirectory: disk.url).first else { return }
    guard RoomVolume.read(url, policy: m.roomPolicy)?.id == disk.id, !url.inVault,
          !ScanExclusions(hub.protectedForPlanning(m)).covers(url.path), !url.isSync else {
      message = "Choose a local, unprotected folder on " + disk.space.name + "."
      return
    }
    m.startScan(url, stay: true, personal: false, mac: false)
  }

  private func removeLocal() {
    let entries = local
    let detail = entries.map { $0.id + " · " + bytes($0.allocated) }.joined(separator: "\n")
    guard entries.count == downloads.count, entries.count <= 1000 else {
      message = "Choose up to 1,000 clean downloads on this disk."
      return
    }
    guard confirm("Remove \(entries.count) local downloads?",
      "These cached bytes will need a network connection to read again. Online files and offline pins are kept.\n\n" + detail,
      "Remove Downloads", destructive: true) else { return }
    hub.release(entries, model: m)
  }

  private func review(_ disk: RoomVolume) {
    guard let choice, let free = choice.fit.free, choice.allowed, !blocked, inventory.root == m.selectionRoot else { return }
    let batch = UUID(), account = choice.account, items = files
    let total = CloudFit.total(items)
    let review = RoomReview(batch: batch, scope: inventory.scope, volume: disk.id, move: move, reopen: move && reopen,
                            free: free, queued: choice.queued)
    let paths = items.map { file in
      file.url.path + "\n→ " + account.name + "/Floppy Archive/" + batch.uuidString + "/" + file.name
    }.joined(separator: "\n\n")
    let effect = move
      ? "After verification, replace each original with a shortcut. Opening it needs Cloud Drive. Originals use space in Trash until released. Use Put Back in Recently Deleted."
      : "Keep all originals in place. No space will be released."
    let warning = ConnectionMonitor.shared.expensive ? "This is a metered or constrained network.\n" : ""
    let detail = warning + account.provider.rawValue + " · " + account.id.uuidString + "\n"
      + bytes(total) + " upload + " + bytes(total) + " verification. " + effect
      + "\nLocal downloads are handled separately.\n\n" + paths
    guard confirm("Send \(items.count) to \(account.name)?", detail,
                  move ? "Move & Keep Shortcut" : "Copy & Verify", destructive: move) else { return }
    guard let current = self.choice, current.id == account.id, review.matches(current), items == files, !blocked else {
      message = "The selection or account changed. Review again."
      return
    }
    hub.offload(items, to: account, model: m, plan: review)
    if m.work != nil { dismiss(); m.route = .page(.activity) }
    else { message = m.notice }
  }

  private func copyToDisk() {
    guard let url = choose("Choose external folder").first else { return }
    do {
      let destination = try Location(url)
      let size = CloudFit.total(files)
      guard let disk, let other = RoomVolume.read(url, policy: m.roomPolicy), other.id != disk.id,
            (try url.resourceValues(forKeys: [.volumeIsInternalKey])).volumeIsInternal == false,
            !destination.sync, !destination.vault, !url.inVault, !ScanExclusions(hub.protectedForPlanning(m)).covers(url.path),
            size > 0, other.space.free > size, destination.connected else {
        throw Problem("Choose another writable external disk with enough free space, outside synced or managed folders.")
      }
      let items = files
      guard confirm("Copy to \(other.space.name)?", "\(url.path)\n\(bytes(size)) of \(bytes(other.space.free)) free. Verified copies keep originals here. Activity can restore a copy.\n\n"
        + items.map { $0.url.path }.joined(separator: "\n"), "Copy & Verify"),
        items == files, !blocked, destination.connected else { return }
      dismiss()
      m.plan = items
      m.transfer(destination)
    } catch { message = error.localizedDescription }
  }
}

extension Text {
  func roomDetail() -> some View {
    font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
  }
}

struct RoomPolicyPanel: View {
  @EnvironmentObject private var m: Model
  @Environment(\.dismiss) private var dismiss
  @ObservedObject var hub: CloudHub
  let root: URL?
  let scope: String
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Account policy").font(.title2.weight(.semibold))
      Text("Choose which accounts can receive files. Work access applies only to this scanned folder and its contents.").fixedSize(horizontal: false, vertical: true)
      Text(root?.path ?? "Scan a local folder before granting work access.").font(.callout).foregroundStyle(.secondary)
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          if hub.accounts.allSatisfy({ $0.provider == .folder }) {
            Text("Add an account in Cloud Drive to enable placement.")
          }
          ForEach(hub.accounts.filter { $0.provider != .folder }) { account in
            let id = account.id
            let owner = m.roomPolicy.owners[id] ?? .unknown
            VStack(alignment: .leading, spacing: 8) {
              HStack {
                Text(account.name).font(.headline)
                Text(account.provider.rawValue).foregroundStyle(.secondary)
                Spacer()
                Picker("Ownership", selection: Binding(get: { owner }, set: { value in
                  m.changeRoomPolicy {
                    $0.owners[id] = value
                    $0.grants[id] = nil
                    if $0.preferred == id { $0.preferred = nil }
                  }
                })) {
                  ForEach(RoomPolicy.Owner.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                }.frame(width: 218)
              }
              Text(id.uuidString).roomDetail()
              if owner == .work && !scope.isEmpty {
                Toggle("Allow this work account for the folder above", isOn: Binding(
                  get: { m.roomPolicy.grants[id]?.contains(scope) == true },
                  set: { value in
                    m.changeRoomPolicy {
                      if value { $0.grants[id, default: []].insert(scope) }
                      else { $0.grants[id]?.remove(scope) }
                    }
                  }))
              }
              HStack {
                Toggle("Preferred", isOn: Binding(get: { m.roomPolicy.preferred == id }, set: { value in
                  m.changeRoomPolicy { $0.preferred = value ? id : nil }
                })).disabled(!m.roomPolicy.permits(id, scope: scope))
                Spacer()
                Picker("Per-file limit", selection: Binding(get: { m.roomPolicy.limits[id] ?? 0 }, set: { value in
                  m.changeRoomPolicy { $0.limits[id] = value == 0 ? nil : value }
                })) {
                  Text("App limit · " + bytes(RoomChoice.limit(account, RoomPolicy()))).tag(Int64(0))
                  ForEach([100, 250, 1000, 5000, 15000, 50000] as [Int64], id: \.self) { size in
                    if size * 1_000_000 < RoomChoice.limit(account, RoomPolicy()) {
                      Text(bytes(size * 1_000_000)).tag(size * 1_000_000)
                    }
                  }
                }.fixedSize()
              }
              Divider()
            }
          }
        }.padding(8)
      }
      Text("Use a lower limit if your plan restricts file size. The provider can still refuse a transfer. Unknown accounts require manual selection outside this planner.").roomDetail()
      HStack {
        Button("Reset hidden files") { m.changeRoomPolicy { $0.ignored.removeAll() } }
          .disabled(m.roomPolicy.ignored.isEmpty)
        Spacer()
        Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
      }
    }.padding(20).frame(width: 560, height: 444)
  }
}
