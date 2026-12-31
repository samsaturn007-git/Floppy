import Core
import QuickLookThumbnailing
import SwiftUI

struct CleanupHome: View {
  @EnvironmentObject private var m: Model
  @Local private var similar = false
  @Local private var changes = false
  @Local private var options = false
  @Local private var sample = false
  @Local private var combined = false
  @Local private var review: CleanupSelection?
  let browse: (String) -> Void
  var quickActions: (Item) -> Void
  let folders: () -> Void
  @Local private var systemPanel: SystemTools.Tab?
  @Local private var schedule = false
  @Local private var maintenance: MaintenanceScope?
  @Local private var pendingTrash = 0

  private var loading: Bool { m.folderLoading || m.busy != nil }
  private var subtitle: String {
    if let phase = m.folderPhase { return phase.label }
    guard m.selectionRoot != nil else { return "Scan this Mac, six personal folders or one folder." }
    if !m.scan.files.isEmpty && m.ideas.categories.isEmpty { return "Grouping files by size and type…" }
    return "\(m.scan.files.count.formatted()) files  ·  \(bytes(m.ideas.categories.values.reduce(0, +))) on disk"
      + (m.scan.skipped > 0 ? "  ·  \(m.scan.skipped) skipped" : "")
  }

  var body: some View {
    GeometryReader { frame in
      let compact = frame.size.width < 670
      ScrollView {
        VStack(alignment: .leading, spacing: 18) {
          scanControls(compact: frame.size.width < 846)
          RoomEntryPoint()
          HStack(spacing: 14) {
            Button("Space Map", systemImage: "rectangle.split.2x2") { m.route = .page(.spaceMap) }
            if m.selectionRoot != nil {
              Button("Similar Media", systemImage: "square.on.square") { similar = true }
                .disabled(loading || m.scan.files.isEmpty)
            }
            if let comparison = m.scanChange {
              Button(ScanHistory.Comparison.signed(comparison.delta) + (compact ? "" : " since last scan"),
                     systemImage: "chart.xyaxis.line") { changes = true }
                .help("Compare measured categories with the previous scan of this scope")
            }
            Spacer()
            Button("Try Sample", systemImage: "play.circle") { sample = true }
          }.buttonStyle(.link).foregroundStyle(FloppyStyle.link)
          if m.folderPhase == .waiting {
            Label("Check for a macOS permission request. You can stop and choose another folder.",
                  systemImage: "lock.shield").foregroundStyle(FloppyStyle.muted)
          }
          if let issue = m.folderIssue {
            Label(issue, systemImage: "exclamationmark.circle").foregroundStyle(FloppyStyle.amber)
          }
          if let receipt = m.cleanupReceipt,
             m.trashRecords.contains(where: { $0.batch == receipt.batch }) || receipt.outcome != .completed {
            CleanupCompletion(receipt: receipt)
          } else if pendingTrash > 0 {
            HStack {
              Label("\(pendingTrash) in Trash · space still in use", systemImage: "trash")
              Spacer()
              Button("Review or Put Back") { m.route = .page(.deleted) }.buttonStyle(.link)
            }.font(.callout.weight(.medium)).padding(12).card(12)
          }
          if m.selectionRoot != nil && !m.folderLoading {
            if let file = m.ideas.cloudCandidate, let disk = m.ideas.candidateDisk, !m.comparingLocal,
               !m.roomPins.contains(file.url), !m.roomPolicy.ignored.contains(RoomPolicy.token(file.url)) {
              CloudSuggestion(file: file, disk: disk) { quickActions(file) }.disabled(loading)
            }
            results(compact: compact)
          }
          systemTools(compact: compact)
          if m.selectionRoot == nil && !m.folderLoading {
            VStack(alignment: .leading, spacing: 10) {
              Text("Start with one folder").font(.title3.weight(.semibold))
              HStack {
                ForEach(["Downloads", "Desktop", "Documents"], id: \.self) { name in
                  Button(name, systemImage: name == "Downloads" ? "arrow.down.circle" : "folder") {
                    scan(name)
                  }.buttonStyle(WorkspaceAction(primary: false))
                }
              }.disabled(loading)
            }
          }
          HStack {
            Label("Reviewed files stay in Trash until you empty it.", systemImage: "checkmark.shield")
              .foregroundStyle(FloppyStyle.muted).font(.callout)
            Spacer()

          }
        }
        .frame(maxWidth: 980, alignment: .leading).padding(compact ? 16 : 24)
        .frame(maxWidth: .infinity)
      }.scrollBounceBehavior(.basedOnSize)
        .sheet(isPresented: $similar) { SimilarityReview().sheetStyle() }
        .sheet(isPresented: $changes) {
          if let comparison = m.scanChange { ScanChanges(comparison: comparison).sheetStyle() }
        }
        .sheet(item: $maintenance) { MaintenanceView(initialScope: $0).sheetStyle() }
        .sheet(item: $systemPanel) { SystemTools(tab: $0).sheetStyle() }
        .sheet(isPresented: $schedule) { CacheScheduleView().sheetStyle() }
        .sheet(isPresented: $combined) { CombinedReview().sheetStyle() }
        .sheet(item: $review) { TrashReview(review: $0, preselect: false).sheetStyle() }
        .sheet(isPresented: $options) { ScanOptionsView().sheetStyle() }
        .sheet(isPresented: $sample) { CleanupWalkthrough().sheetStyle() }
        .task(id: m.trashRevision) {
          let records = m.trashRecords
          let count = await Task.detached(priority: .utility) {
            records.lazy.filter(\.presentInTrash).count
          }.value
          if !Task.isCancelled { pendingTrash = count }
        }
    }
  }

