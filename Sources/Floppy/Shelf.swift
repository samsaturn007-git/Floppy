import Core
import SwiftUI

struct FileShelf: View {
  @EnvironmentObject var m: Model
  var floating = false
  let use: ([Item]) -> Void
  @Local private var selected = Set<UUID>()
  @Local private var issue = ""
  private var entries: [ShelfEntry] { m.shelf.filter { selected.contains($0.id) } }
  private func attempt(_ action: () throws -> Void) {
    do { try action(); issue = "" } catch { issue = error.localizedDescription }
  }
  private func add(_ urls: [URL]) {
    attempt { try m.updateShelf(urls.map { try Item($0) }) }
  }
  private func row(_ entry: ShelfEntry) -> some View {
    let file = try? entry.resolve(excluded: m.storageExclusions)
    return HStack(spacing: 9) {
      Toggle(entry.url.name, isOn: Binding(get: { selected.contains(entry.id) }, set: { on in
        if on { selected.insert(entry.id) } else { selected.remove(entry.id) }
      })).labelsHidden().toggleStyle(.checkbox).disabled(file == nil)
      if let file {
        VStack(alignment: .leading, spacing: 3) {
          Text(file.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
          Text(file.url.parent.path).lineLimit(1).truncationMode(.middle).font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
          .onDrag { NSItemProvider(object: file.url as NSURL) }
          .help("Drag this file into another app")
        Button("Preview", systemImage: "eye") {
          attempt { Preview.shared.show(try entry.resolve(excluded: m.storageExclusions).url) }
        }.labelStyle(.iconOnly).help("Quick Look")
      } else {
        Text(entry.url.name).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
        Spacer()
        Button("Relink…") {
          if let url = choose("Relink", directories: false, files: true).first {
            attempt { try m.updateShelf([Item(url)], replacing: entry.id) }
          }
        }.help("Changed or unavailable. Choose the file again.")
      }
      Button("Remove reference", systemImage: "minus.circle") {
        attempt {
          try m.journal?.remove(entry.id)
          m.shelf.removeAll { $0.id == entry.id }
          selected.remove(entry.id)
        }
      }.labelStyle(.iconOnly).help("Remove reference only")
    }.padding(.vertical, 4)
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Button("Add files…", systemImage: "plus") {
          add(choose("Add to Shelf", directories: false, files: true, multiple: true))
        }
        Spacer()
        if !floating {
          Button("Float shelf", systemImage: "macwindow.on.rectangle") { FloatingShelf.shared.show(m) }
        }
      }
      List(m.shelf) { entry in row(entry) }.listSurface()
        .overlay {
          if m.shelf.isEmpty {
            ContentUnavailableView("Drop files here", systemImage: "tray",
              description: Text("The shelf remembers their locations. Your files stay in place.")).allowsHitTesting(false)
          }
        }
        .dropDestination(for: URL.self) { files, _ in add(files); return true }
      if !issue.isEmpty { Text(issue).foregroundStyle(FloppyStyle.amber).lineLimit(2).help(issue) }
      HStack {
        Button(selected.isEmpty ? "Select all" : "Clear") {
          selected = selected.isEmpty ? Set(m.shelf.filter { (try? $0.resolve(excluded: m.storageExclusions)) != nil }.map(\.id)) : []
        }.disabled(m.shelf.isEmpty)
        Spacer()
        Button("Actions (\(entries.count))") {
          attempt {
            let files = try entries.map { try $0.resolve(excluded: m.storageExclusions) }
            use(files)
          }
        }.disabled(entries.isEmpty || m.busy != nil || (floating && m.panel != nil)).buttonStyle(WorkspaceAction())
      }
    }
  }
}

