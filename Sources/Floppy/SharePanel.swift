import Core
import SwiftUI

struct SharePanel: View {
  // There is one main window. Protect an active transfer or a key awaiting handoff on Quit.
  @MainActor static var needsAttention = false
  @Environment(\.dismiss) private var dismiss
  private let onBack: (() -> Void)?
  private enum UploadMode: String, CaseIterable {
    case single = "Single upload"
    case prepare = "New resumable"
    case resume = "Resume"
  }
  @Local private var mode = UploadMode.single
  @Local private var prepared = false
  @Local private var savedKey = false
  @Local private var pausable = false
  @Local private var resumeDownload = false
  @Local private var retryInterruptions = false
  @Local private var savedDownload: URL?
  @Local private var send = true
  @Local private var remote = false
  @Local private var source: URL?
  @Local private var selectedStamp: Stamp?
  @Local private var cloud = CloudForm()
  @Local private var plain = false
  init(
    file: Item? = nil, cloud: Bool = false, resumable: Bool = false, receiving: Bool = false,
    onBack: (() -> Void)? = nil
  ) {
    self.onBack = onBack
    _source = State(initialValue: file?.url)
    _selectedStamp = State(initialValue: file?.stamp)
    _send = State(initialValue: !receiving)
    _resumeDownload = State(initialValue: receiving && resumable)
    _remote = State(initialValue: cloud)
    _mode = State(initialValue: resumable && !receiving ? .prepare : .single)
  }
  private var actionTitle: String {
    if remote && send && mode == .prepare { return "Prepare Files…" }
    if remote && send && mode == .resume { return prepared ? "Start Upload…" : "Resume & Verify…" }
    if send { return remote ? "Upload & Verify…" : "Save Encrypted File…" }
    if remote && resumeDownload { return "Start or Resume…" }
    return plain ? "Download…" : "Decrypt To…"
  }
  @Local private var code = ""
  @Local private var visible = false
  @Local private var error = ""
  @Local private var work: Task<Void, Never>?
  @Local private var result: URL?
  @Local private var phase = ""
  @Local private var fraction: Double?
  @Local private var signingIn = false
  private func clearSession() {
    visible = false
    if signingIn { work?.cancel() }
    cloud.forgetCredentials()
  }
  private func login() {
    error = ""
    do {
      let auth = try GoogleOAuth.bundled()
      let scope = send ? "Read and write" : "Read only"
      let helper = "This can cover multiple buckets. Review the permissions in your browser."
      guard
        confirm(
          "Sign in to Google Cloud Storage?",
          scope + " · Cloud Storage buckets\n\n" + helper
            + "\n\nFloppy keeps access in memory for this transfer.",
          "Continue")
      else { return }
      cloud.forgetCredentials()
      signingIn = true
      let write = send
      let open: @Sendable (URL) -> Bool = { url in
        DispatchQueue.main.sync { NSWorkspace.shared.open(url) }
      }
      work = Task {
        defer {
          work = nil
          signingIn = false
        }
        do {
          let result = try await auth.authorize(write: write, open: open)
          try Task.checkCancellation()
          cloud.authorization = result
          NSApp.activate(ignoringOtherApps: true)
        } catch {
          self.error = Task.isCancelled ? "Sign-in cancelled." : error.localizedDescription
        }
      }
    } catch { self.error = error.localizedDescription }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(spacing: 12) {
        Tile(
          icon: remote ? "cloud.fill" : "lock.shield.fill",
          color: remote ? FloppyStyle.slate : FloppyStyle.jade, size: 35)
        Text(remote ? "Direct cloud transfer" : "Encrypted sharing").font(
          .title2.weight(.semibold))
      }
      SheetBody(limit: error.isEmpty ? 380 : 280) {
        if let result {
          receipt(result)
        } else {
          controls.disabled(work != nil)
        }
      }
      if result == nil && !error.isEmpty {
        SheetBody(limit: 90, spacing: 6) {
          if let savedDownload {
            Button("Show Last Download Folder in Finder") { reveal(savedDownload) }
          }
          Text(error).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
        }
      }
      Divider()
      HStack {
        if let work {
          if let fraction {
            ProgressView(value: fraction).frame(width: 112)
            Text(phase + " · " + fraction.formatted(.percent.precision(.fractionLength(0))))
              .lineLimit(2).truncationMode(.middle).help(phase)
          } else {
            ProgressView().controlSize(.small)
            Text(
              signingIn ? "Waiting for Google in your browser…" : phase.isEmpty ? "Working…" : phase
            ).lineLimit(2).truncationMode(.middle).help(phase)
          }
          Spacer()
          Button(pausable ? "Pause" : "Cancel") { work.cancel() }.fixedSize()
        } else if result == nil {
          Button(
            onBack == nil ? "Close" : "Back", systemImage: onBack == nil ? "xmark" : "chevron.left"
          ) {
            if !prepared || savedKey
              || confirm(
                "Close without a saved key?", "You will lose access to this prepared upload.",
                "Close")
            {
              if let onBack { onBack() } else { dismiss() }
            }
          }.keyboardShortcut(.cancelAction)
          Spacer()
          Button(actionTitle, systemImage: send ? "arrow.up.circle" : "arrow.down.circle") {
            begin()
          }.glassAction(primary: true)
            .disabled(
              ((send || !remote) && source == nil) || (remote && cloud.address.isEmpty)
                || (mode == .resume && (code.isEmpty || (prepared && !savedKey)))
                || (!send && !plain && code.isEmpty)
                || (cloud.list != nil && cloud.selected.isEmpty))
        } else {
          Spacer()
          Button("Done") {
            if !send
              || confirm(
                "Close and discard the share key?",
                "Keep the key separately before closing. Floppy cannot recover it.", "Close")
            {
              dismiss()
            }
          }
        }
      }
    }.padding(24).frame(width: 525).fixedSize(horizontal: false, vertical: true)
      .interactiveDismissDisabled(work != nil || (result != nil && send) || (prepared && !savedKey))
      .onChange(of: send) { reset() }.onChange(of: remote) { reset() }
      .onChange(of: work != nil || (result != nil && send) || (prepared && !savedKey)) {
        _, active in
        Self.needsAttention = active
      }
      .onDisappear {
        Self.needsAttention = false
        work?.cancel()
        reset()
      }
      .onReceive(
        NSWorkspace.shared.notificationCenter.publisher(
          for: NSWorkspace.screensDidSleepNotification)
      ) { _ in
        clearSession()
      }
      .onReceive(
        NSWorkspace.shared.notificationCenter.publisher(
          for: NSWorkspace.sessionDidResignActiveNotification)
      ) { _ in
        clearSession()
      }
  }
  private func reset() {
    mode = .single
    prepared = false
    savedKey = false
    source = nil
    selectedStamp = nil
    cloud = CloudForm()
    plain = false
    resumeDownload = false
    retryInterruptions = false
    savedDownload = nil
    code = ""
    visible = false
    error = ""
    result = nil
  }
  @ViewBuilder private var controls: some View {
    GlassTabs(
      title: "Direction", first: $send, leading: ("Send", "arrow.up"),
      trailing: ("Receive", "arrow.down")
    ).disabled(prepared && !savedKey)
    GlassTabs(
      title: "Delivery", first: Binding(get: { !remote }, set: { remote = !$0 }),
      leading: ("File", "doc"), trailing: ("Direct cloud", "cloud")
    )
    .disabled(prepared && !savedKey)
    if remote && send {
      Picker(
        "Upload",
        selection: Binding(
          get: { mode },
          set: { value in
            mode = value
            source = nil
            selectedStamp = nil
            prepared = false
            visible = false
            savedKey = false
            code = ""
            error = ""
          })
      ) {
        ForEach(UploadMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
      }.pickerStyle(.segmented).labelsHidden().disabled(prepared && !savedKey)
    }
    if remote && !send {
      Picker("Download", selection: $resumeDownload) {
        Text("Single download").tag(false)
        Text("Resumable").tag(true)
      }.pickerStyle(.segmented).labelsHidden()
      if resumeDownload {
        Toggle("Retry dropped downloads up to 3 times", isOn: $retryInterruptions)
        if retryInterruptions {
          Text("Extra requests can use more data. Pause stops retries.").font(.callout)
        }
        Text(
          "Choose the same private folder to continue. Progress is saved every 16 MiB in a .floppydownload folder. Keep it until verification finishes."
        )
        .fixedSize(horizontal: false, vertical: true)
        if plain { Text("Partial files are readable. Do not open them.").foregroundStyle(.orange) }
      }
    }
    if mode == .prepare {
      Text(
        "Choose a file up to 4 GiB and the destination URL. Prepare saves a local encrypted copy and a resume file. Save the key separately before uploading."
      )
      .fixedSize(horizontal: false, vertical: true)
    } else if mode == .resume {
      Text(
        "Use the original .floppyresume file, its adjacent .floppyshare copy, and the same provider, URL and region. Uploads resume from confirmed parts."
      )
      .fixedSize(horizontal: false, vertical: true)
    } else {
      Text(
        send
          ? "Encrypt one ordinary file and its name with a new key. Up to 4 GiB. Keep the original. Anyone with the package and key can read it indefinitely."
          : plain
            ? "Download a file up to 4 GiB as stored. Check the sender before opening. Floppy verifies the local write only."
            : "Only accept files from someone you trust. Floppy will save a readable copy under the sender’s filename. Existing names are numbered."
      )
      .fixedSize(horizontal: false, vertical: true)
    }
    if send || !remote {
      HStack {
        Button(mode == .resume ? "Choose Resume File…" : send ? "Choose File…" : "Choose Package…")
        {
          guard let url = choose("Choose", directories: false, files: true).first else { return }
          source = nil
          do {
            if mode == .resume {
              prepared = false
              code = ""
              visible = false
              savedKey = false
              try check(url.pathExtension == "floppyresume", "Choose a .floppyresume file.")
            } else if send {
              try FileShare.validate(url)
            }
            selectedStamp = try Stamp(url)
            source = url
            error = ""
          } catch { self.error = error.localizedDescription }
        }
        .disabled(prepared && !savedKey)
        Text(source?.path ?? "No selection").lineLimit(1).truncationMode(.middle)
      }
    }
    if mode == .resume {
      if prepared {
        HStack {
          Button(
            visible ? "Hide Key" : "Reveal Share Key", systemImage: visible ? "eye.slash" : "eye"
          ) { visible.toggle() }
          Toggle("I saved the key separately", isOn: $savedKey)
        }
        if visible {
          Text(code).font(.system(.body, design: .monospaced)).textSelection(.enabled)
            .privacySensitive()
        }
      } else {
        SecureField("Original share key", text: $code)
      }
    }
    if remote {
      if send && mode != .single && cloud.provider == .webDAV {
        Text(
          "Requires partial PUT, strong ETags and MOVE. Unsupported servers may leave a .part file."
        ).font(.callout)
      }
      CloudFields(
        form: $cloud, sending: send, browse: { browse() }, nextPage: { browse(after: cloud.list) },
        login: login)
      if !send { Toggle("Download as stored, without decryption", isOn: $plain) }
    }
    if !send && !plain { SecureField("Share key", text: $code) }
  }
  private func browse(after previous: CloudList? = nil) {
    error = ""
    do {
      let folder = try cloud.store(folder: true)
      guard
        confirm(
          previous == nil ? "List this cloud folder?" : "Load the next page?",
          "\(folder.address.absoluteString)\n\n\(cloud.access). The server may charge for requests.",
          "List")
      else { return }
      work = Task {
        defer { work = nil }
        do {
          cloud.list = try await folder.list(after: previous)
          cloud.selected = ""
        } catch {
          self.error = Task.isCancelled ? "Cancelled." : error.localizedDescription
        }
      }
    } catch { self.error = error.localizedDescription }
  }
  @ViewBuilder private func receipt(_ url: URL) -> some View {
    Label(
      send
        ? "Encrypted copy verified" : plain ? "Local download verified" : "Readable copy verified",
      systemImage: "checkmark.circle.fill"
    )
    .font(.headline).foregroundStyle(FloppyStyle.link)
    Text(url.isFileURL ? url.path : url.absoluteString)
      .textSelection(.enabled).lineLimit(4).truncationMode(.middle)
    if url.isFileURL {
      HStack {
        Button("Show in Finder") { reveal(url) }
        if send { ShareLink(item: url) { Text("Share Encrypted File") } }
      }
    } else {
      Text(
        "The recipient needs access to this file. Anyone with the file and key can read it. Revoking server access cannot recall copies."
      )
    }
    if send {
      if mode == .resume {
        Text(
          "Verified. The local encrypted copy and resume file remain in your folder. Keep them for verification or remove them in Finder when done. Never share the resume file."
        ).font(.callout)
      }
      Divider()
      Text(
        "Send the key through a separate trusted channel. Floppy forgets it when you close this window. Copied text can remain on the clipboard."
      )
      Button(
        visible ? "Hide Share Key" : "Reveal Share Key", systemImage: visible ? "eye.slash" : "eye"
      ) { visible.toggle() }
      if visible {
        Text(code).font(.system(.body, design: .monospaced)).textSelection(.enabled)
          .privacySensitive()
      }
    }
  }

  private func begin() {
    savedDownload = nil
    error = ""
    do {
      let server =
        remote ? try cloud.store() : nil
      if mode == .resume || (!send && !plain) { _ = try EncryptedShare.validateCode(code) }
      let folder: URL?
      if mode == .prepare {
        guard let chosen = choose("Save Local Resume Files").first else { return }
        folder = chosen
      } else if remote && send {
        folder = nil
      } else {
        guard
          let target = choose(remote && resumeDownload ? "Start or Resume Here" : "Save Here").first
        else { return }
        folder = target
      }
      if let server, mode != .prepare {
        let notice =
          send
          ? "Uploads and verification can incur charges. Interrupted uploads can leave stored parts or an encrypted file."
          : resumeDownload
            ? "Existing progress for this URL and download mode will be reused. Use a trusted private folder. This requires an unrestricted connection and a server supporting ranges and strong ETags."
            : "Confirm this address before connecting."
        guard
          confirm(
            send
              ? "Upload encrypted file?"
              : plain ? "Download as stored?" : "Download encrypted file?",
            "Server  \(server.address.absoluteString)\n\n\(cloud.access)\n\n\(notice)",
            send ? "Upload" : "Download")
        else { return }
      }
      let input = source
      let selected = selectedStamp
      let key = code
      let sending = send
      if mode != .prepare { cloud.forgetCredentials() }
      let meter = TransferMeter { label, value in
        phase = label
        fraction = value
      }
      work = Task {
        defer {
          work = nil
          pausable = false
          phase = ""
          fraction = nil
          meter.stop()
        }
        do {
          if mode == .prepare, let server, let folder, let input, let selected {
            let pending = try await Self.prepare(input, selected, folder, server, meter.report)
            self.source = pending.checkpoint
            self.code = pending.code
            self.prepared = true
            self.mode = .resume
            self.visible = false
            return
          }
          if mode == .resume, let server, let input {
            pausable = true
            visible = false
            result = try await server.resume(input, code: key, progress: meter.report)
            return
          }
          if !sending, resumeDownload, let server, let folder {
            pausable = true
            result = try await server.resumableDownload(
              into: folder, code: plain ? nil : key, retryInterruptions: retryInterruptions,
              progress: meter.report)
            return
          }
          if plain, let server, let folder {
            result = try await server.saveDownload(into: folder, progress: meter.report)
            return
          }
          let output = try await Self.process(
            input, selected, key, sending, server, folder, meter.report)
          result = output.0
          code = output.1
        } catch {
          self.error = Task.isCancelled ? "Cancelled." : error.localizedDescription
          if mode == .resume {
            if Task.isCancelled { self.error = "Paused. Keep both local files and the share key." }
            prepared = false
            visible = false
          } else if !sending && resumeDownload, let server, let folder {
            let saved = server.downloadWorkspace(in: folder, decrypting: !plain)
            if (try? Stamp(saved, directory: true)) != nil { savedDownload = saved }
            if Task.isCancelled {
              self.error =
                "Paused. Choose the same destination folder, URL and download mode to continue."
            }
          } else if sending && server != nil && mode != .prepare {
            self.error += " Check the server for an unverified upload."
          }
        }
      }
    } catch { self.error = error.localizedDescription }
  }
  nonisolated private static func prepare(
    _ file: URL, _ stamp: Stamp, _ folder: URL, _ store: CloudStore,
    _ progress: @escaping CloudProgress
  ) async throws -> PendingUpload {
    try PendingUpload.prepare(
      file: file, expected: stamp, folder: folder, store: store, progress: progress)
  }

  nonisolated private static func process(
    _ input: URL?, _ selected: Stamp?, _ key: String, _ sending: Bool,
    _ server: CloudStore?, _ folder: URL?, _ progress: @escaping CloudProgress
  ) async throws -> (URL, String) {
    if let input { try check(selected?.matches(input) == true, "File changed. Choose it again.") }
    if sending, let input {
      let share = try FileShare(
        file: input, stagingIn: folder ?? fm.temporaryDirectory, progress: progress)
      try check(selected?.matches(input) == true, "File changed. Choose it again.")
      try Task.checkCancellation()
      if let server { return (try await server.upload(share, progress: progress), share.code) }
      if folder != nil { return (try share.save(), share.code) }
    } else if let folder {
      if let server {
        return (try await server.saveDownload(into: folder, code: key, progress: progress), "")
      }
      guard let input else { throw Problem("Select a package.") }
      return (try FileShare.open(input, code: key, into: folder, progress: progress), "")
    }
    throw Problem("Select a file and destination.")
  }
}

private final class TransferMeter: @unchecked Sendable {
  private let lock = NSLock()
  private var last = Date.distantPast
  private var stage = ""
  private var update: (@MainActor (String, Double?) -> Void)?
  init(_ update: @escaping @MainActor (String, Double?) -> Void) { self.update = update }
  func stop() { lock.withLock { update = nil } }
  var report: CloudProgress {
    { [self] label, done, total in
      let due = lock.withLock {
        if stage == label && Date().timeIntervalSince(last) < 0.12 && done != total { return false }
        stage = label
        last = Date()
        return true
      }
      if due {
        DispatchQueue.main.async { [self] in
          let callback = lock.withLock { update }
          callback?(label, total > 0 ? min(1, Double(done) / Double(total)) : nil)
        }
      }
    }
  }
}