  private func scanControls(compact: Bool) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      WorkspaceBanner(identity: .page(.clean), title: m.scanTitle, detail: subtitle, joined: true)
        .help(m.selectionRoot?.path ?? subtitle)
      VStack(alignment: .leading, spacing: 10) {
        if m.macScan {
          Text(LaunchScan.mac.detail).font(.callout).foregroundStyle(FloppyStyle.muted)
            .fixedSize(horizontal: false, vertical: true)
        } else if m.selectionRoot == nil || m.personalScan {
          Text("Local files in Downloads, Desktop, Documents, Movies, Pictures and Music.")
            .font(.callout).foregroundStyle(FloppyStyle.muted).fixedSize(horizontal: false, vertical: true)
        }
        HStack(spacing: 10) {
          if m.folderLoading {
            ScanIndicator()
            Text("Checking files…").font(.headline)
            Spacer()
            Button("Stop") { if m.busy != nil { m.cancel() } else { m.stopStartupFolder() } }
          } else {
            Button(m.macScan ? "Rescan This Mac" : "Scan This Mac", systemImage: "internaldrive") {
              m.scanThisMac()
            }.labelStyle(CompactLabel(iconOnly: compact && m.selectionRoot != nil && !m.macScan)).fixedSize()
              .help("Measure disk usage and review " + LaunchScan.mac.detail.lowercased())
            Button(m.personalScan ? "Rescan My Files" : "Scan My Files", systemImage: "person.crop.circle") {
              m.scanPersonalFiles()
            }.labelStyle(CompactLabel(iconOnly: compact && m.selectionRoot != nil && !m.personalScan))
              .buttonStyle(WorkspaceAction(primary: m.selectionRoot == nil)).fixedSize()
              .help("Scan six local personal folders together. Review each file before moving it.")
            Button(m.selectionRoot == nil ? "Choose Folder…" : "Folder…", systemImage: "folder.badge.plus") { m.chooseScan() }
              .labelStyle(CompactLabel(iconOnly: compact)).fixedSize()
              .accessibilityLabel("Choose Folder").help("Choose folder")
            if let root = m.selectionRoot, !m.personalScan && !m.macScan {
              Button("Rescan", systemImage: "arrow.clockwise") { m.startScan(root) }
                .labelStyle(.iconOnly).help("Rescan this folder")
            }
            Spacer(minLength: 0)
            if m.selectionRoot != nil {
              Button("Largest Folders", systemImage: "folder.fill") { folders() }
                .labelStyle(CompactLabel(iconOnly: compact)).help("Largest Folders")
                .disabled(m.scan.files.isEmpty)
              Button("All Files", systemImage: "list.bullet") { browse("All") }
                .buttonStyle(WorkspaceAction(primary: false))
            }
            Button("Scan Options", systemImage: "slider.horizontal.3") { options = true }
              .labelStyle(.iconOnly).help("Scan options and exclusions")
          }
        }.disabled(m.busy != nil && !m.folderLoading)
      }.padding(.horizontal, 16).padding(.vertical, 12)
    }.card(18)
  }

  private func results(compact: Bool) -> some View {
    let groups = m.ideas.rankedGroups
    let largest = max(1, groups.compactMap { m.ideas.review[$0]?.allocated }.max() ?? 0)
    let total = m.ideas.reviewPlan?.items.count ?? 0
    return VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 10) {
        VStack(alignment: .leading, spacing: 3) {
          Text(total == 0 ? "Review by category" : bytes(m.ideas.reviewBytes) + " to review")
            .font(.title2.weight(.semibold)).monospacedDigit()
          Text(total > 0 ? "\(total.formatted()) unique \(total == 1 ? "file" : "files") · overlaps counted once"
               : "Choose a category or check caches below.")
            .font(.callout).foregroundStyle(FloppyStyle.muted)
        }
        Spacer(minLength: 0)
        Button("Review Together…", systemImage: "square.stack.3d.up") { combined = true }
          .labelStyle(CompactLabel(iconOnly: compact)).help("Choose categories and which duplicate to keep")
          .disabled(loading || m.ideas.review.isEmpty || m.comparingLocal)
        if total > 0 {
          Button("Review Files", systemImage: "checklist") { review = m.ideas.reviewPlan }
            .buttonStyle(WorkspaceAction(jade: true)).disabled(loading || m.comparingLocal)
        }
      }
      if m.comparingLocal {
        HStack {
          ScanIndicator()
          Text(m.comparisonBytes > 0 ? "Comparing · \(bytes(m.comparisonBytes)) read" : "Finding matching sizes…")
            .font(.callout).monospacedDigit()
          Spacer()
          Button("Stop") { m.cancelLocalComparison() }
        }
      } else if m.comparedLocalOnly {
        Text(m.scanOptions.minimumBytes == 0 ? "Duplicate results cover local files only."
          : "Local duplicates · files of at least " + bytes(m.scanOptions.minimumBytes)).font(.callout).foregroundStyle(.secondary)
      }
      LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: compact ? 1 : 2), spacing: 9) {
        ForEach(groups) { group in
          let target = suggestedFolder(group)
          let value = m.ideas.review[group]
          let compare = group == .copies && !m.compared && !m.scan.files.isEmpty
          let enabled = target != nil || value != nil || compare
          Button {
            if let target { scan(target, focus: group) }
            else if compare { m.requestComparison() }
            else { browse(group.rawValue) }
          } label: {
            HStack(spacing: 10) {
              Tile(icon: group.icon, color: group.color, size: 30)
              VStack(alignment: .leading, spacing: 5) {
                HStack {
                  Text(group.title).font(.headline)
                  Spacer(minLength: 3)
                  if let value {
                    Text(bytes(value.allocated) + (group == .copies ? " extra" : "")).monospacedDigit()
                      .font(.callout.weight(.semibold)).foregroundStyle(group.color)
                  }
                }
                if let value {
                  HStack(spacing: 10) {
                    UsageBar(fraction: Double(value.allocated) / Double(largest), color: group.color)
                    Text("\(value.count.formatted()) \(value.count == 1 ? "file" : "files")").fixedSize()
                  }.font(.caption).foregroundStyle(FloppyStyle.muted)
                } else {
                  Text(target.map { "Scan " + $0 } ?? (compare ? "Compare contents" : "No matches"))
                    .font(.callout).foregroundStyle(FloppyStyle.muted)
                }
              }
              Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary).opacity(enabled ? 1 : 0)
            }.padding(.horizontal, 12).padding(.vertical, 10).contentShape(Rectangle())
          }.buttonStyle(RowButton(radius: 13)).card(13).help(group.description)
            .disabled(loading || !enabled || (group == .copies && m.comparingLocal))
        }
      }
    }
  }

  private func systemTools(compact: Bool) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text("Caches & System Data").font(.title3.weight(.semibold))
        Spacer()
        Button(m.cacheSchedule.enabled ? "Manage Schedule…" : "Schedule Cleanup…",
               systemImage: "calendar.badge.clock") { schedule = true }
          .disabled(m.busy != nil)
          .help("Review automatic cache cleanup and recent runs")
      }
      LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
        tool("System Tools", compact ? "Docker, AI and care" : "Docker, AI, app care and updates",
             "wrench.and.screwdriver.fill", FloppyStyle.jade) { systemPanel = .storage }
        tool("Explain", compact ? "File or folder" : "Check owner and recovery options",
             "doc.text.magnifyingglass", CleanupGroup.large.color) { systemPanel = .explain }
        tool("App caches", compact ? "Apps and browsers" : "Compare apps and browsers",
             "rectangle.stack.fill", FloppyStyle.jade) { maintenance = .apps }
        tool("Developer", compact ? "Builds and packages" : "Tool caches and idle npm projects",
             "hammer.fill", CleanupGroup.large.color) { maintenance = .tools }
        tool("System Data", compact ? "Read-only estimates" : "Backups, simulators and archives",
             "internaldrive.fill", FloppyStyle.amber) { maintenance = .system }
        tool("Applications", compact ? "Apps and their data" : "Inspect apps and their related data",
             "square.grid.2x2.fill", CleanupGroup.copies.color) { m.route = .page(.apps) }
      }
    }
  }

  private func suggestedFolder(_ group: CleanupGroup) -> String? {
    guard m.ideas.review[group] == nil else { return nil }
    let target = [.screenshots, .recordings].contains(group) ? "Desktop" : "Downloads"
    guard let root = m.selectionRoot else { return target }
    guard group != .copies, group != .large else { return nil }
    let folder = m.home.appendingPathComponent(target, isDirectory: true)
    return folder.pathComponents.starts(with: root.pathComponents) ? nil : target
  }

  private func scan(_ name: String, focus: CleanupGroup? = nil) {
    m.startScan(m.home.appendingPathComponent(name, isDirectory: true), focus: focus)
  }

  private func tool(_ title: String, _ detail: String, _ icon: String, _ color: Color,
                    action: @escaping () -> Void) -> some View {
    Button(action: action) {
      HStack(spacing: 12) {
        Tile(icon: icon, color: color, size: 32)
        VStack(alignment: .leading, spacing: 3) {
          Text(title).font(.headline)
          Text(detail).font(.callout).foregroundStyle(FloppyStyle.muted).lineLimit(1).minimumScaleFactor(0.85)
        }
        Spacer(minLength: 0)
        Image(systemName: "chevron.right").font(.callout).foregroundStyle(.secondary)
      }.padding(.vertical, 11).padding(.horizontal, 13).contentShape(Rectangle())
    }.buttonStyle(RowButton(radius: 14)).card(14)
  }
}

