import Core
import CoreSpotlight
import CryptoKit
import Foundation
import UniformTypeIdentifiers

struct DriveFile: Codable, Identifiable {
  let account: UUID
  let relative: String
  let size: Int64
  var name: String { (relative as NSString).lastPathComponent }
  var id: String {
    "floppy-drive-" + hex(SHA256.hash(data: Data((account.uuidString + "/" + relative).utf8)))
  }
  static func allowed(_ path: String) -> Bool {
    !path.contains("\0")
      && path.components(separatedBy: "/").allSatisfy {
        !$0.isEmpty && !$0.hasPrefix(".") && $0 != Vault.header
          && !$0.lowercased().hasSuffix(".app")
      }
  }
  func resolve(in disk: CloudDisk, accounts: [DriveAccount]) throws -> URL {
    guard disk.mounted, let match = accounts.first(where: { $0.id == account }),
      Self.allowed(relative)
    else { throw Problem("Reconnect this file’s account or refresh Cloud Drive.") }
    let url = try disk.mount.safeChild(match.name + "/" + relative)
    _ = try Stamp(url)
    return url
  }
}

struct CloudSearch {
  // Exercise the actual bundle identity. No app settings, accounts or production
  // index domain are used by the release diagnostic.
  static func checkBundle() async throws {
    let token = UUID().uuidString.replacingOccurrences(of: "-", with: "")
    let root = fm.temporaryDirectory.child("FloppySearch" + token)
    try fm.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: root) }
    let search = Self(
      disk: CloudDisk(root: root, binary: root), domain: "local.floppy.test." + token)
    let account = DriveAccount(name: "Test", provider: .folder)
    let file = DriveFile(
      account: account.id, relative: "Test" + token + ".mov", size: 40_000_000_000)
    do {
      try await search.publish([file], accounts: [account])
      var found = false
      for _ in 0..<16 {
        let query = CSSearchQuery(
          queryString: "title == \"\(file.name)\"cd",
          queryContext: CSSearchQueryContext())
        for try await result in query.results where result.item.uniqueIdentifier == file.id {
          found = true
          break
        }
        if found { break }
        try await Task.sleep(for: .milliseconds(350))
      }
      try check(found, "Spotlight did not return the test filename.")
    } catch {
      try? await search.clear()
      throw error
    }
    try await search.clear()
  }
  let disk: CloudDisk
  var domain = "local.floppy.mac.cloud"
  var url: URL { disk.root.child("Names.json") }
  // The local Spotlight service can restart mid-batch. Each operation below is
  // idempotent by identifier. Never retry invalid items or a quota failure.
  static func withIndex(_ action: (CSSearchableIndex) async throws -> Void) async throws {
    for attempt in 0...3 {
      try Task.checkCancellation()
      do {
        try await action(.default())
        return
      } catch let error as CSIndexError
        where attempt < 3
        && (error.code == .remoteConnectionError || error.code == .indexUnavailableError)
      {
        try await Task.sleep(for: .milliseconds(300 << attempt))
      }
    }
  }
  func load() throws -> [DriveFile] {
    guard url.exists else { return [] }
    return try JSONDecoder().decode([DriveFile].self, from: Data(contentsOf: url))
  }
  func refresh(_ accounts: [DriveAccount], operation: DriveRead? = nil) throws -> [DriveFile] {
    var files = [DriveFile]()
    for account in accounts {
      try Task.checkCancellation()
      let entries = try disk.listing(account, operation: operation)
      var seen = Set<String>()
      for entry in entries where DriveFile.allowed(entry.Path) && seen.insert(entry.Path).inserted {
        files.append(DriveFile(account: account.id, relative: entry.Path, size: entry.Size))
      }
    }
    return files
  }
  /// An inaccessible provider must not prevent updates for the other accounts.
  /// Keep the last successful names for failed accounts and retry them sooner.
  func refreshAvailable(_ accounts: [DriveAccount], operation: DriveRead? = nil) throws
    -> (files: [DriveFile], unavailable: [String], denied: [UUID]) {
    var files = [DriveFile]()
    var unavailable = [String]()
    var denied = [UUID]()
    var previous: [DriveFile]?
    for account in accounts {
      do {
        try operation?.checkCancellation()
        files += try refresh([account], operation: operation)
      } catch is CancellationError {
        throw CancellationError()
      } catch let failure as ProviderFailure where failure.status == 401 || failure.status == 403 {
        denied.append(account.id)
      } catch {
        try Task.checkCancellation()
        if previous == nil { previous = try load() }
        files += previous?.filter { $0.account == account.id && DriveFile.allowed($0.relative) } ?? []
        unavailable.append(account.name)
      }
    }
    return (files, unavailable, denied)
  }

  func exclude(_ accounts: Set<UUID>) async throws -> Int {
    let previous = try load()
    let removed = previous.filter { accounts.contains($0.account) }.map(\.id)
    let retained = previous.filter { !accounts.contains($0.account) }
    if !removed.isEmpty {
      try await Self.withIndex { try await $0.deleteSearchableItems(withIdentifiers: removed) }
      try JSONEncoder().encode(retained).write(to: url, options: .atomic)
    }
    return retained.count
  }

  func clear() async throws {
    try await Self.withIndex { try await $0.deleteSearchableItems(withDomainIdentifiers: [domain]) }
    if url.exists { try fm.removeItem(at: url) }
  }
  func publish(_ files: [DriveFile], accounts: [DriveAccount]) async throws {
    try check(
      CSSearchableIndex.isIndexingAvailable(),
      "Spotlight is unavailable. Enable indexing in System Settings.")
    let names = Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, $0.displayName) })
    // Identifiers carry no paths. Resolve only against the latest local manifest.
    let previous = try load()
    let keep = Set(files.map(\.id))
    let stale = previous.map(\.id).filter { !keep.contains($0) }
    if !stale.isEmpty {
      try await Self.withIndex { try await $0.deleteSearchableItems(withIdentifiers: stale) }
    }
    try JSONEncoder().encode(files).write(to: url, options: .atomic)
    for first in stride(from: 0, to: files.count, by: 400) {
      try Task.checkCancellation()
      let batch = files[first..<min(first + 400, files.count)].map { file in
        let attributes = CSSearchableItemAttributeSet(contentType: .data)
        attributes.title = file.name
        attributes.displayName = file.name
        attributes.contentDescription = "Floppy  ›  " + (names[file.account] ?? "Cloud Drive")
        attributes.keywords = ["Floppy", file.name]
        let item = CSSearchableItem(
          uniqueIdentifier: file.id, domainIdentifier: domain, attributeSet: attributes)
        item.expirationDate = .distantFuture
        return item
      }
      try await Self.withIndex { try await $0.indexSearchableItems(batch) }
    }
  }
}
