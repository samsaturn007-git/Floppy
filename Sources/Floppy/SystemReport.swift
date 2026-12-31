import Core
import Foundation

struct SystemReceipt: Identifiable, Codable {
  enum Outcome: String, Codable, CaseIterable {
    case skipped = "Skipped", failed = "Failed", verified = "Verified", recoverable = "Recoverable"
    case tool = "Tool-managed", permanent = "Permanent", restored = "Restored"
    case pending = "Unconfirmed", preview = "Dry run", unavailable = "Unavailable"
  }
  var id = UUID()
  var date = Date()
  var state: Outcome
  let operation: String
  var size: Int64?
  var detail = ""
  var row: String {
    let allocation = size.map { " · \(bytes($0))" } ?? ""
    return date.formatted(date: .abbreviated, time: .shortened) + " · " + state.rawValue + " · " + operation + allocation
  }

  // Write a pending record before an external change. Never store stdout,
  // account names, secrets, command lines or history findings.
  static func perform(_ operation: String, state: Outcome = .tool, db: Journal,
                      action: () throws -> Void) throws {
    var receipt = Self(state: .pending, operation: operation)
    try db.save(receipt)
    do { try action() }
    catch {
      receipt.state = .failed
      receipt.detail = error.localizedDescription
      try db.save(receipt)
      throw error
    }
    receipt.state = state
    try db.save(receipt)
  }

  static func history(_ db: Journal) throws -> [Self] {
    var result = try db.load(Self.self)
    for record in try db.load(TrashRecord.self) {
      try Task.checkCancellation()
      let state: Outcome = record.restored != nil ? .restored : record.presentInTrash ? .recoverable : .unavailable
      result.append(Self(id: record.id, date: record.restored ?? record.time, state: state,
                         operation: record.bundle == nil ? "Trash item" : "Application or cache", size: record.measuredBytes))
    }
    for record in try db.load(CacheDeletion.self) {
      result.append(Self(id: record.id, date: record.date, state: .permanent, operation: "Cache deletion", size: record.size))
    }
    for record in try db.load(Receipt.self) where !record.hash.isEmpty {
      result.append(Self(id: record.id, date: record.time, state: .verified, operation: "File receipt at completion",
                         size: record.after.size))
    }
    for schedule in try db.load(CacheSchedule.self) {
      for record in schedule.records {
        let text = record.message
        let state: Outcome = text.hasPrefix("Dry run") ? .preview : text.hasPrefix("Failed") ? .failed :
          text.hasPrefix("Started") ? .pending : text.contains("moved to Trash") ? .verified : .skipped
        result.append(Self(id: record.id, date: record.date, state: state, operation: "Cache schedule", detail: text))
      }
    }
    if let review = try db.load(CleanupReceipt.self).first {
      if review.skipped > 0 {
        result.append(Self(date: review.date, state: .skipped, operation: "\(review.skipped) unselected items"))
      }
      if review.outcome != .completed {
        result.append(Self(date: review.date, state: review.outcome == .failed ? .failed : .pending, operation: review.label))
      }
    }
    return result.sorted { $0.date > $1.date }
  }

  static func exportText(_ rows: [Self]) -> String {
    // Only fixed categories and counts leave the journal. Omit tool output,
    // user-controlled labels, file paths and even package names.
    let lines = rows.map { item in
      item.date.ISO8601Format() + "\t" + item.state.rawValue + "\t" + (item.size.map(String.init) ?? "")
    }
    return "Date\tOutcome\tRecorded bytes\n" + lines.joined(separator: "\n") + "\n"
  }
}