struct CaptureGallery: View {
  @EnvironmentObject private var m: Model
  let files: [Item]
  @Local private var focused: URL?
  var body: some View {
    ScrollView {
      LazyVGrid(columns: [GridItem(.adaptive(minimum: 164, maximum: 260), spacing: 12)], spacing: 12) {
        ForEach(files) { item in
          let selected = m.selected.contains(item.id)
          Button {
            focused = item.id
            if selected { m.selected.remove(item.id) } else { m.selected.insert(item.id) }
          } label: {
            VStack(alignment: .leading, spacing: 6) {
              CapturePreview(file: item)
                .overlay(alignment: .topTrailing) {
                  Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .symbolRenderingMode(.palette).foregroundStyle(.white, FloppyStyle.accent)
                    .background(.black.opacity(0.28), in: Circle()).font(.title2).padding(8)
                }
              Text(item.name).lineLimit(1).truncationMode(.middle).font(.headline)
              Text(bytes(item.size) + "  ·  " + item.modified.formatted(date: .numeric, time: .omitted))
                .font(.callout).foregroundStyle(FloppyStyle.muted)
            }.padding(9).contentShape(Rectangle())
          }
          .buttonStyle(RowButton(radius: 14, selected: selected)).card(14)
          .onKeyPress(.space) { Preview.shared.show(item.url); return .handled }
          .help(item.url.path).accessibilityAddTraits(selected ? .isSelected : [])
          .accessibilityLabel(item.name + ", " + bytes(item.size) + ", " + item.url.parent.path)
          .accessibilityAction(named: "Quick Look") { Preview.shared.show(item.url) }
          .contextMenu {
            Button("Quick Look", systemImage: "eye") { Preview.shared.show(item.url) }
            Button("Show in Finder", systemImage: "folder") { reveal(item.url) }
          }
        }
      }.padding(.horizontal, 18).padding(.vertical, 4)
    }
    .focusable().onKeyPress(.space) {
      guard let id = focused ?? m.selected.first, files.contains(where: { $0.id == id }) else { return .ignored }
      Preview.shared.show(id)
      return .handled
    }
  }
}

