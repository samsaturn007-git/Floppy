import AppKit
import Core

extension Model {
  /// A Finder selection is an explicit list. Never expand it to the containing folder.
  func previewOrganization(_ urls: [URL]) throws {
    try check(busy == nil && panel == nil && plan.isEmpty, "Finish the current review first.")
    guard let root = urls.first?.parent, !urls.isEmpty,
      urls.allSatisfy({ $0.isFileURL && $0.parent.standardizedFileURL == root.standardizedFileURL })
    else { throw Problem("Select files in a single folder.") }
    try check(
      !root.inVault && !root.isSync && !root.resolvingSymlinksInPath().isSync
        && !drives.contains(where: { $0.sync && root.within($0.url) }),
      "Choose ordinary files outside vaults and sync folders.")
    try check(
      urls.allSatisfy { (try? Stamp($0)) != nil }, "Select regular files, without folders or links."
    )
    let result = try Scan.run(urls)
    try check(
      result.files.count == urls.count && result.files.allSatisfy(\.readyToOrganize),
      "Select ordinary local files. Skip links, tool data and partial downloads.")
    plan = result.files
    panel = .finderOrganize
  }
}
