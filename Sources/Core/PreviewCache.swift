import Foundation

/// Session-local LRU of encrypted blocks. The caller checks the file stamp and
/// authenticates every block, including hits. Verification and export bypass this cache.
final class PreviewCache {
  struct Key: Hashable {
    let entry: UUID
    let stamp: Stamp
    let offset: Int64
  }
  private let lock = NSLock()
  private var limit = 0
  private var blocks: [Key: Data] = [:]
  private var order = [Key]()
  private var used = 0
  var byteCount: Int { lock.withLock { used } }

  func resize(_ bytes: Int) {
    lock.withLock {
      limit = max(0, min(bytes, 128 * block))
      trim()
    }
  }
  private func trim() {
    while used > limit, let oldest = order.first {
      order.removeFirst()
      used -= blocks.removeValue(forKey: oldest)?.count ?? 0
    }
  }

  func value(_ key: Key) -> Data? {
    lock.withLock {
      guard let data = blocks[key] else { return nil }
      order.removeAll { $0 == key }
      order.append(key)
      return data
    }
  }

  func insert(_ data: Data, for key: Key) {
    lock.withLock {
      guard data.count <= limit, blocks[key] == nil else { return }
      used += data.count
      blocks[key] = data
      order.append(key)
      trim()
    }
  }
}
