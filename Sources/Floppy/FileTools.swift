import Core
import SwiftUI

struct FileTools: View {
  @EnvironmentObject private var m: Model
  @Environment(\.dismiss) private var dismiss
  @ObservedObject private var hub = CloudHub.shared
  @StateObject private var search = SearchSession()
  @Local private var page: Model.ToolPage
  @Local private var selection = ToolSelection()
  @Local private var query = ""
  @Local private var note = ""
  @Local private var editor = false
  @Local private var sheet: ToolCommand?
  @AppStorage("wheelPreferences") private var preferences = Data()
  @AppStorage("recentCommands") private var recent = ""
  @FocusState private var focused: Bool
  private let urls: [URL]

  init(urls: [URL], page: Model.ToolPage = .actions) {
    self.urls = urls
    _page = Local(initialValue: page)
  }
  private var favorites: [String: [String]] {
    (try? JSONDecoder().decode([String: [String]].self, from: preferences)) ?? [:]
  }
  private var wheel: [ToolCommand] { selection.preferred(favorites) }
  private var pinned: [String] { favorites[selection.context.rawValue] ?? [] }
  private func save(_ names: [String]) {
    var values = favorites
    values[selection.context.rawValue] = names
    preferences = (try? JSONEncoder().encode(values)) ?? Data()
  }
  private var recentActions: [ToolCommand] {
    recent.components(separatedBy: "|").compactMap(ToolCommand.init(rawValue:))
  }
  private var matches: [ToolCommand] {
    let list = selection.available
    let ordered = recentActions.filter(list.contains) + list.filter { !recentActions.contains($0) }
    return ordered.filter { query.isEmpty || ($0.rawValue + " " + $0.effect).localizedCaseInsensitiveContains(query) }
  }
  private func select(_ urls: [URL]) {
    selection = ToolSelection(urls, excluded: m.storageExclusions)
    page = .actions
    query = ""
    editor = false
    note = ""
  }
  private func accept(_ items: [Item]) {
    guard items.allSatisfy({ $0.stamp.matches($0.url) }) else { note = "Selection changed. Refresh it first."; return }
    select(items.map(\.url))
  }
  private func finish(_ next: @escaping () -> Void) {
    m.afterTools = next
    m.panel = nil
  }
  private func apply(_ plan: FileActionPlan) {
    finish {
      guard m.storageExclusions == plan.excluded else { m.alert = "Scope changed. Review again."; return }
      m.route = .page(.activity)
      m.run(plan.operation.rawValue) { control, journal in
        try plan.perform(journal, progress: control.tick)
        return "\(plan.operation.rawValue) complete · check Activity"
      } done: {
        if let root = m.selectionRoot, plan.operation.moving,
           plan.rows.contains(where: { $0.file.url.within(root) || $0.target.within(root) }) {
          m.startScan(root, stay: true)
        }
      }
    }
  }
  private func run(_ command: ToolCommand) {
    let files = selection.files, urls = selection.urls, excluded = m.storageExclusions
    guard selection.available.contains(command) else { return }
    note = ""
    do {
      if ![.utilities, .name, .path, .reveal, .choose, .help, .find, .shelf].contains(command) {
        for file in files { try LocalSelection.validate(file, excluded: excluded) }
        if selection.context == .folder, let folder = urls.first {
          try LocalSelection.checkURL(folder, excluded: excluded, directory: true)
        }
      }
      recent = ([command] + recentActions.filter { $0 != command }.prefix(4)).map(\.rawValue).joined(separator: "|")
      switch command {
      case .choose:
        let chosen = choose("Quick Actions", files: true, multiple: true)
        if !chosen.isEmpty { select(chosen) }
      case .utilities: finish { m.panel = .utilities }
      case .find: page = .find
      case .shelf: page = .shelf
      case .add:
        try m.updateShelf(files)
        page = .shelf
      case .reveal: NSWorkspace.shared.activateFileViewerSelecting(urls)
      case .name, .path:
        let text = urls.map { command == .name ? $0.name : $0.path }.joined(separator: "\n")
        NSPasteboard.general.clearContents()
        note = NSPasteboard.general.setString(text, forType: .string) ? "Copied" : "Clipboard unavailable"
      case .look: if let file = files.first { Preview.shared.show(file.url) }
      case .terminal:
        guard let url = urls.first, let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal")
        else { throw Problem("Terminal unavailable.") }
        let folder = selection.context == .folder ? url : url.parent
        try LocalSelection.checkURL(folder, excluded: excluded, directory: true)
        NSWorkspace.shared.open([folder], withApplicationAt: app, configuration: .init()) { _, error in
          if let error { DispatchQueue.main.async { note = error.localizedDescription } }
        }
      case .scan, .compare:
        guard let folder = urls.first ?? choose("Scan").first else { return }
        finish { m.startScan(folder, focus: command == .compare ? .copies : nil) }
      case .organize:
        if selection.context == .folder, let folder = urls.first {
          finish { m.route = .page(.organize); m.startScan(folder, stay: true) }
        } else { sheet = command }
      case .backup:
        finish { if files.isEmpty { m.prepare(urls) } else { m.review(files) } }
      case .pin:
        guard let url = urls.first else { return }
        if let file = files.first {
          let drive = try Location(url.parent)
          finish { m.keep(file, drive) }
        } else {
          let drive = try Location(url)
          finish { m.pinFolder(drive) }
        }
      case .verify:
        let receipts = m.receipts
        finish {
          m.run("Verifying files") { c, db in
            for file in files {
              try LocalSelection.validate(file, excluded: excluded)
              let hash = try digest(file.url, progress: c.tick)
              try check(file.stamp.matches(file.url), "File changed while reading.")
              if let known = receipts.first(where: { $0.target == file.url && $0.outputUndone == nil }) {
                try check(hash == known.hash, "Contents differ from the previous receipt.")
              }
              try db.save(Receipt(source: file.url, target: file.url, before: file.stamp,
                after: file.stamp, hash: hash, kind: "Verification"))
            }
            return "Read \(files.count) files · SHA-256 in Activity"
          }
          m.route = .page(.activity)
        }
      case .share:
        guard let service = NSSharingService(named: .sendViaAirDrop), service.canPerform(withItems: urls)
        else { throw Problem("AirDrop is unavailable on this Mac.") }
        guard confirm("Share \(files.count) readable files?",
          "Choose a nearby recipient next. They can retain every file. You cannot revoke a copy.\n\n"
          + urls.map(\.path).joined(separator: "\n"), "Choose Recipient", cancelDefault: true) else { return }
        for file in files { try LocalSelection.validate(file, excluded: excluded) }
        service.perform(withItems: urls)
      case .restore: finish { m.panel = .restore }
      case .agents: finish { m.route = .page(.agents) }
      case .rules: finish { m.route = .page(.automations) }
      case .uninstall:
        guard m.apps.contains(where: { $0.id.path == urls.first?.path }) else {
          throw Problem("Choose an installed application listed in Applications.")
        }
        sheet = command
      default: sheet = command
      }
    } catch { note = error.localizedDescription }
  }

