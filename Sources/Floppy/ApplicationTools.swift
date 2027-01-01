import Core
import SwiftUI

extension Installed {
  var eligible: Bool {
    PreferencePlan.valid(bundle) && !running && bundle != Bundle.main.bundleIdentifier
      && NSRunningApplication.runningApplications(withBundleIdentifier: bundle).isEmpty
  }
  var canUninstall: Bool {
    guard eligible, AppCare.helpers(self).isEmpty, !AppCare.service(self, library: fm.homeDirectoryForCurrentUser.child("Library")),
      id.parent.standardizedFileURL.path
        == fm.homeDirectoryForCurrentUser.child("Applications").standardizedFileURL.path,
      !id.isSync, !id.inVault, (try? Stamp(id, directory: true)) != nil,
      let properties = try? fm.attributesOfItem(atPath: id.path),
      properties[.ownerAccountID] as? UInt32 == getuid(),
      AppRemoval.unmanaged(bundle)
    else { return false }
    return ![
      "Library", "Contents/Library", "Contents/XPCServices", "Contents/PlugIns", "Contents/Helpers",
      "Contents/Frameworks/LaunchServices",
    ].contains { id.child($0).exists }
  }
}
extension Model {
  func archiveApp(_ app: Installed) {
    guard idle, app.eligible, let folder = choose("Save App Copy").first,
      confirm(
        "Archive \(app.id.name)?",
        "This creates a readable app bundle. Support files and settings stay on this Mac. Keep the original until you verify the restored copy.",
        "Archive")
    else { return }
    run("Archiving app") { c, db in
      let copy = try AppArchive.create(app.id, to: folder, progress: c.tick)
      try db.save(copy)
      return "Verified app copy · original kept"
    }
  }
  func restoreApp(_ record: AppArchive) {
    guard idle, let dest = choose("Restore App Here").first else { return }
    run("Restoring app") { c, _ in
      let output = try record.restore(to: dest, progress: c.tick)
      return "Verified app restored to " + output.path
    }
  }
  func removeApp(_ app: Installed, copy: AppArchive, done: @escaping () -> Void) {
    guard idle, app.canUninstall, copy.original == app.id,
      confirm(
        "Uninstall \(app.id.name)?",
        "Only the app at \(app.id.path) will move to Trash. Settings, containers and shared data stay. Confirm this is a personal, unmanaged app. Floppy will recheck your archive and test a restore first.",
        "Move App to Trash", destructive: true)
    else { return }
    run("Testing app recovery") { c, db in
      let folder = fm.temporaryDirectory.child(UUID().uuidString)
      try fm.createDirectory(
        at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
      defer { try? fm.removeItem(at: folder) }
      let restored = try copy.restore(to: folder, progress: c.tick)
      try AppArchive.assess(restored, system: true)
      let stamp = try Stamp(app.id, directory: true)
      try check(
        try AppArchive.fingerprint(app.id, progress: c.tick) == copy.hash,
        "Installed app has changed. Create a new archive first.")
      try c.tick(0, "Checking app status")
      let stillEligible = DispatchQueue.main.sync { app.canUninstall }
      try check(
        stillEligible && (try Stamp(app.id, directory: true)) == stamp && copy.archive.exists,
        "App running or changed. Original kept.")
      let part = try RemovalPart(app.id, "Application", directory: true, size: app.size)
      try check(part.stamp == stamp, "Application changed. Review it again.")
      try TrashRecord.move(part, title: app.name, bundle: app.bundle, batch: UUID(), db: db)
      var item = copy
      item.trashed = Date()
      try db.save(item)
      return "App moved to Trash · archive retained"
    } done: {
      done()
    }
  }
}
struct ArchivedApps: View {
  @EnvironmentObject var m: Model
  var body: some View {
    DisclosureGroup("Verified app archives (\(m.appArchives.count))") {
      ScrollView {
        ForEach(m.appArchives) { a in
          HStack {
            VStack(alignment: .leading) {
              Text(a.original.name).bold()
              Text(a.created.formatted()).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Reveal") { reveal(a.archive) }
            Button("Restore…") { m.restoreApp(a) }
          }.disabled(!a.archive.exists || m.busy != nil)
        }
      }.scrollWhenNeeded().frame(maxHeight: 115)
    }
  }
}
