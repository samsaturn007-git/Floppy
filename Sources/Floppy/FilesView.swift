import Combine
import Core
import PDFKit
import SwiftUI

struct CompactLabel: LabelStyle {
  let iconOnly: Bool
  func makeBody(configuration: Configuration) -> some View {
    if iconOnly { configuration.icon } else { Label(configuration).labelStyle(.titleAndIcon) }
  }
}

struct FileBrowser: View {
  @EnvironmentObject var m: Model
  let organize: Bool
  @Local var sort = [KeyPathComparator(\Item.allocated, order: .reverse)]
  @Local var grouping = FileGrouping.none
  private var filter: String { m.fileFilter }
  @Local private var dashboard = true
  @Local private var gallery = true
  @Local private var trashReview: CleanupSelection?
  private var captures: Bool {
    !organize && [CleanupGroup.screenshots.rawValue, CleanupGroup.recordings.rawValue].contains(filter)
  }
  @Local var tidy = false
  @Local private var explain: Item?
  @Local var inspect: Item?
  @Local var pair = false
  @Local private var pairFiles = [Item]()
  @Local var insights = false
  @AppStorage("watchRoot") var watched = ""
  @Local var tick = Timer.publish(every: 45, on: .main, in: .common).autoconnect()
  @Local var results = FileResults()
  @Local var update: Task<Void, Never>?
  @Local var filtering = false
  func applyFilter() {
    update?.cancel()
    let query = FileQuery(m.query)
    let filter = filter
    let files = m.scan.files
    let sort = sort
    let groups = m.duplicates
    let grouping = grouping
    let now = m.referenceDate
    filtering = true
    update = Task.detached {
      let result = FileResults.make(
        files, filter: filter, query: query, sort: sort,
        grouping: grouping, matches: groups, now: now)
      await MainActor.run {
        guard !Task.isCancelled else { return }
        self.results = result
        self.filtering = false
        if !self.m.selected.isEmpty {
          self.m.selected.formIntersection(result.rows.map(\.id))
        }
      }
    }
  }
  private func matchingPair(_ picked: [Item]) -> [Item]? {
    guard filter == "Duplicates" else { return nil }
    if m.selected.isEmpty, grouping == .match,
      let group = results.sections.first(where: { $0.rows.count >= 2 })
    {
      return Array(group.rows.prefix(2))
    }
    guard picked.count == 2, let id = m.duplicates[picked[0].id], id == m.duplicates[picked[1].id]
    else { return nil }
    return picked
  }

  private func total(_ picked: [Item]) -> Int64 {
    var seen = Set<String>()
    return picked.reduce(0) { sum, f in
      sum + (seen.insert(f.stamp.key).inserted ? f.allocated : 0)
    }
  }
  var body: some View {
    // Determine the column set before the table's first layout.
    GeometryReader { bounds in
      if !organize && dashboard && filter == "All" && m.query.isEmpty {
        CleanupHome { selected in
          dashboard = false
          m.fileFilter = selected
        } quickActions: { m.openTools([$0.url]) } folders: { insights = true }
      } else {
        browser(compact: bounds.size.width < 660, wide: bounds.size.width >= 810)
      }
    }
    .onChange(of: m.query) { if !m.query.isEmpty { dashboard = false } }
    .onChange(of: filter) { if filter != "All" { dashboard = false } }
    .onChange(of: organize) { if !organize { dashboard = true } }
    .sheet(item: $explain) { SystemTools(initialURL: $0.url).sheetStyle() }
    .sheet(item: $inspect) { f in Inspector(f: f).sheetStyle() }
    .sheet(isPresented: $insights) { StorageInsights(files: m.scan.files).sheetStyle() }
    .sheet(item: $trashReview) { review in TrashReview(review: review).sheetStyle() }
  }

  private func reviewTrash(_ items: [Item]) {
    guard let root = m.selectionRoot, m.busy == nil, !items.isEmpty else { return }
    guard !m.comparingLocal else { m.notice = "Wait for duplicate comparison to finish, or stop it in Categories."; return }
    trashReview = CleanupSelection(root: root, items: items, scan: m.scan.files, matches: m.duplicates)
  }

