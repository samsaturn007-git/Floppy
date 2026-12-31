import Core
import FoundationModels
import SwiftUI

/// A draft is local to the preview or the active Downloads review. Never persist an excerpt.
struct OrganizationChange: Identifiable {
  let file: Item
  var id: URL { file.id }
  var folder: String
  var title: String
  var included = true
  var basis = "File details"
  var original: String { file.url.deletingPathExtension().name }
  var suffix: String { file.url.pathExtension.isEmpty ? "" : "." + file.url.pathExtension }
  var filename: String { title + suffix }
  var relative: String { folder + "/" + filename }
  var changed: Bool { relative != file.relative }

  init(_ file: Item) {
    self.file = file
    folder = NamingIdeas.folder(for: file)
    title = file.url.deletingPathExtension().name
  }

  private static func component(_ name: String) -> Bool {
    !name.isEmpty && !name.hasPrefix(".") && name.utf8.count <= 255
      && name == name.trimmingCharacters(in: .whitespacesAndNewlines)
      && name.rangeOfCharacter(from: .controlCharacters.union(CharacterSet(charactersIn: "/:")))
        == nil
  }
  var valid: Bool {
    Self.component(folder) && Self.component(title) && Self.component(filename)
  }

  func checkSource(in root: Location, sync: [URL]) throws {
    let path = file.url
    try LocalSelection.validate(file, excluded: Set(sync.map(\.path)))
    try check(
      root.connected && !root.sync && !root.url.inVault && file.readyToOrganize
        && file.stamp.matches(path) && path.within(root.url) && !path.inVault
        && !path.resolvingSymlinksInPath().isSync && !sync.contains { path.within($0) }
        && (try path.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal) == true,
      "\(file.name) changed or is outside the local folder. Review the files again.")
    let source = try root.url.safeChild(file.relative)
    try check(
      source.resolvingSymlinksInPath().path == path.resolvingSymlinksInPath().path,
      "The source folder changed.")
  }

  static func suggest(_ file: Item, in root: Location, sync: [URL]) async throws -> Self {
    var draft = Self(file)
    try Task.checkCancellation()
    try draft.checkSource(in: root, sync: sync)
    guard Excerpts.supports(file.url) else { return draft }
    let text = autoreleasepool { (try? Excerpts.read(file.url)) ?? "" }
    try Task.checkCancellation()
    let model = await NamingIdeas.suggestedTitle(text)
    try Task.checkCancellation()
    try draft.checkSource(in: root, sync: sync)
    draft.folder = NamingIdeas.folder(for: file, excerpt: text)
    if let title = model ?? NamingIdeas.heading(text) {
      draft.basis = model == nil ? "Document text" : "Apple Intelligence"
      draft.title = title
      if !draft.valid { draft.title = draft.original }
    } else {
      draft.basis = text.isEmpty ? "No readable text" : "Document text"
    }
    return draft
  }

  func move(in root: Location, sync: [URL], db: Journal, progress: ProgressHandler) throws {
    try check(included && valid && changed, "Check the filename and folder for \(file.name).")
    try checkSource(in: root, sync: sync)
    let folderURL = root.url.child(folder)
    try check(
      !folderURL.isSync && !sync.contains { folderURL.within($0) },
      "Choose a destination outside sync folders.")
    let target = try root.url.safeChild(relative, makeParents: true)
    try check(
      try Stamp(target.parent, directory: true).device == file.stamp.device,
      "Choose a folder on the same disk.")
    _ = try MoveIntent.move(file, to: target, db: db, progress: progress)
  }
}

extension Model {
  func applyOrganization(_ changes: [OrganizationChange], in root: Location) {
    let approved = changes.filter { $0.included && $0.changed }
    guard !approved.isEmpty, idle else { return }
    let sync = protectedLocations
    run("Organizing") { c, db in
      // Do a full preflight before creating the first folder.
      for change in approved {
        try c.checkpoint()
        try check(change.valid, "Check the name and folder for \(change.file.name).")
        try change.checkSource(in: root, sync: sync)
      }
      for change in approved {
        try c.tick(0, "Moving " + change.file.name)
        try change.move(in: root, sync: sync, db: db, progress: c.tick)
      }
      return "Moved \(approved.count) · undo in Activity"
    } done: {
      let moved = Set(approved.map(\.id))
      for key in Array(self.suggestions.keys) {
        self.suggestions[key]?.removeAll { moved.contains($0.id) }
      }
      self.downloadIdeas = self.downloadIdeas.filter { !moved.contains($0.key) }
      if let scanned = self.selectionRoot, approved.contains(where: { $0.id.within(scanned) }) {
        self.startScan(scanned, stay: true)
      }
      self.route = .page(.activity)
    }
  }
}

