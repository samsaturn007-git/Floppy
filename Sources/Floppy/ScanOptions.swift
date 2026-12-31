import Core
import SwiftUI

extension ScanOptions {
  // Avoid dataless files and network drives even for a manually requested
  // scan. The explicit Compare Contents action still has its own confirmation.
  static func candidates(_ items: [Item], root: URL, excluded: Set<String>) throws -> [Item] {
    guard !root.isSync, try root.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal == true
    else { return [] }
    let device = try Stamp(root, directory: true).device
    let paths = ScanExclusions(excluded)
    // Eliminate unique sizes before making any extra filesystem calls.
    var sizes = Set<Int64>(), repeated = Set<Int64>()
    for item in items where item.size > 0 && !item.linked && item.stamp.device == device {
      try Task.checkCancellation()
      if !sizes.insert(item.size).inserted { repeated.insert(item.size) }
    }
    var files = [Item]()
    for item in items where repeated.contains(item.size) && !item.linked && item.stamp.device == device {
      try Task.checkCancellation()
      let path = item.url.path
      var info = stat()
      guard !item.url.isSync, !paths.covers(path),
        lstat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFREG && info.st_dev == device,
        info.st_flags & UInt32(SF_DATALESS) == 0, item.stamp.matches(item.url),
        let resource = try? item.url.resourceValues(forKeys: [.isUbiquitousItemKey, .volumeIsLocalKey]),
        resource.volumeIsLocal == true && resource.isUbiquitousItem != true else { continue }
      files.append(item)
    }
    return files
  }
}

extension Model {
  func cancelLocalComparison() {
    comparisonRevision &+= 1
    comparisonBytes = 0
    localComparison?.cancel()
    localComparison = nil
    comparingLocal = false
  }

  func compareLocalIfRequested() {
    cancelLocalComparison()
    guard scanOptions.compareLocal, let root = selectionRoot, !scan.files.isEmpty,
      !scanOptions.excludes(root) else { return }
    let files = scan.files, excluded = storageExclusions, revision = comparisonRevision
    let minimum = scanOptions.minimumBytes
    comparingLocal = true
    localComparison = Task.detached(priority: .utility) {
      let result = Result { () throws -> [URL: Int] in
        let local = try ScanOptions.candidates(files.filter { $0.size >= minimum }, root: root, excluded: excluded)
        var last = Date.distantPast
        return try Scan.duplicates(local, skipUnavailable: true) { count, _ in
          try Task.checkCancellation()
          guard Date().timeIntervalSince(last) >= 0.2 else { return }
          last = Date()
          DispatchQueue.main.async {
            guard self.comparingLocal, self.comparisonRevision == revision else { return }
            self.comparisonBytes = count
          }
        }
      }
      await MainActor.run {
        guard !Task.isCancelled, self.comparisonRevision == revision else { return }
        self.localComparison = nil
        self.comparingLocal = false
        switch result {
        case .failure: self.notice = "Local comparison stopped. Compare again to review duplicates."
        case .success(let matches):
          self.duplicates = matches
          self.compared = true
          self.comparedLocalOnly = true
        }
      }
    }
  }

  func applyOptions(_ value: ScanOptions) -> Bool {
    guard let journal, busy == nil else { return false }
    let changed = scanOptions.excluded != value.excluded
    do {
      try journal.transaction {
        if changed {
          try journal.remove(ScanHistory.key)
          if cacheSchedule.enabled {
            var paused = cacheSchedule
            paused.enabled = false
            paused.approval = nil
            paused.records.insert(.init(date: Date(), message: "Stopped · scan exclusions changed. Review the schedule."), at: 0)
            paused.records = Array(paused.records.prefix(20))
            try journal.save(paused)
          }
        }
        try journal.save(value)
      }
    } catch { alert = error.localizedDescription; return false }
    if value.minimumBytes != scanOptions.minimumBytes {
      duplicates = [:]
      compared = false
      comparedLocalOnly = false
    }
    scanOptions = value
    if changed {
      if cacheSchedule.enabled, let saved = try? journal.entry(CacheSchedule.self, id: cacheSchedule.id) {
        cacheSchedule = saved
      }
      scanChange = nil
      if diskTask != nil { stopStorage() }
      diskUsage = DiskUsage()
      if automaticStorage { measureStorage() }
      if let root = selectionRoot {
        if value.excludes(root) {
          cancelLocalComparison()
          scan = Scan()
          selected = []
          duplicates = [:]
          selectionRoot = nil
          personalScan = false
          macScan = false
          fileFilter = "All"
          rememberFolder(nil)
        } else { startScan(root, stay: true) }
        return true
      }
    }
    compareLocalIfRequested()
    return true
  }
}