  private var migration: some View {
    Menu("Plan a Migration", systemImage: "arrow.right.doc.on.clipboard") {
      Button("Desktop…", systemImage: "desktopcomputer") { m.migrate(.desktopDirectory) }
      Button("Documents…", systemImage: "doc.text") { m.migrate(.documentDirectory) }
      Button("Downloads…", systemImage: "arrow.down.circle") { m.migrate(.downloadsDirectory) }
    }.fixedSize()
  }

  private var options: some View {
    HStack(spacing: 8) {
      Picker("Show", selection: $m.fileFilter) {
        ForEach(FileResults.filters, id: \.self) { Text($0) }
        Section("Suggestions") {
          ForEach(FileFocus.allCases, id: \.rawValue) { kind in
            Text(kind.rawValue).tag(kind.rawValue)
          }
        }
        Section("Kind") {
          ForEach(m.ideas.categories.keys.filter { !FileResults.filters.contains($0) }.sorted(),
                  id: \.self) { Text($0) }
        }
      }.labelsHidden().frame(width: 145).accessibilityLabel("Filter files")
      Menu("Sort", systemImage: "arrow.up.arrow.down") {
        ForEach(FileOrder.allCases, id: \.self) { option in
          Button {
            sort = [option.comparator]
          } label: {
            if sort.first?.keyPath == option.comparator.keyPath {
              Label(option.rawValue, systemImage: "checkmark")
            } else {
              Text(option.rawValue)
            }
          }
        }
        Divider()
        Button("Reverse Order", systemImage: "arrow.up.arrow.down") {
          if !sort.isEmpty { sort[0].order = sort[0].order == .forward ? .reverse : .forward }
        }
      }.fixedSize()
      if captures {
        Picker("Layout", selection: $gallery) {
          Image(systemName: "square.grid.2x2").tag(true).accessibilityLabel("Gallery")
          Image(systemName: "list.bullet").tag(false).accessibilityLabel("List")
        }.pickerStyle(.segmented).labelsHidden().fixedSize()
      } else {
        Menu(grouping == .none ? "Group" : grouping.rawValue, systemImage: "rectangle.3.group") {
          Picker("Group by", selection: $grouping) {
            ForEach(FileGrouping.allCases, id: \.self) { Text($0.rawValue) }
          }.pickerStyle(.inline)
        }.fixedSize()
      }
      Spacer(minLength: 0)
      if !results.rows.isEmpty {
        Button("Select All") { m.selected = Set(results.rows.map(\.id)) }
          .disabled(filtering).help("Select all visible files")
      }
    }.padding(.horizontal, 20).padding(.vertical, 8)
  }