struct Tidy: View {
  @EnvironmentObject private var m: Model
  @Environment(\.dismiss) private var dismiss
  let root: URL
  @Local private var location: Location?
  @Local private var changes: [OrganizationChange]
  @Local private var rules = false
  @Local private var reading = false
  @Local private var completed = 0
  @Local private var issue: String?

  init(files: [Item], root: URL, ideas: [URL: OrganizationChange] = [:]) {
    self.root = root
    _location = Local(initialValue: try? Location(root))
    _changes = Local(
      initialValue: files.filter(\.readyToOrganize).map { file in
        if let cached = ideas[file.id], cached.file.stamp == file.stamp { return cached }
        return OrganizationChange(file)
      })
  }

  private var selected: [OrganizationChange] { changes.filter { $0.included && $0.changed } }
  private var readable: Bool { changes.contains { $0.included && Excerpts.supports($0.id) } }

  var body: some View {
    if rules {
      RuleReview(
        files: changes.filter(\.included).map(\.file), root: root,
        back: { rules = false }, location: location)
    } else {
      VStack(alignment: .leading, spacing: 13) {
        PanelHeading(
          title: "Review names and folders",
          detail: "Inside " + (root.name.count > 55 ? String(root.name.prefix(54)) + "…" : root.name),
          icon: Page.organize.icon, color: FloppyStyle.jade
        ).help(root.path)
        HStack {
          if reading {
            ProgressView(value: Double(completed), total: Double(max(1, changes.count)))
            Text("\(completed) of \(changes.count)").monospacedDigit()
            Button("Stop") { reading = false }
          } else {
            Button("Suggest Names", systemImage: "text.viewfinder") {
              completed = 0
              issue = nil
              reading = true
            }.disabled(!readable || location == nil)
            Spacer()
            Button("Use Rules…", systemImage: "slider.horizontal.3") { rules = true }
              .disabled(!changes.contains(where: \.included))
          }
        }
        Text(
          SystemLanguageModel.default.isAvailable
            ? "Suggest Names reads selected PDFs, images and text on this Mac with Apple Intelligence."
            : "Suggest Names uses text and image recognition on this Mac. Apple Intelligence is unavailable."
        )
        .font(.callout).foregroundStyle(FloppyStyle.muted).fixedSize(
          horizontal: false, vertical: true)
        List($changes) { $draft in
          OrganizationRow(draft: $draft)
        }.frame(height: 222).listSurface().disabled(reading)
          .overlay {
            if changes.isEmpty { Text("No eligible local files.").foregroundStyle(.secondary) }
          }
        if let issue {
          Text(issue).lineLimit(2).help(issue).foregroundStyle(FloppyStyle.amber)
        } else {
          Text("Conflicts get a number. You can undo each move in Activity.")
            .font(.callout).foregroundStyle(FloppyStyle.muted)
        }
        HStack {
          Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
          Spacer()
          Button(
            selected.count == 1 ? "Move 1 File" : "Move \(selected.count) Files",
            systemImage: "folder"
          ) {
            guard let location else { return }
            let plan = selected
            dismiss()
            m.applyOrganization(plan, in: location)
          }.buttonStyle(WorkspaceAction())
            .disabled(
              reading || location == nil || m.busy != nil || selected.isEmpty
                || selected.contains(where: { !$0.valid }))
        }
      }.padding(22).frame(width: 604)
        .task(id: reading) {
          guard reading, let location else { return }
          let sync = m.protectedLocations
          for i in changes.indices {
            guard !Task.isCancelled else { return }
            let old = changes[i]
            if old.included && Excerpts.supports(old.id) {
              do {
                let idea = try await OrganizationChange.suggest(old.file, in: location, sync: sync)
                try Task.checkCancellation()
                changes[i] = idea
              } catch {
                guard !Task.isCancelled else { return }
                changes[i].included = false
                issue = error.localizedDescription
              }
            }
            completed += 1
          }
          reading = false
        }
    }
  }
}

private struct OrganizationRow: View {
  @Binding var draft: OrganizationChange