struct ScanOptionsView: View {
  @EnvironmentObject private var m: Model
  @Environment(\.dismiss) private var dismiss
  @Local private var options = ScanOptions()
  @Local private var problem = ""
  var body: some View {
    VStack(alignment: .leading, spacing: 13) {
      Text("Scan options").font(FloppyStyle.display())
      Toggle("Compare local files in the background", isOn: $options.compareLocal)
      Text("After a folder scan, read matching-size files to verify exact copies. Skip online placeholders, network volumes and known sync folders. Nothing moves automatically.")
        .foregroundStyle(FloppyStyle.muted).fixedSize(horizontal: false, vertical: true)
      Picker("Compare files from", selection: Binding(get: { options.minimumMB ?? 0 },
        set: { options.minimumMB = $0 })) {
        Text("Any size").tag(0)
        ForEach([1, 10, 100], id: \.self) { Text("\($0) MB").tag($0) }
      }.pickerStyle(.segmented)
      HStack {
        Text("Excluded folders").font(.headline)
        Spacer()
        Button("Add Folder…", systemImage: "plus") {
          for folder in choose("Exclude", multiple: true) {
            let path = folder.resolvingSymlinksInPath().standardizedFileURL.path
            if path != "/" { options.excluded.insert(path) }
          }
        }
      }
      List(options.excluded.sorted(), id: \.self) { path in
        HStack {
          Text(path).lineLimit(2).truncationMode(.middle).help(path)
          Spacer()
          Button("Include again", systemImage: "minus.circle") { options.excluded.remove(path) }
            .labelStyle(.iconOnly).help("Include again")
        }
      }.listSurface().frame(height: 148).overlay {
        if options.excluded.isEmpty { Text("No custom exclusions").foregroundStyle(.secondary) }
      }
      Text("Exclusions apply to disk measurement, folder scans and cache cleanup. Existing copy jobs and folder rules keep their own scope.")
        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      if !problem.isEmpty { Text(problem).foregroundStyle(.red) }
      HStack {
        Spacer()
        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
        Button("Save") {
          if m.applyOptions(options) { dismiss() } else { problem = "Couldn’t save the scan options." }
        }.keyboardShortcut(.defaultAction).disabled(m.busy != nil || m.folderLoading)
      }
    }.padding(22).frame(width: 526).onAppear { options = m.scanOptions }
  }
}

struct ScanWelcome: View {
  @EnvironmentObject private var m: Model
  @Local private var whole = false
  @Local private var launch = false
  @Local private var scope = LaunchScan.last
  @Local private var compare = false
  @Local private var failed = false
  var body: some View {
    VStack(alignment: .leading, spacing: 11) {
      HStack(spacing: 13) {
        ActionArtwork(kind: .copy, raised: true)
        WorkspaceBanner(identity: .page(.clean), title: "Welcome to Floppy",
                        detail: "Choose what to check when Floppy opens.")
      }.padding(.bottom, 4)
      VStack(alignment: .leading, spacing: 10) {
        Toggle("Measure disk usage", isOn: $whole)
        Text("Restricted folders stay unmeasured. Full Disk Access is optional and grants broad access to your Mac.")
          .font(.callout).foregroundStyle(FloppyStyle.muted).fixedSize(horizontal: false, vertical: true)
        Divider()
        Toggle("Scan files at launch", isOn: $launch)
        if launch {
          Picker("Files to review", selection: $scope) {
            ForEach(LaunchScan.allCases, id: \.self) { Text($0.rawValue).tag($0) }
          }.pickerStyle(.segmented).labelsHidden()
          Text(scope.detail).font(.callout).foregroundStyle(FloppyStyle.muted).fixedSize(horizontal: false, vertical: true)
        }
        Divider()
        Toggle("Check for exact duplicates after a scan", isOn: $compare)
        Text("Floppy compares local files of the same size. You review every move to Trash.")
          .font(.callout).foregroundStyle(FloppyStyle.muted).fixedSize(horizontal: false, vertical: true)
      }.fontWeight(.medium).toggleStyle(.switch).padding(16).card()
      if failed { Text("Couldn’t save the scan options. Check local storage.").foregroundStyle(.red) }
      HStack {
        Text("Change later in Settings → Files.").font(.callout).foregroundStyle(FloppyStyle.muted)
        Spacer()
        Button(whole || launch ? "Start" : "Choose folders manually") {
          if compare != m.scanOptions.compareLocal {
            var options = m.scanOptions
            options.compareLocal = compare
            guard m.applyOptions(options) else { failed = true; return }
          }
          let preferences = UserDefaults.standard
          preferences.set(whole, forKey: "autoMeasureStorage")
          preferences.set(launch, forKey: "autoScanFolder")
          preferences.set(scope.rawValue, forKey: "launchScope")
          preferences.set(false, forKey: "needsScanWelcome")
          m.welcome = false
          if whole { m.measureStorage() }
          if launch { m.prepareStartupFolder(scope: scope) }
          if !whole && !launch { m.route = .page(.overview) }
        }.buttonStyle(WorkspaceAction())
      }
    }.padding(22).frame(width: 540).interactiveDismissDisabled()
      .onAppear { compare = m.scanOptions.compareLocal }
  }
}