struct CapturePreview: View {
  let file: Item
  @Local private var thumbnail: NSImage?
  var body: some View {
    ZStack {
      FloppyStyle.canvas
      if let thumbnail {
        Image(nsImage: thumbnail).resizable().scaledToFit()
      } else {
        FileGlyph(category: file.category)
      }
    }.frame(height: 108).clipShape(RoundedRectangle(cornerRadius: 9))
      .task(id: file.stamp) {
        thumbnail = nil
        let url = file.url, stamp = file.stamp
        // A gallery must not hydrate placeholders or stream a mounted movie.
        let local = await Task.detached(priority: .utility) {
          var info = stat()
          return stamp.matches(url) && !url.isSync && !url.inVault && lstat(url.path, &info) == 0 && info.st_flags & UInt32(SF_DATALESS) == 0
            && (try? url.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal) == true
        }.value
        guard local, !Task.isCancelled else { return }
        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 260, height: 108),
                                                   scale: 2, representationTypes: .thumbnail)
        let result = try? await withTaskCancellationHandler {
          try await QLThumbnailGenerator.shared.generateBestRepresentation(for: request)
        } onCancel: { QLThumbnailGenerator.shared.cancel(request) }
        if !Task.isCancelled { thumbnail = result?.nsImage }
      }
  }
}

