import Foundation

/// The complete failure message understood by the archive client. No URL,
/// provider error text or authentication material is decoded or journaled.
public struct ProviderFailure: LocalizedError, Decodable {
  public let status: Int
  public let until: Int64
  public init(status: Int, until: Int64 = 0) {
    self.status = status
    self.until = until
  }
  public var reason: ArchivePause.Reason? {
    switch status {
    case 401: return .signIn
    case 403: return .permission
    case 507: return .quota
    case 429: return .throttled
    case 0, 408, 500, 502, 503, 504: return .unavailable
    default: return nil
    }
  }
  public var errorDescription: String? {
    switch reason {
    case .signIn: return "Sign in again to the original account before checking the copy."
    case .permission: return "Check access to this folder with the original account."
    case .quota: return "Make more space in the original account before continuing."
    case .throttled, .unavailable: return "The account is temporarily unavailable. Check Activity before starting another transfer."
    case nil: return "Check both locations. Floppy could not confirm the online version."
    }
  }
}

/// A separate row survives Stop Tracking and applies to this account alone.
/// An indefinite hold needs an explicit user action before another check.
public struct ArchivePause: Identifiable, Codable, Equatable {
  public enum Reason: String, Codable {
    case signIn, permission, quota, throttled, unavailable
    public var temporary: Bool { self == .throttled || self == .unavailable }
  }
  public let id: UUID
  public let account: UUID
  public let reason: Reason
  public let until: Date?

  public init?(_ failure: ProviderFailure, account: UUID, attempt: Int,
               now: Date = Date(), jitter: Double = .random(in: 0.9...1.1)) {
    guard let reason = failure.reason else { return nil }
    self.id = UUID()
    self.account = account
    self.reason = reason
    if reason.temporary {
      let seconds = min(120, 3 * pow(2.0, Double(max(0, min(6, attempt)))) * min(1.1, max(0.9, jitter)))
      let deadline = Date(timeIntervalSince1970: Double(failure.until) / 1000)
      self.until = max(now.addingTimeInterval(seconds), deadline)
    } else {
      self.until = nil
    }
  }

  public func blocks(automatic: Bool, now: Date = Date()) -> Bool {
    until.map { now < $0 } ?? automatic
  }

  public static func check(_ account: UUID, in db: Journal, automatic: Bool = false,
                           now: Date = Date()) throws {
    let blocked = try db.load(Self.self).contains { $0.account == account && $0.blocks(automatic: automatic, now: now) }
    if blocked { throw Problem("This account is paused. Check Activity before trying again.") }
  }

  // Caller holds both the account lock and an open journal transaction.
  static func replace(_ account: UUID, in db: Journal, with next: Self?) throws {
    for pause in try db.load(Self.self) where pause.account == account { try db.remove(pause.id) }
    if let next { try db.save(next) }
  }
}