  var body: some View {
    HStack(alignment: .top, spacing: 10) {
      Toggle("Include " + draft.file.name, isOn: $draft.included)
        .toggleStyle(.checkbox).labelsHidden()
      VStack(alignment: .leading, spacing: 6) {
        HStack {
          Text(draft.file.relative).lineLimit(1).truncationMode(.middle).help(draft.file.relative)
          Spacer()
          Text(draft.changed ? draft.basis : "In place").font(.caption)
            .foregroundStyle(FloppyStyle.muted)
        }
        HStack(spacing: 6) {
          Image(systemName: "folder").foregroundStyle(FloppyStyle.jade)
          TextField("Folder", text: $draft.folder).textFieldStyle(.roundedBorder).frame(width: 130)
            .accessibilityLabel("Destination folder for " + draft.file.name)
          Text("/").foregroundStyle(.secondary)
          TextField("Name", text: $draft.title).textFieldStyle(.roundedBorder)
            .accessibilityLabel("New name for " + draft.file.name)
          Text(draft.suffix).lineLimit(1).frame(maxWidth: 54, alignment: .leading)
          Button("Keep original name", systemImage: "arrow.uturn.backward") {
            draft.title = draft.original
          }.labelStyle(.iconOnly).help("Keep original name").disabled(draft.title == draft.original)
        }
        if !draft.valid {
          Text("Use a short, visible folder and name without slashes or colons.")
            .font(.caption).foregroundStyle(FloppyStyle.amber)
        }
      }.disabled(!draft.included)
    }.padding(.vertical, 5)
  }
}

struct RuleReview: View {
  let files: [Item], root: URL
  @EnvironmentObject var m: Model
  @Environment(\.dismiss) var dismiss
  @Local var mode = "Suggested"
  @Local var prefix = ""
  @Local var keyword = ""
  @Local var folder = "Sorted"
  @Local var ext = ""
  @Local var rule = ""
  @Local var ruleError = ""
  var back: (() -> Void)?
  var location: Location?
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
      $0.readyToOrganize
        && path($0) != $0.relative
        && (keyword.isEmpty || $0.name.localizedCaseInsensitiveContains(keyword))
        && (ext.isEmpty || $0.url.pathExtension.lowercased() == ext.lowercased())
    }
  }
  func directory(_ f: Item) -> String {
    let dir: String
    switch mode {
    case "Suggested": dir = NamingIdeas.folder(for: f)
    case "Kind": dir = f.category
    case "Year": dir = String(Calendar.current.component(.year, from: f.stamp.date))
    case "Month": dir = f.stamp.date.formatted(.iso8601.year().month())
    case "Extension": dir = f.formatName == "." || f.formatName == ".." ? "Other" : f.formatName
    default: dir = folder
    }
    return dir
  }
  func path(_ f: Item) -> String {
    directory(f) + "/" + prefix + f.name
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      SheetBody(spacing: 10) {
        PanelHeading(
          title: "Organize by rule",
          detail:
            "Floppy skips links, known sync folders and tool data. If a name is taken, Floppy adds a number.",
          icon: Page.organize.icon, color: FloppyStyle.slate)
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
          ForEach(["Suggested", "Kind", "Year", "Month", "Extension", "Custom"], id: \.self) {
            Text($0)
          }
        }.pickerStyle(.segmented)
        if mode == "Custom" { TextField("Folder", text: $folder) }
        TextField("Optional filename prefix", text: $prefix)
        List(matches) { f in
          VStack(alignment: .leading) {
            Text(f.relative).foregroundStyle(.secondary)
            Text("→ " + path(f))
          }
        }.frame(height: 120).listSurface().overlay {
          if matches.isEmpty {
            Text("No files match this rule.").foregroundStyle(FloppyStyle.muted)
          }
        }
      }
      HStack {
        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
        if let back { Button("Back to Suggestions", action: back) }
        Spacer()
        Button(
          matches.count == 1 ? "Move 1 File" : "Move \(matches.count) Files", systemImage: "folder"
        ) {
          guard let location else { return }
          let plan = matches.map { f in
            var draft = OrganizationChange(f)
            draft.folder = directory(f)
            draft.title = prefix + draft.original
            return draft
          }
          dismiss()
          m.applyOrganization(plan, in: location)
        }.buttonStyle(WorkspaceAction()).disabled(
          location == nil || matches.isEmpty || prefix.contains(":") || prefix.contains("/")
            || prefix.hasPrefix(".")
            || (mode == "Custom"
              && (folder.isEmpty || folder.hasPrefix(".") || folder.contains("/")
                || folder.contains(":")))
        )
      }
    }.padding(24).frame(width: 530)
  }
}
