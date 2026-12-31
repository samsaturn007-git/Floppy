import AppKit
import Core
import SwiftUI

enum MenuMark {
  static let template: NSImage = {
    let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { bounds in
      guard let context = NSGraphicsContext.current?.cgContext,
        let mask = Mascot.artwork.cgImage(forProposedRect: nil, context: nil, hints: nil)
      else { return false }
      context.interpolationQuality = .high
      context.clip(to: bounds, mask: mask)
      context.setFillColor(NSColor.black.cgColor)
      context.fill(bounds)
      return true
    }
    image.isTemplate = true
    return image
  }()
}

struct MenuBarIcon: View {
  var body: some View {
    Image(nsImage: MenuMark.template)
      .renderingMode(.template)
      .accessibilityLabel("Floppy")
  }
}

private struct MenuStorageBar: ProgressViewStyle {
  func makeBody(configuration: Configuration) -> some View {
    GeometryReader { bounds in
      Capsule().fill(LinearGradient(colors: [FloppyStyle.jade, FloppyStyle.greenMidtone],
                                    startPoint: .leading, endPoint: .trailing))
        .frame(width: bounds.size.width * (configuration.fractionCompleted ?? 0))
    }
    .frame(height: 6)
    .background(.primary.opacity(0.1), in: Capsule())
  }
}

struct Tray: View {
  @EnvironmentObject var m: Model
  @ObservedObject private var hub = CloudHub.shared
  @ObservedObject private var presence = DesktopPresence.shared
  @ObservedObject private var utilities = DesktopSession.shared
  @Environment(\.openWindow) var open
  @Local private var targeted = false
  @Local var reviewingDownloads = false
  @Local private var approvals = 0

  private func show(_ action: @escaping () -> Void = {}) {
    open(id: "main")
    NSApp.activate(ignoringOtherApps: true)
    // Wait for the window to become key before presenting a file picker.
    DispatchQueue.main.async {
      let window = NSApp.windows.first { $0.identifier?.rawValue == "main" }
      if window?.isMiniaturized == true { window?.deminiaturize(nil) }
      window?.makeKeyAndOrderFront(nil)
      guard window?.attachedSheet == nil else { return }
      action()
    }
  }

