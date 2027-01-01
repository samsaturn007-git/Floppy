import Core
import SwiftUI

/// Search grants are deliberately per-sheet. No body, thumbnail or query is written to the journal.
@MainActor final class SearchSession: ObservableObject {
  @Published var library = SearchLibrary()
  @Published var folder: URL?
  @Published var contents = false
  @Published var status = ""
  @Published var busy = false
  @Published var fraction: Double?
  @Published var selected = Set<String>()
  @Published var filters = SearchFilters()
  @Published var query = ""
  @Published var remote = false
  @Published var sample = false
  @Published var practiceShelf = Set<String>()
  @Published var practiceMoved = Set<String>()
  func practice() {
    forget()
    sample = true
    let lastWeek = SearchFilters.parse("last week").through ?? Date()
    library.hits = [
      SearchHit(sample: "Screenshot 12.png", source: "Unknown", text: "Northwind receipt", date: Date(), size: 820_000),
      SearchHit(sample: "Project.pdf", source: "WhatsApp", text: "Northwind estimate", date: lastWeek, size: 1_230_000),
      SearchHit(sample: "Itinerary.pdf", source: "Gmail", text: "Train booking", date: lastWeek, size: 375_000),
    ]
    status = "Sample · Try Northwind or PDFs from WhatsApp last week"
  }
  private var generation = UUID()
  private var task: Task<Void, Never>?
  func forget() {
    generation = UUID()
    fraction = nil
    task?.cancel()
    task = nil
    library = SearchLibrary()
    folder = nil
    contents = false
    remote = false
    practiceShelf = []
    practiceMoved = []
    sample = false
    selected = []
    filters = SearchFilters()
    query = ""
    status = ""
    busy = false
  }

  func load(_ url: URL, read: Bool, excluded: Set<String>) {
    forget()
    folder = url
    contents = read
    busy = true
    status = read ? "Reading local text…" : "Checking filenames…"
    let token = generation
    let report: (Double?, String) -> Void = { [weak self] value, text in
      DispatchQueue.main.async {
        guard let self, self.generation == token, self.busy else { return }
        self.fraction = value
        self.status = text
      }
    }
    let meter = ScanMeter { report($0.fraction, "Finding files · " + $0.status) }
    task = Task.detached(priority: .background) { [weak self] in
      do {
        let result = try SearchLibrary.load(url, contents: read, excluded: excluded, meter: meter, checked: { done, total in
          report(Double(done) / Double(total), "Indexing · \(done) of \(total) files")
        })
        await self?.finish(result, token: token, status: "\(result.skipped) skipped"
          + (read ? " · \(result.read) with text · \(result.unreadable) unreadable or over limit" : " · Names and source only"))
      } catch {
        await self?.finish(SearchLibrary(), token: token, status: error.localizedDescription)
      }
    }
  }

  func loadNames(_ hub: CloudHub) {
    forget()
    remote = true
    busy = true
    let token = generation, search = CloudSearch(disk: hub.disk)
    let allowed = Dictionary(uniqueKeysWithValues: hub.searchableAccounts.map { ($0.id, $0.displayName) })
    let age = hub.lastIndex?.formatted() ?? "unknown"
    task = Task.detached(priority: .background) { [weak self] in
      do {
        var rows = SearchLibrary()
        for file in try search.load() {
          try Task.checkCancellation()
          if let account = allowed[file.account], DriveFile.allowed(file.relative) {
            rows.hits.append(SearchHit(file, account: account))
          }
        }
        await self?.finish(rows, token: token, status: "Cached names · last index " + age + " · dates unavailable")
      } catch {
        await self?.finish(SearchLibrary(), token: token, status: "Refresh Spotlight in Cloud Drive.")
      }
    }
  }

  private func finish(_ result: SearchLibrary, token: UUID, status: String) {
    guard generation == token else { return }
    library = result
    self.status = status
    busy = false
    task = nil
  }
}

struct SearchPane: View {
  @EnvironmentObject private var m: Model
  @ObservedObject var session: SearchSession
  @ObservedObject var hub: CloudHub
  let chooseFiles: ([Item]) -> Void
  let openRemote: (DriveFile) -> Void
  @Local private var grid = false
  @Local private var literal = false
  @Local private var dates = false
  @Local private var size = false
  @FocusState private var typing: Bool

