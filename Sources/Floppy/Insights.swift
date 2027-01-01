import Core
import SwiftUI

struct StorageInsights: View {
  let files: [Item]
  @Environment(\.dismiss) var dismiss
  @Local var folders = [FolderTotal]()
  @Local var types = [String: Int64]()
  @Local var selectedType: String?
  @Local var unique: Int64 = 0
  @Local var logical: Int64 = 0
  @Local var working = true
  struct FolderTotal: Identifiable {
    let id: URL
    var size: Int64
    var count: Int
    var note: String
  }
  nonisolated static func compute(_ items: [Item], kind: String?) -> ([FolderTotal], Int64, Int64, [String: Int64]) {
    var seen = Set<String>()
    var map = [URL: FolderTotal]()
    var allocated: Int64 = 0
    var logical: Int64 = 0
    var types = [String: Int64]()
    for f in items {
      if Task.isCancelled { break }
      if kind == nil || f.category == kind { logical += f.size }
      guard seen.insert(f.stamp.key).inserted else { continue }
      types[f.category, default: 0] += f.allocated
      if let kind, f.category != kind { continue }
      allocated += f.allocated
      let parent = f.url.parent
      var group = map[parent] ?? FolderTotal(id: parent, size: 0, count: 0, note: "")
      group.count += 1
      group.size += f.allocated
      if f.category == "Developer" || f.category == "Caches & logs" {
        group.note = "Use the owning tool to manage this folder."
      }
      map[parent] = group
    }
    return (Array(map.values.sorted { $0.size > $1.size }.prefix(30)), allocated, logical, types)
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      PanelHeading(
        title: selectedType.map { "Largest folders · " + $0 } ?? "Largest folders",
        detail: working
          ? "Calculating sizes…" : "\(bytes(unique)) on disk · \(bytes(logical)) total file size",
        icon: "folder.fill")
      Text(
        "The 30 largest folders by space used, excluding subfolders. Hard links count once. Actual savings may vary."
      ).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      HStack(alignment: .top, spacing: 12) {
        ScrollView {
          VStack(alignment: .leading, spacing: 5) {
            kindRow(nil, types.values.reduce(0, +))
            Divider()
            ForEach(types.keys.sorted { types[$0, default: 0] > types[$1, default: 0] }, id: \.self) { kind in
              kindRow(kind, types[kind, default: 0])
            }
          }.padding(8)
        }.scrollWhenNeeded().frame(width: 182).card()
        List(folders) { f in
        HStack {
          VStack(alignment: .leading) {
            Text(f.id.name).font(.headline).lineLimit(1).truncationMode(.middle)
            Text(f.id.path).lineLimit(1).truncationMode(.middle).help(f.id.path)
            Text(
              "\(f.count) \(f.count == 1 ? "file" : "files")"
                + (f.note.isEmpty ? "" : " · " + f.note)
            ).font(.callout).foregroundStyle(FloppyStyle.muted)
          }
          Spacer()
          Text(bytes(f.size)).monospacedDigit()
          Button("Show in Finder", systemImage: "folder") { reveal(f.id) }
            .labelStyle(.iconOnly).help("Show in Finder")
        }.padding(.vertical, 4)
        }.listSurface().overlay { if working { ProgressView() } }
      }
      Text(
        "Use Storage Settings for system data, Mail, Messages and device backups. Manage Photos libraries inside Photos. Inspect build output and simulators in the developer tool that owns them."
      ).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      HStack {
        Button("Storage Settings", systemImage: "gearshape") {
          NSWorkspace.shared.open(
            URL(string: "x-apple.systempreferences:com.apple.settings.Storage")!)
        }
        Spacer()
        Button("Done") { dismiss() }.buttonStyle(.bordered).keyboardShortcut(.cancelAction)
      }
    }.padding(22).frame(width: 706, height: 516)
      .task(id: selectedType) {
        working = true
        let input = files, kind = selectedType
        let worker = Task.detached { Self.compute(input, kind: kind) }
        let data = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
        guard !Task.isCancelled else { return }
        folders = data.0
        unique = data.1
        logical = data.2
        types = data.3
        working = false
      }
  }
  private func kindRow(_ kind: String?, _ size: Int64) -> some View {
    Button { selectedType = kind } label: {
      VStack(alignment: .leading, spacing: 2) {
        Text(kind ?? "All file types").font(.headline).lineLimit(1)
        Text(bytes(size)).font(.callout).monospacedDigit().foregroundStyle(.secondary)
      }.padding(8).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
    }.buttonStyle(RowButton(selected: kind == selectedType))
      .accessibilityAddTraits(kind == selectedType ? .isSelected : [])
  }
}
