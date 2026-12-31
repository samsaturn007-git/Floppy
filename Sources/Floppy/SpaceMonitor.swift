import Charts
import Core
import SwiftUI

struct SpaceSample: Codable, Identifiable {
  let date: Date
  let free: Int64
  var id: Date { date }
}

struct SpaceLog: Codable {
  private(set) var points = [SpaceSample]()

  // Optional for compatibility with hourly logs saved by earlier builds.
  private var recent: [SpaceSample]?
  var hour: [SpaceSample] { recent ?? [] }

  mutating func record(_ free: Int64, now: Date) {
    let minute = floor(now.timeIntervalSince1970 / 60)
    recent = hour.filter {
      now.timeIntervalSince($0.date) < 3600 && floor($0.date.timeIntervalSince1970 / 60) < minute
    } + [SpaceSample(date: now, free: free)]
    let oldest = now.addingTimeInterval(-30 * 86400)
    points.removeAll { $0.date < oldest || $0.date > now }
    // At most one reading per hour. Keep the current hour up to date.
    if let last = points.last,
       floor(last.date.timeIntervalSince1970 / 3600) == floor(now.timeIntervalSince1970 / 3600) {
      points.removeLast()
    }
    points.append(.init(date: now, free: free))
  }
}

@MainActor final class SpaceMonitor: ObservableObject {
  private let defaults: UserDefaults?
  @Published private(set) var history: SpaceLog
  @Published var widget: Bool { didSet { defaults?.set(widget, forKey: "spaceWidget"); present() } }
  @Published var alerts: Bool { didSet { defaults?.set(alerts, forKey: "spaceAlerts"); present() } }
  @Published var threshold: Int { didSet { defaults?.set(threshold, forKey: "spaceThreshold"); present() } }
  @Published var recording: Bool {
    didSet {
      defaults?.set(recording, forKey: "spaceRecording")
      if !recording { clear() }
    }
  }
  @Published private(set) var free: Int64?
  @Published private(set) var reminderDate: Date?
  @Published private(set) var due = false
  var weekly: Bool { reminderDate != nil }

  func remind(inDays days: Int?, now: Date = Date()) {
    reminderDate = days.flatMap { Calendar.current.date(byAdding: .day, value: $0, to: now) }
    defaults?.set(reminderDate, forKey: "nextSpaceReview")
    due = false
    present()
  }
  func reviewCleanup() {
    if due { remind(inDays: 7) }
    DesktopPresence.shared.reopenWorkspace()
    let model = Model.shared
    if model.panel == nil && !model.welcome && model.busy == nil
        && !NSApp.windows.contains(where: { $0.attachedSheet != nil }) {
      model.route = .page(.clean)
    }
  }
  private var dismissed = false
  private var panel: NSPanel?
  static let thresholds = [5, 10, 20, 50, 100]

  init(defaults: UserDefaults?) {
    self.defaults = defaults
    reminderDate = defaults?.object(forKey: "nextSpaceReview") as? Date
    widget = defaults?.bool(forKey: "spaceWidget") ?? false
    alerts = defaults?.bool(forKey: "spaceAlerts") ?? false
    let limit = defaults?.integer(forKey: "spaceThreshold") ?? 0
    threshold = Self.thresholds.contains(limit) ? limit : 20
    recording = defaults?.object(forKey: "spaceRecording") as? Bool ?? true
    history = defaults?.data(forKey: "spaceHistory").flatMap {
      try? JSONDecoder().decode(SpaceLog.self, from: $0)
    } ?? SpaceLog()
  }
  var low: Bool { alerts && (free.map { $0 < Int64(threshold) * 1_000_000_000 } ?? false) }
  var shouldDisplay: Bool { widget || due || (low && !dismissed) }