// Build a single review across categories. This stage only works with the scan
// snapshot. TrashReview checks each file on disk before enabling any move.
struct CombinedReview: View {
  @EnvironmentObject private var m: Model
  @Environment(\.dismiss) private var dismiss
  @Local private var groups = Set<CleanupGroup>()
  @Local private var preference = CopyPreference.oldest
  @Local private var protected: URL?
  @Local private var plan: CleanupSelection?
  @Local private var total: Int64 = 0
  @Local private var reviewing = false
  @Local private var calculating = false

  private struct Request: Equatable {
    let groups: Set<CleanupGroup>
    let preference: CopyPreference
    let protected: URL?
    let revision: Int
    let date: Date
  }

  var body: some View {
    let request = Request(groups: groups, preference: preference, protected: protected, revision: m.scanRevision, date: m.referenceDate)
    VStack(spacing: 0) {
      if reviewing, let plan {
        TrashReview(review: plan, back: { reviewing = false })
      } else {
        chooser
      }
    }
    .task(id: request) {
      reviewing = false
      plan = nil
      total = 0
      calculating = false
      guard !groups.isEmpty, let root = m.selectionRoot else { return }
      calculating = true
      let files = m.scan.files, matches = m.duplicates
      let worker = Task.detached(priority: .userInitiated) {
        let review = try CleanupSelection.combined(root: root, files: files, matches: matches,
          now: request.date, groups: request.groups, preference: request.preference, protected: request.protected)
        return (review, review.items.reduce(Int64(0)) { $0 + $1.allocated })
      }
      let result = await withTaskCancellationHandler { try? await worker.value } onCancel: { worker.cancel() }
      guard !Task.isCancelled else { return }
      plan = result?.0
      total = result?.1 ?? 0
      calculating = false
    }
  }

  private var chooser: some View {
    VStack(alignment: .leading, spacing: 14) {
      PanelHeading(title: "Review together", detail: "Choose categories from this scan. Each file counts once.",
                   icon: "square.stack.3d.up.fill", color: Page.clean.scenery.palette.accent)
      LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 9) {
        ForEach(CleanupGroup.allCases) { group in
          let value = m.ideas.review[group]
          let active = groups.contains(group)
          Button {
            if active { groups.remove(group) } else { groups.insert(group) }
          } label: {
            HStack(spacing: 10) {
              Tile(icon: group.icon, color: group.color, size: 30)
              VStack(alignment: .leading, spacing: 3) {
                Text(group.title).font(.headline)
                Text(value.map { "\($0.count.formatted()) \($0.count == 1 ? "file" : "files") · " + bytes($0.allocated) + (group == .copies ? " extra" : "") }
                  ?? (group == .copies && !m.compared ? "Compare files first" : "No matches"))
                  .font(.callout).monospacedDigit().foregroundStyle(FloppyStyle.muted)
              }
              Spacer(minLength: 2)
              Image(systemName: active ? "checkmark.circle.fill" : "circle")
                .font(.title3).foregroundStyle(active ? group.color : FloppyStyle.muted)
            }.padding(12).contentShape(Rectangle())
          }.buttonStyle(RowButton(radius: 12, selected: active)).card(12)
            .disabled(value == nil).accessibilityAddTraits(active ? .isSelected : [])
        }
      }
      if !m.duplicates.isEmpty {
        HStack {
          Label("Exact matches", systemImage: "square.on.square").font(.headline)
          Spacer()
          Picker("Copy to keep", selection: $preference) {
            ForEach(CopyPreference.allCases, id: \.self) { Text($0.rawValue).tag($0) }
          }.labelsHidden().pickerStyle(.segmented).fixedSize()
        }
        HStack {
          Button("Protect Folder…", systemImage: "lock.shield") {
            if let folder = choose("Keep All Files Here", initialDirectory: m.selectionRoot).first {
              protected = folder.resolvingSymlinksInPath()
            }
          }
          if let protected {
            Text(protected.path).lineLimit(1).truncationMode(.middle).help(protected.path)
            Button("Clear") { self.protected = nil }.buttonStyle(.link)
          }
        }
        Text("A protected folder stays out of this review. Each exact set keeps an unselected file first, then uses the selected date rule.")
          .font(.callout).foregroundStyle(FloppyStyle.muted).fixedSize(horizontal: false, vertical: true)
      }
      Divider()
      HStack {
        if calculating { ScanIndicator() }
        VStack(alignment: .leading, spacing: 3) {
          Text(groups.isEmpty ? "Choose a category" : calculating ? "Counting files…" :
            "\((plan?.items.count ?? 0).formatted()) files · " + bytes(total))
            .font(.headline).monospacedDigit()
          Text("Check paths and protected files next.").font(.callout).foregroundStyle(FloppyStyle.muted)
        }
        Spacer()
        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
        Button("Review Files", systemImage: "list.bullet") { reviewing = true }
          .buttonStyle(WorkspaceAction()).disabled(plan?.items.isEmpty != false || calculating || m.busy != nil)
      }
    }.padding(20).frame(width: 594)
  }
}

