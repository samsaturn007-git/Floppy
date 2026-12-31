import Core
import SwiftUI

typealias SwiftUIState<T> = SwiftUI.State<T>

extension Model {
  var downloadsJob: FolderJob? { jobs.first(where: \.reviewsDownloads) }
  var newDownloads: [Item] {
    guard let job = downloadsJob, !job.paused else { return [] }
    return suggestions[job.id] ?? []
  }

  func enableDownloadsReview() {
    guard idle, downloadsJob == nil,
      let folder = fm.urls(for: .downloadsDirectory, in: .userDomainMask).first,
      confirm(
        "Suggest names for new downloads?",
        "Floppy will read new PDFs, images and text in Downloads on this Mac. When available, Apple Intelligence helps suggest names. Review the suggestions in Automations or the menu bar. Files stay in place until you approve a move.",
        "Watch Downloads")
    else { return }
    busy = "Checking Downloads"
    let control = Control()
    self.control = control
    work = Task {
      let result = await Task.detached(priority: .utility) {
        Result { try FolderJob(root: folder, pin: false, reviewNewFiles: true) }
      }.value
      busy = nil
      work = nil
      guard !Task.isCancelled else { return }
      do { try schedule(result.get()) } catch { alert = error.localizedDescription }
    }
  }

  func reviewDownloads(_ files: [Item]) {
    do {
      guard let job = downloadsJob, job.location.connected, !files.isEmpty,
        files.allSatisfy({ newDownloads.contains($0) && $0.stamp.matches($0.url) })
      else { throw Problem("Downloads changed. Check the folder again.") }
      try previewOrganization(files.map(\.url))
    } catch { alert = error.localizedDescription }
  }

  func skipDownload(_ file: Item) {
    guard idle, var job = downloadsJob, let journal else { return }
    do {
      try job.ignoreDownload(file)
      job.result = "\(max(0, newDownloads.count - 1)) ready to review"
      try journal.save(job)
      suggestions[job.id]?.removeAll { $0.id == file.id }
      downloadIdeas[file.id] = nil
      try reload()
    } catch { alert = error.localizedDescription }
  }

  private func suggestDownloads() {
    namingDownloads?.cancel()
    guard let job = downloadsJob, !job.paused else {
      downloadIdeas = [:]
      return
    }
    let files = newDownloads
    let stamps = Dictionary(uniqueKeysWithValues: files.map { ($0.id, $0.stamp) })
    downloadIdeas = downloadIdeas.filter { stamps[$0.key] == $0.value.file.stamp }
    let queue = files.filter { downloadIdeas[$0.id] == nil }
    let sync = protectedLocations
    // Run one OCR or model request at a time without occupying the transfer queue.
    namingDownloads = Task(priority: .utility) {
      for file in queue {
        guard !Task.isCancelled else { return }
        do {
          let idea = try await OrganizationChange.suggest(file, in: job.location, sync: sync)
          guard !Task.isCancelled else { return }
          if newDownloads.contains(file) { downloadIdeas[file.id] = idea }
        } catch {
          if !Task.isCancelled { suggestions[job.id]?.removeAll { $0.id == file.id } }
        }
      }
    }
  }