  func update(free: Int64, capacity: Int64, now: Date = Date()) {
    due = reminderDate.map { now >= $0 } ?? false
    guard capacity > 0, (0...capacity).contains(free) else {
      self.free = nil
      present()
      return
    }
    self.free = free
    if recording {
      history.record(free, now: now)
      if let data = try? JSONEncoder().encode(history) { defaults?.set(data, forKey: "spaceHistory") }
    }
    present()
  }
  func clear() {
    history = SpaceLog()
    defaults?.removeObject(forKey: "spaceHistory")
  }
  func hide() {
    if due { remind(inDays: 7) }
    dismissed = true
    widget = false
  }
  func reset() {
    remind(inDays: nil)
    alerts = false
    widget = false
    threshold = 20
  }
  private func present() {
    if !low { dismissed = false }
    guard defaults == .standard else { return }
    guard shouldDisplay else {
      panel?.orderOut(nil)
      panel?.contentView = nil
      panel = nil
      return
    }
    guard panel == nil, let screen = NSScreen.main else { return }
    let bounds = screen.visibleFrame
    let initial = NSRect(x: bounds.maxX - 286, y: bounds.maxY - 150, width: 268, height: 134)
    let window = NSPanel(contentRect: initial, styleMask: [.borderless, .nonactivatingPanel],
                         backing: .buffered, defer: false)
    window.level = .floating
    window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    window.hidesOnDeactivate = false
    window.isMovableByWindowBackground = true
    window.backgroundColor = .clear
    window.isOpaque = false
    window.hasShadow = true
    window.contentView = NSHostingView(rootView: SpaceWidget(monitor: self))
    window.setFrameAutosaveName("Floppy storage widget")
    window.setContentSize(initial.size)
    if !NSScreen.screens.contains(where: { $0.visibleFrame.intersects(window.frame) }) {
      window.setFrame(initial, display: true)
    }
    window.orderFrontRegardless()
    panel = window
  }
}

struct SpaceGraph: View {
  let readings: [SpaceSample]
  var compact = false
  var selected: SpaceSample?
  var body: some View {
    Chart(readings) { row in
      let gb = Double(row.free) / 1_000_000_000
      LineMark(x: .value("Date", row.date), y: .value("Free GB", gb))
        .foregroundStyle(FloppyStyle.jade).lineStyle(.init(lineWidth: compact ? 1.6 : 2.4))
      if row.id == selected?.id {
        RuleMark(x: .value("Selected date", row.date)).foregroundStyle(FloppyStyle.muted)
      }
      if row.id == (selected?.id ?? readings.last?.id) {
        PointMark(x: .value("Date", row.date), y: .value("Free GB", gb))
          .symbolSize(compact ? 10 : 28).foregroundStyle(FloppyStyle.jade)
      }
    }
    .chartYScale(domain: .automatic(includesZero: false))
    .chartXAxis(compact ? .hidden : .visible)
    .chartYAxis(compact ? .hidden : .visible)
    .accessibilityLabel("Available disk space in gigabytes")
  }
}

struct SpaceWidget: View {
  @ObservedObject var monitor: SpaceMonitor
  var body: some View {
    VStack(alignment: .leading, spacing: 5) {
      HStack {
        Label(monitor.due ? "Weekly review" : monitor.low ? "Low disk space" : "This Mac", systemImage: "internaldrive.fill")
          .font(.callout.weight(.medium))
          .foregroundStyle(monitor.low ? FloppyStyle.amber : FloppyStyle.link)
        Spacer()
        Button("Hide widget", systemImage: "xmark.circle.fill") { monitor.hide() }
          .labelStyle(.iconOnly).buttonStyle(.plain).help("Hide widget")
      }
      HStack(spacing: 8) {
        Text(monitor.free.map(bytes) ?? "—").font(.title.weight(.semibold)).monospacedDigit()
          .lineLimit(1).minimumScaleFactor(0.75)
        Text("free").foregroundStyle(.secondary)
        Spacer(minLength: 0)
        Button("Review") { monitor.reviewCleanup() }.help("Open Free Up Space")
      }
      if monitor.due {
        HStack {
          Button("Tomorrow") { monitor.remind(inDays: 1) }
          Button("Next week") { monitor.remind(inDays: 7) }
        }.controlSize(.small).frame(height: 40)
      } else {
        HourTrend(monitor: monitor)
      }
    }.padding(.horizontal, 15).frame(width: 268, height: 134)
      .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
      .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.primary.opacity(0.12)))
  }
}