@MainActor final class FloatingShelf {
  static let shared = FloatingShelf()
  private var panel: NSPanel?
  func show(_ model: Model) {
    if let panel { panel.makeKeyAndOrderFront(nil); return }
    let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 420),
      styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: false)
    window.title = "Floppy Shelf"
    window.level = .floating
    window.isReleasedWhenClosed = false
    window.hidesOnDeactivate = false
    window.minSize = NSSize(width: 330, height: 260)
    window.contentView = NSHostingView(rootView: FileShelf(floating: true) { [weak window] files in
      window?.orderOut(nil)
      model.showTools(files.map(\.url))
    }.padding().environmentObject(model).onExitCommand { [weak window] in window?.close() })
    window.center()
    window.makeKeyAndOrderFront(nil)
    panel = window
  }
}

struct FileActionReview: View {
  @EnvironmentObject private var m: Model
  @Environment(\.dismiss) private var dismiss
  let operation: FileActionPlan.Operation
  let files: [Item]
  let apply: (FileActionPlan) -> Void
  @Local private var destination: URL?
  @Local private var base = "File"
  @Local private var start = 1
  @Local private var plan: FileActionPlan?
  @Local private var issue = ""
  private func preview() {
    plan = nil
    do {
      plan = try FileActionPlan(operation, files: files, destination: destination, base: base, start: start,
                                excluded: m.storageExclusions)
      issue = ""
    } catch { issue = error.localizedDescription }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 13) {
      PanelHeading(title: "Review " + operation.rawValue.lowercased(),
        detail: operation.moving ? "Move on this disk. Undo individual moves in Activity."
          : "Originals stay in place. Check each output in Activity.", icon: "doc.on.doc")
      if operation == .rename {
        HStack {
          TextField("Base name", text: $base).textFieldStyle(.roundedBorder).onChange(of: base) { preview() }
          Stepper("Start at \(start)", value: $start, in: 0...999999).onChange(of: start) { preview() }
        }
      } else if operation != .duplicate {
        HStack {
          Button("Choose folder…") { if let dir = choose("Use Folder").first { destination = dir; preview() } }
          Menu("Favorites") {
            ForEach(m.drives.filter { $0.favorite == true && !$0.sync && !$0.vault }) { drive in
              Button(drive.title) {
                guard drive.connected else { plan = nil; issue = "Reconnect this favorite."; return }
                destination = drive.url
                preview()
              }
            }
          }.fixedSize().disabled(!m.drives.contains { $0.favorite == true && !$0.sync && !$0.vault })
          Text(destination?.path ?? (operation == .zip ? files.first?.url.parent.path ?? "" : "Choose a local destination"))
            .lineLimit(1).truncationMode(.middle).help(destination?.path ?? "")
        }
      }
      List {
        ForEach(Array(files.enumerated()), id: \.offset) { index, file in
          VStack(alignment: .leading, spacing: 5) {
            Text("\(index + 1)  " + file.url.path).lineLimit(1).truncationMode(.middle).help(file.url.path)
            if let plan {
              let path = plan.rows[index].target.path
              Text("→ " + path).lineLimit(1).truncationMode(.middle).help(path).foregroundStyle(FloppyStyle.link)
            }
          }.padding(.vertical, 3)
        }
      }.listSurface().frame(height: 212)
      if !issue.isEmpty {
        Text(issue).foregroundStyle(FloppyStyle.amber).lineLimit(2)
      } else if let plan {
        Text(operation.moving ? "If a destination changes, Floppy stops. Completed moves appear separately."
          : (operation == .zip ? "ZIP includes file data and names only. " : "") + "Allow " + bytes(plan.scratch) + " for output and staging.")
          .foregroundStyle(FloppyStyle.muted).font(.callout)
      }
      HStack {
        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
        Spacer()
        Button("Refresh preview", action: preview)
        Button(operation.rawValue + " \(files.count)") {
          if let plan { dismiss(); apply(plan) }
        }.disabled(plan == nil || m.busy != nil).buttonStyle(WorkspaceAction())
      }
    }.padding(22).frame(width: 630).onAppear { preview() }
      .onChange(of: m.storageExclusions) { preview() }
  }
}