  @ViewBuilder private func panel(_ command: ToolCommand) -> some View {
    let files = selection.files
    switch command {
    case .copy, .move, .duplicate, .zip, .rename:
      if let op = operation(command) { FileActionReview(operation: op, files: files, apply: apply) }
    case .uninstall:
      if let app = m.apps.first(where: { $0.id.path == selection.urls.first?.path }) { RemovalReview(app: app) }
    case .studio, .docs, .redact, .recipes:
      StudioPanel(files: files, command: command)
    case .sample: CleanupWalkthrough()
    case .help: Help()
    case .details: if let file = files.first { Inspector(f: file) }
    case .fit: if let file = files.first { ImageExport(file: file) }
    case .encrypt: if let file = files.first { SharePanel(file: file) }
    case .organize: if let file = files.first { Tidy(files: files, root: file.url.parent) }
    case .cloud:
      if let file = files.first {
        QuickActions(hub: hub, file: file, selection: files) { action in
          sheet = nil
          switch action {
          case .cloud: finish { m.route = .page(.cloudDrive) }
          case .inspect: sheet = .details
          case .copy: finish { m.review(files) }
          case .offload(let account):
            guard let root = Self.root(files, model: m) else { note = "Review the source folder again."; return }
            finish { hub.offload(files, to: account, model: m, explicitRoot: root) }
          }
        }
      }
    default: EmptyView()
    }
  }
  static func root(_ files: [Item], model: Model) -> URL? {
    if let root = model.selectionRoot, files.allSatisfy({ $0.url.within(root) }) { return root }
    guard let folder = files.first?.url.parent, files.allSatisfy({ $0.url.parent == folder }) else { return nil }
    return folder
  }
  private func operation(_ action: ToolCommand) -> FileActionPlan.Operation? {
    switch action {
    case .copy: .copy
    case .move: .move
    case .rename: .rename
    case .duplicate: .duplicate
    case .zip: .zip
    default: nil
    }
  }