struct TrashReview: View {
  @EnvironmentObject private var m: Model
  @Environment(\.dismiss) private var dismiss
  let review: CleanupSelection
  var back: (() -> Void)?
  var preselect = true
  @Local private var checked = Set<URL>()
  @Local private var locked = [URL: String]()
  @Local private var inspecting = true
  @Local private var filter = 0
  @Local private var search = ""
  @Local private var focused: URL?

  var body: some View {
    let query = FileQuery(search)
    let visible = review.items.filter {
      (filter == 0 || (filter == 1 ? checked.contains($0.id) : locked[$0.id] != nil)) && query.matches($0)
    }
    let hidden = checked.subtracting(visible.map(\.id)).count
    VStack(alignment: .leading, spacing: 14) {
      PanelHeading(title: "Review for Trash", detail: preselect ? "Check the paths and deselect anything you want to keep." : "Largest first. Select only the files you want to move.",
                   icon: "trash", color: FloppyStyle.amber)
      if inspecting {
        ProgressView("Checking files…").frame(maxWidth: .infinity, minHeight: 265)
      } else {
        HStack(spacing: 12) {
          PanelSearch(prompt: "Name, path or >100 for MB", query: $search)
          Picker("Show files", selection: $filter) {
            Text("All").tag(0)
            Text("Selected").tag(1)
            Text("Protected").tag(2)
          }.labelsHidden().pickerStyle(.segmented).fixedSize()
        }
        List(visible, selection: $focused) { file in
          let reason = locked[file.id]
          HStack(spacing: 10) {
            Toggle(file.name, isOn: Binding(get: { checked.contains(file.id) }, set: { value in
              if value { checked.insert(file.id) } else { checked.remove(file.id) }
            })).labelsHidden().disabled(reason != nil)
              .accessibilityLabel(file.name + ", " + file.category + ", " + bytes(file.allocated))
              .accessibilityHint(reason ?? (review.keeper(file.id).map { "Keep " + $0.name } ?? "Select for Trash"))
            VStack(alignment: .leading, spacing: 3) {
              Text(file.name).font(.headline).lineLimit(1).truncationMode(.middle)
              Text(file.url.path).font(.callout).foregroundStyle(FloppyStyle.muted).textSelection(.enabled)
              if let reason {
                Label(reason, systemImage: "lock.fill").foregroundStyle(FloppyStyle.amber).font(.callout)
              } else if let keeper = review.keeper(file.id) {
                Text("Keeping " + keeper.url.path).font(.callout).foregroundStyle(FloppyStyle.link)
                  .textSelection(.enabled)
              }
            }.fixedSize(horizontal: false, vertical: true)
            Spacer()
            Text(bytes(file.allocated)).monospacedDigit()
            Button("Preview", systemImage: "eye") { Preview.shared.show(file.url) }.labelStyle(.iconOnly)
            Button("Reveal", systemImage: "folder") { reveal(file.url) }.labelStyle(.iconOnly)
          }.padding(.vertical, 5)
        }.listSurface().frame(height: 215)
          .overlay {
            if visible.isEmpty { Button("No results · Show All") { search = ""; filter = 0 }.buttonStyle(.link) }
          }
          .onKeyPress(.space) {
            guard let focused, visible.contains(where: { $0.id == focused }) else { return .ignored }
            Preview.shared.show(focused)
            return .handled
          }
      }
      if !inspecting {
        HStack {
          Button("Select Visible") { checked.formUnion(visible.map(\.id)); checked.subtract(locked.keys) }
            .disabled(visible.isEmpty || filter == 2)
          Button("Clear Selection") { checked.removeAll() }.disabled(checked.isEmpty)
          Spacer()
          if hidden > 0 {
            Button("\(hidden) selected out of view") { filter = 1; search = "" }.buttonStyle(.link)
          } else if !locked.isEmpty { Label("\(locked.count) protected", systemImage: "lock") }
        }.font(.callout)
      }
      Text("Put Back is available in Recently Deleted until you empty the Trash. Files in Trash still use disk space.")
        .font(.callout).foregroundStyle(FloppyStyle.muted).fixedSize(horizontal: false, vertical: true)
      HStack {
        let size = review.items.reduce(Int64(0)) { $0 + (checked.contains($1.id) ? $1.allocated : 0) }
        Text("\(checked.count) selected · \(bytes(size))").font(.headline)
        Spacer()
        if let back { Button("Back", action: back) }
        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
        Button(hidden > 0 ? "Show Selection" : "Move to Trash", role: .destructive) {
          if hidden > 0 { search = ""; filter = 1; return }
          m.trashSelected(review, checked: checked)
          if m.busy != nil { dismiss() }
        }.disabled(checked.isEmpty || inspecting || m.busy != nil || m.comparingLocal)
      }
    }.padding(20).frame(width: 600)
      .task {
        let sync = m.protectedLocations
        let plan = review
        let worker = Task.detached(priority: .userInitiated) {
          var reasons = [URL: String]()
          for file in plan.items {
            if Task.isCancelled { break }
            if plan.keeper(file.id)?.id == file.id {
              reasons[file.id] = "Keeping one copy of this match"
            } else if (try? plan.partsForPreview(file, sync: sync)) == nil {
              reasons[file.id] = "Protected, unavailable or changed since the scan"
            }
          }
          return reasons
        }
        locked = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
        if preselect { checked = Set(plan.items.map(\.id)).subtracting(locked.keys) }
        inspecting = false
      }
  }
}

