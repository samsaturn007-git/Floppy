import AppKit
import Core
import SwiftUI
import UniformTypeIdentifiers

struct DesktopUtilities: View {
  enum Tab: String, CaseIterable {
    case desktop = "Desktop", clipboard = "Clipboard", capture = "Capture", access = "Integrations"
  }
  @EnvironmentObject private var m: Model
  @Environment(\.dismiss) private var dismiss
  @ObservedObject var session: DesktopSession
  @Local var tab: Tab = .desktop
  @Local private var minutes = 15
  @Local private var query = ""
  @Local private var filter: ClipHistory.Entry.Kind?
  @Local private var stars = false
  @Local private var editing = false
  @Local private var bundle = ""
  @AppStorage("appearance") private var appearance = FloppyAppearance.system.rawValue

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Text("Desktop Utilities").font(.title2.bold())
        Spacer()
        if session.history.state == .collecting {
          Button("Pause history", systemImage: "pause.circle") { session.history.pause() }
        }
        if session.awakeUntil != nil {
          Button("End awake timer", systemImage: "stop.circle") { session.stopAwake() }
        }
      }
      Picker("Desktop Utilities", selection: $tab) {
        ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
      }.pickerStyle(.segmented).labelsHidden().disabled(session.busy)
      Group {
        switch tab {
        case .desktop: desktop
        case .clipboard: clipboard.id(session.epoch)
        case .capture: capture
        case .access: integrations
        }
      }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .disabled(session.busy)
      HStack {
        if session.busy { ProgressView().controlSize(.small) }
        Text(session.note.isEmpty ? footer : session.note).font(.callout).foregroundStyle(FloppyStyle.muted)
          .lineLimit(3).privacySensitive()
        Spacer()
        if session.busy { Button("Stop") { session.clearPanel() }.keyboardShortcut(.cancelAction) }
        else { Button("Done") { dismiss() }.keyboardShortcut(.cancelAction) }
      }.frame(minHeight: 40)
    }.padding(20).frame(width: 680, height: 502)
      .onAppear { session.appear() }
      .onChange(of: tab) { session.clearPanel(); editing = false }
      .onChange(of: session.epoch) { query = ""; bundle = "" }
      .onDisappear { session.leave() }
  }
  private var footer: String {
    switch tab {
    case .desktop: "Private tools stop on secure input, sleep, lock or user switch."
    case .clipboard: "Copy Next stages one item on this Mac. Press ⌘V yourself to paste."
    case .capture: "Preview before saving. Leaving Capture discards the preview."
    case .access: "Each request is separate. Review Automation grants in Privacy & Security."
    }
  }
  private func row<Content: View>(_ title: String, _ symbol: String, _ hint: String,
                                  @ViewBuilder controls: () -> Content) -> some View {
    HStack(alignment: .center, spacing: 12) {
      Image(systemName: symbol).font(.title3).foregroundStyle(FloppyStyle.link).frame(width: 26)
      VStack(alignment: .leading, spacing: 4) {
        Text(title).font(.headline)
        Text(hint).font(.callout).foregroundStyle(FloppyStyle.muted).fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: 2)
      HStack(spacing: 8) { controls() }.fixedSize()
    }.padding(.horizontal, 14).padding(.vertical, tab == .desktop ? 7 : 12).card(13)
  }
  private var desktop: some View {
    ScrollView {
      VStack(spacing: 7) {
        row("Focus & awake", "timer", "Dim around a region or delay idle sleep on AC power. Closing the lid still works.") {
          Picker("Duration", selection: $minutes) {
            ForEach([5, 15, 30, 60], id: \.self) { Text("\($0) min") }
          }.labelsHidden().frame(width: 86)
          Button("Focus") { session.start(.focus, minutes: minutes) }
          if let end = session.awakeUntil {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
              Text("\(max(0, Int(ceil(end - ProcessInfo.processInfo.systemUptime))))s left").monospacedDigit()
            }
          } else { Button("Stay awake") { session.startAwake(minutes) } }
        }
        row("Screen cleaning", "sparkles", "Darken displays and block ordinary typing in Floppy for 60 seconds. System shortcuts still work.") {
          Button("Clean screen") { session.start(.cleaning, minutes: 1) }
        }
        row("Workspace", "macwindow.on.rectangle", "Show all windows or lock with the Mac shortcut ⌃⌘Q.") {
          Button("Mission Control") {
            if !NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Mission Control.app")) {
              session.note = "Use the Mission Control key."
            }
          }
          Button("Lock screen…") {
            if confirm("Lock this Mac?", "Private tools stop and clipboard history clears. If the shortcut is unavailable, press ⌃⌘Q.",
                       "Lock Screen", cancelDefault: true) { session.lockScreen() }
          }
        }
        row("Floppy appearance", "circle.lefthalf.filled", "Match the Mac or choose a theme.") {
          Picker("Appearance", selection: $appearance) {
            ForEach(FloppyAppearance.allCases, id: \.self) { Text($0.rawValue).tag($0.rawValue) }
          }.labelsHidden().frame(width: 122).onChange(of: appearance) { FloppyAppearance.load().apply() }
          Button("Emoji & Symbols") { NSApp.orderFrontCharacterPalette(nil) }
        }
        row("Music", "music.note", "Control Music via Automation. Mute affects all Mac audio.") {
          ForEach([DesktopRequest.previous, .play, .next], id: \.self) { command in
            Button { request(command) } label: {
              Image(systemName: command == .previous ? "backward.fill" : command == .next ? "forward.fill" : "playpause.fill")
            }.accessibilityLabel(command == .previous ? "Previous track" : command == .next ? "Next track" : "Play or pause")
          }
          Button("Track") { request(.track) }
          Button("Toggle mute") { request(.mute) }.help("Toggle Mac output mute")
        }
      }.padding(2)
    }
  }
  private func request(_ request: DesktopRequest) {
    session.run { try request.perform() }
  }

  private var clipboard: some View {
    VStack(alignment: .leading, spacing: 12) {
      if editing {
        exclusions
      } else if session.history.state == .off || session.history.state == .denied {
        VStack(spacing: 13) {
          Image(systemName: "clipboard").font(.system(size: 34)).foregroundStyle(FloppyStyle.link)
          Text("Keep recent copies on this Mac").font(.title3.bold())
          Text("If you enable history, Floppy checks new text, links and colors in the background until you stop or quit. Up to 50 entries stay in memory. Stars expire too.")
          Text("Known private formats and excluded apps are skipped. Plain text can contain secrets. Pause before copying private information. Locking clears history and the queue.")
            .foregroundStyle(FloppyStyle.muted)
          HStack {
            Button("Excluded apps…") { editing = true }
            Button(session.history.state == .off ? "Enable history" : "Retry access") {
              session.startHistory()
            }.buttonStyle(.borderedProminent)
          }
        }.multilineTextAlignment(.center).frame(maxWidth: 460)
          .frame(maxWidth: .infinity, maxHeight: .infinity).card()
      } else {
        HStack {
          if session.history.state == .paused {
            Button("Resume history", systemImage: "play.circle") { session.startHistory() }
          } else { Label("Collecting", systemImage: "circle.fill").foregroundStyle(FloppyStyle.link) }
          Spacer()
          Picker("Expire after", selection: Binding(get: { session.history.lifetime }, set: {
            session.history.expire(ProcessInfo.processInfo.systemUptime, minutes: $0)
          })) {
            ForEach([1, 5, 15, 60], id: \.self) { Text("\($0) min") }
          }.fixedSize()
          Button("Excluded apps…") { editing = true }
          Button("Turn off & clear") { session.history.stop(); query = ""; session.note = "" }
        }
        HStack {
          TextField("Search copies", text: $query).textFieldStyle(.roundedBorder).autocorrectionDisabled().privacySensitive()
          Picker("Kind", selection: $filter) {
            Text("All kinds").tag(ClipHistory.Entry.Kind?.none)
            ForEach(ClipHistory.Entry.Kind.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
          }.labelsHidden().frame(width: 104)
          Toggle("Starred", isOn: $stars)
          Button("Clear") { session.history.clear(); query = ""; session.note = "" }
        }
        let matches = session.history.filter(query, kind: filter, stars: stars)
        ScrollView {
          LazyVStack(spacing: 0) {
            ForEach(matches) { entry in
              HStack {
                Button { session.history.star(entry.id) } label: {
                  Image(systemName: entry.starred ? "star.fill" : "star").foregroundStyle(FloppyStyle.amber)
                }.accessibilityLabel(entry.starred ? "Unstar" : "Star").buttonStyle(.plain)
                Text(entry.kind.rawValue).font(.caption).foregroundStyle(FloppyStyle.muted).frame(width: 40)
                Text(verbatim: entry.text).privacySensitive().lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Queue") { session.history.enqueue(entry.id) }.disabled(session.history.queue.count >= 50)
                Button("Copy") { session.copy(entry.id) }
                Button { session.history.remove(entry.id) } label: { Image(systemName: "xmark") }
                  .accessibilityLabel("Remove copy")
              }.padding(10)
              Divider()
            }
          }
        }.overlay { if matches.isEmpty { Text("No matching copies").foregroundStyle(.secondary) } }.card()
        HStack {
          Label("Queue · \(session.history.queue.count)", systemImage: "list.number").font(.headline)
          if let next = session.history.queue.first, let entry = session.history.entries.first(where: { $0.id == next }) {
            Text(verbatim: entry.text).lineLimit(1).privacySensitive().foregroundStyle(.secondary)
          }
          Spacer()
          Button("Clear queue") { session.history.clearQueue() }
          Button("Copy Next") { session.copy() }.buttonStyle(.borderedProminent)
        }.disabled(session.history.queue.isEmpty)
      }
    }
  }
  private var exclusions: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Excluded apps").font(.headline)
      Text("Checks use the frontmost app and available source tags. Background writers can be misidentified. Changing this list clears all copies. Known password managers stay excluded.")
        .foregroundStyle(.secondary)
      HStack {
        TextField("Bundle ID, e.g. com.apple.mail", text: $bundle).textFieldStyle(.roundedBorder)
        Button("Exclude") { session.changeExclusion(bundle, add: true) }.disabled(bundle.isEmpty)
        Button("Choose app…") {
          let panel = NSOpenPanel()
          panel.allowedContentTypes = [.applicationBundle]
          if panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier {
            session.changeExclusion(id, add: true)
          }
        }
      }
      List(session.exclusions.sorted(), id: \.self) { id in
        HStack {
          Text(id)
          Spacer()
          Button("Remove") { session.changeExclusion(id, add: false) }
        }
      }.listSurface()
      Button("Back to clipboard") { editing = false }
    }
  }

  private var capture: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        ForEach(ScreenTool.allCases.filter(\.captures), id: \.self) { tool in
          Button(tool.rawValue) { session.start(tool, minutes: minutes) }
        }
        Spacer()
        Button("Discard") { session.clearPanel() }.disabled(session.shot == nil && session.color.isEmpty)
        Button("Save PNG…") { save() }.buttonStyle(.borderedProminent).disabled(session.shot == nil)
      }
      Group {
        if let image = session.shot {
          Image(decorative: image, scale: 1).resizable().scaledToFit().privacySensitive()
            .accessibilityLabel("Screenshot, \(image.width) by \(image.height) pixels")
        } else if !session.color.isEmpty {
          VStack(spacing: 14) {
            if let rgb = Int(session.color.dropFirst(), radix: 16) {
              Circle().fill(Color(light: rgb, dark: rgb)).frame(width: 92, height: 92)
            }
            Text(session.color).font(.title2.monospaced()).textSelection(.enabled)
            Button("Copy hex") {
              if DesktopSafety.active && ClipHistory.stage(session.color, on: .general) { session.note = "Copied on this Mac." }
            }
          }
        } else {
          ContentUnavailableView("Choose what to capture", systemImage: "viewfinder",
            description: Text("Drag a region, click a window or display, or sample an sRGB color. Screen access is optional. Press Escape or wait 30 seconds to cancel."))
        }
      }.padding(12).frame(maxWidth: .infinity, maxHeight: .infinity).card()
    }
  }
  private func save() {
    guard let image = session.shot else { return }
    let panel = NSSavePanel()
    panel.nameFieldStringValue = "Screenshot.png"
    panel.allowedContentTypes = [.png]
    let version = session.epoch
    guard panel.runModal() == .OK, let url = panel.url, version == session.epoch else { return }
    let excluded = m.storageExclusions
    session.run { try ScreenTool.save(image, to: url, excluded: excluded); return "Saved a new PNG." }
  }

  private var integrations: some View {
    ScrollView {
      VStack(spacing: 10) {
        row("Mail selection", "envelope", "Select 1–50 messages in Mail. Read only counts and reported sizes through Automation. Mail may sync. Manage drafts and removal in Mail.") {
          Button("Messages…") { mail(.mail) }
          Button("Attachments…") { mail(.attachments) }
        }
        row("Browser tabs", "macwindow.on.rectangle", "Export the optional Chrome companion. Unzip, then use Load unpacked in Extensions. Check for edits, switch, pin or mute. Close tabs yourself in Chrome.") {
          Button("Export companion…") { exportCompanion() }
        }
        row("Local security review", "shield.lefthalf.filled", "Use a trusted Homebrew ClamAV installation and current official definitions. One local file, up to 32 MiB. No network or automatic quarantine. Efficacy unverified.") {
          Button("Choose file…") { prepareReview() }
        }
        if let item = session.review {
          HStack {
            Text(item.file.name).lineLimit(1).truncationMode(.middle)
            Text(bytes(item.file.size)).foregroundStyle(.secondary)
            Spacer()
            Button("Forget") { session.review = nil }
            Button("Review with ClamAV…") {
              guard confirm("Pass this file to ClamAV?", "\(item.file.url.path)\n\nEngine\n\(item.tool.path)\n\nOnly proceed if you trust this installation. The engine reads the file and can create temporary data. A result cannot establish safety.",
                            "Review File", cancelDefault: true) else { return }
              let excluded = m.storageExclusions
              guard session.review?.file == item.file else { return }
              session.run { try item.run(excluded: excluded, confirmed: true).rawValue }
            }
          }.padding(.horizontal, 12)
        }
      }.padding(2)
    }
  }
  private func mail(_ action: DesktopRequest) {
    let scope = action == .mail ? "messages" : "attachments"
    if confirm("Count selected \(scope) in Mail?", "Floppy requests the count and total size of \(scope) in the current selection. Mail can sync with its server. Nothing is moved or deleted.",
               "Read Sizes", cancelDefault: true) { request(action) }
  }
  private func prepareReview() {
    guard let url = choose("Review", directories: false, files: true).first else { return }
    session.review = nil
    do {
      session.review = try PartnerReview(url, excluded: m.storageExclusions)
      session.note = "Check the file and engine before proceeding."
    } catch { session.note = error.localizedDescription }
  }
  private func exportCompanion() {
    guard let source = Bundle.main.url(forResource: "Floppy-Tabs", withExtension: "zip") else {
      session.note = "Use the packaged app to export the extension."; return
    }
    let panel = NSSavePanel()
    panel.nameFieldStringValue = "Floppy-Tabs.zip"
    panel.allowedContentTypes = [.zip]
    guard panel.runModal() == .OK, let url = panel.url else { return }
    do {
      try Data(contentsOf: source).write(to: url, options: .withoutOverwriting)
      session.note = "Unzip the companion. Install only in a profile you choose."
    } catch { session.note = "Choose a new writable location." }
  }
}
