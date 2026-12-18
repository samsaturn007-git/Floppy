import Core
import SwiftUI

extension Model {
  var offlineFolder: URL {
    fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].child("Floppy").child(
      "Offline")
  }
  var pins: [Receipt] { receipts.filter { $0.kind == "Offline" } }
  func keep(_ f: Item, _ d: Location) {
    guard
      confirm(
        "Keep \(f.name) offline?",
        "A verified snapshot uses up to \(bytes(f.size)) on this Mac. Later edits remain separate. A provider may download the entire source first.",
        "Keep Offline")
    else { return }
    let folder = offlineFolder.child(d.id.uuidString)
    run("Keeping offline") { c, db in
      try fm.createDirectory(
        at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
      let destination = try folder.safeChild(f.relative, makeParents: true)
      let r = try copyVerified(
        f.url, to: destination, stamp: f.stamp, kind: "Offline", progress: c.tick)
      try db.save(r)
      return "Verified offline snapshot · \(r.target.name)"
    }
  }
  func removePin(_ r: Receipt) {
    if let batch = r.batch, jobs.contains(where: { $0.id == batch && !$0.paused }) {
      alert = "Pause the folder pin in Automations first."
      return
    }
    guard r.kind == "Offline", r.target.within(offlineFolder),
      confirm(
        "Move offline copy to Trash?",
        "Only the snapshot at \(r.target.path) will be removed after rechecking both versions.",
        "Move to Trash", destructive: true)
    else { return }
    run("Verifying both copies") { c, db in
      let source = try Item(r.target)
      let keeper = try Item(r.source)
      try check(
        source.stamp == r.after && keeper.stamp == r.before,
        "Local or original version changed. Keep both and review them in Finder.")
      let pair = try verifyPair(source, keeper: keeper, progress: c.tick)
      try check(
        pair.hash == r.hash && source.stamp.matches(r.target) && keeper.stamp.matches(r.source),
        "Files changed since the snapshot.")
      try c.tick(0, "Finishing")
      let part = try RemovalPart(r.target, "Offline copy", directory: false, size: source.allocated)
      try TrashRecord.move(part, title: r.target.name, batch: UUID(), db: db, offlineCopy: r)
      return "Offline copy sent to Trash · undo in Activity"
    }
  }
}
struct OfflineList: View {
  @EnvironmentObject var m: Model
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text("Offline copies").font(.title3.weight(.semibold)).foregroundStyle(FloppyStyle.ink)
          .accessibilityAddTraits(.isHeader)
        Spacer()
        Text(bytes(m.pins.reduce(0) { $0 + $1.after.size })).foregroundStyle(.secondary)
      }
      ForEach(m.pins) { r in
        HStack {
          Tile(icon: "arrow.down.circle", color: FloppyStyle.jade, size: 34)
          VStack(alignment: .leading) {
            Text(r.target.name).bold().lineLimit(1)
            Text(
              !r.target.exists
                ? "Missing"
                : r.after.matches(r.target)
                  ? (r.before.matches(r.source)
                    ? "Available offline · " : "Snapshot · original changed or offline · ")
                    + bytes(r.after.size)
                  : (r.before.matches(r.source) ? "Local changes" : "Conflict · keep both copies")
            ).foregroundStyle(.secondary)
          }
          Spacer()
          Button("Show in Finder", systemImage: "folder") { reveal(r.target) }.disabled(
            !r.target.exists)
          Menu {
            Button("Recheck & Remove Download…", systemImage: "trash") { m.removePin(r) }.disabled(
              !r.after.matches(r.target))
            if !r.target.exists {
              Button("Forget Missing Entry", systemImage: "minus.circle") {
                do {
                  try m.journal?.remove(r.id)
                  try m.reload()
                } catch { m.alert = error.localizedDescription }
              }
            }
          } label: {
            Image(systemName: "ellipsis.circle")
          }.menuStyle(.borderlessButton).fixedSize().accessibilityLabel("Manage offline copy")
        }.padding(12).card()
      }
    }
  }
}
