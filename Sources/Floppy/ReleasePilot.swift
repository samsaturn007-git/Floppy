import Core
import SwiftUI

struct ReleasePilot: View {
  enum Tab: String, CaseIterable {
    case trial = "Trial preview", seats = "Test devices", safety = "Placement limits"
  }
  @EnvironmentObject private var model: Model
  @Environment(\.dismiss) private var dismiss
  @ObservedObject var hub: CloudHub
  @Local var tab: Tab = .trial
  @Local private var pilot = MacPilot()
  @Local private var control = PlacementControl()
  @Local private var restored = false
  @Local private var ready = false
  @Local private var sample = false
  @Local private var previewed = false
  @Local private var note = ""

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        UtilityTitle(title: "Release Pilot", icon: "checkmark.shield")
        Spacer()
        if control.halted {
          Label("Placements paused", systemImage: "pause.circle.fill").foregroundStyle(.orange)
        } else {
          Button("Pause new placements…") { pause() }.disabled(!ready)
        }
      }
      Picker("Pilot section", selection: $tab) {
        ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
      }.pickerStyle(.segmented).labelsHidden()
      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          if tab == .safety { safety }
          else if tab == .seats { TimelineView(.periodic(from: .now, by: 30)) { time in seats(time.date) } }
          else { TimelineView(.periodic(from: .now, by: 30)) { time in trial(time.date) } }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(4)
      }.scrollWhenNeeded().disabled(!ready)
      Divider()
      HStack {
        Text(note.isEmpty ? "Preview only. No billing, analytics or changes to file access." : note)
          .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        Spacer()
        Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
      }.frame(minHeight: 32)
    }.padding(20).frame(width: 660, height: 495)
      .onAppear { reload() }
      .sheet(isPresented: $sample, onDismiss: { previewed = true }) { CleanupWalkthrough().sheetStyle() }
  }

  private func reload() {
    restored = false
    ready = false
    guard let db = model.journal else { note = "Activity is unavailable."; return }
    do {
      control = try PlacementControl.load(db)
      model.placementControl = control
      ready = true
      pilot = try MacPilot.load(db)
      restored = try pilot.roundTrip(in: db)
    } catch { note = error.localizedDescription }
  }

  private func edit(_ message: String, _ change: (inout MacPilot, Journal) throws -> Void) {
    guard let db = model.journal else { return }
    do {
      var next = pilot
      try change(&next, db)
      try next.replace(pilot, in: db)
      note = message
    } catch { note = error.localizedDescription }
    reload()
  }

  private func limit(_ change: (inout PlacementControl) -> Void) {
    guard let db = model.journal else { return }
    var next = control
    change(&next)
    do {
      try next.replace(control, in: db)
      note = "Placement limits saved on this Mac."
    } catch { note = error.localizedDescription }
    reload()
  }
  private func pause() {
    if confirm("Pause new placements on this Mac?",
        "Stop new archive uploads and moves for every provider. Existing saves and recovery remain available.",
        "Pause Placements", cancelDefault: true) { limit { $0.halted = true }; tab = .safety }
  }
  private func go(_ page: Page) {
    model.afterTools = { model.route = .page(page) }
    dismiss()
  }

  private func step(_ title: String, _ text: String, _ symbol: String) -> some View {
    HStack(alignment: .top, spacing: 12) {
      Tile(icon: symbol, color: FloppyStyle.jade, size: 32)
      VStack(alignment: .leading, spacing: 4) {
        Text(title).font(.headline)
        Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      }
    }
  }
  private func trial(_ now: Date) -> some View {
    let phase = pilot.phase(at: now, offline: !hub.online)
    let count = model.scan.files.count
    return VStack(alignment: .leading, spacing: 16) {
      if let end = pilot.deadline {
        step(phase.rawValue, phase == .expired
          ? "Your files, saves, exports, recovery kits and receipts remain accessible. Restore, disconnect or quit at any time."
          : "Trial until \(end.formatted()). Offline grace ends \(end.addingTimeInterval(3 * 86400).formatted()).",
          "clock")
        if phase == .trial && !control.halted {
          if pilot.reopened == nil {
            step("Move one test file", "Use Quick Actions with a file you can replace. Choose Move & Keep Shortcuts. Open the verified shortcut in Finder, then confirm here before Put Back.", "arrow.up.doc")
            if let row = model.placements.first(where: { row in
              pilot.eligible(row) && model.trashRecords.contains { $0.id == row.trashID }
            }) {
              HStack {
                Text(row.source.name).lineLimit(1).truncationMode(.middle).privacySensitive()
                Spacer()
                Button("Show shortcut") { reveal(row.source) }
                Button("I reopened it") {
                  let target = hub.disk.mount.appendingPathComponent(row.path, isDirectory: false)
                  edit("Reopen recorded on this Mac.") { try $0.confirmReopen(row, target: target, in: $1) }
                }.disabled(!hub.connected || hub.matchingAccount(row) == nil)
              }
            } else { Button("Review files") { go(.organize) } }
          } else if restored {
            step("Original restored", "The verified move and Put Back are complete. Compare the proposed plans with simulated devices.", "checkmark.circle")
            Button("Compare plans") { tab = .seats }
          } else {
            step("Put the original back", "In Activity, choose Put Back for the same move. The online copy stays in place. Return here after restoring.", "arrow.uturn.backward")
          }
        }
        HStack {
          Button("Open Activity") { go(.activity) }
          Button("Cloud Drive") { go(.cloudDrive) }
          Spacer()
          if phase != .expired {
            Button("End trial preview") { edit("Preview ended. Access is unchanged.") { value, _ in value.end() } }
          }
          Button("Clear preview…") {
            if confirm("Clear this preview?", "Remove trial and test device choices. Keep activity, files and placement limits.", "Clear Preview", cancelDefault: true) {
              edit("Preview cleared.") { value, _ in value = MacPilot() }
            }
          }
        }
      } else {
        step("Preview a folder first", "Explore the sample folder or scan your own files. The trial clock starts only when you choose Start Preview.", "folder")
        HStack {
          Button("Try Sample") { sample = true }
          Button("Free Up Space") { go(.clean) }
          if previewed || count > 0 {
            Label(previewed ? "Sample previewed" : "\(count) files in scan", systemImage: "checkmark.circle").foregroundStyle(FloppyStyle.jade)
          }
        }
        Divider()
        step("Try a move and restore", "Test the planner, Finder shortcuts, batch tools and automations for 14 days, with 3 extra days offline. Use a spare file and an approved test account for a real move.", "arrow.triangle.2.circlepath")
        Text("Starting saves dates, a local receipt reference and test seat choices in Activity. Clear the preview here at any time.").font(.callout).foregroundStyle(.secondary)
        Button("Start Preview") {
          edit("Trial preview started.") { value, _ in try value.start(previewCount: previewed ? 1 : count) }
        }.buttonStyle(.borderedProminent).disabled((!previewed && count == 0) || control.halted)
      }
    }
  }

  @ViewBuilder private func seats(_ now: Date) -> some View {
    if !restored || control.halted || pilot.phase(at: now, offline: !hub.online) != .trial {
      step("Device preview", "Complete a verified move, confirm the reopen and use Put Back during an active preview. Placement pauses also hide offers.", "laptopcomputer")
      Button("Return to trial") { tab = .trial }
    } else {
      Text("One-time price ideas include a year of feature updates. Provider storage is separate. These devices are fictional.").fixedSize(horizontal: false, vertical: true)
      HStack {
        ForEach(MacPilot.Offer.allCases, id: \.self) { offer in
          Button("\(offer.rawValue) · $\(offer.price) · \(offer.seats) devices") {
            edit("Test plan selected. One seat assigned to this Mac.") { try $0.preview(offer, in: $1) }
          }.disabled(pilot.offer == offer)
        }
      }
      if let offer = pilot.offer {
        Text("\(pilot.devices.count) of \(offer.seats) seats in use").font(.headline)
        ForEach(pilot.devices, id: \.self) { device in
          HStack {
            Label(device.rawValue, systemImage: "desktopcomputer")
            Spacer()
            deviceMenu("Transfer to", from: device)
          }
        }
        if pilot.devices.count < offer.seats { deviceMenu("Add test device", from: nil) }
        Text(hub.online ? "A transfer replaces one seat. Files and keys stay on the original device." : "Reconnect before moving a seat. Recovery remains available offline.")
          .foregroundStyle(.secondary)
      }
    }
  }
  private func deviceMenu(_ title: String, from old: MacPilot.Device?) -> some View {
    Menu(title) {
      ForEach(MacPilot.Device.allCases.filter { device in
        !pilot.devices.contains(device) && (pilot.offer == .mixed || device != .pc)
      }, id: \.self) { device in
        Button(device.rawValue) {
          edit("Test seat assigned.") { value, db in
            try check(try value.roundTrip(in: db) && !PlacementControl.load(db).halted,
                      "Check the receipt and placement limits before changing devices.")
            try value.assign(device, replacing: old, online: hub.online)
          }
        }
      }
    }.fixedSize().disabled(!hub.online)
  }

  @ViewBuilder private var safety: some View {
    Text("These limits apply to new Floppy Archive placements on this Mac. Browse only blocks new placements. Existing Finder saves, exports and restores stay available.")
      .fixedSize(horizontal: false, vertical: true)
    if control.halted {
      Button("Review and resume…") {
        if confirm("Resume new placements?", "Confirm the incident is resolved and your existing files are safe. Provider limits stay in effect.", "Resume Placements", cancelDefault: true) {
          limit { $0.halted = false }
        }
      }
    }
    ForEach(DriveProvider.allCases.filter { $0 != .folder }, id: \.self) { provider in
      let name = provider.rawValue
      let maximum = PlacementControl().stage(name)
      HStack {
        Text(name)
        Spacer()
        Picker(name, selection: Binding(get: { control.stage(name) }, set: { stage in
          if stage <= control.stage(name) || confirm("Expand \(name) placements?", "Allow \(stage.rawValue) after provider review.", "Allow", cancelDefault: true) {
            limit { $0.limits[name] = stage }
          }
        })) {
          ForEach(PlacementControl.Stage.allCases.filter { $0 <= maximum }, id: \.self) { stage in
            Text(stage.rawValue).tag(stage)
          }
        }.labelsHidden().frame(width: 190).disabled(control.halted)
      }
    }
    Text("Development settings do not certify a provider.").font(.callout).foregroundStyle(.secondary)
  }
}
