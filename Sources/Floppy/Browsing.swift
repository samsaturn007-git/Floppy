import Core
import SwiftUI

/// Preserve the chosen row order inside each section.
struct ResultSection<Row>: Identifiable {
  let id: String
  let rows: [Row]

  static func make(_ rows: [Row], by key: ((Row) -> String)?) -> [Self] {
    guard let key else { return [Self(id: "", rows: rows)] }
    let groups = Dictionary(grouping: rows, by: key)
    return groups.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
      .map { Self(id: $0, rows: groups[$0]!) }
  }
}

struct ListOptions<Filter, Order, Grouping>: View
where
  Filter: CaseIterable & RawRepresentable & Hashable, Filter.RawValue == String,
  Order: CaseIterable & RawRepresentable & Hashable, Order.RawValue == String,
  Grouping: CaseIterable & RawRepresentable & Hashable, Grouping.RawValue == String
{
  @Binding var filter: Filter
  @Binding var order: Order
  @Binding var grouping: Grouping
  var body: some View {
    HStack(spacing: 8) {
      Picker("Show", selection: $filter) {
        ForEach(Array(Filter.allCases), id: \.self) { Text($0.rawValue) }
      }.labelsHidden().fixedSize().accessibilityLabel("Filter")
      Menu("Sort", systemImage: "arrow.up.arrow.down") {
        Picker("Sort by", selection: $order) {
          ForEach(Array(Order.allCases), id: \.self) { Text($0.rawValue) }
        }.pickerStyle(.inline)
      }.fixedSize().help("Sort by " + order.rawValue)
      Menu(
        grouping == Grouping.allCases.first ? "Group" : grouping.rawValue,
        systemImage: "rectangle.3.group"
      ) {
        Picker("Group by", selection: $grouping) {
          ForEach(Array(Grouping.allCases), id: \.self) { Text($0.rawValue) }
        }.pickerStyle(.inline)
      }.fixedSize().help("Group by " + grouping.rawValue)
    }
  }
}

func sizeBand(_ bytes: Int64) -> String {
  if bytes >= 1_000_000_000 { return "1 GB or more" }
  if bytes >= 100_000_000 { return "100 MB to 1 GB" }
  if bytes >= 10_000_000 { return "10 MB to 100 MB" }
  return "Under 10 MB"
}

enum FileGrouping: String, CaseIterable {
  case none = "None"
  case kind = "Kind"
  case folder = "Folder"
  case ext = "Extension"
  case size = "Size"
  case year = "Year"
  case match = "Match Group"

  func label(_ item: Item, matches: [URL: Int]) -> String {
    switch self {
    case .none: return ""
    case .kind: return item.category
    case .folder: return item.parentName.isEmpty ? "Top level" : item.parentName
    case .ext: return item.formatName
    case .size: return sizeBand(item.size)
    case .year: return String(Calendar.current.component(.year, from: item.modified))
    case .match: return matches[item.id].map { "Match group \($0)" } ?? "No match"
    }
  }
}

enum FileOrder: String, CaseIterable {
  case disk = "On Disk"
  case size = "File Size"
  case name = "Name"
  case kind = "Kind"
  case format = "Extension"
  case folder = "Folder"
  case modified = "Modified"
  case accessed = "Accessed"
  case review = "Review"

  var comparator: KeyPathComparator<Item> {
    switch self {
    case .disk: .init(\.allocated, order: .reverse)
    case .size: .init(\.size, order: .reverse)
    case .name: .init(\.name)
    case .kind: .init(\.category)
    case .format: .init(\.formatName)
    case .folder: .init(\.parentName)
    case .modified: .init(\.modified, order: .reverse)
    case .accessed: .init(\.date, order: .reverse)
    case .review: .init(\.recommendation)
    }
  }
}

struct FileResults {
  var rows = [Item]()
  var sections = [ResultSection<Item>]()
  var largest: Int64?
  static let filters = [
    "All", "100 MB or More", "1 GB or More", "Modified This Week",
    "Not Accessed in 90 Days", "Hard Links", "Sync Folders",
    CleanupGroup.screenshots.rawValue, CleanupGroup.recordings.rawValue, CleanupGroup.downloads.rawValue,
    CleanupGroup.installers.rawValue,
  ]
  static func make(
    _ files: [Item], filter: String, query: FileQuery,
    sort: [KeyPathComparator<Item>], grouping: FileGrouping, matches: [URL: Int], now: Date
  ) -> Self {
    let focus = FileFocus(rawValue: filter)
    let visible = files.filter { f in
      guard !Task.isCancelled, query.matches(f) else { return false }
      if let focus {
        switch focus {
        case .duplicates: return matches[f.url] != nil
        case .loose: return f.loose
        default: return matches[f.url] == nil && FileIdeas.reviewKind(f, now: now) == focus
        }
      }
      switch filter {
      case "All": return true
      case "100 MB or More": return f.size >= 100_000_000
      case "1 GB or More": return f.size >= 1_000_000_000
      case "Modified This Week":
        return Calendar.current.isDate(f.modified, equalTo: now, toGranularity: .weekOfYear)
      case "Not Accessed in 90 Days":
        return f.used.map { now.timeIntervalSince($0) >= 90 * 86400 } ?? false
      case CleanupGroup.screenshots.rawValue, CleanupGroup.recordings.rawValue:
        return CleanupGroup.capture(f)?.rawValue == filter
      case CleanupGroup.downloads.rawValue: return CleanupGroup.oldDownload(f, now: now)
      case "Hard Links": return f.linked
      case "Sync Folders": return f.url.isSync
      default: return filter == f.category
      }
    }
    guard !Task.isCancelled else { return Self() }
    let rows = visible.sorted(using: sort)
    let sections = ResultSection.make(
      rows,
      by: grouping == .none
        ? nil
        : {
          grouping.label($0, matches: matches)
        })
    return Self(rows: rows, sections: sections, largest: rows.lazy.map(\.allocated).max())
  }
}

