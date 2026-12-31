import Foundation
import FileProvider

final class Observer: NSObject, NSFileProviderEnumerationObserver, NSFileProviderChangeObserver {
  var names = [String]()
  var error: Error?
  var finished = false
  func didEnumerate(_ items: [NSFileProviderItem]) { names += items.map(\.filename) }
  func finishEnumerating(upTo page: NSFileProviderPage?) { finished = page == nil }
  func finishEnumeratingWithError(_ error: Error) { self.error = error }
  func didUpdate(_ items: [NSFileProviderItem]) { fatalError("Unexpected mutation") }
  func didDeleteItems(withIdentifiers ids: [NSFileProviderItemIdentifier]) { fatalError("Unexpected deletion") }
  func finishEnumeratingChanges(upTo anchor: NSFileProviderSyncAnchor, moreComing: Bool) { finished = !moreComing }
}

@main enum Checks {
  static func main() throws {
    try checkVolumeResource()
    let domain = NSFileProviderDomain(identifier: .init(UUID().uuidString), displayName: "Floppy Probe")
    let driver = Probe(domain: domain)
    let request = NSFileProviderRequest()
    let enumerator = try driver.enumerator(for: .rootContainer, request: request)
    let observer = Observer()
    enumerator.enumerateItems(for: observer, startingAt: NSFileProviderPage(NSFileProviderPage.initialPageSortedByName as Data))
    precondition(observer.finished && observer.names == ["Ranges.bin"])
    observer.finished = false
    enumerator.currentSyncAnchor? { anchor in
      enumerator.enumerateChanges?(for: observer, from: anchor!)
    }
    precondition(observer.finished && observer.error == nil)
    let peer = Probe(domain: NSFileProviderDomain(identifier: .init(UUID().uuidString), displayName: "Peer"))
    let otherRoot = try peer.enumerator(for: .rootContainer, request: request)
    otherRoot.currentSyncAnchor? { anchor in
      enumerator.enumerateChanges?(for: observer, from: anchor!)
    }
    precondition((observer.error as? NSFileProviderError)?.code == .syncAnchorExpired)
    observer.error = nil
    enumerator.enumerateChanges?(for: observer, from: NSFileProviderSyncAnchor(Data()))
    precondition((observer.error as? NSFileProviderError)?.code == .syncAnchorExpired)
    let file = ProbeItem(ProbeItem.payload)
    var complete: Data?
    _ = driver.fetchContents(for: file.itemIdentifier, version: nil, request: request) { url, _, error in
      precondition(error == nil)
      complete = try! Data(contentsOf: url!)
      try! FileManager.default.removeItem(at: url!)
    }
    precondition(complete?.count == ProbeItem.length)
    var transferred = 0
    for i in 0..<100 {
      let offset = i == 99 ? ProbeItem.length - 1 : i * 37003
      let range = NSRange(location: offset, length: min(8192, ProbeItem.length - offset))
      _ = driver.fetchPartialContents(for: file.itemIdentifier, version: file.itemVersion, request: request,
          minimalRange: range, aligningTo: 4096, options: []) { url, _, delivered, _, error in
        precondition(error == nil && delivered.location % 4096 == 0 && NSIntersectionRange(range, delivered) == range)
        let input = try! FileHandle(forReadingFrom: url!)
        try! input.seek(toOffset: UInt64(delivered.location))
        let data = try! input.read(upToCount: delivered.length)
        precondition(data == complete!.subdata(in: Range(delivered)!))
        transferred += data!.count
        try! input.close()
        try! FileManager.default.removeItem(at: url!)
      }
    }
    let other = NSFileProviderItemVersion(contentVersion: Data([2]), metadataVersion: Data([1]))
    precondition((try? driver.stage(file.itemIdentifier, other, NSRange(location: 0, length: 1), 4096)) == nil)
    for (start, length, alignment) in [(ProbeItem.length, 1, 4096), (0, 0, 4096), (0, 1, 0), (Int.max, 1, 4096)] {
      let invalid = NSRange(location: start, length: length)
      precondition((try? driver.stage(file.itemIdentifier, file.itemVersion, invalid, alignment)) == nil)
    }
    let end = NSRange(location: ProbeItem.length - 1, length: Int.max)
    let (url, _, clipped) = try driver.stage(file.itemIdentifier, file.itemVersion, end, 4096)
    precondition(NSMaxRange(clipped) == ProbeItem.length && clipped.length <= 4096)
    try FileManager.default.removeItem(at: url)
    precondition(!file.capabilities.contains(.allowsWriting))
    var refused = 0
    func checkDenial(_ error: Error?) {
      precondition((error as? CocoaError)?.code == .fileWriteNoPermission)
      refused += 1
    }
    _ = driver.createItem(basedOn: file, fields: .contents, contents: nil, options: [],
                          request: request) { _, _, _, error in checkDenial(error) }
    _ = driver.modifyItem(file, baseVersion: file.itemVersion, changedFields: .contents, contents: nil,
                          options: [], request: request) { _, _, _, error in checkDenial(error) }
    _ = driver.deleteItem(identifier: file.itemIdentifier, baseVersion: file.itemVersion,
                          options: [], request: request) { error in checkDenial(error) }
    precondition(refused == 3)
    print("PASS cross-domain anchor and invalid ranges rejected, tail clipped, create, modify and delete refused")
    print("PASS File Provider in-process domain, placeholder metadata, anchors, stale version rejected, read-only")
    print("PASS 100 partial reads matched full contents ·", transferred, "bytes")
  }
}
