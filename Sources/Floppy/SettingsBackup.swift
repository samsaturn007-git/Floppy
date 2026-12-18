import Core
import SwiftUI

extension Model {
  func backupDue() {
    guard !polling, busy == nil, let v = session, let db = journal, panel == nil else { return }
    for var p in preferences
    where p.vault == v.id && (p.last.map { !Calendar.current.isDateInToday($0) } ?? true) {
      if NSRunningApplication.runningApplications(withBundleIdentifier: p.bundle).isEmpty {
        do { try p.backup(v) } catch { p.message = error.localizedDescription }
      } else {
        p.message = "Skipped · quit this app to back it up"
      }
      do { try db.save(p) } catch { alert = error.localizedDescription }
    }
    entries = v.entries
    do { preferences = try db.load(PreferencePlan.self) } catch {
      alert = error.localizedDescription
    }
  }
}
struct BackupView: View {
  @EnvironmentObject var m: Model
  let application: Installed
  @Environment(\.dismiss) var dismiss
  @Local var error = ""
  @Local var current = [String: Any]()
  @Local var incoming = [String: Any]()
  @Local var selected: Entry?
  var plan: PreferencePlan? {
    m.preferences.first { $0.vault == m.session?.id && $0.bundle == application.bundle }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      SheetBody {
        PanelHeading(
          title: "Layout backups", detail: application.id.deletingPathExtension().name,
          icon: "rectangle.3.group", color: FloppyStyle.slate)
        Text(
          "Back up approved display and layout numbers and switches to your unlocked vault while this app is closed. Text, credentials and other settings are excluded. Older versions move to Recently Deleted."
        ).fixedSize(horizontal: false, vertical: true)
        if let vault = m.session,
          let allowed = try? PreferencePlan(bundle: application.bundle, vault: vault.id)
        {
          if let plan {
            Text(plan.message + " · " + (plan.last?.formatted() ?? "Never saved"))
            Button("Stop Daily Backups", systemImage: "stop.circle") {
              do {
                try m.journal?.remove(plan.id)
                try m.reload()
              } catch { self.error = error.localizedDescription }
            }
          } else {
            let keys = (try? allowed.values().keys.sorted()) ?? []
            if keys.isEmpty {
              Label("No eligible settings found for this app.", systemImage: "info.circle")
                .foregroundStyle(FloppyStyle.muted)
            } else {
              Text(keys.joined(separator: ", ")).lineLimit(3)
            }
            Button("Enable Daily Backup", systemImage: "clock.arrow.circlepath") {
              do {
                try m.journal?.save(allowed)
                try m.reload()
                m.backupDue()
              } catch { self.error = error.localizedDescription }
            }.glassAction(primary: true).disabled(keys.isEmpty)
          }
          let versions = allowed.versions(vault)
          if !versions.isEmpty {
            List(versions) { item in
              HStack {
                Text(item.created.formatted())
                Spacer()
                Button("Preview", systemImage: "eye") {
                  do {
                    current = try allowed.values()
                    incoming = try allowed.decode(item, in: vault)
                    selected = item
                  } catch { self.error = error.localizedDescription }
                }
              }
            }.frame(height: 110).listSurface()
          }
          if let previous = allowed.rollbackVersions(vault).first {
            Button("Undo Last Change…", systemImage: "arrow.uturn.backward") {
              guard !application.running,
                confirm(
                  "Return to the layout before the last change?",
                  "A new encrypted rollback copy will preserve the current values.", "Undo")
              else { return }
              do {
                try check(application.eligible, "Quit the app before undoing settings.")
                try allowed.rollback(previous, in: vault)
                m.entries = vault.entries
                dismiss()
              } catch { self.error = error.localizedDescription }
            }.disabled(application.running || m.busy != nil)
          }
          if let selected {
            List(incoming.keys.sorted(), id: \.self) { key in
              Text(
                "\(key)   \(String(describing:current[key] ?? "unset")) → \(String(describing:incoming[key]!))"
              )
            }.frame(height: 95).listSurface()
            Button("Back Up Current & Apply…", systemImage: "checkmark.shield") {
              guard !application.running,
                confirm(
                  "Apply these preferences?",
                  "Only listed keys change. An encrypted rollback snapshot will be saved first.",
                  "Apply")
              else { return }
              do {
                try check(application.eligible, "Quit the app before changing settings.")
                try allowed.apply(selected, in: vault, expected: current)
                m.entries = vault.entries
                dismiss()
              } catch { self.error = error.localizedDescription }
            }.disabled(application.running || m.busy != nil)
          }
        } else {
          Text("Unlock a private vault first. System app settings are excluded.")
        }
        if !error.isEmpty { Text(error).foregroundStyle(.orange) }
      }
      HStack {
        Spacer()
        Button("Done") { dismiss() }.buttonStyle(.bordered).keyboardShortcut(.cancelAction)
      }
    }.padding(22).frame(width: 480)
  }
}
