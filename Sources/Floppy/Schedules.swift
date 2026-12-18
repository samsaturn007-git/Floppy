import Core
import SwiftUI

typealias SwiftUIState<T> = SwiftUI.State<T>

extension Model {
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
          let files = try job.candidates()
          next = Dictionary(uniqueKeysWithValues: files.map { ($0.url, $0.stamp) })
          let stable = job.preview(files, previous: old[job.id] ?? [:], receipts: history)
          let waiting = files.count - stable.count
          if job.pin {
            job.result = try job.reconcile(stable, into: root, db: db, progress: c.tick)
            if waiting > 0 { job.result += " · \(waiting) pending" }
          } else if job.automatic {
            var count = 0
            for f in stable {
              try c.tick(0, "Organizing")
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
      }
    }
  }
  func approve(_ job: FolderJob, _ f: Item) {
    guard
      confirm(
        "Move \(f.name)?",
        "From \(f.url.path) into \(job.folder) as \(job.prefix+f.name). Conflicting names are numbered.",
        "Move")
    else { return }
    run("Organizing") { c, db in
      _ = try MoveIntent.move(f, to: job.destination(f), db: db, progress: c.tick)
      return "File moved · undo in Activity"
    } done: {
      self.suggestions[job.id]?.removeAll { $0.id == f.id }
    }
  }
}
struct AutomationsPage: View {
  @EnvironmentObject var m: Model
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      if m.jobs.isEmpty {
        StartPanel(
          title: "Automate a folder",
          detail:
            "Pin files for offline use or create a rule to organize new files. You can review each suggested move before it runs.",
          icon: "clock.arrow.2.circlepath", color: FloppyStyle.violet
        ) {
          Button("New Rule…") { m.panel = .rule }.buttonStyle(.borderedProminent)
          Button("Pin Folder…") { m.pinFolder(nil) }
        }.disabled(m.busy != nil)
      } else {
        PanelHeading(
          title: "Scheduled folders",
          detail:
            "Floppy checks enabled folders every minute while running. New files must be stable across two checks. Pausing or removing a rule keeps existing files.",
          icon: "clock.arrow.2.circlepath", color: FloppyStyle.violet
        ).padding(18).card()
        HStack {
          Button("New Rule…") { m.panel = .rule }.buttonStyle(.borderedProminent)
          Button("Pin Folder…") { m.pinFolder(nil) }
          Spacer()
          Button("Check Now") { m.pollJobs() }
        }.disabled(m.busy != nil)
        List(
          m.jobs.filter {
            m.query.isEmpty || $0.location.url.path.localizedCaseInsensitiveContains(m.query)
          }
        ) { job in
          VStack(alignment: .leading, spacing: 8) {
            Label(
              job.location.title,
              systemImage: job.pin ? "arrow.down.circle" : "folder.badge.gearshape"
            ).font(.headline)
            Text(job.location.url.path).foregroundStyle(.secondary).textSelection(.enabled)
            if !job.pin {
              Text(
                "\(job.automatic ? "Automatic":"Review") · \(job.ext) · \(job.keyword) → \(job.folder)/\(job.prefix)…"
              )
            }
            Text(job.paused ? "Paused" : job.result)
            HStack {
              if let last = job.last { Text(last, style: .relative).foregroundStyle(.secondary) }
              Spacer()
              Button(job.paused ? "Enable" : "Pause") {
                var j = job
                j.paused.toggle()
                m.updateJob(j)
              }
              Button("Remove") { m.updateJob(job, remove: true) }
            }
            if !job.paused {
              ForEach(m.suggestions[job.id] ?? []) { f in
                HStack {
                  Text(f.name)
                  Spacer()
                  Button("Review Move…") { m.approve(job, f) }
                }
              }
            }
          }.padding(.vertical, 8).disabled(m.busy != nil)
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
        Text("Watch a folder").font(.title2.bold())
        HStack {
          Button(root == nil ? "Choose Folder…" : "Change Folder…") {
            if let folder = choose("Watch").first { root = folder }
          }.fixedSize()
          if let root { Text(root.path).lineLimit(1).truncationMode(.middle).help(root.path) }
        }
        Text(
          "Only loose files in this folder qualify. Existing matches are included. No files are deleted."
        ).foregroundStyle(.secondary)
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
        HStack {
          TextField("Extension", text: $ext)
          TextField("Name contains", text: $keyword)
        }
        TextField("Destination subfolder", text: $folder)
        TextField("Optional prefix", text: $prefix)
        Toggle("Automatically move matching files into this subfolder", isOn: $automatic)
        Button("Test Rule") {
          checked = ""
          do {
            preview = try rule().candidates()
            checked = fingerprint
            error = ""
          } catch { self.error = error.localizedDescription }
        }
        if checked == fingerprint {
          Text("\(preview.count) current matches")
          List(preview) { f in Text(f.name + " → " + folder + "/" + prefix + f.name) }.frame(
            height: 78)
        }
        if !error.isEmpty { Text(error).foregroundStyle(.orange) }
      }
      HStack {
        Button("Cancel") { m.panel = nil }.keyboardShortcut(.cancelAction)
        Spacer()
        Button("Enable Rule") {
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
        }.disabled(checked != fingerprint)
      }
    }.padding(24).frame(width: 490)
  }
}
