import AppKit
import Carbon.HIToolbox
import IOKit.ps

/// Never serialize a clip, search term or queue. Even favorites expire.
struct ClipHistory {
  struct Entry: Identifiable {
    enum Kind: String, CaseIterable { case text = "Text", link = "Link", color = "Color" }
    let id = UUID()
    let text: String
    let kind: Kind
    let created: TimeInterval
    var starred = false
  }

  enum State { case off, collecting, paused, denied }
  private(set) var state: State = .off
  private(set) var entries = [Entry]()
  private(set) var queue = [UUID]()
  private(set) var lifetime = 15
  private var previous: (count: Int, app: String?)?
  private static let sensitiveApps = ["1password", "agilebits", "bitwarden", "dashlane", "lastpass",
    "keepass", "keepersecurity", "strongbox", "protonpass", "apple.passwords", "keychainaccess", "loginwindow"]
  // Reject unknown flavors too. Password managers can provide a plain-text
  // representation alongside a private, concealed or transient marker.
  private static let allowed: Set<String> = ["public.utf8-plain-text", "public.utf16-plain-text",
    "public.utf16-external-plain-text", "NSStringPboardType", "public.html", "public.rtf",
    "public.url", "public.url-name", "Apple HTML pasteboard type", "NeXT Rich Text Format v1.0 pasteboard type",
    "Apple Web Archive pasteboard type", "com.apple.webarchive", "org.nspasteboard.source"]

  mutating func start(allowed: Bool, count: Int, app: String?) {
    if !allowed { clear() }
    state = allowed ? .collecting : .denied
    previous = (count, app)
  }
  mutating func pause() { state = .paused; previous = nil }
  mutating func clear() { entries.removeAll(); queue.removeAll() }
  mutating func stop() { clear(); state = .off; previous = nil }
  mutating func boundary() { previous = nil }
  func pending(_ count: Int, app: String?) -> Bool {
    previous?.count != count || previous?.app != app
  }

  static func eligible(_ app: String?, exclusions: Set<String>) -> Bool {
    guard let id = app?.lowercased(), !id.isEmpty else { return false }
    return !exclusions.contains(id) && !sensitiveApps.contains(where: id.contains)
  }