  @ViewBuilder private var suggestion: some View {
    let focus = FileFocus(rawValue: filter)
    let available = m.ideas.ranked.filter { organize ? $0.id == .loose : $0.id != .loose }
    if focus != nil || !available.isEmpty {
      HStack {
        Image(systemName: "sparkles").foregroundStyle(FloppyStyle.jade)
        if let focus {
          Text(focus.detail).lineLimit(2).help(focus.detail)
          Spacer()
          Button("Show All") { m.fileFilter = "All" }
        } else if let first = available.first {
          Button(first.id.title + " · " + bytes(first.allocated)) {
            m.query = ""
            m.fileFilter = first.id.rawValue
          }.buttonStyle(.plain).foregroundStyle(FloppyStyle.link).lineLimit(1).help(first.id.detail)
          Spacer()
          if available.count > 1 {
            Menu("More Ideas") {
              ForEach(available.dropFirst()) { idea in
                Button(idea.id.title + " · " + bytes(idea.allocated)) {
                  m.query = ""
                  m.fileFilter = idea.id.rawValue
                }
              }
            }.fixedSize()
          }
        }
      }.padding(.horizontal, 12).padding(.vertical, 7)
        .background(FloppyStyle.jade.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
        .padding(.horizontal, 18).padding(.top, 4)
    }
  }

  @ViewBuilder private func folderHeader(_ root: URL, compact: Bool) -> some View {
    let size = m.ideas.categories.values.reduce(0, +)
    HStack(alignment: .firstTextBaseline, spacing: 9) {
      Text(m.scanTitle).font(FloppyStyle.display(compact ? 24 : 28))
        .lineLimit(1).truncationMode(.middle).accessibilityAddTraits(.isHeader)
      if !m.ideas.categories.isEmpty {
        Text(bytes(size) + " on disk").foregroundStyle(FloppyStyle.muted).fixedSize()
      }
      Spacer()
      if m.scan.skipped > 0 {
        Label("\(m.scan.skipped) skipped", systemImage: "info.circle").foregroundStyle(.secondary)
          .help("Restricted, excluded or unsupported items are outside these totals.")
      }
    }.help(root.path).padding(.horizontal, 20).padding(.top, 14)
    HStack(spacing: 10) {
      HStack {
        if !organize {
          Button("Categories", systemImage: "chevron.backward") {
            m.query = ""
            m.fileFilter = "All"
            m.selected = []
            dashboard = true
          }.help("Back to cleanup categories")
        }
        Button("Choose Folder…", systemImage: "folder") {
          m.chooseScan()
        }.buttonStyle(.bordered).fixedSize().labelStyle(CompactLabel(iconOnly: !organize))
          .help("Choose Folder")
        Spacer(minLength: 0)
        if !organize { migration.labelStyle(.iconOnly).help("Plan a Migration") }
        Button("Rescan", systemImage: "arrow.clockwise") { m.startScan(root) }
          .labelStyle(.iconOnly).help("Rescan folder")
      }
      HStack {
        if organize {
          if root.standardizedFileURL.path == m.home.child("Downloads").path {
            Button("Watch Downloads…", systemImage: "tray.and.arrow.down") {
              if m.downloadsJob != nil { m.route = .page(.automations) }
              else { m.enableDownloadsReview() }
            }.labelStyle(CompactLabel(iconOnly: compact)).help("Watch Downloads for name and folder suggestions")
          }
          Toggle(
            "Auto-rescan",
            isOn: Binding(
              get: { watched == root.path }, set: { watched = $0 ? root.path : "" }))
            .help("Refresh file details while Organize is open")
        } else {
          Button("Largest Folders", systemImage: "folder") { insights = true }.help(
            "Largest Folders")
          Button("Find Duplicates", systemImage: "doc.on.doc") {
            m.requestComparison()
          }.help("Find Duplicates").disabled(m.comparingLocal)
        }
      }.fixedSize().tint(nil as Color?)
        .labelStyle(CompactLabel(iconOnly: compact && !organize))
    }.disabled(m.busy != nil).padding(.horizontal, 20).padding(.vertical, 10)
    if !m.ideas.categories.isEmpty && (!organize || !compact) {
      CategoryBar(groups: m.ideas.categories, filter: $m.fileFilter)
    }
  }

  private func browser(compact: Bool, wide: Bool) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      if m.selectionRoot == nil {
        StartPanel(
          title: m.folderPhase?.label
            ?? (organize ? "Organize a folder" : "Find large files and duplicates"),
          detail: m.folderPhase == .waiting
            ? "Respond to the macOS folder prompt or choose the folder here."
            : m.folderIssue
              ?? (organize
                ? "Preview suggested folders and names before moving files."
                : "Choose a folder to see what takes up space. Scanning leaves everything in place."),
          identity: .page(organize ? .organize : .clean)
        ) {
          Button("Choose Folder…", systemImage: "folder") { m.chooseScan() }.buttonStyle(
            WorkspaceAction())
          if m.folderLoading {
            if m.folderPhase != .waiting { ScanIndicator() }
            Button("Stop") { m.stopStartupFolder() }
          }
          if !organize { migration }
        }.disabled(m.busy != nil)
      } else if let root = m.selectionRoot {
        folderHeader(root, compact: compact)
        suggestion
        options
        let selected = wide && m.selected.count == 1 ? results.rows.first { m.selected.contains($0.id) } : nil
        HStack(spacing: 0) {
          if captures && gallery && !results.rows.isEmpty {
            CaptureGallery(files: results.rows).disabled(filtering)
          } else {
            fileTable(compact: compact || selected != nil)
          }
          if let selected {
            SelectionDetails(file: selected, inspect: { inspect = selected }, actions: { m.openTools([selected.url]) })
              .frame(width: 278).padding(.trailing, 16).id(selected.id)
          }
        }
        Divider().padding(.top, 8)
        selectionBar(compact: compact)
      }
    }
    .onAppear {
      if filter != "All" { dashboard = false }
      if filter == "Duplicates" { grouping = .match }
      else if grouping == .match { grouping = .none }
      applyFilter()
    }
    .onDisappear { update?.cancel() }
    .onChange(of: m.scanRevision) { applyFilter() }
    .onChange(of: m.duplicates) { applyFilter() }
    .onChange(of: sort) { applyFilter() }
    .onChange(of: grouping) { applyFilter() }
    .onChange(of: filter) {
      m.selected = []
      if filter == "Duplicates" {
        grouping = .match
      } else if grouping == .match {
        grouping = .none
      }
      applyFilter()
    }
    .onChange(of: m.query) {
      m.selected = []
      applyFilter()
    }
    .onReceive(tick) { _ in
      if organize, let root = m.selectionRoot, watched == root.path, m.busy == nil,
        m.selected.isEmpty, !tidy
      {
        m.startScan(root)
      }
    }
    .sheet(isPresented: $pair) { DuplicatePair(pair: pairFiles).sheetStyle() }
    .sheet(isPresented: $tidy) {
      if let root = m.selectionRoot { Tidy(files: m.picked, root: root).sheetStyle() }
    }
  }

  private func fileTable(compact: Bool) -> some View {
    Table(of: Item.self, selection: $m.selected, sortOrder: $sort) {
      TableColumn("Name and location", value: \.name) { f in
        Label {
          VStack(alignment: .leading) {
            MatchHighlight(f.name, query: m.query).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
            if !compact && !f.parentName.isEmpty {
              Text(f.parentName).lineLimit(1).truncationMode(.middle).font(.caption).foregroundStyle(.secondary)
            } else if compact {
              let date = f.used?.formatted(date: .numeric, time: .omitted) ?? "unknown"
              Text("\(f.category) · \(date)").help("Accessed \(date)")
                .lineLimit(1).font(.caption).foregroundStyle(.secondary)
            }
          }
        } icon: {
          FileGlyph(category: f.category)
        }.help(f.url.path)
      }.width(min: 130)
      if !compact {
        TableColumn("Kind", value: \.category).width(min: 70, ideal: 95)
        TableColumn("Accessed", value: \.date) { f in
          Text(f.used?.formatted(date: .abbreviated, time: .omitted) ?? "Unknown")
        }.width(min: 70, ideal: 108)
      }
      TableColumn("On disk", value: \.allocated) { f in
        VStack(alignment: .trailing, spacing: 3) {
          Text(bytes(f.allocated)).monospacedDigit().fontWeight(.medium)
          if let largest = results.largest, largest > 0 {
            UsageBar(fraction: Double(f.allocated) / Double(largest), color: FileGlyph.style(f.category).color)
          }
        }
      }.width(min: 75, ideal: 85, max: 104)
      TableColumn("Review", value: \.recommendation) { f in
        if let group = m.duplicates[f.url] {
          Text("Match group \(group)").font(.callout.weight(.semibold))
            .foregroundStyle(FloppyStyle.link).padding(.horizontal, 7).padding(.vertical, 2)
            .background(FloppyStyle.selected, in: Capsule())
        } else {
          Text(f.recommendation).foregroundStyle(.secondary)
        }
      }.width(min: 96, ideal: 125, max: 160)
    } rows: {
      ForEach(results.sections) { section in
        if section.id.isEmpty {
          ForEach(section.rows) { TableRow($0) }
        } else {
          Section(section.id + " · " + String(section.rows.count)) {
            ForEach(section.rows) { TableRow($0) }
          }
        }
      }
    }.id(compact).disabled(filtering).listSurface().padding(.horizontal, 16)
      .contextMenu(forSelectionType: URL.self) { ids in
        if let u = ids.first {
          Button("Quick Actions…", systemImage: "circle.hexagongrid") {
            m.openTools(m.scan.files.filter { ids.contains($0.url) }.map(\.url))
          }
          Button("Quick Look", systemImage: "eye") { Preview.shared.show(u) }
          Button("Reveal in Finder", systemImage: "folder") { reveal(u) }
          if ids.count == 1 {
            Button("Explain this file…", systemImage: "doc.text.magnifyingglass") {
              explain = m.scan.files.first { $0.url == u }
            }
          }
          Button("Inspect", systemImage: "info.circle") {
            inspect = m.scan.files.first { $0.url == u }
          }
          if !organize {
            Button("Move to Trash…", systemImage: "trash", role: .destructive) {
              reviewTrash(m.scan.files.filter { ids.contains($0.url) })
            }
          }
          Button("Review Copy…", systemImage: "doc.on.doc") {
            m.review(m.scan.files.filter { ids.contains($0.url) })
          }
        }
      } primaryAction: { ids in
        if let u = ids.first { Preview.shared.show(u) }
      }
      .onKeyPress(.space) {
        if let u = m.selected.first {
          Preview.shared.show(u)
          return .handled
        }
        return .ignored
      }
      .overlay {
        if results.rows.isEmpty && (filtering || m.folderLoading) {
          HStack {
            if m.folderPhase != .waiting && !m.paused { ScanIndicator() }
            Text(m.paused ? "Scan paused" : m.folderPhase?.label ?? "Loading files…")
              .foregroundStyle(FloppyStyle.muted)
          }
        } else if results.rows.isEmpty && m.busy == nil && !filtering {
          VStack(spacing: 10) {
            if filter == "Duplicates" && m.duplicates.isEmpty && !m.scan.files.isEmpty {
              Text("No duplicates identified").font(.headline)
              Text(
                m.compared
                  ? "No exact matches in this scan."
                  : "Use Find Duplicates in Free Up Space to compare files."
              ).foregroundStyle(
                FloppyStyle.muted)
            } else {
              Label(
                m.scan.files.isEmpty ? "No supported files found" : "No matching files",
                systemImage: m.scan.files.isEmpty ? "folder" : "magnifyingglass"
              ).font(.headline)
            }
            if !m.scan.files.isEmpty {
              Button("Show All Files", systemImage: "xmark.circle") {
                m.fileFilter = "All"
                m.query = ""
              }
            }
          }
        }
      }
  }

  private func selectionBar(compact: Bool) -> some View {
    let picked = m.picked
    let reviewPair = matchingPair(picked)
    return HStack {
      VStack(alignment: .leading) {
        if picked.isEmpty {
          let visible = results.rows.count
          Text(visible == m.scan.files.count ? "All files" : "\(visible.formatted()) matching files")
            .font(.headline).monospacedDigit()
          Text(
            reviewPair == nil
              ? "Press Space to preview a file." : "Review the first matching pair."
          ).font(.callout).foregroundStyle(.secondary)
        } else {
          Text("\(picked.count.formatted()) selected").font(.headline)
          Text("\(bytes(total(picked))) on disk").font(.callout).foregroundStyle(.secondary)
        }
      }
      Spacer()
      if !picked.isEmpty {
        Button("Quick Actions", systemImage: "circle.hexagongrid") { m.openTools(picked.map(\.url)) }
          .labelStyle(.iconOnly).help("Quick Actions").disabled(filtering || m.busy != nil)
      }
      if !organize && !picked.isEmpty {
        FileCleanupMenu(compact: compact).disabled(m.busy != nil || filtering)
      }
      if let matches = reviewPair {
        Button("Review Pair…", systemImage: "rectangle.on.rectangle") {
          pairFiles = matches
          pair = true
        }.labelStyle(CompactLabel(iconOnly: compact && !picked.isEmpty))
          .help("Review matching pair").disabled(m.busy != nil || filtering)
      }
      if !compact || (picked.count < 2 && reviewPair == nil) {
        Button("Inspect", systemImage: "info.circle") { inspect = picked.first }
          .labelStyle(CompactLabel(iconOnly: compact && !picked.isEmpty))
          .help("Inspect file").disabled(picked.count != 1)
      }
      let suggested =
        FileFocus(rawValue: filter) != nil && filter != "Duplicates"
        && filter != "Tool data" && m.selected.isEmpty && !results.rows.isEmpty
      Button(
        suggested
          ? "Review All (\(results.rows.count))"
          : (organize ? "Preview Changes" : "Review Copy"),
        systemImage: organize ? "eye" : "doc.on.doc"
      ) {
        if suggested { m.selected = Set(results.rows.map(\.id)) }
        if organize { tidy = true } else { m.review(suggested ? results.rows : picked) }
      }.buttonStyle(WorkspaceAction(primary: organize || picked.isEmpty))
        .labelStyle(CompactLabel(iconOnly: compact && !organize && !picked.isEmpty))
        .help(organize ? "Preview changes" : "Review a copy")
        .disabled((!suggested && picked.isEmpty) || m.busy != nil || filtering)
      if !organize && !picked.isEmpty {
        Button("Review Trash…", systemImage: "trash") { reviewTrash(picked) }
          .buttonStyle(WorkspaceAction()).disabled(filtering || m.busy != nil)
      }
    }.padding(.horizontal, 20).padding(.vertical, 12)
  }
}
private struct SelectionDetails: View {
  @EnvironmentObject var model: Model
  let file: Item
  let inspect, actions: () -> Void

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 12) {
        if ["Images", "Videos"].contains(file.category), !file.linked,
           !ScanExclusions(model.storageExclusions).covers(file.url.path) {
          CapturePreview(file: file).accessibilityHidden(true)
        }
        Label(file.name, systemImage: FileGlyph.style(file.category).symbol)
          .font(.headline).lineLimit(2).truncationMode(.middle)
        Text(file.url.parent.path).font(.callout).foregroundStyle(.secondary)
          .textSelection(.enabled).lineLimit(3).truncationMode(.middle).help(file.url.path)
        Divider()
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 7) {
          field("Kind", file.category)
          field("Size", bytes(file.size))
          field("On disk", bytes(file.allocated))
          field("Changed", file.modified.formatted(date: .abbreviated, time: .omitted))
          field("Last used", file.used?.formatted(date: .abbreviated, time: .omitted) ?? "Unknown")
        }.font(.callout).monospacedDigit()
        Divider()
        Label(model.duplicates[file.id] != nil ? "Exact match · keep one copy" : file.recommendation,
              systemImage: "info.circle").foregroundStyle(FloppyStyle.link)
        HStack {
          Button("Details", action: inspect)
          Button("Quick Actions", action: actions)
        }
        Button("Reveal in Finder", systemImage: "folder") { reveal(file.url) }.buttonStyle(.link)
      }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
    }.scrollBounceBehavior(.basedOnSize).card(14)
  }

  private func field(_ label: String, _ value: String) -> some View {
    GridRow { Text(label).foregroundStyle(.secondary); Text(value) }.accessibilityElement(children: .combine)
  }
}