  func schedule(_ job: FolderJob) {
    guard idle else { return }
    do {
      try check(
        !jobs.contains(where: {
          $0.location.identity == job.location.identity
            && ($0.pin == job.pin || $0.automatic || job.automatic)
        }), "This folder already has a conflicting job.")
      try check(
        !offlineRoot.within(job.location.url) && !job.location.url.within(offlineRoot),
        "Choose a folder outside Floppy storage that does not contain it.")
      try check(
        !job.reviewsDownloads
          || (downloadsJob == nil
            && !drives.contains { $0.sync && job.location.url.within($0.url) }),
        "Choose an ordinary Downloads folder outside sync storage.")
      try journal?.save(job)
      try reload()
      route = .page(.automations)
      pollJobs()
    } catch { alert = error.localizedDescription }
  }
  func updateJob(_ job: FolderJob, remove: Bool = false) {
    guard idle else { return }
    do {
      if remove { try journal?.remove(job.id) } else { try journal?.save(job) }
      observed.removeValue(forKey: job.id)
      suggestions.removeValue(forKey: job.id)
      try reload()
      if job.reviewsDownloads { suggestDownloads() }
    } catch { alert = error.localizedDescription }
  }
  func pollJobs() {
    guard busy == nil, !jobs.isEmpty, panel == nil, !polling else { return }
    let jobs = self.jobs.filter { job in
      !job.paused && (job.parent == nil || drives.contains(where: { d in d.id == job.parent }))
    }
    guard !jobs.isEmpty else { return }
    polling = true
    let old = observed
    let history = receipts
    let root = offlineRoot
    let excluded = storageExclusions
    guard let db = journal else {
      polling = false
      return
    }
    let c = Control()
    control = c
    busy = "Checking folders"
    paused = false
    work = Task.detached(priority: .utility) {
      for var job in jobs {
        var next = [URL: Stamp]()
        var review = [Item]()
        do {
          try c.tick(0, "Checking stable files")
          try LocalSelection.checkURL(job.location.url, excluded: excluded, directory: true)
          let files = try job.candidates().filter { (try? LocalSelection.validate($0, excluded: excluded)) != nil }
          next = Dictionary(uniqueKeysWithValues: files.map { ($0.url, $0.stamp) })
          let stable = job.preview(files, previous: old[job.id] ?? [:], receipts: history)
          let waiting = files.count - stable.count
          if job.pin {
            job.result = try job.reconcile(stable, into: root, db: db, progress: c.tick)
            if waiting > 0 { job.result += " · \(waiting) pending" }
          } else if job.reviewsDownloads {
            review = stable.sorted { $0.stamp.date > $1.stamp.date }
            job.result = "\(stable.count) ready to review · \(waiting) waiting"
          } else if job.automatic {
            var count = 0
            for f in stable {
              try c.tick(0, "Organizing")
              try LocalSelection.validate(f, excluded: excluded)
              try check(!ScanExclusions(excluded).covers(job.location.url.child(job.folder).path), "Excluded folder.")
              _ = try MoveIntent.move(f, to: job.destination(f), db: db, progress: c.tick)
              count += 1
            }
            job.result = "\(count) moved · undo in Activity"
          } else {
            review = stable
            job.result = "\(stable.count) ready to review · \(waiting) waiting or ignored"
          }
        } catch { job.result = error.localizedDescription }
        job.last = Date()
        let complete = job
        let snapshot = next
        let proposals = review
        await MainActor.run {
          self.observed[complete.id] = snapshot
          self.suggestions[complete.id] = proposals
          do { try db.save(complete) } catch { self.alert = error.localizedDescription }
        }
        if Task.isCancelled { break }
      }
      await MainActor.run {
        self.polling = false
        self.paused = false
        self.busy = nil
        self.work = nil
        do { try self.reload() } catch { self.alert = error.localizedDescription }
        if !Task.isCancelled { self.suggestDownloads() }
      }
    }
  }
  func approve(_ job: FolderJob, _ f: Item) {
    guard
      confirm(
        "Move \(f.name)?",
        "From \(f.url.path) into \(job.folder) as \(job.prefix+f.name). Conflicting names are numbered.",
        "Move", cancelDefault: true)
    else { return }
    let excluded = storageExclusions
    run("Organizing") { c, db in
      try check(try db.entry(FolderJob.self, id: job.id)?.paused == false &&
        !ScanExclusions(excluded).covers(job.location.url.child(job.folder).path), "Rule revoked or excluded.")
      try LocalSelection.validate(f, excluded: excluded)
      _ = try MoveIntent.move(f, to: job.destination(f), db: db, progress: c.tick)
      return "File moved · undo in Activity"
    } done: {
      self.suggestions[job.id]?.removeAll { $0.id == f.id }
    }
  }
}
struct AutomationsPage: View {
  @EnvironmentObject var m: Model
  @ViewBuilder private var watch: some View {
    if m.downloadsJob == nil {
      Button("Watch Downloads…", systemImage: "tray.and.arrow.down") {
        m.enableDownloadsReview()
      }
    }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(spacing: 12) {
        Tile(icon: "calendar.badge.clock", color: FloppyStyle.jade, size: 32)
        VStack(alignment: .leading, spacing: 3) {
          Text("Cache cleanup").font(.headline)
          if m.cacheSchedule.enabled {
            let next = m.cacheSchedule.next.formatted(date: .abbreviated, time: .shortened)
            Text((m.cacheSchedule.dryRun != false ? "Preview · " : "Go to Trash · ") + m.cacheSchedule.cadence + " · " + (m.cacheSchedule.next <= Date()
                 ? "Waiting for eligible conditions" : "Next check " + next))
              .font(.callout).foregroundStyle(.secondary)
          } else {
            Text("Off · choose app or developer caches and a schedule").font(.callout).foregroundStyle(.secondary)
          }
        }
        Spacer()
        Button(m.cacheSchedule.enabled ? "Manage…" : "Set Up…") { m.editingSchedule = true }
      }.padding(14).card()
        .sheet(isPresented: $m.editingSchedule) { CacheScheduleView() }
      if m.jobs.isEmpty {
        StartPanel(
          title: "Automate a folder",
          detail:
            "Watch Downloads for name and folder suggestions, create a rule or keep a folder offline.",
          identity: .page(.automations)
        ) {
          watch.buttonStyle(WorkspaceAction())
          Button("New Rule…", systemImage: "plus") { m.panel = .rule }
          Button("Pin Folder…", systemImage: "pin") { m.pinFolder(nil) }
        }.disabled(m.busy != nil)
      } else {
        let enabled = m.jobs.filter { !$0.paused }.count
        WorkspaceBanner(
          identity: .page(.automations),
          title: "\(enabled) of \(m.jobs.count) active",
          detail: "Floppy checks folders every minute while open.")
        Text(
          "New files must be stable across two checks. Pausing or removing a rule keeps existing files."
        )
        .font(.callout).foregroundStyle(FloppyStyle.muted)
        ActionRows {
          watch
          Button("New Rule…", systemImage: "plus") { m.panel = .rule }.buttonStyle(
            WorkspaceAction())
          Button("Pin Folder…", systemImage: "pin") { m.pinFolder(nil) }
          Button("Check Now", systemImage: "arrow.clockwise") { m.pollJobs() }
        }.disabled(m.busy != nil)
        let matches = m.jobs.filter {
          m.query.isEmpty || $0.location.url.path.localizedCaseInsensitiveContains(m.query)
        }
        List(matches) { job in
          VStack(alignment: .leading, spacing: 8) {
            HStack {
              Tile(icon: job.pin ? "arrow.down.circle" : "folder.badge.gearshape",
                   color: Page.automations.scenery.palette.accent, size: 30)
              Text(job.location.title).font(.headline).lineLimit(1).truncationMode(.middle)
                .help(job.location.title)
              Spacer()
              Label(job.paused ? "Paused" : "Active",
                    systemImage: job.paused ? "pause.circle.fill" : "checkmark.circle.fill")
                .font(.callout.weight(.medium)).fixedSize()
                .foregroundStyle(job.paused ? FloppyStyle.amber : FloppyStyle.link)
            }
            WorkspacePath(title: "Folder", path: job.location.url.path, query: m.query)
            if job.reviewsDownloads {
              Text("New files only · On-device suggestions · Review before moving")
                .font(.callout).foregroundStyle(FloppyStyle.muted)
            } else if !job.pin {
              Text(
                "\(job.automatic ? "Automatic":"Review") · \(job.ext) · \(job.keyword) → \(job.folder)/\(job.prefix)…"
              )
            }
            if !job.paused && !job.result.isEmpty {
              Text(job.result).fontWeight(.medium)
            }
            HStack {
              if let last = job.last { RelativeTime(date: last).foregroundStyle(.secondary) }
              Spacer()
              Button(job.paused ? "Enable" : "Pause", systemImage: job.paused ? "play" : "pause") {
                var j = job
                j.paused.toggle()
                m.updateJob(j)
              }
              Button("Remove", systemImage: "minus.circle") { m.updateJob(job, remove: true) }
            }
            if job.reviewsDownloads && !m.newDownloads.isEmpty {
              Button("Review Downloads (\(m.newDownloads.count))", systemImage: "eye") {
                m.reviewDownloads(m.newDownloads)
              }.buttonStyle(WorkspaceAction())
              ForEach(m.newDownloads) { file in
                Divider()
                HStack {
                  FileGlyph(category: file.category)
                  VStack(alignment: .leading) {
                    Text(file.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                    Text(m.downloadIdeas[file.id]?.relative ?? "Preparing suggestion…")
                      .foregroundStyle(FloppyStyle.link).lineLimit(2).truncationMode(.middle)
                  }
                  Spacer()
                  Button("Skip") { m.skipDownload(file) }
                  Button("Review…") { m.reviewDownloads([file]) }
                }
              }
            } else if !job.paused && !job.reviewsDownloads {
              ForEach(m.suggestions[job.id] ?? []) { f in
                HStack {
                  Text(f.name)
                  Spacer()
                  Button("Review Move…", systemImage: "folder") { m.approve(job, f) }
                }
              }
            }
          }.padding(.vertical, 8).disabled(m.busy != nil)
        }.listSurface().overlay {
          if matches.isEmpty { NoMatches(items: "folders", query: $m.query) }
        }
      }
    }.padding(22)
  }
}
extension Model {
  func pinFolder(_ drive: Location?) {
    guard let root = drive?.url ?? choose("Pin Folder").first,
      confirm(
        "Keep this folder offline?",
        "Floppy copies supported files and future versions into Application Support. New versions get separate names. Edited local copies stay intact. Avoid sync and managed folders.",
        "Pin Folder")
    else { return }
    do { try schedule(FolderJob(root: root, parent: drive?.id, pin: true)) } catch {
      alert = error.localizedDescription
    }
  }
}
struct RuleSetup: View {
  @EnvironmentObject var m: Model
  @SwiftUIState var root: URL?
  @SwiftUIState var ext = "pdf"
  @SwiftUIState var keyword = "invoice"
  @SwiftUIState var phrase = ""
  @SwiftUIState var folder = "Accounts"
  @SwiftUIState var prefix = ""
  @SwiftUIState var automatic = false
  @SwiftUIState var preview = [Item]()
  @SwiftUIState var error = ""
  @SwiftUIState var checked = ""
  var fingerprint: String {
    [root?.path ?? "", ext, keyword, folder, prefix, String(automatic)].joined(separator: "\0")
  }
  func rule() throws -> FolderJob {
    guard let root else { throw Problem("Choose a folder first.") }
    return try FolderJob(
      root: root, pin: false, ext: ext, keyword: keyword, folder: folder, prefix: prefix,
      automatic: automatic)
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      SheetBody(spacing: 9) {
        PanelHeading(
          title: "Watch a folder",
          detail:
            "Only files directly inside this folder qualify. Existing matches are included. No files are deleted.",
          icon: Page.automations.icon, color: FloppyStyle.amber)
        HStack {
          Button(root == nil ? "Choose Folder…" : "Change Folder…") {
            if let folder = choose("Watch").first { root = folder }
          }.fixedSize()
          if let root { Text(root.path).lineLimit(1).truncationMode(.middle).help(root.path) }
        }
        HStack {
          TextField("Move PDF invoices to Accounts", text: $phrase)
          Button("Use Rule") {
            guard let root else { return }
            do {
              let move = try MoveRule(phrase, root: root)
              ext = move.ext
              keyword = move.keyword
              folder = move.folder
              checked = ""
              error = ""
            } catch { self.error = error.localizedDescription }
          }.disabled(root == nil || phrase.isEmpty)
        }
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 7) {
          GridRow {
            Text("File extension")
            TextField("For example, pdf", text: $ext)
            Text("Name contains")
            TextField("Any name", text: $keyword)
          }
          GridRow {
            Text("Move to")
            TextField("Subfolder", text: $folder)
            Text("Add prefix")
            TextField("Optional", text: $prefix)
          }
        }.font(.callout)
        Toggle("Automatically move matching files into this subfolder", isOn: $automatic)
        Button("Preview Matches", systemImage: "eye") {
          checked = ""
          do {
            preview = try rule().candidates()
            checked = fingerprint
            error = ""
          } catch { self.error = error.localizedDescription }
        }.disabled(root == nil)
        if checked == fingerprint {
          Text("\(preview.count) current matches")
          List(preview) { f in Text(f.name + " → " + folder + "/" + prefix + f.name) }.frame(
            height: 78
          ).listSurface()
        }
        if !error.isEmpty { Text(error).foregroundStyle(.orange) }
      }
      HStack {
        Button("Cancel") { m.panel = nil }.keyboardShortcut(.cancelAction)
        Spacer()
        Button("Enable Rule", systemImage: "bolt") {
          if automatic
            && !confirm(
              "Allow automatic file moves?",
              "Confirm this is an ordinary local folder. Current and future matches move without further prompts. Undo individual files in Activity.",
              "Enable")
          {
            return
          }
          do {
            let job = try rule()
            m.panel = nil
            m.schedule(job)
          } catch { self.error = error.localizedDescription }
        }.glassAction(primary: true).disabled(checked != fingerprint)
      }
    }.padding(24).frame(width: 540)
  }
}
