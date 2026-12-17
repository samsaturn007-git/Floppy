import Foundation

extension Receipt {
  public var aliasResolves: Bool {
    guard let alias, alias.exists, location?.connected == true,
      let resolved = try? URL(resolvingAliasFileAt: alias, options: [.withoutUI, .withoutMounting])
    else { return false }
    return after.matches(resolved) && after.matches(target)
  }

  // Create a new Finder alias without overwriting a changed file or an old shortcut.
  public mutating func makeAlias(in folder: URL, progress: ProgressHandler) throws {
    try check(
      kind == "Copy" && location?.connected == true && location?.sync == false
        && !folder.isSync && !folder.inVault && !target.inVault && after.matches(target),
      "Reconnect an ordinary verified destination and choose a local folder.")
    let identity = try Location.fingerprint(folder)
    try check(
      try digest(target, progress: progress) == hash && after.matches(target),
      "File differs from the verified copy.")
    let data = try target.bookmarkData(
      options: .suitableForBookmarkFile, includingResourceValuesForKeys: nil, relativeTo: nil)
    let stage = folder.child(".floppy-" + UUID().uuidString)
    let name = String(decoding: target.name.utf8.prefix(170), as: UTF8.self) + " alias"
    let destination = folder.child(name).vacant()
    try check(
      try Location.fingerprint(folder) == identity && !folder.inVault, "Alias folder changed.")
    try URL.writeBookmarkData(data, to: stage)
    let initial = try Stamp(stage)
    defer { if initial.matches(stage) { try? fm.removeItem(at: stage) } }
    let resolved = try URL(resolvingAliasFileAt: stage, options: [.withoutUI, .withoutMounting])
    try check(
      after.matches(resolved) && initial.matches(stage),
      "Shortcut did not resolve to the verified copy.")
    try publish(stage, destination)
    alias = destination
    try check(aliasResolves, "Check the new alias in Finder. The verified copy is unchanged.")
  }
}