enum StorageFilter: String, CaseIterable {
  case all = "All Files"
  case large = "100 MB or More"
  case recent = "Past 30 Days"
  case old = "Over 90 Days"
}
enum StorageOrder: String, CaseIterable {
  case standard = "Default"
  case newest = "Newest First"
  case oldest = "Oldest First"
  case name = "Name"
  case largest = "Largest First"
  case smallest = "Smallest First"
}
enum StorageGroup: String, CaseIterable {
  case none = "None"
  case folder = "Folder"
  case ext = "Extension"
  case size = "Size"
  case year = "Year"
}

protocol StorageRecord {
  var recordName: String { get }
  var recordSize: Int64 { get }
  var recordDate: Date { get }
}

extension Entry: StorageRecord {
  var recordName: String { path }
  var recordSize: Int64 { size }
  var recordDate: Date { created }
}
extension Item: StorageRecord {
  var recordName: String { relative }
  var recordSize: Int64 { size }
  var recordDate: Date { modified }
}
extension Receipt: StorageRecord {
  var recordName: String { trash == nil ? target.name : source.name }
  var recordSize: Int64 { before.size }
  var recordDate: Date { time }
}

extension StorageOrder {
  func sorted<R: StorageRecord>(_ rows: [R]) -> [R] {
    guard self != .standard else { return rows }
    return rows.sorted { a, b in
      switch self {
      case .newest: return a.recordDate > b.recordDate
      case .oldest: return a.recordDate < b.recordDate
      case .largest: return a.recordSize > b.recordSize
      case .smallest: return a.recordSize < b.recordSize
      case .name: return a.recordName.localizedStandardCompare(b.recordName) == .orderedAscending
      case .standard: return false
      }
    }
  }
}

struct StorageOptions {
  var filter = StorageFilter.all
  var order = StorageOrder.standard
  var grouping = StorageGroup.none
  func sections<R: StorageRecord>(_ rows: [R], now: Date = Date()) -> [ResultSection<R>] {
    let matching =
      filter == .all
      ? rows
      : rows.filter { r in
        switch filter {
        case .large: return r.recordSize >= 100_000_000
        case .recent: return now.timeIntervalSince(r.recordDate) <= 30 * 86400
        case .old: return now.timeIntervalSince(r.recordDate) >= 90 * 86400
        case .all: return true
        }
      }
    return ResultSection.make(
      order.sorted(matching),
      by: grouping == .none
        ? nil
        : { item in
          let path = item.recordName as NSString
          switch grouping {
          case .folder:
            return path.deletingLastPathComponent.isEmpty
              ? "Top level" : path.deletingLastPathComponent
          case .ext:
            return path.pathExtension.isEmpty ? "No extension" : path.pathExtension.uppercased()
          case .size: return sizeBand(item.recordSize)
          case .year: return String(Calendar.current.component(.year, from: item.recordDate))
          case .none: return ""
          }
        })
  }
}

enum ActivityFilter: String, CaseIterable {
  case all = "All Activity"
  case copies = "Copies"
  case moves = "File Moves"
  case trash = "In Trash"
  case restored = "Restored"
  case offline = "Offline"
  case duplicate = "Duplicates"
  func matches(_ r: Receipt) -> Bool {
    switch self {
    case .all: true
    case .copies: r.kind == "Copy"
    case .moves: r.kind == "Organize" || r.kind == "Undo"
    case .trash: r.trash != nil && r.restored == nil
    case .restored: r.restored != nil || r.kind == "Restore"
    case .offline: r.kind == "Offline"
    case .duplicate: r.kind == "Duplicate"
    }
  }
}
enum ActivityGroup: String, CaseIterable {
  case none = "None"
  case kind = "Action"
  case location = "Location"
  case month = "Month"
  func label(_ r: Receipt) -> String {
    switch self {
    case .none: return ""
    case .kind: return r.kind
    case .month: return r.time.formatted(.iso8601.year().month())
    case .location: return r.location?.title ?? r.target.parent.path
    }
  }
}
