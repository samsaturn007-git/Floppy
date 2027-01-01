import Core
import CryptoKit
import SwiftUI

// One bounded history row. Never persist paths, file inventories or thumbnails.
struct ScanHistory: Codable, Identifiable {
  static let key = UUID(uuidString: "D984F66B-0E31-4382-84EE-130F99FCC752")!
  var id: UUID { Self.key }
  struct Snapshot: Codable {
    let scope: String
    let date: Date
    let skipped: Int
    let categories: [String: Int64]

    init(root: Stamp, mode: String, exclusions: Set<String>, scan: Scan, inaccessible: Int = 0,
         date: Date = Date()) throws {
      let fields = [root.key, mode] + exclusions.sorted()
      scope = hex(SHA256.hash(data: Data(fields.joined(separator: "\0").utf8)))
      self.date = date
      skipped = scan.skipped + inaccessible
      var totals = [String: Int64]()
      var seen = Set<String>()
      for file in scan.files where seen.insert(file.stamp.key).inserted {
        try Task.checkCancellation()
        totals[file.category, default: 0] += file.allocated
      }
      categories = totals
    }
    var bytesOnDisk: Int64 { categories.values.reduce(0, +) }
  }
  struct Comparison {
    let old, new: Snapshot
    var delta: Int64 { new.bytesOnDisk - old.bytesOnDisk }
    var limited: Bool { old.skipped > 0 || new.skipped > 0 }
    var kinds: [String] {
      Set(new.categories.keys).union(old.categories.keys).sorted {
        let left = abs(change($0)), right = abs(change($1))
        return left == right ? $0 < $1 : left > right
      }
    }
    func change(_ kind: String) -> Int64 {
      (new.categories[kind] ?? 0) - (old.categories[kind] ?? 0)
    }
    static func signed(_ count: Int64) -> String {
      count == 0 ? "No change" : (count < 0 ? "−" : "+") + bytes(abs(count))
    }
  }
  var latest = [Snapshot]()
  mutating func record(_ next: Snapshot) -> Comparison? {
    let previous = latest.first { $0.scope == next.scope }
    latest.removeAll { $0.scope == next.scope }
    latest.insert(next, at: 0)
    latest = Array(latest.prefix(16))
    return previous.map { Comparison(old: $0, new: next) }
  }
}

struct ScanChanges: View {
  let comparison: ScanHistory.Comparison
  @Environment(\.dismiss) private var dismiss
  @Local private var alphabetical = false
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text("Changes since last scan").font(.title2.weight(.semibold))
      HStack {
        Text(comparison.old.date.formatted() + "  →  " + comparison.new.date.formatted())
          .foregroundStyle(.secondary)
        Spacer()
        Text(ScanHistory.Comparison.signed(comparison.delta)).font(.headline)
      }
      HStack {
        Button("Kind", systemImage: "arrow.up.arrow.down") { alphabetical = true }
        Spacer()
        Text("Previous").frame(width: 100, alignment: .trailing)
        Text("Current").frame(width: 114, alignment: .trailing)
        Button("Change", systemImage: "arrow.down") { alphabetical = false }
          .frame(width: 110, alignment: .trailing)
      }.buttonStyle(.plain).font(.callout.weight(.semibold)).padding(.horizontal, 10)
      ScrollView {
        ForEach(alphabetical ? comparison.kinds.sorted() : comparison.kinds, id: \.self) { kind in
          HStack {
            Label(kind, systemImage: FileGlyph.style(kind).symbol)
            Spacer()
            Text(comparison.old.categories[kind].map(bytes) ?? "—").frame(width: 100, alignment: .trailing)
            Text(comparison.new.categories[kind].map(bytes) ?? "No longer seen")
              .frame(width: 114, alignment: .trailing)
            Text(ScanHistory.Comparison.signed(comparison.change(kind)))
              .foregroundStyle(comparison.change(kind) > 0 ? FloppyStyle.amber : FloppyStyle.muted)
              .frame(width: 110, alignment: .trailing)
          }.accessibilityElement(children: .combine).padding(10)
          Divider()
        }
      }.scrollWhenNeeded().frame(height: 244).card(12)
      Text("Compared allocated bytes in the same scope. Skipped items are unknown (previous \(comparison.old.skipped), current \(comparison.new.skipped)). Missing files may have moved or become inaccessible. APFS can share blocks.")
        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      HStack { Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.cancelAction) }
    }.monospacedDigit().padding(22).frame(width: 612)
  }
}