struct CategoryBar: View {
  let groups: [String: Int64]
  @Binding var filter: String
  var body: some View {
    let names = groups.keys.sorted {
      groups[$0] == groups[$1] ? $0 < $1 : groups[$0]! > groups[$1]!
    }
    let sum = Double(max(1, groups.values.reduce(0, +)))
    VStack(alignment: .leading, spacing: 8) {
      GeometryReader { geo in
        HStack(spacing: 0) {
          ForEach(names.indices, id: \.self) { i in
            let name = names[i]
            FileGlyph.style(name).color.frame(width: geo.size.width * Double(groups[name]!) / sum)
              .clipShape(RoundedRectangle(cornerRadius: 3))
              .overlay(alignment: .trailing) { Rectangle().fill(FloppyStyle.surface).frame(width: 2) }
              .onTapGesture { filter = filter == name ? "All" : name }.help(name + " · " + bytes(groups[name]!))
          }
        }.clipShape(RoundedRectangle(cornerRadius: 5))
      }.frame(height: 14)
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 16) {
          ForEach(names.indices, id: \.self) { i in
            Button {
              filter = filter == names[i] ? "All" : names[i]
            } label: {
              HStack(spacing: 5) {
                Image(systemName: filter == names[i] ? "checkmark.circle.fill" : FileGlyph.style(names[i]).symbol)
                  .foregroundStyle(FileGlyph.style(names[i]).color)
                Text(names[i]).fontWeight(.medium)
                Text(bytes(groups[names[i]]!)).foregroundStyle(FloppyStyle.muted).monospacedDigit()
              }.font(.callout).padding(.vertical, 5).padding(.horizontal, 9)
                .background(
                  filter == names[i] ? FileGlyph.style(names[i]).color.opacity(0.15) : Color.clear,
                  in: Capsule())
            }.buttonStyle(RowButton(radius: 14)).accessibilityAddTraits(
              filter == names[i] ? .isSelected : [])
          }
        }
      }
    }.scrollBounceBehavior(.basedOnSize, axes: .horizontal).padding(.horizontal, 20)
  }
}
struct Inspector: View {
  @EnvironmentObject var m: Model
  let f: Item
  @Environment(\.dismiss) var dismiss
  @Local var excerpt = ""
  @Local var loading = false
  @Local var noText = false
  @Local var naming = false
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      SheetBody {
        let glyph = FileGlyph.style(f.category)
        PanelHeading(
          title: f.name, detail: "\(f.category) · \(bytes(f.size)) · \(bytes(f.allocated)) on disk",
          icon: glyph.symbol, color: glyph.color)
        Text(f.url.path).font(.callout).foregroundStyle(FloppyStyle.muted).textSelection(.enabled)
        Label("Modified \(f.stamp.date.formatted()) · \(f.recommendation)", systemImage: "calendar")
        if noText { Text("No readable text found.") }
        if let latest = m.receipts.first(where: {
          $0.source.path == f.url.path || $0.target.path == f.url.path
        }) {
          Label(
            "Last verified " + latest.time.formatted() + " · " + latest.kind,
            systemImage: "checkmark.shield")
          Text(latest.target.path).font(.callout).textSelection(.enabled)
          if !latest.after.matches(latest.target) {
            Text("Copy changed or unavailable. Keep this version.").foregroundStyle(.orange)
          }
        }
        if f.category == "Developer" || f.category == "Caches & logs" {
          Text(
            "Review in the tool that created this data. Removing build artifacts may require a rebuild or another download."
          ).foregroundStyle(.secondary)
        }
        if !excerpt.isEmpty {
          VStack(alignment: .leading, spacing: 6) {
            Label("Text preview", systemImage: "text.alignleft").font(.headline)
            Text(excerpt).lineSpacing(2).textSelection(.enabled)
          }.frame(maxWidth: .infinity, alignment: .leading).padding(14).card(12)
        }
      }
      HStack {
        if Excerpts.supports(f.url) {
          Button(loading ? "Reading…" : "Read Text", systemImage: "text.viewfinder") {
            loading = true
            Task {
              let excluded = m.storageExclusions, file = f
              let text = await Task.detached(priority: .utility) {
                guard (try? LocalSelection.validate(file, excluded: excluded)) != nil,
                      let value = try? SearchLibrary.excerpt(file), file.stamp.matches(file.url) else { return "" }
                return String(value.prefix(600))
              }.value
              excerpt = text.isEmpty ? "" : text
              loading = false
              noText = text.isEmpty
            }
          }.disabled(loading)
        }
        if f.readyToOrganize {
          Button("Rename…", systemImage: "pencil") { naming = true }
        }
        Button("Quick Look", systemImage: "eye") { Preview.shared.show(f.url) }
        Button("Show in Finder", systemImage: "folder") { reveal(f.url) }
        Spacer()
        Button("Done") { dismiss() }.buttonStyle(.bordered).keyboardShortcut(.defaultAction)
      }
    }.padding(24).frame(width: 610)
      .sheet(isPresented: $naming) { NameEditor(f: f, excerpt: excerpt).sheetStyle() }
      .onChange(of: m.busy) {
        if m.busy == "Renaming" {
          naming = false
          dismiss()
        }
      }
  }
}
struct DuplicatePair: View {
  @EnvironmentObject var m: Model
  @Environment(\.dismiss) var dismiss
  let pair: [Item]
  @Local var keeper: URL?
  var body: some View {
    VStack(alignment: .leading, spacing: 15) {
      SheetBody {
        PanelHeading(
          title: "Which file should you keep?",
          detail:
            "Floppy compares both files again before moving the other to Trash. Deleting from a sync folder may remove files elsewhere.",
          icon: "doc.on.doc", color: FloppyStyle.amber)
        ForEach(pair) { f in
          Button {
            keeper = f.url
          } label: {
            HStack {
              Image(systemName: keeper == f.url ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(
                  FloppyStyle.link)
              VStack(alignment: .leading) {
                Text(f.name).font(.headline)
                Text(f.url.parent.path).fixedSize(horizontal: false, vertical: true)
                  .foregroundStyle(FloppyStyle.muted)
                Text(bytes(f.size) + " · " + f.stamp.date.formatted()).foregroundStyle(.secondary)
              }
              Spacer()
            }.padding(12)
              .background(
                keeper == f.url ? FloppyStyle.selected : .clear,
                in: RoundedRectangle(cornerRadius: 12))
          }.buttonStyle(RowButton(radius: 12, selected: keeper == f.url)).card(12)
            .accessibilityAddTraits(keeper == f.url ? .isSelected : [])
        }
      }
      HStack {
        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
        Spacer()
        if let keep = pair.first(where: { $0.url == keeper }),
          let other = pair.first(where: { $0.url != keeper })
        {
          Button("Move Other to Trash…", systemImage: "trash", role: .destructive) {
            guard
              confirm(
                "Keep \(keep.name)?",
                "Move \(other.url.path) to Trash. Confirm that neither file is synced or managed.",
                "Move to Trash", destructive: true)
            else { return }
            dismiss()
            m.run("Rechecking duplicates") { c, db in
              let receipt = try verifyPair(other, keeper: keep, progress: c.tick)
              try c.tick(0, "Finishing")
              try db.save(receipt)
              let final = try trashDuplicate(receipt)
              try db.save(final)
              return "\(bytes(other.allocated)) sent to Trash · space pending"
            } done: {
              m.scan.files.removeAll { $0.id == other.id }
              m.duplicates = [:]
              m.route = .page(.activity)
            }
          }
        }
      }
    }.frame(width: 480).padding(25)
  }
}

private struct FileCleanupMenu: View {
  let compact: Bool
  @EnvironmentObject var m: Model
  @ObservedObject var hub = CloudHub.shared
  var body: some View {
    Menu {
      let options = hub.choices(m.picked, model: m, scope: m.roomScope, manual: true)
      if !options.isEmpty {
        Section("Copy or Move to Cloud") {
          ForEach(options) { option in
            let reason = option.reason ?? (bytes(option.available ?? 0) + " free")
            Button(option.account.name + " · " + reason, systemImage: "icloud.and.arrow.up") {
              hub.offload(m.picked, to: option.account, model: m)
            }.disabled(!option.allowed)
          }
        }
      }

      Button("Manage Cloud Drive…") { m.route = .page(.cloudDrive) }
    } label: {
      Label("Cloud", systemImage: "icloud.and.arrow.up")
    }
    .labelStyle(CompactLabel(iconOnly: compact)).fixedSize().help("Copy or move to cloud")
      .accessibilityLabel("Copy or move to cloud")
  }
}
