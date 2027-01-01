import AppKit
import Core
import SwiftUI

/// Only user gestures open System Settings. Never probe a protected folder to infer authorization.
private struct AccessChoices: View {
  var chooseFolder: (() -> Void)? = nil
  var selectedFolder: URL? = nil
  @Local private var opened = false
  @Local private var unavailable = false
  private let app = Bundle.main.bundleURL

  private func settings(_ pane: String) {
    guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + pane)
    else { return }
    unavailable = !NSWorkspace.shared.open(url)
    if pane == "Privacy_AllFiles" { opened = !unavailable }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 9) {
      VStack(alignment: .leading, spacing: 10) {
        HStack {
          Label("Full Disk Access", systemImage: "lock.shield").font(.headline)
          Spacer()
          Text("Recommended for This Mac").foregroundStyle(FloppyStyle.link).font(.callout.weight(.medium))
        }
        Text("Allow Floppy to measure protected folders across your Mac. This also gives it access to private data like Mail and Messages.")
        HStack(spacing: 12) {
          HStack(spacing: 7) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.path))
              .resizable().frame(width: 38, height: 38)
            Text("Drag Floppy").font(.callout.weight(.semibold))
          }
          .padding(.horizontal, 10).padding(.vertical, 3).background(FloppyStyle.selected, in: RoundedRectangle(cornerRadius: 11))
          .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(FloppyStyle.link.opacity(0.5),
            style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
          .contentShape(Rectangle())
          .onDrag { NSItemProvider(object: app as NSURL) }
          .help("Drag the Floppy app into the Full Disk Access list in System Settings.")
          .accessibilityElement(children: .combine)
          Image(systemName: "arrow.right").foregroundStyle(FloppyStyle.muted)
          Button("Open Full Disk Access…", systemImage: "gearshape") { settings("Privacy_AllFiles") }
            .glassAction(primary: true)
        }
        Text(opened
          ? "Drag Floppy into the list or use + to add it. Turn it on and reopen Floppy if macOS asks."
          : "Open Settings, drag Floppy into the list or use + to add it, then turn it on. Reopen Floppy if macOS asks.")
          .font(.callout).foregroundStyle(FloppyStyle.muted)
      }.padding(.horizontal, 14).padding(.vertical, 12).card()
      HStack(alignment: .top, spacing: 12) {
        Tile(icon: "folder", color: FloppyStyle.jade, size: 36)
        VStack(alignment: .leading, spacing: 5) {
          Text("Folder access").font(.headline)
          Text("Full Disk Access isn’t needed to scan a single folder.")
          HStack(spacing: 14) {
            if let chooseFolder {
              Button(selectedFolder?.lastPathComponent ?? "Choose Folder…", systemImage: "folder.badge.plus",
                     action: chooseFolder)
                .lineLimit(1).truncationMode(.middle).glassAction()
                .help(selectedFolder?.path ?? "Select one folder to scan after setup.")
            }
            Button("Files & Folders…", systemImage: "arrow.up.right") { settings("Privacy_FilesAndFolders") }
              .buttonStyle(.plain).foregroundStyle(FloppyStyle.link).fixedSize()
          }
        }
      }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.vertical, 12).card()
      if unavailable {
        Text("Open System Settings → Privacy & Security to review access.").foregroundStyle(FloppyStyle.amber)
      }
      Label("Screen recording and automation are requested only when you use those tools. Keychain protects saved Cloud Drive connections.", systemImage: "key")
        .font(.callout).foregroundStyle(FloppyStyle.muted).padding(.horizontal, 4)
    }.fixedSize(horizontal: false, vertical: true)
  }
}

struct AccessGuide: View {
  @Environment(\.dismiss) private var dismiss
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      UtilityTitle(title: "Permissions", icon: "hand.raised")
      ScrollView { AccessChoices().padding(2) }.scrollWhenNeeded()
      HStack {
        Spacer()
        Button("Done") { dismiss() }.glassAction(primary: true).keyboardShortcut(.defaultAction)
      }
    }.padding(20).frame(width: 505, height: 488)
  }
}

struct ScanWelcome: View {
  @EnvironmentObject private var m: Model
  @ObservedObject private var cloud = CloudHub.shared
  @Local private var startup: Bool
  @Local private var chosen: URL?
  @Local private var folderIssue: String?

  init(startup: Bool = false) {
    _startup = Local(initialValue: startup)
  }