  private var commandList: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 7) {
        Image(systemName: "magnifyingglass").foregroundStyle(FloppyStyle.muted)
        TextField("Search actions", text: $query).textFieldStyle(.plain).focused($focused)
          .onSubmit { if let first = matches.first, !editor { run(first) } }
        if !query.isEmpty {
          Button("Clear search", systemImage: "xmark.circle.fill") { query = ""; focused = true }
            .buttonStyle(.plain).labelStyle(.iconOnly).foregroundStyle(FloppyStyle.muted)
        }
      }.padding(.horizontal, 10).frame(height: 30).glassPlate(15)
      HStack {
        Text(editor ? "Pin up to 8 in order" : "Available actions").font(.headline)
        Spacer()
        if editor { Button("Reset") { save([]) } }
        Button(editor ? "Done" : "Edit wheel") { editor.toggle() }
      }.controlSize(.small)
      ScrollView {
        VStack(spacing: 3) {
          ForEach(matches) { action in
            let index = pinned.firstIndex(of: action.rawValue)
            Button {
              if editor {
                if index != nil { save(pinned.filter { $0 != action.rawValue }) }
                else if pinned.count < 8 { save(pinned + [action.rawValue]) }
              } else { run(action) }
            } label: {
              HStack(spacing: 10) {
                Tile(icon: action.symbol, color: FloppyStyle.jade, size: 23)
                Text(action.rawValue).lineLimit(1)
                Spacer()
                if editor {
                  if let index { Text("\(index + 1)").monospacedDigit() }
                  Image(systemName: index == nil ? "star" : "star.fill")
                } else if recentActions.contains(action) {
                  Text("Recent").font(.caption).foregroundStyle(FloppyStyle.muted)
                }
              }.padding(.vertical, 5).padding(.horizontal, 7).contentShape(Rectangle())
            }.buttonStyle(RowButton(selected: editor && index != nil)).help(action.effect)
              .disabled(editor && pinned.count >= 8 && index == nil)
          }
          if matches.isEmpty { Text("No matching actions").foregroundStyle(.secondary) }
        }.padding(4)
      }.scrollWhenNeeded().card(12)
    }
  }
  private var actions: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Text(selection.title).font(.title3.bold()).lineLimit(1).truncationMode(.middle)
          .help(selection.urls.map(\.path).joined(separator: "\n"))
        Spacer()
        if !selection.files.isEmpty { Button("Cloud space…", systemImage: "icloud") { run(.cloud) } }
        if !selection.urls.isEmpty { Button("Clear") { select([]) } }
      }
      HStack(spacing: 16) {
        let label = selection.files.count == 1 ? bytes(selection.files[0].size)
          : selection.urls.count > 1 ? "\(selection.urls.count) items" : selection.context.rawValue
        CommandWheel(commands: wheel, label: label, run: run) { dismiss() }
        Divider()
        commandList
      }
    }.dropDestination(for: URL.self) { urls, _ in select(urls); return true }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Picker("Tools", selection: Binding(get: { page }, set: { next in
          if page == .find && next != .find && search.busy &&
              confirm("Abort file search?", "Keep searching in the background or discard unfinished results.",
                      "Abort Search", destructive: true, cancelLabel: "Continue in Background") {
            search.forget()
          }
          page = next
        })) {
          ForEach(Model.ToolPage.allCases, id: \.self) { item in Text(item.rawValue) }
        }.utilitySelector().fixedSize()
        Spacer()
        Button("Choose…", systemImage: "folder") { run(.choose) }.glassAction()
        Button("Help", systemImage: "questionmark.circle") { run(.help) }.labelStyle(.iconOnly)
      }
      Divider()
      Group {
        switch page {
        case .actions: actions
        case .shelf: FileShelf(use: accept)
        case .find:
          SearchPane(session: search, hub: hub, chooseFiles: accept) { file in
            if confirm("Open \(file.name)?",
              "Finder may download up to \(bytes(file.size)) for this file. Allow additional space for the opening app.",
              "Open", cancelDefault: true) { finish { hub.openResult(file.id) } }
          }
        }
      }.frame(maxWidth: .infinity, maxHeight: .infinity)
      Divider()
      HStack {
        Text(note.isEmpty ? hint : note).font(.callout).foregroundStyle(FloppyStyle.muted).lineLimit(2)
          .help(note.isEmpty ? hint : note)
        Spacer()
        Button("Close") {
          if !search.busy || confirm("Abort file search?", "Unfinished results will be discarded.", "Abort and Close", destructive: true) {
            dismiss()
          }
        }.keyboardShortcut(.cancelAction).glassAction()
      }
    }.padding(20).frame(width: 712, height: 502)
      .onAppear {
        selection = ToolSelection(urls, excluded: m.storageExclusions)
        focused = page == .actions
        if let requested = m.dropReview {
          m.dropReview = nil
          if let action = ToolCommand(rawValue: requested), operation(action) != nil,
             selection.available.contains(action) { sheet = action }
        }
      }
      .onChange(of: page) { note = ""; focused = page == .actions }
      .onChange(of: m.busy) { if m.busy != nil { dismiss() } }
      .onChange(of: hub.searchableAccounts.map(\.id)) { if search.remote { search.forget() } }
      .onChange(of: m.storageExclusions) { search.forget(); select([]) }
      .interactiveDismissDisabled(search.busy)
      .onDisappear { search.forget() }
      .sheet(item: $sheet) { command in panel(command).sheetStyle() }
  }
  private var hint: String {
    switch page {
    case .find: "Download sources come from file metadata. Missing sources stay Unknown."
    case .shelf: "Drag a file out or select items for Quick Actions. Minus removes the reference."
    case .actions: selection.warning.isEmpty ? "Drop files here or search for an action. Escape closes this panel." : selection.warning
    }
  }
}