// Sample data only. No file URLs, access to the model, or disk operations.
struct PracticeCleanup {
  enum Section: String, CaseIterable {
    case files = "Files", apps = "Applications", caches = "Caches", trash = "Trash"
  }
  struct Example: Identifiable {
    let id: String, path: String, mb: Int
    let section: Section
    var lock: String? = nil
  }
  static let rows: [Example] = [
    .init(id: "Glacier.mov", path: "Movies", mb: 840, section: .files, lock: "Keep one"),
    .init(id: "Glacier copy.mov", path: "Downloads", mb: 840, section: .files),
    .init(id: "Studio Installer.dmg", path: "Downloads", mb: 380, section: .files),
    .init(id: "Screen Recording.mov", path: "Desktop", mb: 216, section: .files),
    .init(id: "Palette.app", path: "Applications", mb: 350, section: .apps),
    .init(id: "Palette settings", path: "Library/Preferences/studio.palette.plist", mb: 2, section: .apps),
    .init(id: "Palette", path: "Library/Application Support · name only", mb: 25, section: .apps),
    .init(id: "Finder.app", path: "System/Library/CoreServices", mb: 42, section: .apps, lock: "System"),
    .init(id: "Studio render cache", path: "Library/Caches/studio.render", mb: 970, section: .caches),
    .init(id: "Browser images", path: "Library/Caches/Browser", mb: 285, section: .caches),
    .init(id: "Mail previews", path: "Library/Caches/Mail", mb: 60, section: .caches, lock: "App open"),
  ]
  var section = Section.files
  var chosen: Set<String> = ["Glacier copy.mov"]
  private(set) var trash = Set<String>(), deleted = Set<String>()
  var reviewing = false
  static func size(_ ids: Set<String>) -> Int {
    rows.reduce(0) { $0 + (ids.contains($1.id) ? $1.mb : 0) }
  }
  var visible: [Example] {
    Self.rows.filter { row in
      if section == .trash { return trash.contains(row.id) }
      if reviewing { return chosen.contains(row.id) }
      return row.section == section && !trash.contains(row.id) && !deleted.contains(row.id)
    }
  }
  mutating func move() {
    for row in Self.rows where row.lock == nil && chosen.contains(row.id) && !deleted.contains(row.id) {
      trash.insert(row.id)
    }
    chosen = []
    reviewing = false
    section = .trash
  }
  mutating func restore(_ id: String) { trash.remove(id) }
  mutating func empty() { deleted.formUnion(trash); trash = [] }
}