  private func chooseFolder() {
    guard let folder = choose("Select Folder").first else { return }
    guard !m.insideVault(folder), !m.scanOptions.excludes(folder) else {
      folderIssue = "Choose a folder outside your vaults and scan exclusions."
      return
    }
    folderIssue = nil
    chosen = folder
    measure = false
    scan = false
  }

  @Local private var measure = true
  @Local private var scan = true
  @Local private var scope = LaunchScan.mac
  @Local private var compare = false
  @Local private var reconnect = false
  @Local private var failed = false

  private var options: some View {
    VStack(alignment: .leading, spacing: 10) {
      Toggle("Measure disk usage at launch", isOn: $measure)
      Text("Includes applications and system storage. Full Disk Access lets Floppy measure protected folders.")
      Divider()
      Toggle("Scan files at launch", isOn: $scan)
      if scan {
        Picker("Folders", selection: $scope) {
          ForEach(LaunchScan.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }.utilitySelector()
        Text(scope.detail)
      }
      Toggle("Check for exact duplicates after scans", isOn: $compare)
      Text("Compares the contents of local files with matching sizes.")
      if !cloud.accounts.isEmpty {
        Divider()
        Toggle("Reconnect Cloud Drive at launch", isOn: $reconnect)
        Text("Uses the saved Keychain key to restore a mounted drive. If approval is needed, choose Mount in Finder in Cloud Drive.")
      }
    }.toggleStyle(.switch).fixedSize(horizontal: false, vertical: true)
      .padding(16).card().padding(2)
  }

  private var actionTitle: String {
    if chosen != nil { return "Scan Folder" }
    if scan { return scope == .mac ? "Scan This Mac" : "Start Scan" }
    return measure ? "Measure Storage" : "Continue"
  }

  private func finish() {
    if compare != m.scanOptions.compareLocal {
      var options = m.scanOptions
      options.compareLocal = compare
      guard m.applyOptions(options) else { failed = true; return }
    }
    Model.saveStartupAccess(.standard, measure: measure, scan: scan, scope: scope)
    cloud.restoreOnLaunch = reconnect
    m.welcome = false
    if measure { m.measureStorage() }
    if let chosen {
      m.startScan(chosen, personal: false, mac: false)
    } else if scan {
      m.prepareStartupFolder(scope: scope)
    }
    if reconnect { cloud.restoreIfNeeded() }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 9) {
      HStack(spacing: 12) {
        Mascot(size: 36).foregroundStyle(FloppyStyle.link)
        VStack(alignment: .leading, spacing: 3) {
          Text("Set up scanning").font(FloppyStyle.display(23)).accessibilityAddTraits(.isHeader)
            .accessibilityHint("After setup, press Command Shift K to explore all Floppy features.")
          Text("Enable Full Disk Access for a more complete storage scan.").foregroundStyle(FloppyStyle.muted)
        }
      }
      Picker("Setup", selection: $startup) {
        Text("Permissions").tag(false)
        Text("Startup options").tag(true)
      }.utilitySelector()
      ScrollView {
        if startup {
          options.onChange(of: scan || measure) { if scan || measure { chosen = nil } }
        } else {
          AccessChoices(chooseFolder: chooseFolder, selectedFolder: chosen).padding(2)
        }
      }.scrollWhenNeeded().id(startup)
      HStack {
        if failed || folderIssue != nil {
          Text(folderIssue ?? "Couldn’t save options. Check local storage.")
            .foregroundStyle(FloppyStyle.amber).font(.callout)
        } else if chosen != nil {
          Button("Clear folder") { chosen = nil }.buttonStyle(.plain).foregroundStyle(FloppyStyle.link)
        } else if scan || measure {
          Text("Scans now. Saved scans can reopen at launch.").font(.callout).foregroundStyle(FloppyStyle.muted)
        }
        Spacer()
        if scan || measure || chosen != nil {
          Button("Skip scanning") {
            chosen = nil
            scan = false
            measure = false
            finish()
          }.glassAction()
        }
        Button(actionTitle, action: finish).glassAction(primary: true)
      }.controlSize(.large)
    }.padding(20).frame(width: 562, height: 536).interactiveDismissDisabled()
      .onAppear {
        compare = m.scanOptions.compareLocal
        reconnect = UserDefaults.standard.bool(forKey: "reviewedStartupAccess") && cloud.restoreOnLaunch
      }
  }
}