  private func parse() {
    session.filters = literal ? SearchFilters(words: session.query) : .parse(session.query)
    session.selected = []
  }
  private func canReplaceSearch() -> Bool {
    !session.busy || confirm("Abort file search?", "Unfinished search results will be discarded.",
                             "Abort Search", destructive: true)
  }
  private var access: some View {
    HStack {
      Button(session.folder == nil ? "Choose folder…" : "Change folder…", systemImage: "folder") {
        if let root = choose("Search Here").first, canReplaceSearch() {
          session.load(root, read: false, excluded: m.storageExclusions)
        }
      }
      if let root = session.folder {
        Text(root.name).help(root.path).lineLimit(1).truncationMode(.middle)
        Toggle("Local text & OCR", isOn: Binding(get: { session.contents }, set: { value in
          if canReplaceSearch() { session.load(root, read: value, excluded: m.storageExclusions) }
        })).help("Read up to 200 local images, PDFs and text files. Close or forget the folder to clear all results.")
      }
      Spacer()
      if !hub.searchableAccounts.isEmpty {
        Button("Cloud names") { if canReplaceSearch() { session.loadNames(hub) } }.disabled(session.remote)
      }
      if session.sample {
        Button("Reset sample") { session.practice() }
        Button("Exit sample") { session.forget() }
      } else if session.remote || session.folder != nil {
        Button(session.busy ? "Cancel" : "Forget", systemImage: "xmark") {
          if canReplaceSearch() { session.forget() }
        }
          .help("Revoke search access and clear results")
      } else {
        Button("Try sample") { session.practice() }
      }
    }
  }
  private var filters: some View {
    HStack(spacing: 8) {
      Menu {
        Button("All kinds") { session.filters.kind = "" }
        ForEach(SearchFilters.kinds, id: \.self) { kind in Button(kind) { session.filters.kind = kind } }
      } label: { Text(session.filters.kind.isEmpty ? "Kind" : session.filters.kind) }.fixedSize()
      let sources = Set(session.library.hits.map(\.source)).union(["Unknown"]).sorted()
      Menu {
        Button("All sources") { session.filters.source = "" }
        ForEach(sources, id: \.self) { source in
          Button(source) { session.filters.source = source }
        }
      } label: {
        Text(session.filters.source.isEmpty ? "Source" : session.filters.source).lineLimit(1)
      }.frame(maxWidth: 145)
      Button(dateLabel) { dates = true }.popover(isPresented: $dates) { dateEditor }
      Button(sizeLabel) { size = true }.popover(isPresented: $size) {
        VStack(alignment: .leading) {
          Text("Size in MB").font(.headline)
          TextField("Larger than", text: $session.filters.minimum)
          TextField("Smaller than", text: $session.filters.maximum)
          Button("Any size") { session.filters.minimum = ""; session.filters.maximum = ""; size = false }
        }.padding().frame(width: 210)
      }
      Spacer()
      Button("Reset") { session.query = ""; session.filters = SearchFilters(); literal = false }
      Picker("View", selection: $grid) {
        Image(systemName: "list.bullet").tag(false).accessibilityLabel("List")
        Image(systemName: "square.grid.2x2").tag(true).accessibilityLabel("Grid")
      }.pickerStyle(.segmented).labelsHidden().fixedSize()
    }.controlSize(.small)
  }
  private var dateLabel: String {
    guard let from = session.filters.from, let to = session.filters.through else { return "Modified" }
    return from.formatted(.dateTime.month().day()) + " – " + to.formatted(.dateTime.month().day())
  }
  private var sizeLabel: String {
    let a = session.filters.minimum, b = session.filters.maximum
    return a.isEmpty && b.isEmpty ? "Size" : ((a.isEmpty ? "" : ">\(a)") + (b.isEmpty ? "" : " <\(b)") + " MB")
  }
  private var dateEditor: some View {
    VStack(alignment: .leading) {
      Text("Modified · " + TimeZone.current.identifier).font(.headline)
      DatePicker("From", selection: Binding(get: { session.filters.from ?? Date() }, set: {
        session.filters.from = Calendar.current.startOfDay(for: $0)
        if session.filters.through == nil { session.filters.through = Calendar.current.startOfDay(for: $0) }
      }), displayedComponents: .date)
      DatePicker("Through", selection: Binding(get: { session.filters.through ?? Date() }, set: {
        session.filters.through = Calendar.current.startOfDay(for: $0)
        if session.filters.from == nil { session.filters.from = Calendar.current.startOfDay(for: $0) }
      }), displayedComponents: .date)
      HStack {
        Button("Last 7 days") {
          let recent = SearchFilters.parse("last 7 days")
          session.filters.from = recent.from
          session.filters.through = recent.through
          dates = false
        }
        Button("Any date") { session.filters.from = nil; session.filters.through = nil; dates = false }
      }
    }.padding()
  }
  private func row(_ hit: SearchHit) -> some View {
    let active = session.selected.contains(hit.id)
    return Button {
      if let remote = hit.remote { openRemote(remote) }
      else if active { session.selected.remove(hit.id) }
      else { session.selected.insert(hit.id) }
    } label: {
      HStack(spacing: 10) {
        Image(systemName: hit.remote == nil ? (active ? "checkmark.circle.fill" : "circle") : "icloud")
          .foregroundStyle(active ? FloppyStyle.link : FloppyStyle.muted)
        VStack(alignment: .leading, spacing: 3) {
          Text(hit.name).lineLimit(1).truncationMode(.middle).fontWeight(.medium)
          Text(hit.source + " · " + hit.kind + " · " + bytes(hit.size))
            .font(.caption).foregroundStyle(FloppyStyle.muted).lineLimit(1)
        }
        Spacer(minLength: 0)
        if session.practiceMoved.contains(hit.id) {
          Text("Filed").foregroundStyle(FloppyStyle.link)
        } else if session.practiceShelf.contains(hit.id) {
          Image(systemName: "tray.full").accessibilityLabel("On sample shelf")
        }
        if !grid, let date = hit.date { Text(date.formatted(date: .abbreviated, time: .omitted)).font(.callout) }
        if hit.remote != nil { Image(systemName: "arrow.up.right") }
      }.padding(9).contentShape(Rectangle())
    }.buttonStyle(RowButton(selected: active)).card(10)
      .help(hit.file?.url.path ?? hit.remote?.relative ?? "")
      .accessibilityAddTraits(active ? .isSelected : [])
  }
  var body: some View {
    let hits = session.library.hits.filter { session.filters.matches($0) }
    let picked = hits.filter { session.selected.contains($0.id) }.compactMap(\.file)
    VStack(alignment: .leading, spacing: 10) {
      access
      HStack {
        TextField("Try “PDFs from WhatsApp last week”", text: $session.query)
          .textFieldStyle(.roundedBorder).focused($typing).onChange(of: session.query) { parse() }
        Toggle("Literal", isOn: $literal).onChange(of: literal) { parse() }
      }
      filters
      if session.busy {
        ScanArtwork(fraction: session.fraction).frame(width: 222, height: 222).scaleEffect(0.68).frame(height: 158)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else if session.folder == nil && !session.remote && !session.sample {
        ContentUnavailableView("Find files on this Mac", systemImage: "text.viewfinder",
          description: Text("Choose a folder to browse recent files and download sources. Turn on text recognition to search inside screenshots, text and PDFs. Closing these tools clears your search."))
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else if hits.isEmpty {
        ContentUnavailableView(session.filters.valid ? "No matching files" : "Check the date or size range",
                               systemImage: "magnifyingglass").frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        ScrollView {
          LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: grid ? 3 : 1), spacing: 6) {
            ForEach(hits) { hit in row(hit) }
          }.padding(2)
        }.scrollWhenNeeded()
      }
      HStack {
        Text(session.busy ? session.status : "\(hits.count) files" + (session.status.isEmpty ? "" : " · " + session.status)).font(.caption).foregroundStyle(FloppyStyle.muted)
          .lineLimit(2).help(session.status)
        Spacer()
        if session.sample {
          if session.practiceMoved.isEmpty {
            Button("Add to sample shelf") {
              session.practiceShelf.formUnion(session.selected)
              session.selected = []
            }.disabled(session.selected.isEmpty)
            Button("Review move…") {
              let paths = session.library.hits.filter { session.practiceShelf.contains($0.id) }
                .map { $0.id + " → Filed/" + $0.name }.joined(separator: "\n")
              if confirm("Move sample files?", paths, "Move Samples", cancelDefault: true) {
                session.practiceMoved = session.practiceShelf
                session.practiceShelf = []
              }
            }.disabled(session.practiceShelf.isEmpty)
          } else {
            Button("Undo sample move") {
              session.practiceShelf = session.practiceMoved
              session.practiceMoved = []
            }
          }
        } else if !session.remote {
          Button("Preview") { if let item = picked.first, item.stamp.matches(item.url) { Preview.shared.show(item.url) } }
            .disabled(picked.count != 1)
          Button("Actions (\(picked.count))") { chooseFiles(picked) }.disabled(picked.isEmpty)
            .buttonStyle(WorkspaceAction())
        }
      }
    }
    .onAppear { typing = true }
    .onChange(of: session.filters) { session.selected = [] }
  }
}
