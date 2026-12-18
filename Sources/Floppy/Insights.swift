import Core
import SwiftUI

struct StorageInsights: View {
  let files: [Item]
  @Environment(\.dismiss) var dismiss
  @Local var folders = [FolderTotal]()
  @Local var unique: Int64 = 0
  @Local var logical: Int64 = 0
  @Local var working = true
  struct FolderTotal: Identifiable {
    let id: URL
    var size: Int64
    var count: Int
    var note: String
  }
  nonisolated static func compute(_ items: [Item]) -> ([FolderTotal], Int64, Int64) {
    var seen = Set<String>()
    var map = [URL: FolderTotal]()
    var allocated: Int64 = 0
    var logical: Int64 = 0
    for f in items {
      logical += f.size
      guard seen.insert(f.stamp.key).inserted else { continue }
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
    return (Array(map.values.sorted { $0.size > $1.size }.prefix(30)), allocated, logical)
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      PanelHeading(
        title: "Largest folders",
        detail: working
          ? "Calculating sizes…" : "\(bytes(unique)) on disk · \(bytes(logical)) total file size",
        icon: "folder.fill")
      Text(
        "The 30 largest folders by space used, excluding subfolders. Hard links count once. Actual savings may vary."
      ).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      if working { ProgressView() }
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
        }.padding(.vertical, 4)
      }.listSurface()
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
    }.padding(24).frame(width: 570, height: 530)
      .task {
        let input = files
        let data = await Task.detached { Self.compute(input) }.value
        folders = data.0
        unique = data.1
        logical = data.2
        working = false
      }
  }
}
