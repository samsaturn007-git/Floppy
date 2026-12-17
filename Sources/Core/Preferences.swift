import CoreFoundation
import Foundation

/// Select display and layout scalars only. No arbitrary strings, dictionaries, paths or tokens.
public struct PreferencePlan: Codable, Identifiable {
  public var id = UUID()
  public let bundle: String
  public let vault: UUID
  public var last: Date?
  public var message = "Waiting for backup"
  public init(bundle: String, vault: UUID) throws {
    try check(Self.valid(bundle), "Unsupported preference domain.")
    self.bundle = bundle
    self.vault = vault
  }
  public static func valid(_ bundle: String) -> Bool {
    bundle.contains(".") && !bundle.hasPrefix("com.apple.")
      && !bundle.hasPrefix("com.appleinternal.") && bundle.count < 180
      && bundle.allSatisfy { $0.isLetter || $0.isNumber || "-.".contains($0) }
  }
  public static func allowed(_ name: String, _ value: Any) -> Bool {
    let allowed = [
      "fontsize", "textsize", "sidebarwidth", "showtoolbar", "showsidebar", "showsstatusbar",
      "showstatusbar", "darkmode", "showlinenumbers", "tabwidth", "wraplines", "wordwrap",
      "zoomlevel", "gridspacing", "showgrid", "showruler", "showpreview", "showhiddenfiles",
      "showinspector", "autohidesidebar", "useligatures", "lineheight", "showtabs",
      "usesystemtheme", "showlineendings", "showsidebaricons", "showwhitespace", "indentwidth",
      "spellchecking", "smartquotes", "usespaces", "showdockicon", "showmenubaricon", "showmenu",
      "speed",
    ]
    guard allowed.contains(name.lowercased()), let n = value as? NSNumber else { return false }
    return n.doubleValue.isFinite && n.doubleValue >= 0 && n.doubleValue <= 16384
  }
  public static func filtered(_ input: [String: Any]) -> [String: Any] {
    input.filter { allowed($0.key, $0.value) }
  }
  public func values() throws -> [String: Any] {
    try check(Self.valid(bundle), "Invalid preference domain.")
    let all =
      CFPreferencesCopyMultiple(
        nil, bundle as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String: Any]
      ?? [:]
    return Self.filtered(all)
  }
  public func versions(_ v: Vault) -> [Entry] {
    v.entries.filter { $0.path == path && $0.deleted == nil }.sorted { $0.created > $1.created }
  }
  public var path: String { "Floppy Settings/" + bundle + ".plist" }
  public static func retained(_ dates: [Date]) -> Set<Date> {
    let cal = Calendar(identifier: .iso8601)
    var days = Set<Date>()
    var weeks = Set<Date>()
    var keep = Set<Date>()
    for d in dates.sorted(by: >) {
      if days.count < 7 && days.insert(cal.startOfDay(for: d)).inserted {
        keep.insert(d)
        continue
      }
      if weeks.count < 4, let week = cal.dateInterval(of: .weekOfYear, for: d)?.start,
        weeks.insert(week).inserted
      {
        keep.insert(d)
      }
    }
    return keep
  }
  public mutating func backup(_ v: Vault) throws {
    try check(v.id == vault, "Unlock the configured vault.")
    let fields = try values()
    try check(!fields.isEmpty, "No supported layout preferences. Other settings skipped.")
    let data = try PropertyListSerialization.data(
      fromPropertyList: fields, format: .binary, options: 0)
    let saved = try v.record(data, path: path)
    last = saved.created
    message = "Saved \(fields.count) layout preferences"
    let versions = versions(v)
    let keep = Self.retained(versions.map(\.created))
    for old in versions where !keep.contains(old.created) { try v.setDeleted(old, true) }
  }
  public func decode(_ entry: Entry, in v: Vault) throws -> [String: Any] {
    try check(
      entry.path == path && entry.size <= block && entry.deleted == nil
        && v.entries.contains(entry), "Not an active settings snapshot.")
    let bytes = try v.read(entry, offset: 0, count: Int(entry.size))
    guard
      let data = try PropertyListSerialization.propertyList(from: bytes, format: nil)
        as? [String: Any], !data.isEmpty, data.count == Self.filtered(data).count
    else { throw Problem("Unsupported settings in the snapshot.") }
    return data
  }
  public func apply(_ entry: Entry, in v: Vault, expected: [String: Any]) throws {
    try check(Self.valid(bundle) && v.id == vault, "Wrong destination or vault.")
    let fresh = try values()
    try check(
      NSDictionary(dictionary: expected).isEqual(to: fresh),
      "Settings changed after review. Preview again.")
    let incoming = try decode(entry, in: v)
    let rollback = fresh.filter { incoming.keys.contains($0.key) }
    let absent = incoming.keys.filter { fresh[$0] == nil }
    let recovery: [String: Any] = ["previous": rollback, "absent": Array(absent)]
    let payload = try PropertyListSerialization.data(
      fromPropertyList: recovery, format: .binary, options: 0)
    try v.record(payload, path: "Floppy Rollback/" + bundle + ".plist")
    func write(_ fields: [String: Any], remove: [String]) -> Bool {
      CFPreferencesSetMultiple(
        fields as CFDictionary, remove as CFArray, bundle as CFString, kCFPreferencesCurrentUser,
        kCFPreferencesAnyHost)
      return CFPreferencesSynchronize(
        bundle as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    }
    if write(incoming, remove: []), let result = try? values(),
      NSDictionary(dictionary: incoming).isEqual(
        to: result.filter { incoming.keys.contains($0.key) })
    {
      return
    }
    let ok = write(rollback, remove: absent)
    throw Problem(
      ok
        ? "Apply failed. Previous settings reapplied."
        : "Apply and rollback failed. Preserve the vault recovery snapshot.")
  }
}

extension PreferencePlan {
  public var rollbackPath: String { "Floppy Rollback/" + bundle + ".plist" }
  public func rollbackVersions(_ v: Vault) -> [Entry] {
    v.entries.filter { $0.path == rollbackPath && $0.deleted == nil }.sorted {
      $0.created > $1.created
    }
  }
  public func rollback(_ e: Entry, in v: Vault) throws {
    try check(
      Self.valid(bundle) && v.id == vault && rollbackVersions(v).contains(e) && e.size <= block,
      "Incorrect rollback version.")
    let bytes = try v.read(e, offset: 0, count: Int(e.size))
    guard
      let document = try PropertyListSerialization.propertyList(from: bytes, format: nil)
        as? [String: Any],
      let values = document["previous"] as? [String: Any],
      let absent = document["absent"] as? [String],
      values.count == Self.filtered(values).count, absent.allSatisfy({ Self.allowed($0, 0) })
    else { throw Problem("Unsupported rollback payload.") }
    let now = try self.values()
    let keys = Set(values.keys).union(absent)
    let before: [String: Any] = [
      "previous": now.filter { keys.contains($0.key) },
      "absent": Array(keys.filter { now[$0] == nil }),
    ]
    try v.record(
      PropertyListSerialization.data(fromPropertyList: before, format: .binary, options: 0),
      path: rollbackPath)
    CFPreferencesSetMultiple(
      values as CFDictionary, absent as CFArray, bundle as CFString, kCFPreferencesCurrentUser,
      kCFPreferencesAnyHost)
    try check(
      CFPreferencesSynchronize(
        bundle as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost),
      "Rollback could not be synchronized. Previous values were backed up.")
    let applied = try self.values()
    try check(
      NSDictionary(dictionary: values).isEqual(to: applied.filter { keys.contains($0.key) }),
      "Rollback verification failed. Previous values were backed up.")
  }
}
