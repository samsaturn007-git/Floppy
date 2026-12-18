import Combine
import Core
import PDFKit
import SwiftUI

struct FileBrowser: View {
  @EnvironmentObject var m: Model
  let organize: Bool
  @Local var sort = [KeyPathComparator(\Item.allocated, order: .reverse)]
  @Local var filter = "All"
  @Local var tidy = false
  @Local var inspect: Item?
  @Local var pair = false
  @Local var insights = false
  @Local private var compact = false

  @AppStorage("watchRoot") var watched = ""
  @Local var tick = Timer.publish(every: 45, on: .main, in: .common).autoconnect()
  @Local var filtered = [Item]()
  @Local var update: Task<Void, Never>?
  func applyFilter() {
    update?.cancel()
    let query = FileQuery(m.query)
    let filter = filter
    let files = m.scan.files
    let sort = sort
    let groups = m.duplicates
    update = Task.detached {
      let matching = files.filter { f in
        (filter == "All" || filter == f.category
          || (filter == "Duplicates" && groups[f.url] != nil)
          || (filter == "Large" && f.size >= 100_000_000)) && query.matches(f)
      }
      guard !Task.isCancelled else { return }
      let ordered = matching.sorted(using: sort)
      await MainActor.run { if !Task.isCancelled { self.filtered = ordered } }
    }
  }
  var total: Int64 {
    var seen = Set<String>()
    return m.picked.reduce(0) { sum, f in
      sum + (seen.insert(f.stamp.key).inserted ? f.allocated : 0)
    }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if m.selectionRoot == nil {
        StartPanel(
          title: organize ? "Organize a folder" : "Find space to reclaim",
          detail: organize
            ? "Group files by type, year or a custom rule. Preview every name and location before moving files."
            : "Scan for large files and exact duplicates. A scan only reads file information and leaves your files in place.",
          icon: organize ? "folder.badge.gearshape" : "sparkles",
          color: organize ? FloppyStyle.violet : FloppyStyle.blue
        ) {
          Button("Choose Folder…", systemImage: "folder") {
            filter = "All"
            m.chooseScan()
          }
          .buttonStyle(.borderedProminent)
          if !organize {
            Menu("Plan a Migration") {
              Button("Desktop…") { m.migrate(.desktopDirectory) }
              Button("Documents…") { m.migrate(.documentDirectory) }
              Button("Downloads…") { m.migrate(.downloadsDirectory) }
            }.fixedSize()
          }
        }.disabled(m.busy != nil)
      } else if let root = m.selectionRoot {
        let layout =
          compact && !organize
          ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
          : AnyLayout(HStackLayout(spacing: 12))
        layout {
          HStack {
            Button("Choose Folder…", systemImage: "folder") {
              filter = "All"
              m.chooseScan()
            }.buttonStyle(.borderedProminent).fixedSize()
            Text(root.name).lineLimit(1).truncationMode(.middle).help(root.path)
            Spacer(minLength: 0)
            Button("Rescan", systemImage: "arrow.clockwise") { m.startScan(root) }
              .labelStyle(.iconOnly).help("Rescan folder")
          }
          HStack {
            if organize {
              Toggle(
                "Watch while open",
                isOn: Binding(
                  get: { watched == root.path }, set: { watched = $0 ? root.path : "" }))
            } else {
              Button("Largest Folders") { insights = true }
              Button("Find Duplicates", systemImage: "doc.on.doc") {
                if confirm(
                  "Compare contents?",
                  "Reads file bodies and can download cloud files. No items are removed.", "Compare"
                ) {
                  filter = "Duplicates"
                  m.notice = nil
                  m.findDuplicates()
                }
              }
            }
          }.fixedSize()
        }.disabled(m.busy != nil).padding(.horizontal, 20).padding(.vertical, 12)
        if !organize { CategoryBar(files: m.scan.files, filter: $filter) }
        if filter == "Duplicates" {
          Text("Select two files from the same match group to choose a keeper.").font(.callout)
            .foregroundStyle(.secondary).padding(.horizontal, 20)
        }
        HStack {
          Picker("Show", selection: $filter) {
            ForEach(
              ["All", "Large", "Duplicates"] + Set(m.scan.files.map(\.category)).sorted(),
              id: \.self
            ) { Text($0) }
          }.frame(width: 200)
          Spacer()
          Text("\(filtered.count) of \(m.scan.files.count) files · \(m.scan.skipped) skipped")
            .foregroundStyle(
              .secondary)
        }.padding(.horizontal, 20).padding(.vertical, 10)
        Table(filtered, selection: $m.selected, sortOrder: $sort) {
          TableColumn("Name", value: \.name) { f in
            Label {
              VStack(alignment: .leading) {
                Text(f.name).lineLimit(1).truncationMode(.middle)
                if compact {
                  let date = f.used?.formatted(date: .numeric, time: .omitted) ?? "unknown"
                  Text("\(f.category) · Accessed \(date)")
                    .lineLimit(1).font(.caption).foregroundStyle(.secondary)
                }
              }
            } icon: {
              Image(systemName: "doc")
            }.help(f.url.path)
          }.width(min: 130)
          if !compact {
            TableColumn("Kind", value: \.category).width(min: 70, ideal: 95)
            TableColumn("Accessed", value: \.date) { f in
              Text(f.used?.formatted(date: .abbreviated, time: .omitted) ?? "Unknown")
            }.width(min: 70, ideal: 108)
          }
          TableColumn("Allocated", value: \.allocated) { f in
            Text(bytes(f.allocated)).monospacedDigit()
          }.width(min: 75, ideal: 85, max: 104)
          TableColumn("Review", value: \.recommendation) { f in
            Text(m.duplicates[f.url].map { "Match group \($0)" } ?? f.recommendation)
              .foregroundStyle(.secondary)
          }.width(min: 96, ideal: 125, max: 160)
        }.contextMenu(forSelectionType: URL.self) { ids in
          if let u = ids.first {
            Button("Quick Look") { Preview.shared.show(u) }
            Button("Reveal in Finder") { reveal(u) }
            Button("Inspect") { inspect = m.scan.files.first { $0.url == u } }
            Button("Review Copy…") { m.review(m.scan.files.filter { ids.contains($0.url) }) }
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
          if filtered.isEmpty && m.busy == nil {
            VStack(spacing: 10) {
              Text(m.scan.files.isEmpty ? "No supported files found" : "No matching files").font(
                .headline)
              if !m.scan.files.isEmpty {
                Button("Show All Files") {
                  filter = "All"
                  m.query = ""
                }
              }
            }
          }
        }
        HStack {
          VStack(alignment: .leading) {
            Text("\(m.picked.count) selected · \(bytes(total)) allocated").font(.headline)
            Text("Estimated allocation · copies keep originals").foregroundStyle(.secondary).font(
              .callout)
          }
          Spacer()
          if filter == "Duplicates" && m.picked.count == 2
            && m.duplicates[m.picked[0].id] == m.duplicates[m.picked[1].id]
          {
            Button("Review Pair…") { pair = true }
          }
          Button("Inspect") { inspect = m.picked.first }.disabled(m.picked.count != 1)
          Button(organize ? "Preview Changes" : "Review Copy") {
            if organize { tidy = true } else { m.review(m.picked) }
          }.buttonStyle(.borderedProminent).disabled(m.picked.isEmpty || m.busy != nil)
        }.padding(16).background(FloppyStyle.surface)
      }
    }
    .onGeometryChange(for: Bool.self) {
      $0.size.width < 660
    } action: {
      compact = $0
    }
    .onAppear { applyFilter() }
    .onChange(of: m.selectionRoot) {
      filter = "All"
      applyFilter()
    }
    .onDisappear { update?.cancel() }
    .onChange(of: m.scan.files.count) { applyFilter() }
    .onChange(of: m.duplicates) { applyFilter() }
    .onChange(of: sort) { applyFilter() }
    .onChange(of: filter) {
      m.selected = []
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
    .sheet(item: $inspect) { f in Inspector(f: f) }
    .sheet(isPresented: $insights) { StorageInsights(files: m.scan.files) }
    .sheet(isPresented: $pair) { DuplicatePair(pair: m.picked) }
    .sheet(isPresented: $tidy) {
      if let root = m.selectionRoot { Tidy(files: m.picked, root: root) }
    }
  }
}
struct CategoryBar: View {
  let files: [Item]
  @Binding var filter: String
  let colors: [Color] = [
    .blue, .purple, .orange, .teal, .pink, .indigo, .mint, .cyan, .brown, .gray,
  ]
  var body: some View {
    var seen = Set<String>()
    let groups = Dictionary(
      grouping: files.filter { seen.insert($0.stamp.key).inserted }, by: { $0.category }
    ).mapValues {
      $0.reduce(Int64(0)) { $0 + $1.allocated }
    }
    let names = groups.keys.sorted { groups[$0]! > groups[$1]! }
    let sum = Double(max(1, groups.values.reduce(0, +)))
    VStack(alignment: .leading, spacing: 8) {
      GeometryReader { geo in
        HStack(spacing: 0) {
          ForEach(names.indices, id: \.self) { i in
            let name = names[i]
            colors[i % colors.count].frame(width: geo.size.width * Double(groups[name]!) / sum)
              .onTapGesture { filter = name }.help(name + " · " + bytes(groups[name]!))
          }
        }.clipShape(Capsule())
      }.frame(height: 12)
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 16) {
          ForEach(names.indices, id: \.self) { i in
            Button {
              filter = filter == names[i] ? "All" : names[i]
            } label: {
              HStack(spacing: 4) {
                Circle().fill(colors[i % colors.count]).frame(width: 8)
                Text(names[i] + " " + bytes(groups[names[i]]!)).font(.callout)
              }.padding(.vertical, 5).padding(.horizontal, 9)
                .background(
                  filter == names[i] ? colors[i % colors.count].opacity(0.15) : FloppyStyle.surface,
                  in: Capsule())
            }.buttonStyle(.plain)
          }
        }
      }
    }.padding(.horizontal, 20)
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
        Text(f.name).font(.title2.bold())
        Text(f.url.path).textSelection(.enabled)
        Text("\(f.category) · \(bytes(f.size)) logical · \(bytes(f.allocated)) allocated")
        Text("Modified \(f.stamp.date.formatted()) · \(f.recommendation)")
        if noText { Text("No readable text found.") }
        if let latest = m.receipts.first(where: {
          $0.source.path == f.url.path || $0.target.path == f.url.path
        }) {
          Text("Last verified " + latest.time.formatted() + " · " + latest.kind)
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
        if !excerpt.isEmpty { Text(excerpt).textSelection(.enabled) }
      }
      HStack {
        if ["pdf", "txt", "md", "csv", "png", "jpg", "heic", "jpeg", "tiff"].contains(
          f.url.pathExtension.lowercased())
        {
          Button(loading ? "Reading…" : "Read Text") {
            loading = true
            Task {
              let file = f.url
              let text = await Task.detached { (try? Excerpts.read(file)) ?? "" }.value
              excerpt = text.isEmpty ? "" : text
              loading = false
              noText = text.isEmpty
            }
          }.disabled(loading)
        }
        if !f.linked && !f.url.isSync && !["Developer", "Caches & logs"].contains(f.category) {
          Button("Rename…") { naming = true }
        }
        Button("Quick Look") { Preview.shared.show(f.url) }
        Button("Show in Finder") { reveal(f.url) }
        Spacer()
        Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
      }
    }.padding(24).frame(width: 560)
      .sheet(isPresented: $naming) { NameEditor(f: f, excerpt: excerpt) }
      .onChange(of: m.busy) {
        if m.busy == "Renaming" {
          naming = false
          dismiss()
        }
      }
  }
}
struct Tidy: View {
  let files: [Item], root: URL
  @EnvironmentObject var m: Model
  @Environment(\.dismiss) var dismiss
  @Local var mode = "Kind"
  @Local var prefix = ""
  @Local var keyword = ""
  @Local var folder = "Sorted"
  @Local var ext = ""
  @Local var rule = ""
  @Local var ruleError = ""
  func interpret() {
    do {
      let move = try MoveRule(rule, root: root)
      ext = move.ext
      keyword = move.keyword
      folder = move.folder
      mode = "Custom"
      ruleError = "Applied to selected files in " + root.name + ". Review the matches below."
    } catch { ruleError = error.localizedDescription }
  }
  var matches: [Item] {
    files.filter {
      !$0.linked && !$0.url.isSync && !["Developer", "Caches & logs"].contains($0.category)
        && (keyword.isEmpty || $0.name.localizedCaseInsensitiveContains(keyword))
        && (ext.isEmpty || $0.url.pathExtension.lowercased() == ext.lowercased())
    }
  }
  func path(_ f: Item) -> String {
    let dir =
      mode == "Kind"
      ? f.category
      : mode == "Year" ? String(Calendar.current.component(.year, from: f.stamp.date)) : folder
    return dir + "/" + prefix + f.name
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      SheetBody(spacing: 10) {
        Text("Preview organization").font(.title2.bold())
        Text(
          "Local rules · excludes linked files, known sync folders and tool data. Occupied names are numbered."
        ).fixedSize(horizontal: false, vertical: true)
        HStack {
          TextField("Move PDF invoices to Accounts", text: $rule)
          Button("Use Rule") { interpret() }.disabled(rule.isEmpty)
        }
        if !ruleError.isEmpty { Text(ruleError).font(.caption) }
        HStack {
          TextField("Name contains", text: $keyword)
          TextField("Extension", text: $ext)
        }
        Picker("Group by", selection: $mode) {
          ForEach(["Kind", "Year", "Custom"], id: \.self) { Text($0) }
        }.pickerStyle(.segmented)
        if mode == "Custom" { TextField("Folder", text: $folder) }
        TextField("Optional filename prefix", text: $prefix)
        List(matches) { f in
          VStack(alignment: .leading) {
            Text(f.relative).foregroundStyle(.secondary)
            Text("→ " + path(f))
          }
        }.frame(height: 120)
      }
      HStack {
        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
        Spacer()
        Button(matches.count == 1 ? "Move 1 File" : "Move \(matches.count) Files") {
          let pairs = matches.map { ($0, path($0)) }
          dismiss()
          m.run("Organizing") { c, db in
            for (f, path) in pairs {
              try c.tick(0, "Moving")
              let dest = try root.safeChild(path, makeParents: true)
              if dest.standardizedFileURL.path != f.url.standardizedFileURL.path {
                _ = try MoveIntent.move(f, to: dest, db: db, progress: c.tick)
              }
            }
            return "Organization complete · undo in Activity"
          } done: {
            m.scan = Scan()
            m.selectionRoot = nil
            m.route = .page(.activity)
          }
        }.disabled(
          matches.isEmpty || prefix.contains("/")
            || (mode == "Custom" && (folder.isEmpty || folder.contains("/"))))
      }
    }.padding(24).frame(width: 530)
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
        Text("Choose a keeper").font(.title2.bold())
        Text(
          "Keep one local file. The other goes to Mac Trash after both files are compared again. Deleting from a sync folder may remove files elsewhere."
        )
        ForEach(pair) { f in
          Button {
            keeper = f.url
          } label: {
            HStack {
              Image(systemName: keeper == f.url ? "checkmark.circle.fill" : "circle").foregroundStyle(
                Color.accentColor)
              VStack(alignment: .leading) {
                Text(f.url.path).fixedSize(horizontal: false, vertical: true)
                Text(bytes(f.size) + " · " + f.stamp.date.formatted()).foregroundStyle(.secondary)
              }
              Spacer()
            }.padding(12).card()
          }.buttonStyle(.plain)
        }
      }
      HStack {
        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
        Spacer()
        if let keep = pair.first(where: { $0.url == keeper }),
          let other = pair.first(where: { $0.url != keeper })
        {
          Button("Move Other to Trash…", role: .destructive) {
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
