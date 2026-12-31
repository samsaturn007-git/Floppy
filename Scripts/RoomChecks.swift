import Core
import Darwin
import SwiftUI

@MainActor
enum RoomChecks {
  static func suite(_ root: URL) throws -> [(String, AnyView)] {
    let gb: Int64 = 1_000_000_000
    let source = root.child("Exports")
    try fm.createDirectory(at: source, withIntermediateDirectories: true)
    let path = source.child("Final cut.mov")
    try Data(repeating: 5, count: 128 * 1024).write(to: path)
    let stream = try FileHandle(forWritingTo: path)
    try stream.truncate(atOffset: 110_000_000)
    try stream.close()
    let when = Date().addingTimeInterval(-120 * 86400)
    try fm.setAttributes([.modificationDate: when], ofItemAtPath: path.path)
    var file = try Item(path)
    file.used = nil
    let device = file.stamp.device
    func reason(pins: Set<URL> = [], ignored: Set<String> = [], protected: Set<String> = [], keepers: Set<URL> = []) -> String? {
      RoomSource.reason(file, device: device, excluded: ScanExclusions(protected), pinned: pins,
                        keepers: keepers, ignored: ignored)
    }
    if let issue = reason() { throw Problem("Cold export excluded · " + issue) }
    try check(reason(pins: [path]) != nil && reason(ignored: [RoomPolicy.token(path)]) != nil
      && reason(protected: [source.path]) != nil && reason(keepers: [path]) != nil, "Protected file eligible")
    let openFile = try FileHandle(forReadingFrom: path)
    try check(reason()?.contains("Open") == true, "Open file offered")
    try openFile.close()
    try Data().write(to: source.child(".git"))
    try check(reason()?.contains("project") == true, "Active project offered")
    try fm.removeItem(at: source.child(".git"))
    file.used = Date()
    try check(reason() != nil, "Recently used file offered")
    file.used = nil
    file.linked = true
    try check(reason() != nil, "Hard link offered")
    file.linked = false
    let groups = try RoomInventory.groups([file, file], device: device, protected: [], pins: [], keepers: [], policy: RoomPolicy())
    try check(groups.count == 1 && groups[0].eligible.count == 1 && groups[0].size <= file.allocated
      && groups[0].size > 0 && file.allocated < file.size, "Physical identity or sparse allocation")
    let clone = source.child("Cloned.mov")
    if clonefile(path.path, clone.path, 0) == 0 {
      try check(RoomSource.reclaimable(clone, allocated: file.allocated) == 0, "Shared blocks counted")
      try fm.removeItem(at: clone)
    }
    print("PASS physical allocation, open file, project, pin, keeper, exclusions and last-use filters")

    let personal = DriveAccount(name: "Personal", provider: .microsoft)
    let studio = DriveAccount(name: "Studio", provider: .google)
    let travel = DriveAccount(name: "Travel", provider: .dropbox)
    let accounts = [studio, personal, travel]
    let hub = CloudHub(), model = Model(state: root.child("RoomState"))
    model.selectionRoot = source
    let scope = try RoomPolicy.scope(source)
    model.changeRoomPolicy {
      $0.owners = [personal.id: .personal, studio.id: .work, travel.id: .personal]
      $0.targets["volume"] = 30 * gb
    }
    let policy = model.roomPolicy
    try check(Model(state: root.child("RoomState")).roomPolicy == policy && policy.targets["volume"] == 30 * gb,
              "Lost policy after relaunch")
    var changed = policy
    changed.grants[studio.id] = [scope]
    try check(try changed.permits(studio.id, scope: scope) && !changed.permits(studio.id, scope: RoomPolicy.scope(root))
              && !policy.permits(studio.id, scope: scope, manual: true), "Work grant escaped reviewed folder")
    let small = source.child("Queued.mov")
    try Data("queue".utf8).write(to: small)
    let queued = try CloudPlacement(file: Item(small), root: source, batch: UUID(), account: personal.id,
      accountName: personal.name, provider: personal.provider.rawValue, move: false, protected: [])
    var fields = try JSONSerialization.jsonObject(with: JSONEncoder().encode(queued)) as! [String: Any]
    var stamp = fields["stamp"] as! [String: Any]
    stamp["size"] = 4 * gb
    fields["stamp"] = stamp
    model.placements = [try JSONDecoder().decode(CloudPlacement.self, from: JSONSerialization.data(withJSONObject: fields))]
    let disk = RoomVolume(id: "volume", device: device, url: root,
      space: .init(name: "Macintosh HD", total: 256 * gb, free: 9 * gb), target: 30 * gb, apfs: true)
    let external = RoomVolume(id: "another", device: device &+ 1, url: root, space: disk.space, target: disk.target, apfs: false)
    let download = DriveCache.Download(id: "Personal/Footage/B-roll.mov", metadata: "", stamp: file.stamp,
                                        lastUse: when, allocated: 5 * gb, complete: true)
    file.stamp.size = 18 * gb
    var inventory = RoomInventory()
    inventory.volumes = [disk, external]
    inventory.root = URL(fileURLWithPath: "/Users/Sample/Movies/Exports")
    inventory.scanDevice = device
    inventory.scope = scope
    inventory.scanned = 12
    inventory.groups = [.init(id: source, entries: [.init(file: file, reason: nil, bytes: 18 * gb)])]
    inventory.downloads = [download]
    let (local, selected) = inventory.suggested(for: disk)
    let estimate = inventory.estimate(disk, local: local, sources: selected, move: true)
    let copy = inventory.estimate(disk, local: local, sources: selected, move: false)
    let other = inventory.suggested(for: external)
    try check(estimate.free == 9 * gb && estimate.afterDownloads == 14 * gb && estimate.afterTrash == 32 * gb
              && estimate.pending == 18 * gb && estimate.shortfall == 0 && estimate.traffic == 36 * gb
              && copy.pending == 0 && copy.shortfall == 16 * gb && copy.afterTrash == 14 * gb
              && other.0.isEmpty && other.1.isEmpty, "Incorrect disk, Trash or traffic math")
    try check(RoomEstimate.reserve(estimate.upload) == 1_800_000_000
              && !RoomEstimate.fits(18 * gb, free: 23_799_999_999, queued: 4 * gb)
              && RoomEstimate.fits(18 * gb, free: 23_800_000_000, queued: 4 * gb)
              && !RoomEstimate.fits(.max, free: .max, queued: 0), "Incorrect reservation")
    func load(_ free: Int64, age: Double = 0) {
      let now = Int64(Date().addingTimeInterval(-age).timeIntervalSince1970 * 1000)
      hub.layoutSample(accounts: accounts, activity: DriveActivity(pending: 0, uploading: 0, retrying: 0, space: [
        personal.remote: .init(free: free, total: 100 * gb, checked: now),
        studio.remote: .init(free: 100 * gb, total: 200 * gb, checked: now),
        travel.remote: .init(free: 12 * gb, total: 20 * gb, checked: now)]))
    }
    func choices() -> [RoomChoice] { hub.choices([file], model: model, scope: scope) }
    load(50 * gb)
    let options = choices()
    try check(options.filter(\.allowed).map(\.id) == [personal.id] && options[0].available == 46 * gb
      && options[1].reason?.contains("Work") == true && options[2].fit.block == .full, "Wrong destination")
    let review = RoomReview(batch: UUID(), scope: scope, volume: disk.id, move: true, reopen: true,
                            free: 50 * gb, queued: 4 * gb)
    try check(review.matches(options[0]), "Valid review blocked")
    load(49 * gb)
    try check(choices()[0].allowed && !review.matches(choices()[0]), "Changed but adequate quota silently accepted")
    hub.offload([file], to: personal, model: model, plan: review)
    try check(model.work == nil && path.exists && model.trashRecords.isEmpty, "Changed consent moved original")
    load(23 * gb)
    try check(!choices().contains(where: \.allowed), "Ignored queued bytes")
    load(50 * gb, age: 400)
    try check(!choices().contains(where: \.allowed), "Stale quota allowed")
    var renewed = personal
    renewed.credentialID = UUID()
    func testReport(checked: Int64?, issue: Int? = nil, denied: Bool = false) -> CloudFit {
      let report = DriveActivity(issues: issue.map { [personal.id.uuidString: $0] },
        denied: [personal.id.uuidString: denied], pending: 0, uploading: 0, retrying: 0,
        space: [renewed.remote: .init(free: 50 * gb, total: 100 * gb, checked: checked)])
      return CloudFit.ranked([renewed], size: file.size, report: report)[0]
    }
    let checked = Int64(Date().timeIntervalSince1970 * 1000)
    try check(testReport(checked: nil).block == .stale && testReport(checked: checked + 60_000).block == .stale
      && testReport(checked: checked, issue: 507).block == .saves
      && testReport(checked: checked, denied: true).block == .access && testReport(checked: checked).fits,
      "Freshness or persistent account hold lost after credential renewal")
    load(50 * gb)
    model.placementControl.halted = true
    try check(!choices().contains(where: \.allowed), "Paused account recommended")
    model.placementControl.halted = false
    model.placementControl.limits[personal.provider.rawValue] = .copy
    try check(choices()[0].allowed && !hub.choices([file], model: model, scope: scope, move: true).contains(where: \.allowed),
              "Copy-only stage advertised a move")
    model.placementControl = PlacementControl()
    print("PASS missing and future quota, denied listing, credential rotation, save hold and restricted placement choices")
    changed.preferred = personal.id
    model.roomPolicy = changed
    try check(choices().filter(\.allowed).count == 2 && choices()[0].id == personal.id, "Preferred ranking")
    changed.limits[personal.id] = gb
    model.roomPolicy = changed
    try check(choices()[0].id == studio.id && !choices()[1].allowed, "File cap bypassed")
    model.roomPolicy = policy
    var dropped = inventory
    dropped.groups = []
    try check(dropped.estimate(disk, local: local, sources: selected, move: true).afterTrash == 14 * gb,
              "Changed export counted toward forecast")
    print("PASS Journey A · 9 → 14 GB · 18 GB pending · 32 GB maximum · 36 GB traffic · policy, queue and quota changes")
    let files = ["Footage/B-roll.mov", "Backup/B-roll.mov", "Interviews/Audio.wav"].enumerated().map {
      DriveFile(account: personal.id, relative: $0.element, size: $0.offset == 2 ? gb : 5 * gb)
    }
    return [
      ("MakeRoom", AnyView(RoomPlanner.sample(hub: hub, inventory: inventory, disk: disk, destination: personal.id).environmentObject(model))),
      ("AccountPolicy", AnyView(RoomPolicyPanel(hub: hub, root: inventory.root, scope: scope).environmentObject(model))),
      ("CloudSpace", AnyView(CloudSpace.sample(hub: hub, files: files, downloads: inventory.downloads).environmentObject(model)))
    ]
  }
}
