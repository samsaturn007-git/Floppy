import Core
import SwiftUI

enum AppRemoval {
  static func validID(_ value: String) -> Bool {
    PreferencePlan.valid(value.lowercased()) && value.lowercased() != "local.floppy.mac"
      && !["com.apple", "com.appleinternal"].contains(value.lowercased())
      && value.components(separatedBy: ".").allSatisfy { !$0.isEmpty && $0.first != "-" }
  }

  static func paths(_ bundle: String, name: String, library: URL, extended: Bool) -> [(URL, Bool)] {
    guard validID(bundle) else { return [] }
    let relative = [
      "Caches/" + bundle, "Preferences/" + bundle + ".plist", "Application Support/" + bundle,
      "Containers/" + bundle, "Saved Application State/" + bundle + ".savedState",
      "HTTPStorages/" + bundle,
      "HTTPStorages/" + bundle + ".binarycookies", "WebKit/" + bundle,
      "Cookies/" + bundle + ".binarycookies",
      "Logs/" + bundle, "Application Scripts/" + bundle, "WebKit/WebsiteData/" + bundle,
      "Application Support/CrashReporter/" + bundle + ".plist", "Caches/" + bundle + ".ShipIt",
    ]
    var result = relative.map { (library.child($0), false) }.filter { $0.0.exists }
    guard extended else { return result }
    let byHost = library.child("Preferences/ByHost")
    for file in (try? fm.contentsOfDirectory(atPath: byHost.path)) ?? [] {
      guard file.hasPrefix(bundle + "."), file.hasSuffix(".plist"),
        UUID(uuidString: String(file.dropFirst(bundle.count + 1).dropLast(6))) != nil
      else { continue }
      result.append((byHost.child(file), false))
    }
    // A display name alone can't establish ownership. Require explicit selection for each match.
    if name.count >= 3 && !name.hasPrefix(".") && !name.contains("/") && !name.contains(".")
      && ![
        "floppy", "apple", "google", "microsoft", "adobe", "mozilla", "cloudstorage", "com",
        "support",
        "crashreporter", "fileprovider", "mobilesync", "icloud", "dock", "finder", "shared",
        "system", "developer",
      ]
      .contains(name.lowercased())
    {
      for folder in ["Application Support", "Caches", "Logs"] {
        let path = library.child(folder).child(name)
        if path.exists { result.append((path, true)) }
      }
    }
    return result
  }

  static func review(_ app: Installed, library: URL) throws -> [RemovalPart] {
    try check(validID(app.bundle), "Unsupported app identifier.")
    var result = [RemovalPart]()
    var seen = Set<String>()
    for (path, byName) in paths(app.bundle, name: app.name, library: library, extended: true) {
      let relative = path.pathComponents.dropFirst(library.pathComponents.count).joined(
        separator: "/")
      var s = stat()
      guard (try? library.safeChild(relative)) != nil, lstat(path.path, &s) == 0,
        s.st_uid == getuid(),
        s.st_mode & S_IFMT == S_IFDIR || (s.st_mode & S_IFMT == S_IFREG && s.st_nlink == 1),
        !path.isSync, !path.inVault, fm.isDeletableFile(atPath: path.path)
      else { continue }
      let directory = s.st_mode & S_IFMT == S_IFDIR
      var part = try RemovalPart(
        path, path.parent.name, directory: directory, size: try AppInventory.allocated(path))
      part.byName = byName
      if seen.insert(part.stamp.key).inserted { result.append(part) }
    }
    var package = try RemovalPart(
      app.id, "Application", directory: true, size: try AppInventory.allocated(app.id))
    package.isBundle = true
    return [package] + result
  }

