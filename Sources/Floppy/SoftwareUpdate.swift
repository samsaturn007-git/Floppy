import AppKit
import SwiftUI
import UserNotifications

@MainActor final class MacUpdates: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
  static let shared = MacUpdates()
  @Published private(set) var candidate: MacUpdate?
  @Published private(set) var progress: String?
  private var staged: URL?
  private var timer: Timer?
  private var automatic: Bool { UserDefaults.standard.object(forKey: "automaticUpdates") as? Bool ?? true }
  private var release: String? { Bundle.main.object(forInfoDictionaryKey: "FloppyReleaseTag") as? String }

  func start() {
    guard release != nil, timer == nil else { return }
    UNUserNotificationCenter.current().delegate = self
    let timer = Timer(timeInterval: 6 * 3600, repeats: true) { _ in
      Task { @MainActor in Self.shared.check(manual: false) }
    }
    timer.fireDate = Date(timeIntervalSinceNow: 12)
    timer.tolerance = 2
    RunLoop.main.add(timer, forMode: .common)
    self.timer = timer
  }

  func check(manual: Bool = true) {
    guard progress == nil, manual || automatic else { return }
    guard let current = release,
          let build = Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""),
          let url = Bundle.main.url(forResource: "UpdateKey", withExtension: "txt"),
          let text = try? String(contentsOf: url, encoding: .utf8),
          let key = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines))
    else {
      if manual { alert("Updates unavailable", "Use the packaged Floppy app to check for updates.") }
      return
    }
    progress = "Checking for updates…"
    Task {
      do {
        let next = try await MacUpdate.latest(current: current, build: build, key: key)
        progress = nil
        guard manual || automatic else { return }
        candidate = next
        if manual {
          if next != nil { review() }
          else { alert("Floppy is up to date", "Installed release · " + current) }
        } else if let next, UserDefaults.standard.string(forKey: "lastUpdateNotice") != next.tag {
          UserDefaults.standard.set(next.tag, forKey: "lastUpdateNotice")
          AccessibilityNotification.Announcement("A Floppy update is available.").post()
          let center = UNUserNotificationCenter.current()
          if (try? await center.requestAuthorization(options: [.alert, .sound])) == true {
            let content = UNMutableNotificationContent()
            content.title = "Floppy update available"
            content.body = next.tag + " is ready. Click to review and install."
            try? await center.add(UNNotificationRequest(identifier: "FloppyUpdate", content: content, trigger: nil))
          }
        }
      } catch {
        progress = nil
        if manual { alert("Couldn’t check for updates", error.localizedDescription) }
      }
    }
  }

  nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                         withCompletionHandler completion: @escaping (UNNotificationPresentationOptions) -> Void) {
    completion([.banner, .list])
  }
  nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                         withCompletionHandler completion: @escaping () -> Void) {
    Task { @MainActor in
      Model.shared.activateWorkspace()
      self.review()
      completion()
    }
  }
  private func alert(_ title: String, _ detail: String) {
    let box = NSAlert()
    box.messageText = title
    box.informativeText = detail
    box.runModal()
  }
  private var blocked: Bool {
    let model = Model.shared
    return SharePanel.needsAttention || model.busy != nil || model.activeFileScan || model.diskTask != nil ||
      model.mapTask != nil || model.appTask != nil || model.comparingLocal || model.comparingManually ||
      model.emptyingTrash || CloudHub.shared.pending > 0
  }
  func review() {
    guard progress == nil else { return }
    guard let item = candidate else { check(); return }
    let box = NSAlert()
    box.messageText = "Update Floppy for Mac?"
    box.informativeText = "\(item.tag) · \(ByteCountFormatter.string(fromByteCount: Int64(item.bytes), countStyle: .file))\n\nFloppy will verify the download, close and reopen. The previous app goes to Trash. Your settings and saved scans stay in place."
    box.addButton(withTitle: "Update and Restart")
    box.addButton(withTitle: "Later").keyEquivalent = "\u{1b}"
    guard box.runModal() == .alertFirstButtonReturn else { return }
    guard !blocked else { alert("Finish active work first", "Wait for scans, transfers and pending saves before updating."); return }
    progress = "Downloading update…"
    Task {
      do {
        let next = try await item.download(for: Bundle.main.bundleURL)
        staged = next
        guard !blocked else {
          cancelRestart()
          throw UpdateError("Finish active work and try again.")
        }
        progress = "Restarting…"
        NSApp.terminate(nil)
      } catch {
        progress = nil
        alert("Couldn’t install the update", error.localizedDescription)
      }
    }
  }
  // Called on every termination reply, including a cancelled cloud eject.
  func cancelRestart() {
    if let staged {
      try? FileManager.default.removeItem(at: staged.deletingLastPathComponent())
      self.staged = nil
      progress = nil
    }
  }
  func finishIfNeeded() -> Bool {
    guard let next = staged, let candidate else { return true }
    let app = Bundle.main.bundleURL
    do {
      try candidate.validateBundle(next)
      try MacUpdate.exchange(app, next)
      staged = nil // The staging location now holds the original application.
      do {
        let relaunch = Process()
        relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
        // Fixed shell program. The bundle path is always a positional argument.
        relaunch.arguments = ["-c", #"while kill -0 "$1" 2>/dev/null; do /bin/sleep 0.2; done; exec /usr/bin/open -n "$2""#,
                              "Floppy", String(ProcessInfo.processInfo.processIdentifier), app.path]
        relaunch.currentDirectoryURL = URL(fileURLWithPath: "/")
        try relaunch.run()
      } catch {
        try MacUpdate.exchange(app, next)
        throw error
      }
      if (try? FileManager.default.trashItem(at: next, resultingItemURL: nil)) != nil {
        try? FileManager.default.removeItem(at: next.deletingLastPathComponent())
      }
      return true
    } catch {
      progress = nil
      alert("Couldn’t restart Floppy", error.localizedDescription)
      return false
    }
  }
}

struct UpdateNotice: View {
  @ObservedObject private var updates = MacUpdates.shared
  var body: some View {
    if updates.candidate != nil {
      Button(updates.progress ?? "Update available", systemImage: "arrow.down.circle.fill") {
        updates.review()
      }.buttonStyle(.borderedProminent).disabled(updates.progress != nil).padding(.vertical, 5)
    }
  }
}

struct UpdateSettings: View {
  @ObservedObject private var updates = MacUpdates.shared
  @AppStorage("automaticUpdates") private var automatic = true
  var body: some View {
    Section("Floppy updates") {
      Toggle("Check GitHub at launch and every six hours", isOn: $automatic)
      Button(updates.progress ?? (updates.candidate == nil ? "Check for Updates…" : "Review Update…")) {
        updates.review()
      }.disabled(updates.progress != nil)
    }
  }
}