struct CleanupWalkthrough: View {
  @Environment(\.dismiss) private var dismiss
  @ReducedMotion private var reduce: Bool
  @Local var demo = PracticeCleanup()
  private func size(_ ids: Set<String>) -> String { bytes(Int64(PracticeCleanup.size(ids)) * 1_000_000) }
  private var tip: String {
    if demo.reviewing { return "Check each sample path. Go back to change what moves." }
    switch demo.section {
    case .files: return "Keep the original movie and review the extra copy in Downloads."
    case .apps: return "Choose an app and its settings. A similar name alone can’t prove a file belongs to this app."
    case .caches: return "Closed apps can rebuild their caches. A running app’s files stay locked."
    case .trash: return "Space changes only after you empty the sample Trash. Put Back returns an item to its folder."
    }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 13) {
      WorkspaceBanner(identity: .page(.clean), title: "Sample cleanup",
        detail: "Practice here without touching your Mac’s files or Trash.")
      HStack {
        Label(size(demo.deleted) + " recovered", systemImage: "internaldrive").foregroundStyle(FloppyStyle.link)
        Spacer()
        Label(size(demo.trash) + " in Trash", systemImage: "trash").foregroundStyle(FloppyStyle.amber)
      }.font(.headline).monospacedDigit()
      if demo.reviewing {
        Text("Review selection").font(.headline)
      } else {
        Picker("Practice", selection: $demo.section) {
          ForEach(PracticeCleanup.Section.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }.pickerStyle(.segmented).labelsHidden()
      }
      Text(tip).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      ScrollView {
        VStack(spacing: 12) {
          ForEach(demo.visible) { row in
            HStack(spacing: 10) {
              if !demo.reviewing && demo.section != .trash {
                Toggle(row.id, isOn: Binding(get: { demo.chosen.contains(row.id) }, set: { value in
                  if value { demo.chosen.insert(row.id) } else { demo.chosen.remove(row.id) }
                })).disabled(row.lock != nil).labelsHidden()
                  .accessibilityLabel(row.id + ", " + String(row.mb) + " MB, " + row.path)
                  .accessibilityHint(row.lock ?? "Select for sample Trash")
              }
              VStack(alignment: .leading, spacing: 2) {
                Text(row.id).font(.headline)
                Text(row.path).font(.callout).foregroundStyle(.secondary)
              }
              Spacer()
              if let lock = row.lock { Label(lock, systemImage: "lock.fill").font(.callout) }
              Text("\(row.mb) MB").monospacedDigit()
              if demo.section == .trash {
                Button("Put Back") { demo.restore(row.id) }.accessibilityLabel("Put back " + row.id)
              }
            }
          }
        }.padding(14)
      }.frame(height: 177).card().overlay {
        if demo.visible.isEmpty {
          Label(demo.section == .trash ? "Sample Trash is empty" : "Nothing left here",
                systemImage: "checkmark.circle").foregroundStyle(FloppyStyle.jade)
        }
      }
      HStack {
        Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
        Button("Reset") { demo = PracticeCleanup() }
        Spacer()
        if demo.reviewing {
          Button("Back") { demo.reviewing = false }
          Button("Move to Sample Trash") { demo.move() }.buttonStyle(WorkspaceAction()).keyboardShortcut(.defaultAction)
        } else if demo.section == .trash {
          Button("Empty Sample Trash") { demo.empty() }.buttonStyle(WorkspaceAction()).disabled(demo.trash.isEmpty)
        } else {
          Button("Review " + size(demo.chosen)) { demo.reviewing = true }
            .buttonStyle(WorkspaceAction()).keyboardShortcut(.defaultAction).disabled(demo.chosen.isEmpty)
        }
      }
    }.padding(20).frame(width: 550).animation(reduce ? nil : FloppyStyle.response, value: demo.section)
      .onChange(of: tip) { AccessibilityNotification.Announcement(tip).post() }
  }
}

struct CleanupCompletion: View {
  @EnvironmentObject private var model: Model
  let receipt: CleanupReceipt
  var body: some View {
    let records = model.trashRecords.filter { $0.batch == receipt.batch }
    let count = receipt.outcome == .interrupted ? records.count : receipt.moved
    HStack(spacing: 12) {
      Tile(icon: receipt.outcome == .completed ? "checkmark" : "exclamationmark.triangle",
           color: receipt.outcome == .completed ? FloppyStyle.jade : FloppyStyle.amber, size: 32)
      VStack(alignment: .leading, spacing: 3) {
        Text(receipt.label).font(.headline)
        Text("\(count) moved · \(receipt.skipped) skipped · \(max(0, receipt.selected - count)) unfinished")
        Text("Trash still uses disk space. Check Recently Deleted for available restores.")
          .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      }.font(.callout).accessibilityElement(children: .combine)
      Spacer(minLength: 0)
      Button("Review") { model.route = .page(.deleted) }
      if !records.isEmpty && model.latestTrashBatch.first?.batch == receipt.batch {
        Button("Undo") { model.undoLastMove() }.disabled(model.busy != nil)
      }
      Button("Dismiss", systemImage: "xmark") {
        do {
          try model.journal?.remove(receipt.id)
          model.cleanupReceipt = nil
        } catch { model.alert = error.localizedDescription }
      }.labelStyle(.iconOnly).buttonStyle(.plain).disabled(model.busy != nil)
    }.padding(12).card(12)
  }
}