  static func authorize(
    _ app: Installed, parts: [RemovalPart],
    folders: [URL] = AppInventory.folders,
    library: URL = fm.homeDirectoryForCurrentUser.child("Library")
  ) throws {
    let apps = try AppInventory.discover(in: folders, library: library)
    let matches = apps.filter { $0.bundle.caseInsensitiveCompare(app.bundle) == .orderedSame }
    try check(
      matches.count == 1
        && matches.first?.id.resolvingSymlinksInPath().path
          == app.id.resolvingSymlinksInPath().path,
      "More than one copy may use these files, or the app changed. Check Applications.")
    if parts.contains(where: { $0.byName }) {
      try check(
        apps.filter { $0.name.localizedCaseInsensitiveCompare(app.name) == .orderedSame }.count
          == 1,
        "Multiple apps share this name. Deselect name-only matches.")
    }
    let info = try app.id.safeChild("Contents/Info.plist")
    _ = try Stamp(info)
    let plist =
      try PropertyListSerialization.propertyList(from: Data(contentsOf: info), format: nil)
      as? [String: Any]
    try check(plist?["CFBundleIdentifier"] as? String == app.bundle, "App identifier changed.")
    try AppArchive.assess(app.id)
    for item in parts { try item.checkCurrent() }
  }
}

extension Installed {
  var removable: Bool {
    guard eligible, AppRemoval.validID(bundle), id.pathExtension.lowercased() == "app",
      !id.isSync, !id.inVault, (try? Stamp(id, directory: true)) != nil,
      fm.isDeletableFile(atPath: id.path),
      !CFPreferencesAppValueIsForced("NSGlobalDomain" as CFString, bundle as CFString),
      !id.child("Contents/Library/SystemExtensions").exists,
      !id.child("Contents/Library/LaunchDaemons").exists
    else { return false }
    if let managed = CFPreferencesCopyAppValue("DisableUninstall" as CFString, bundle as CFString)
      as? Bool,
      managed
    {
      return false
    }
    return AppInventory.folders.contains { base in
      let delta = id.pathComponents.count - base.pathComponents.count
      return (1...2).contains(delta) && id.within(base)
        && id.pathComponents.starts(with: base.pathComponents)
        && (try? Stamp(id.parent, directory: true)) != nil
    }
  }
}

extension Model {
  func removeParts(_ parts: [RemovalPart], app: Installed) {
    guard idle, !parts.isEmpty, app.removable, let package = parts.first(where: { $0.isBundle }),
      confirm(
        "Move \(app.name) and \(parts.count - 1) related items to Trash?",
        "Support data and containers may include documents and sign-ins. This makes no backup. Use Recently Deleted before you empty Trash. Confirm this is an unmanaged app.",
        "Move to Trash", destructive: true)
    else { return }
    let batch = UUID()
    run("Checking app and related data") { c, db in
      try AppRemoval.authorize(app, parts: parts)
      // Keep the application in place if the user cancels or a data folder is protected.
      for part in parts.filter({ !$0.isBundle }) + [package] {
        try c.tick(0, part.label)
        try package.checkCurrent()
        try check(DispatchQueue.main.sync { app.removable }, "The app is running or protected.")
        try TrashRecord.move(part, title: app.name, bundle: app.bundle, batch: batch, db: db)
      }
      return "\(parts.count) items moved to Trash · restore in Recently Deleted"
    } done: {
      self.loadApplications()
    }
  }

  func trashSelected(_ items: [Item]) {
    guard idle, !items.isEmpty, let root = selectionRoot else { return }
    let knownSync = drives.filter(\.sync).map(\.url)
    guard
      confirm(
        "Move \(items.count) selected files to Trash?",
        items.prefix(6).map(\.name).joined(separator: "\n") + (items.count > 6 ? "\n…" : "")
          + "\n\nNo backup will be made. Restore from Recently Deleted before emptying Trash.",
        "Move to Trash", destructive: true)
    else { return }
    let batch = UUID()
    run("Moving files to Trash") { c, db in
      let parts = try RemovalPart.files(items, root: root, knownSync: knownSync)
      for part in parts {
        try c.tick(0, part.id.name)
        try TrashRecord.move(part, title: part.id.name, batch: batch, db: db)
      }
      return "\(parts.count) moved to Trash · restore in Recently Deleted"
    } done: {
      self.startScan(root, stay: true)
    }
  }
  func putBack(_ records: [TrashRecord]) {
    guard idle, !records.isEmpty else { return }
    run("Putting items back") { c, db in
      for record in records {
        try c.tick(0, record.original.name)
        if let bundle = record.bundle {
          try check(
            NSRunningApplication.runningApplications(withBundleIdentifier: bundle).isEmpty,
            "Quit the app before restoring its files.")
        }
        try record.restore(db)
      }
      return "Restored \(records.count) items"
    } done: {
      if records.contains(where: { $0.bundle != nil }) { self.loadApplications() }
      if let root = self.selectionRoot, records.contains(where: { $0.original.within(root) }) {
        self.startScan(root, stay: true)
      }
    }
  }
}