  mutating func observe(count: Int, app: String?, exclusions: Set<String>, allowed: Bool,
                        safe: Bool, now: TimeInterval, read: () -> String?) {
    guard safe else { stop(); return }
    guard state == .collecting else { return }
    guard allowed else { stop(); state = .denied; return }
    let old = previous
    previous = (count, app)
    guard let old, count != old.count, app == old.app, Self.eligible(app, exclusions: exclusions),
          let text = read(), text.utf8.count <= 16384, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
          !text.contains("\0"), !Self.sensitive(text)
    else { return }
    var kind = Entry.Kind.text
    if let url = URLComponents(string: text), url.scheme != nil, url.host != nil {
      guard url.password == nil && url.user == nil else { return }
      if ["http", "https"].contains(url.scheme?.lowercased() ?? "") { kind = .link }
    } else if text.range(of: #"^#[0-9a-fA-F]{6}$"#, options: .regularExpression) != nil { kind = .color }
    entries.insert(.init(text: text, kind: kind, created: now), at: 0)
    while entries.count > 50 { remove(entries.last!.id) }
  }

  // Also screen plain text from apps that supply no concealed marker.
  // Inspect decoded URL fields in memory, without following or logging a link.
  private static func sensitive(_ text: String) -> Bool {
    let pattern = #"(?i)-----BEGIN [^-]*PRIVATE KEY|(?:password|passphrase|secret|token|api[_-]?key|authorization|otp|[?&#](?:code|sig|signature|x-amz-signature))["']?\s*[:=]|(?:bearer|basic)\s+\S+|^\s*[0-9]{4,8}\s*$|\b(?:sk-(?:proj-)?|gh[pousr]_|github_pat_|xox[baprs]-)[A-Za-z0-9_-]{16,}|\beyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+"#
    if text.range(of: pattern, options: .regularExpression) != nil { return true }
    guard text.contains("%"), let decoded = text.removingPercentEncoding else { return false }
    return decoded.range(of: pattern, options: .regularExpression) != nil
  }

  static func read(_ board: NSPasteboard, count: Int, exclusions: Set<String>) -> String? {
    guard board.changeCount == count, let items = board.pasteboardItems, items.count == 1,
          let item = items.first, item.types.contains(.string),
          item.types.allSatisfy({ allowed.contains($0.rawValue) }) else { return nil }
    let source = NSPasteboard.PasteboardType("org.nspasteboard.source")
    if item.types.contains(source), !eligible(item.string(forType: source), exclusions: exclusions) { return nil }
    guard let data = item.data(forType: .string), data.count <= 16384, board.changeCount == count else { return nil }
    return String(data: data, encoding: .utf8)
  }

  func filter(_ query: String, kind: Entry.Kind?, stars: Bool) -> [Entry] {
    entries.filter {
      (kind == nil || $0.kind == kind) && (!stars || $0.starred)
        && (query.isEmpty || $0.text.localizedCaseInsensitiveContains(query))
    }
  }
  mutating func star(_ id: UUID) {
    if let i = entries.firstIndex(where: { $0.id == id }) { entries[i].starred.toggle() }
  }
  mutating func enqueue(_ id: UUID) {
    guard entries.contains(where: { $0.id == id }), queue.count < 50 else { return }
    queue.append(id)
  }
  mutating func remove(_ id: UUID) { entries.removeAll { $0.id == id }; queue.removeAll { $0 == id } }
  mutating func clearQueue() { queue.removeAll() }
  mutating func expire(_ now: TimeInterval, minutes: Int? = nil) {
    if let minutes, [1, 5, 15, 60].contains(minutes) { lifetime = minutes }
    entries.removeAll { now < $0.created || now - $0.created >= Double(lifetime * 60) }
    let retained = Set(entries.map(\.id))
    queue.removeAll { !retained.contains($0) }
  }

  // Called only by the Copy and Copy Next buttons. Never observe or synthesize Cmd-V.
  mutating func copy(_ id: UUID? = nil, now: TimeInterval, safe: Bool,
                     write: (String) -> Bool) -> Bool {
    expire(now)
    guard safe else { stop(); return false }
    guard let key = id ?? queue.first, let item = entries.first(where: { $0.id == key }),
          write(item.text) else { return false }
    if id == nil { queue.removeFirst() }
    boundary()
    return true
  }
  static func stage(_ text: String, on board: NSPasteboard) -> Bool {
    let item = NSPasteboardItem()
    guard item.setString(text, forType: .string),
          item.setString("", forType: .init("org.nspasteboard.TransientType")) else { return false }
    board.prepareForNewContents(with: .currentHostOnly)
    return board.writeObjects([item])
  }
}

struct DesktopSafety {
  var loggedIn: Bool
  var secure: Bool
  var externalPower: Bool
  var lowPower: Bool
  var hot: Bool
  var available: Bool { loggedIn && !secure }
  var canStayAwake: Bool { available && externalPower && !lowPower && !hot }

  static var active: Bool {
    guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
    return session[kCGSessionOnConsoleKey] as? Bool == true && session[kCGSessionLoginDoneKey] as? Bool == true
      && session["CGSSessionScreenIsLocked"] as? Bool != true && !IsSecureEventInputEnabled()
  }
  static func current() -> Self {
    let source = IOPSCopyPowerSourcesInfo().flatMap {
      IOPSGetProvidingPowerSourceType($0.takeRetainedValue())?.takeUnretainedValue() as String?
    }
    let info = ProcessInfo.processInfo
    return Self(loggedIn: active, secure: IsSecureEventInputEnabled(), externalPower: source == kIOPSACPowerValue,
                lowPower: info.isLowPowerModeEnabled, hot: info.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue)
  }
}