struct HourTrend: View {
  @ObservedObject var monitor: SpaceMonitor
  var body: some View {
    let samples = monitor.history.hour
    VStack(spacing: 3) {
      if let first = samples.first, let last = samples.last, first.date < last.date {
        let change = last.free - first.free
        SpaceGraph(readings: samples, compact: true).frame(height: 24)
        HStack {
          Text("Last hour")
          Spacer()
          Text(change == 0 ? "No net change" : (change > 0 ? "+" : "−") + bytes(abs(change)))
            .monospacedDigit()
        }
      } else {
        Text(monitor.recording ? "Last hour · gathering readings…" : "Space history is off")
          .frame(maxWidth: .infinity, alignment: .leading)
      }
    }.font(.caption).foregroundStyle(.secondary).frame(height: 42)
  }
}

struct MonitorOptions: View {
  @ObservedObject var monitor: SpaceMonitor
  var body: some View {
    Toggle("Floating free-space widget", systemImage: "macwindow.on.rectangle", isOn: $monitor.widget)
    Toggle("Show a low-space alert", systemImage: "bell.badge", isOn: $monitor.alerts)
    if monitor.alerts {
      Picker("Alert below", selection: $monitor.threshold) {
        ForEach(SpaceMonitor.thresholds, id: \.self) { value in Text("\(value) GB").tag(value) }
      }
    }
    Toggle("Weekly cleanup reminder", systemImage: "calendar", isOn: Binding(
      get: { monitor.weekly }, set: { monitor.remind(inDays: $0 ? 7 : nil) }))
    if let next = monitor.reminderDate {
      HStack {
        Text(monitor.due ? "Review due" : "Next · " + next.formatted(date: .abbreviated, time: .shortened))
        Spacer()
        if monitor.due { Button("Tomorrow") { monitor.remind(inDays: 1) } }
        Button("In a week") { monitor.remind(inDays: 7) }
      }.font(.callout)
    }
    Toggle("Keep 30 days of local space history", systemImage: "chart.xyaxis.line", isOn: $monitor.recording)
    Text("History saves only dates and free bytes. Turning it off clears the graphs. Reminders and alerts appear while Floppy is open. A reminder never runs cleanup.")
      .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
  }
}

// Four consecutive seven-day periods ending today in the local calendar.
// Restoring an item is an event of its own, even if it was moved months ago.
struct CleanupWeek: Identifiable {
  let id: Date
  var moves = 0, restores = 0, deletions = 0
  var movedBytes: Int64 = 0, deletedBytes: Int64 = 0

  static func summarize(_ records: [TrashRecord], releases: [Receipt], deletions: [CacheDeletion],
                        now: Date, calendar: Calendar = .current) -> [Self] {
    let today = calendar.startOfDay(for: now)
    var weeks = (0..<4).map { Self(id: calendar.date(byAdding: .day, value: $0 * 7 - 27, to: today)!) }
    func week(_ date: Date) -> Int? {
      guard date <= now else { return nil }
      return weeks.lastIndex { $0.id <= date }
    }
    for record in records {
      if let i = week(record.time) {
        weeks[i].moves += 1
        weeks[i].movedBytes += record.measuredBytes ?? 0
      }
      if let date = record.restored, let i = week(date) { weeks[i].restores += 1 }
    }
    for record in releases {
      if let date = record.trashedAt, let i = week(date) {
        weeks[i].moves += 1
        weeks[i].movedBytes += record.before.size
      }
    }
    for record in deletions {
      if let i = week(record.date) {
        weeks[i].deletions += 1
        weeks[i].deletedBytes += record.size
      }
    }
    return weeks
  }
}