struct RemovalReview: View {
  @EnvironmentObject var m: Model
  @Environment(\.dismiss) private var dismiss
  let app: Installed
  @Local private var parts = [RemovalPart]()
  @Local private var checked = Set<URL>()
  @Local private var issue: String?

  var body: some View {
    let selected = parts.filter { checked.contains($0.id) }
    VStack(alignment: .leading, spacing: 12) {
      Text("Uninstall \(app.name)").font(.title2.bold()).lineLimit(1).truncationMode(.middle)
      Text(
        "Review the application and its data in your Library. Containers can include your work. Inspect name-only matches before selecting them."
      )
      .fixedSize(horizontal: false, vertical: true)
      if let issue {
        Text(issue).foregroundStyle(.red)
      } else if parts.isEmpty {
        ProgressView("Measuring…").frame(maxWidth: .infinity, minHeight: 170)
      } else {
        List(parts) { part in
          HStack {
            Toggle(
              isOn: Binding(
                get: { checked.contains(part.id) },
                set: { value in
                  if value { checked.insert(part.id) } else { checked.remove(part.id) }
                })
            ) {
              VStack(alignment: .leading) {
                Text(part.label + (part.byName ? " · Name only" : "")).font(.headline)
                Text((part.id.path as NSString).abbreviatingWithTildeInPath)
                  .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(
                    part.id.path)
              }
            }.disabled(part.isBundle)
            Spacer()
            Text(part.size.map(bytes) ?? "Unknown").monospacedDigit()
            Button("Reveal", systemImage: "folder") { reveal(part.id) }.labelStyle(.iconOnly)
          }.padding(.vertical, 4)
        }.frame(height: 265).listSurface()
        Text(
          "\(checked.count) selected · \(bytes(selected.compactMap(\.size).reduce(0,+))) measured"
        )
        .font(.headline)
      }
      Text(
        "Shared groups, privileged services, protected items and other users’ data stay in place. Use the vendor’s uninstaller for those components."
      )
      .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
      HStack {
        Spacer()
        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
        Button("Move to Trash…", role: .destructive) {
          m.removeParts(selected, app: app)
          if m.busy != nil { dismiss() }
        }.disabled(selected.isEmpty || m.busy != nil)
      }
    }.padding(20).frame(width: 560)
      .task {
        do {
          let review = try await Task.detached {
            try AppRemoval.review(app, library: fm.homeDirectoryForCurrentUser.child("Library"))
          }.value
          parts = review
          checked = Set(review.filter { !$0.byName && ($0.isBundle || $0.size != nil) }.map(\.id))
        } catch { issue = error.localizedDescription }
      }
  }
}

struct RemovedItems: View {
  @EnvironmentObject var m: Model
  let records: [TrashRecord]
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      PanelHeading(
        title: "Apps and files in Trash",
        detail: "Restore before emptying Trash. Existing items are kept.",
        icon: "trash", color: FloppyStyle.amber)
      ForEach(ResultSection.make(records, by: { $0.batch.uuidString })) { group in
        Divider()
        if group.rows.count > 1 && m.query.isEmpty {
          HStack {
            Text(
              group.rows.first?.bundle == nil
                ? "\(group.rows.count) files" : group.rows.first?.title ?? ""
            ).bold()
            Spacer()
            Button("Restore All") { m.putBack(group.rows) }
          }
        }
        ForEach(group.rows) { record in
          HStack {
            VStack(alignment: .leading) {
              Text(record.title).font(.headline).lineLimit(1)
              if let cloud = record.cloudPath {
                Text(cloud).lineLimit(1).truncationMode(.middle).help(cloud).textSelection(.enabled)
              }
              Text(record.original.path).lineLimit(1).truncationMode(.middle).help(
                record.original.path
              )
              .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Put Back") { m.putBack([record]) }
          }
        }
      }
    }.disabled(m.busy != nil).padding(16).card()
  }
}
