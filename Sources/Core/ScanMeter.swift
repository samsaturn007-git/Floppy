import Darwin
import Foundation

/// One meter per synchronous walk. Count names at the first branching level
/// without a second recursive scan. A directory earns its share after leaving
/// its subtree. Roots have equal weight in a multi-root scan.
public final class ScanMeter {
  public struct Reading: Equatable, Sendable {
    public var files = 0
    public var bytes: Int64 = 0
    public var skipped = 0
    public var fraction: Double?
    public init() {}
  }

  private var reading = Reading()
  private var last: TimeInterval = 0
  private var index = 0, roots = 1, entered = 0, count = 0, depth = 1
  private let publish: (Reading) throws -> Void
  public init(_ publish: @escaping (Reading) throws -> Void) { self.publish = publish }

  func begin(_ root: URL, index: Int, roots: Int) throws {
    self.index = index
    self.roots = roots
    depth = 1
    try countNames(in: root)
  }

  private func countNames(in root: URL) throws {
    entered = 0
    count = 0
    guard let dir = opendir(root.path) else { return }
    defer { closedir(dir) }
    while let entry = readdir(dir) {
      if entry.pointee.d_name.0 != 46 { count += 1 }
      if count.isMultiple(of: 1024) { try Task.checkCancellation() }
    }
  }

  func visit(_ url: URL, level: Int, skipped: Int) throws {
    // A folder containing one large subtree would otherwise sit at 0% for
    // the whole scan. Only count inside it once the walker has cleared all
    // exclusions, access checks and package boundaries and entered the child.
    if count == 1 && level == depth + 1 && entered == 1 {
      depth = level
      try countNames(in: url.deletingLastPathComponent())
    }
    if level == depth { entered += 1 }
    // Throttle both UI invalidations and the control checkpoint, including
    // walks containing nothing but empty directories or excluded items.
    let now = Date.timeIntervalSinceReferenceDate
    guard now - last >= 0.18 else { return }
    last = now
    reading.skipped = skipped
    if count > 0 {
      let share = min(0.99, Double(max(0, entered - 1)) / Double(count))
      reading.fraction = (Double(index) + share) / Double(roots)
    } else { reading.fraction = nil }
    try publish(reading)
  }

  func append(_ item: Item) {
    reading.files += 1
    reading.bytes += item.size
  }

  func finish(skipped: Int) throws {
    reading.fraction = 1
    reading.skipped = skipped
    try publish(reading)
  }
}
