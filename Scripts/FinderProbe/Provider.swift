// Isolated read-only driver comparison. There is no account backend and
// no path to Floppy's credentials, journals, mounts or pending cache.
import FileProvider
import Foundation
import UniformTypeIdentifiers

final class ProbeItem: NSObject, NSFileProviderItem {
  static let payload = NSFileProviderItemIdentifier("generated-v1")
  static let length = 4 * 1024 * 1024 + 23
  let itemIdentifier: NSFileProviderItemIdentifier
  init(_ identifier: NSFileProviderItemIdentifier) { itemIdentifier = identifier }
  var parentItemIdentifier: NSFileProviderItemIdentifier { .rootContainer }
  var directory: Bool { itemIdentifier == .rootContainer }
  var filename: String { directory ? "Floppy Probe" : "Ranges.bin" }
  var contentType: UTType { directory ? .folder : .data }
  var documentSize: NSNumber? { directory ? nil : NSNumber(value: Self.length) }
  var capabilities: NSFileProviderItemCapabilities { directory ? [.allowsContentEnumerating] : [.allowsReading] }
  var itemVersion: NSFileProviderItemVersion {
    .init(contentVersion: Data([1]), metadataVersion: Data([1]))
  }
}

final class ProbeEnumerator: NSObject, NSFileProviderEnumerator {
  let anchor: NSFileProviderSyncAnchor
  init(_ domain: NSFileProviderDomain) {
    anchor = NSFileProviderSyncAnchor(Data((domain.identifier.rawValue + "/v1").utf8))
  }
  func invalidate() {}
  func enumerateItems(for observer: NSFileProviderEnumerationObserver, startingAt page: NSFileProviderPage) {
    observer.didEnumerate([ProbeItem(ProbeItem.payload)])
    observer.finishEnumerating(upTo: nil)
  }
  func currentSyncAnchor(completionHandler: @escaping (NSFileProviderSyncAnchor?) -> Void) {
    completionHandler(anchor)
  }
  func enumerateChanges(for observer: NSFileProviderChangeObserver, from old: NSFileProviderSyncAnchor) {
    guard old == anchor else {
      observer.finishEnumeratingWithError(NSFileProviderError(.syncAnchorExpired))
      return
    }
    observer.finishEnumeratingChanges(upTo: anchor, moreComing: false)
  }
}

@objc(FloppyProbe)
final class Probe: NSObject, NSFileProviderReplicatedExtension, NSFileProviderPartialContentFetching {
  typealias ID = NSFileProviderItemIdentifier
  typealias Version = NSFileProviderItemVersion
  typealias Request = NSFileProviderRequest
  typealias Fields = NSFileProviderItemFields
  typealias Change = (NSFileProviderItem?, Fields, Bool, Error?) -> Void
  let domain: NSFileProviderDomain
  required init(domain: NSFileProviderDomain) { self.domain = domain }
  func invalidate() {}
  func enumerator(for id: ID, request: Request) throws -> NSFileProviderEnumerator {
    guard id == .rootContainer || id == .workingSet else { throw NSFileProviderError(.noSuchItem) }
    return ProbeEnumerator(domain)
  }
  func item(for id: ID, request: Request, completionHandler: @escaping (NSFileProviderItem?, Error?) -> Void) -> Progress {
    if id == ProbeItem.payload || id == .rootContainer { completionHandler(ProbeItem(id), nil) }
    else { completionHandler(nil, NSFileProviderError(.noSuchItem)) }
    return Progress()
  }

  func stage(_ id: ID, _ version: Version?, _ range: NSRange, _ alignment: Int) throws -> (URL, ProbeItem, NSRange) {
    let item = ProbeItem(id)
    guard id == ProbeItem.payload else { throw NSFileProviderError(.noSuchItem) }
    guard version == nil || version == item.itemVersion else { throw NSFileProviderError(.versionNoLongerAvailable) }
    let size = ProbeItem.length
    guard range.location >= 0, range.location < size, range.length > 0, alignment > 0 else {
      throw CocoaError(.fileReadCorruptFile)
    }
    let start = range.location / alignment * alignment
    let end = range.location + min(size - range.location, range.length)
    let padding = end % alignment == 0 ? 0 : alignment - end % alignment
    let count = end + min(padding, size - end) - start
    #if PROBE_TEST
      let folder = FileManager.default.temporaryDirectory
    #else
      guard let manager = NSFileProviderManager(for: domain) else { throw NSFileProviderError(.providerNotFound) }
      let folder = try manager.temporaryDirectoryURL()
    #endif
    let url = folder.appendingPathComponent(UUID().uuidString)
    try Data().write(to: url, options: .withoutOverwriting)
    do {
      let file = try FileHandle(forWritingTo: url)
      defer { try? file.close() }
      try file.seek(toOffset: UInt64(start))
      let data = Data((start..<(start + count)).map { UInt8(truncatingIfNeeded: $0 / 257) })
      try file.write(contentsOf: data)
      try file.close()
      return (url, item, NSRange(location: start, length: count))
    } catch {
      try? FileManager.default.removeItem(at: url)
      throw error
    }
  }

  func fetchContents(for id: ID, version: Version?, request: Request,
                     completionHandler: @escaping (URL?, NSFileProviderItem?, Error?) -> Void) -> Progress {
    do {
      let (url, item, _) = try stage(id, version, NSRange(location: 0, length: ProbeItem.length), 1)
      completionHandler(url, item, nil)
    } catch { completionHandler(nil, nil, error) }
    return Progress()
  }
  func fetchPartialContents(for id: ID, version: Version, request: Request, minimalRange: NSRange,
    aligningTo alignment: Int, options: NSFileProviderFetchContentsOptions,
    completionHandler: @escaping (URL?, NSFileProviderItem?, NSRange, NSFileProviderMaterializationFlags, Error?) -> Void
  ) -> Progress {
    do {
      let (url, item, range) = try stage(id, version, minimalRange, alignment)
      completionHandler(url, item, range, [], nil)
    } catch { completionHandler(nil, nil, NSRange(), [], error) }
    return Progress()
  }
  func createItem(basedOn item: NSFileProviderItem, fields: Fields, contents: URL?,
                  options: NSFileProviderCreateItemOptions, request: Request, completionHandler: @escaping Change) -> Progress {
    completionHandler(nil, fields, false, CocoaError(.fileWriteNoPermission))
    return Progress()
  }
  func modifyItem(_ item: NSFileProviderItem, baseVersion: Version, changedFields: Fields, contents: URL?,
                  options: NSFileProviderModifyItemOptions, request: Request, completionHandler: @escaping Change) -> Progress {
    completionHandler(nil, changedFields, false, CocoaError(.fileWriteNoPermission))
    return Progress()
  }
  func deleteItem(identifier: ID, baseVersion: Version, options: NSFileProviderDeleteItemOptions,
                  request: Request, completionHandler: @escaping (Error?) -> Void) -> Progress {
    completionHandler(CocoaError(.fileWriteNoPermission))
    return Progress()
  }
}