  private func item(
    _ title: String, _ icon: String, shortcut: String = "",
    action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      row(title, icon, shortcut: shortcut)
    }.buttonStyle(RowButton()).help(title)
  }

  private func row(_ title: String, _ icon: String, shortcut: String = "", submenu: Bool = false)
    -> some View
  {
    HStack(spacing: 10) {
      let page = Page.allCases.first { $0.icon == icon }
      Image(systemName: icon).symbolRenderingMode(.monochrome).frame(width: 20)
        .foregroundStyle(page != nil ? FloppyStyle.link : FloppyStyle.ink)
      Text(title).lineLimit(1).truncationMode(.middle)
      Spacer(minLength: 5)
      if submenu {
        Image(systemName: "chevron.right").font(.callout).foregroundStyle(FloppyStyle.muted)
          .accessibilityHidden(true)
      } else if !shortcut.isEmpty {
        Text(shortcut).font(.callout).foregroundStyle(FloppyStyle.muted).accessibilityHidden(true)
      }
    }.padding(.horizontal, 10).frame(height: 26)
  }

  @ViewBuilder private var locations: some View {
    if m.drives.count == 1, let drive = m.drives.first {
      item("Open " + drive.title, drive.symbol) { show { m.route = .drive(drive.id) } }
    } else if !m.drives.isEmpty {
      Menu {
        ForEach(m.drives.sorted { $0.favorite == true && $1.favorite != true }) { drive in
          Button(drive.title, systemImage: drive.symbol) { show { m.route = .drive(drive.id) } }
        }
      } label: {
        row("Open Location", "externaldrive", submenu: true)
      }.menuStyle(.button).menuIndicator(.hidden).buttonStyle(RowButton())
    }
  }

  var body: some View {
    if reviewingDownloads {
      downloads
    } else {
      main
    }
  }

  private var downloads: some View {
    VStack(alignment: .leading, spacing: 9) {
      HStack {
        Button("Back", systemImage: "chevron.left") { reviewingDownloads = false }
          .labelStyle(.iconOnly).help("Back to Floppy")
        Text("New downloads").font(.headline)
        Spacer()
        Text("\(m.newDownloads.count)").monospacedDigit().foregroundStyle(.secondary)
      }
      Divider()
      if m.newDownloads.isEmpty {
        Label("All caught up", systemImage: "checkmark.circle").padding(.vertical, 10)
      } else {
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 10) {
            ForEach(m.newDownloads) { file in
              let idea = m.downloadIdeas[file.id]
              VStack(alignment: .leading, spacing: 6) {
                Text(file.name).lineLimit(1).truncationMode(.middle).help(file.name)
                Label(idea?.relative ?? "Preparing suggestion…", systemImage: "folder")
                  .foregroundStyle(FloppyStyle.link).textSelection(.enabled)
                  .fixedSize(horizontal: false, vertical: true)
                HStack {
                  Button("Skip") { m.skipDownload(file) }
                  Spacer()
                  Button("Edit…") { show { m.reviewDownloads([file]) } }
                  Button("Move") {
                    if let idea, let job = m.downloadsJob {
                      m.applyOrganization([idea], in: job.location)
                    }
                  }.disabled(idea?.valid != true).buttonStyle(WorkspaceAction())
                }
              }.padding(10).card(12)
            }
          }
        }.frame(height: min(305, CGFloat(m.newDownloads.count) * 115))
          .scrollBounceBehavior(.basedOnSize)
        Text("Conflicts get a number. Undo in Activity.").font(.caption).foregroundStyle(.secondary)
        Button("Review All…", systemImage: "eye") {
          show { m.reviewDownloads(m.newDownloads) }
        }
      }
      if m.busy != nil { StatusView(compact: true) }
      if m.alert != nil {
        Button("Open Floppy to review a problem") { show() }
      }
    }.disabled(m.busy != nil || m.panel != nil)
      .padding(14).frame(width: 330).background(FloppyStyle.sidebar).tint(FloppyStyle.accent)
  }

  private var main: some View {
    VStack(alignment: .leading, spacing: 1) {
      Button {
        show()
      } label: {
        HStack(spacing: 10) {
          Mascot(size: 47).foregroundStyle(FloppyStyle.link)
          VStack(alignment: .leading, spacing: 3) {
            Text("Floppy").font(.title3.weight(.semibold))
            Text(m.capacity > 0 ? "\(bytes(m.free)) free on this Mac" : "Storage unavailable")
              .font(.callout).foregroundStyle(FloppyStyle.muted)
            if m.capacity > 0 {
              ProgressView(value: Double(max(0, m.capacity - m.free)), total: Double(m.capacity))
                .progressViewStyle(MenuStorageBar())
                .accessibilityLabel("Storage used")
            }
          }
          Spacer()
          Image(systemName: "arrow.up.right").foregroundStyle(.secondary)
        }.padding(7)
      }.buttonStyle(RowButton()).help("Open Floppy").accessibilityLabel("Open Floppy")
      Button {
        show { m.route = .page(.overview); m.showingSpaceHistory = true }
      } label: {
        HourTrend(monitor: m.space).padding(.horizontal, 10).padding(.vertical, 4)
      }.buttonStyle(RowButton()).help("Free space and cleanup activity")
      Divider().padding(.vertical, 4)
      if m.busy != nil {
        StatusView(compact: true).padding(.horizontal, 7).padding(.vertical, 6)
        Divider().padding(.vertical, 4)
      }
      HStack(spacing: 0) {
        item("Quick Actions…", "circle.hexagongrid") { show { m.openTools() } }
          .frame(width: 162).disabled(m.busy != nil || m.panel != nil).help("Quick Actions, Find & Shelf")
        Menu {
          Button("Desktop Utilities…") { show { m.panel = .utilities } }
            .disabled(m.busy != nil || m.panel != nil || m.welcome)
          if utilities.history.state == .collecting {
            Button("Pause history") { utilities.history.pause() }
          } else if utilities.history.state == .paused {
            Button("Resume history") { utilities.startHistory() }
          }
          if !utilities.history.queue.isEmpty {
            Button("Copy Next (\(utilities.history.queue.count))") { utilities.copy() }
          }
          if utilities.history.state != .off {
            Button("Turn off & clear") { utilities.history.stop() }
          }
          if utilities.awakeUntil != nil {
            Button("End awake timer") { utilities.stopAwake() }
          }
        } label: {
          HStack(spacing: 6) {
            Image(systemName: utilities.history.state == .collecting ? "clipboard.fill" : "switch.2")
              .foregroundStyle(FloppyStyle.link).frame(width: 16)
            Text("Utilities").fixedSize()
            Spacer(minLength: 2)
            Image(systemName: "chevron.right").foregroundStyle(FloppyStyle.muted).accessibilityHidden(true)
          }.padding(.horizontal, 7).frame(height: 26)
        }.menuStyle(.button).menuIndicator(.hidden).buttonStyle(RowButton())
      }
      Group {
        HStack(spacing: 2) {
          Button {
            show { m.route = .page(.cloudDrive) }
          } label: {
            row(hub.accounts.isEmpty ? "Cloud Drive" : hub.volume.name, Page.cloudDrive.icon,
                shortcut: hub.busy == nil ? hub.shortStatus : "Working…")
          }.buttonStyle(RowButton()).help(hub.status)
          if hub.connected {
            Button {
              hub.openInFinder()
            } label: {
              Image(systemName: "folder").frame(width: 32, height: 28)
            }.buttonStyle(RowButton()).disabled(hub.busy != nil)
              .accessibilityLabel("Open Cloud Drive in Finder").help("Open Cloud Drive in Finder")
            Button {
              hub.eject()
            } label: {
              Image(systemName: "eject").frame(width: 28, height: 28)
            }.buttonStyle(RowButton()).disabled(hub.busy != nil || hub.indexing)
              .accessibilityLabel("Eject Cloud Drive").help("Eject Cloud Drive")
          } else if !hub.accounts.isEmpty {
            Button {
              show {
              m.route = .page(.cloudDrive)
              hub.connect()
            }
            } label: {
              Image(systemName: "power").frame(width: 32, height: 28)
            }.buttonStyle(RowButton()).disabled(hub.busy != nil)
              .accessibilityLabel("Mount Cloud Drive").help("Mount Cloud Drive")
          }
        }
        if !hub.workspaces.isEmpty || !hub.cloudWorkspaces.isEmpty || hub.streamingGame {
          item("Workspaces", "gamecontroller") {
            show {
              m.route = .page(.cloudDrive)
              hub.showingWorkspaces = true
            }
          }
        }
        if hub.error != nil {
          item("Review Cloud Drive Issue", "exclamationmark.triangle") {
            show { m.route = .page(.cloudDrive) }
          }
        }
        if m.busy == nil {
          item("Free Up Space", Page.clean.icon) { show { m.route = .page(.clean) } }
          item("Copy Files…", "doc.on.doc", shortcut: "⌘U") {
            show { m.prepare(choose("Review Copy", files: true, multiple: true)) }
          }
          item("Scan Folder…", Page.clean.icon, shortcut: "⌘O") {
            show { m.chooseScan() }
          }
          item("Connect a Drive…", "externaldrive.badge.plus", shortcut: "⌘K") {
            show {
              m.plan = []
              m.panel = .connect
            }
          }
          item("Restore Files…", "clock.arrow.circlepath", shortcut: "⇧⌘R") {
            show { m.panel = .restore }
          }
        }
        locations
        if !m.newDownloads.isEmpty {
          item("Review Downloads (\(m.newDownloads.count))", "tray.and.arrow.down") {
            reviewingDownloads = true
          }
        } else if !m.jobs.isEmpty {
          let suggestions = m.suggestions.values.reduce(0) { $0 + $1.count }
          item(
            suggestions == 0 ? "Automations" : "Review suggestions (\(suggestions))",
            Page.automations.icon
          ) {
            show { m.route = .page(.automations) }
          }
        }
        if approvals > 0 {
          item("Review Agent Requests (\(approvals))", Page.agents.icon) {
            show {
              m.query = ""
              m.route = .page(.agents)
            }
          }
        }
        let pending = m.pending.count + m.outstandingPlacements + hub.pending
        let recent = m.receipts.first.map { $0.kind + " · " + $0.time.formatted(date: .omitted, time: .shortened) }
        item("Activity", Page.activity.icon, shortcut: pending > 0 ? "\(pending) pending" : recent ?? "") {
          show { m.route = .page(.activity) }
        }
      }.disabled(m.panel != nil)
      Divider().padding(.vertical, 4)
      if presence.mode == .menu {
        item("Show in Dock", "dock.rectangle") {
          presence.select(.both)
          show()
        }
      } else {
        item("Move to Menu Bar", "menubar.rectangle") { presence.moveToMenuBar() }
      }
      SettingsLink { row("Settings…", "gearshape", shortcut: "⌘,") }.buttonStyle(RowButton())
      item("Quit Floppy", "power", shortcut: "⌘Q") { NSApp.terminate(nil) }
    }
    .padding(10).frame(width: 310)
    .task {
      while !Task.isCancelled {
        if let journal = m.journal {
          let pending = await Task.detached(priority: .utility) {
            let now = Date()
            return (try? journal.load(AgentProposal.self).filter { $0.awaitingApproval(at: now) }.count) ?? 0
          }.value
          if !Task.isCancelled { approvals = pending }
        }
        do { try await Task.sleep(for: .seconds(5)) } catch { break }
      }
    }
    .glassPlate(17, tint: FloppyStyle.sidebar)
    .tint(FloppyStyle.link)
    .overlay {
      if targeted {
        Label("Drop for Quick Actions", systemImage: "doc.on.doc")
          .font(.headline).frame(maxWidth: .infinity, maxHeight: .infinity)
          .background(.regularMaterial).allowsHitTesting(false)
      }
    }
    .dropDestination(for: URL.self) { urls, _ in
      guard m.busy == nil, m.panel == nil else { return false }
      show { m.openTools(urls) }
      return true
    } isTargeted: {
      targeted = $0 && m.busy == nil && m.panel == nil
    }
  }
}