struct CleanupActivity: View {
  @EnvironmentObject var m: Model
  @Local private var weeks = [CleanupWeek]()
  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("Last four weeks").font(.title2.bold())
      let largest = max(1, weeks.map { $0.movedBytes + $0.deletedBytes }.max() ?? 0)
      ForEach(weeks) { week in
        VStack(alignment: .leading, spacing: 6) {
          HStack {
            Text("From " + week.id.formatted(date: .abbreviated, time: .omitted)).font(.headline)
            Spacer()
            Text(bytes(week.movedBytes) + " to Trash · " + bytes(week.deletedBytes) + " deleted")
              .monospacedDigit().font(.callout)
          }
          ProgressView(value: Double(week.movedBytes + week.deletedBytes), total: Double(largest)).tint(FloppyStyle.jade)
          Text("\(week.moves) moved  ·  \(week.restores) put back  ·  \(week.deletions) permanently deleted")
            .font(.callout).foregroundStyle(FloppyStyle.muted)
        }.padding(.horizontal, 12).padding(.vertical, 6).card(12)
      }
      Text("Recorded actions in Floppy. These sizes don’t measure free space. Items in Trash still use storage. Finder changes aren’t tracked.")
        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }.task(id: m.trashRevision) {
      let db = m.journal, releases = m.receipts, deletions = m.cacheDeletions
      let result = await Task.detached(priority: .utility) {
        let items = (try? db?.load(TrashRecord.self)) ?? []
        return CleanupWeek.summarize(items.filter { $0.restored != nil || $0.canPutBack },
          releases: releases, deletions: deletions, now: Date())
      }.value
      if !Task.isCancelled { weeks = result }
    }
  }
}

struct SpaceHistoryView: View {
  @ObservedObject var monitor: SpaceMonitor
  @Environment(\.dismiss) private var dismiss
  @Local var tab = 0
  @Local private var days = 7
  @Local private var selectedDate: Date?
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Picker("Storage history", selection: $tab) {
        Text("Free space").tag(0)
        Text("Cleanup activity").tag(1)
        Text("Widget & alerts").tag(2)
        Text("Live status").tag(3)
      }.pickerStyle(.segmented).labelsHidden()
      Group {
        if tab == 1 { ScrollView { CleanupActivity() }.scrollBounceBehavior(.basedOnSize).frame(height: 396) }
        else if tab == 2 {
          VStack(alignment: .leading, spacing: 15) { MonitorOptions(monitor: monitor) }
            .padding(16).card()
        } else if tab == 3 { LiveStatus() }
        else { graph }
      }.frame(maxWidth: .infinity, minHeight: 360, alignment: .topLeading)
      HStack {
        if tab == 0 || tab == 2 {
          Button("Clear History…") {
            if confirm("Clear free-space history?", "This removes saved readings. Your activity records stay in place.", "Clear", destructive: true) {
              monitor.clear()
            }
          }.disabled(monitor.history.points.isEmpty)
        }
        Spacer()
        Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
      }
    }.padding(22).frame(width: 555)
  }
  private var graph: some View {
    let cutoff = Date().addingTimeInterval(-Double(days) * 86400)
    let points = days == 0 ? monitor.history.hour : monitor.history.points.filter { $0.date >= cutoff }
    let nearest = selectedDate.flatMap { date in
      points.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
    }
    return VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text((monitor.free.map(bytes) ?? "—") + " free").font(.title.bold()).monospacedDigit()
        Spacer()
        Picker("Period", selection: $days) {
          Text("1 hr").tag(0)
          Text("24 hrs").tag(1)
          Text("7 days").tag(7)
          Text("30 days").tag(30)
        }.pickerStyle(.segmented).labelsHidden().fixedSize().onChange(of: days) { selectedDate = nil }
      }
      Group {
        if points.count >= 2 {
          SpaceGraph(readings: points, selected: nearest).chartXSelection(value: $selectedDate)
        } else {
          Label(monitor.recording ? "Waiting for another reading…" : "Turn on history in Widget & alerts.",
                systemImage: "chart.xyaxis.line").foregroundStyle(.secondary)
        }
      }.frame(maxWidth: .infinity).frame(height: 204).padding(14).card()
      if let first = points.first, let last = nearest ?? points.last {
        let change = last.free - first.free
        Text(last.date.formatted(date: .abbreviated, time: .shortened) + "  ·  " + bytes(last.free)
          + " free  ·  " + (change == 0 ? "No net change" : bytes(abs(change)) + (change > 0 ? " more" : " less")))
          .monospacedDigit().foregroundStyle(FloppyStyle.link)
      }
      Text(days == 0 ? "One reading per minute while Floppy is open." : "Hourly readings while Floppy is open. Point at the graph to inspect a reading.")
        .font(.callout).foregroundStyle(.secondary)
    }
  }
}

extension Model {
  func checkStorage() {
    refreshCapacity()
    space.update(free: free, capacity: capacity)
    runScheduledCaches()
  }
}
