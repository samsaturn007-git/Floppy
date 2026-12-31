import Foundation
import SQLite3

/// One serialized connection. The recursive lock also covers the complete transaction.
public final class Journal {
  private var db: OpaquePointer?
  private let lock = NSRecursiveLock()
  public init(_ directory: URL) throws {
    try fm.createDirectory(
      at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    _ = try Stamp(directory, directory: true)
    guard let resolved = realpath(directory.path, nil) else {
      throw Problem("Cannot resolve application storage.")
    }
    defer { free(resolved) }
    let url = URL(fileURLWithPath: String(cString: resolved)).child("history.sqlite")
    try check(
      sqlite3_open_v2(
        url.path, &db,
        SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX | SQLITE_OPEN_NOFOLLOW,
        nil) == SQLITE_OK, "Unable to open local journal.")
    sqlite3_busy_timeout(db, 4000)
    try execute("PRAGMA synchronous=FULL; PRAGMA trusted_schema=OFF; PRAGMA secure_delete=ON;")
    let version = try scalar("PRAGMA user_version")
    try check(
      ["0", "1", "2"].contains(version), "Activity database belongs to a newer Floppy build.")
    if version == "1" {
      let backup = url.parent.child("before-v2-\(UUID()).sqlite")
      try createHandle(backup).close()
      var snapshot: OpaquePointer?
      defer { sqlite3_close(snapshot) }
      guard
        sqlite3_open_v2(backup.path, &snapshot, SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOFOLLOW, nil)
          == SQLITE_OK,
        let copy = sqlite3_backup_init(snapshot, "main", db, "main")
      else {
        throw Problem("Cannot create the journal backup. Your original journal remains in place.")
      }
      let result = sqlite3_backup_step(copy, -1)
      let finished = sqlite3_backup_finish(copy)
      try check(
        result == SQLITE_DONE && finished == SQLITE_OK,
        "Cannot complete the journal backup. Check available space and permissions.")
    }
    if version != "2" {
      try transaction {
        try execute(
          "CREATE TABLE IF NOT EXISTS journal(id TEXT PRIMARY KEY,type TEXT,data BLOB);CREATE INDEX IF NOT EXISTS journal_type ON journal(type); PRAGMA user_version=2;"
        )
      }
    }
    try check(
      try scalar("PRAGMA quick_check") == "ok",
      "Activity database failed its integrity check. Keep the database and backup.")
  }
  deinit { sqlite3_close(db) }
  private func scalar(_ sql: String) throws -> String {
    var stmt: OpaquePointer?
    defer { sqlite3_finalize(stmt) }
    guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK,
      sqlite3_step(stmt) == SQLITE_ROW, let value = sqlite3_column_text(stmt, 0)
    else { throw Problem("Database validation failed.") }
    return String(cString: value)
  }
  private func execute(_ sql: String) throws {
    try lock.withLock {
      try check(
        sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK,
        "Journal update failed. Check available space and permissions.")
    }
  }
  public func transaction(_ work: () throws -> Void) throws {
    try lock.withLock {
      try execute("BEGIN IMMEDIATE")
      do {
        try work()
        try execute("COMMIT")
      } catch {
        try? execute("ROLLBACK")
        throw error
      }
    }
  }
  public func save<T: Codable & Identifiable>(_ value: T) throws where T.ID == UUID {
    let payload = try JSONEncoder().encode(value).base64EncodedString()
    try execute("INSERT OR REPLACE INTO journal VALUES ('\(value.id)','\(T.self)','\(payload)')")
  }
  public func entry<T: Codable>(_ type: T.Type, id: UUID) throws -> T? {
    try rows(type, id: id).first
  }
  public func load<T: Codable>(_ type: T.Type) throws -> [T] {
    try rows(type, id: nil)
  }
  private func rows<T: Codable>(_ type: T.Type, id: UUID?) throws -> [T] {
    try lock.withLock {
      var stmt: OpaquePointer?
      defer { sqlite3_finalize(stmt) }
      let selection = id.map { " AND id='\($0.uuidString)'" } ?? ""
      try check(
        sqlite3_prepare_v2(
          db, "SELECT data FROM journal WHERE type='\(type)'\(selection) ORDER BY rowid DESC", -1, &stmt, nil)
          == SQLITE_OK, "Unable to read activity.")
      var rows = [T]()
      while true {
        let status = sqlite3_step(stmt)
        if status == SQLITE_DONE { return rows }
        guard status == SQLITE_ROW, let value = sqlite3_column_text(stmt, 0),
          let data = Data(base64Encoded: String(cString: value))
        else { throw Problem("Cannot read activity entry.") }
        rows.append(try JSONDecoder().decode(type, from: data))
      }
    }
  }
  public func remove(_ id: UUID) throws { try execute("DELETE FROM journal WHERE id='\(id)'") }
}
