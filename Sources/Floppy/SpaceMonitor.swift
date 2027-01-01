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

/// Fixed calendar days for the week and month. Missing days stay empty.
/// Short periods use elapsed time, including across daylight-saving changes.
struct SpaceWindow {
  static func firstDay(days: Int, now: Date, calendar: Calendar = .current) -> Date {
    calendar.date(byAdding: .day, value: 1 - days, to: calendar.startOfDay(for: now)) ?? now
  }
  struct Point: Identifiable {
    let x: Date
    let last: SpaceSample
    let low: Int64
    let high: Int64
    let segment: Int
    var id: Date { x }
  }
  let days: Int
  let domain: ClosedRange<Date>
  let ticks: [Date]
  let readings: [SpaceSample]
  let points: [Point]
  let daysRecorded: Int
  var daily: Bool { days == 30 }
  var title: String { days == 0 ? "Last hour" : days == 1 ? "Last 24 hours" : "Last \(days) days" }
  var low: Int64? { readings.map(\.free).min() }
  var high: Int64? { readings.map(\.free).max() }
  var change: String {
    guard let start = readings.first, let end = readings.last, start.date != end.date else { return "—" }
    let net = end.free - start.free
    return net == 0 ? "No change" : (net > 0 ? "+" : "−") + bytes(abs(net))
  }
  var coverage: String {
    if days > 1 { return "\(daysRecorded) of \(days) days recorded" }
    return "\(readings.count) " + (readings.count == 1 ? "reading" : "readings")
  }
  var summary: String {
    guard let low, let high else { return title + ". No readings." }
    return title + ". " + coverage + ". Low " + bytes(low) + ". High " + bytes(high) +
      (readings.count > 1 ? ". Net change " + change : "")
  }
  func nearest(_ selection: Date?) -> Int? {
    guard !points.isEmpty else { return nil }
    guard let selection else { return points.count - 1 }
    return points.indices.min { abs(points[$0].x.timeIntervalSince(selection)) < abs(points[$1].x.timeIntervalSince(selection)) }
  }
  init(_ log: SpaceLog, days: Int, now: Date = Date(), calendar: Calendar = .current) {
    self.days = days
    let start: Date
    if days > 1 {
      let today = calendar.startOfDay(for: now)
      start = Self.firstDay(days: days, now: now, calendar: calendar)
      domain = start...calendar.date(byAdding: .day, value: 1, to: today)!
      let labels = days == 7 ? Array(0..<7) : [0, 6, 12, 18, 24, 29]
      ticks = labels.map { calendar.date(byAdding: .day, value: $0, to: start)!.addingTimeInterval(43200) }
    } else {
      let duration: TimeInterval = days == 0 ? 3600 : 86400
      start = now.addingTimeInterval(-duration)
      domain = start...now
      ticks = (0...4).map { start.addingTimeInterval(Double($0) * duration / 4) }
    }
    let filtered = (days == 0 ? log.hour : log.points).filter { $0.date >= start && $0.date <= now }
    readings = filtered
    let groups = Dictionary(grouping: filtered) { calendar.startOfDay(for: $0.date) }
    daysRecorded = groups.count
    if days == 30 {
      points = groups.keys.sorted().compactMap { date in
        guard let group = groups[date], let last = group.last else { return nil }
        let values = group.map(\.free)
        return Point(x: date.addingTimeInterval(43200), last: last,
                     low: values.min() ?? last.free, high: values.max() ?? last.free, segment: 0)
      }
    } else {
      var section = 0
      let unit: Double = days == 0 ? 60 : 3600
      var previous: Double?
      points = filtered.map { row in
        let bucket = floor(row.date.timeIntervalSince1970 / unit)
        if let previous, bucket - previous > 1 { section += 1 }
        previous = bucket
        return Point(x: row.date, last: row, low: row.free, high: row.free, segment: section)
      }
    }
  }
}

struct SpaceGraph: View {
  let window: SpaceWindow
  var compact = false
  var selected: Int?
  var keyboardFocus = false
  @Environment(\.colorSchemeContrast) private var contrast

  private func label(_ tick: Date) -> String {
    if window.days == 7 { return tick.formatted(.dateTime.weekday(.abbreviated)) }
    if window.days == 30 { return tick.formatted(.dateTime.day().month(.abbreviated)) }
    return tick.formatted(date: .omitted, time: .shortened)
  }

  var body: some View {
    let low = Double(window.low ?? 0) / 1e9
    let high = Double(window.high ?? 0) / 1e9
    let pad = max(0.05, (high - low) * 0.2)
    let lower = max(0, low - pad)
    let index = selected ?? window.points.indices.last
    let ink = FloppyStyle.colors.graph
    Chart {
      ForEach(window.points.indices, id: \.self) { i in
        let point = window.points[i]
        let x = PlottableValue.value("Date", point.x)
        let y = PlottableValue.value("Free GB", Double(point.last.free) / 1e9)
        let series = PlottableValue.value("Recorded interval", point.segment)
        if window.daily {
          RuleMark(x: x, yStart: .value("Low", Double(point.low) / 1e9), yEnd: .value("High", Double(point.high) / 1e9))
            .lineStyle(StrokeStyle(lineWidth: 8, lineCap: .round))
            .foregroundStyle(ink.opacity(i == index ? 0.8 : 0.38))
        } else {
          LineMark(x: x, y: y, series: series)
            .lineStyle(.init(lineWidth: compact ? 1.7 : 2.5, lineCap: .round, lineJoin: .round))
            .foregroundStyle(ink)
        }
        if i == index && !compact {
          RuleMark(x: x).foregroundStyle(FloppyStyle.muted.opacity(0.62))
            .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
          if keyboardFocus {
            PointMark(x: x, y: y).symbolSize(236).foregroundStyle(FloppyStyle.ink)
          }
          PointMark(x: x, y: y).symbolSize(keyboardFocus ? 152 : 105).foregroundStyle(FloppyStyle.canvas)
        }
        if window.daily || i == index || i == 0 || window.points[i-1].segment != point.segment {
          PointMark(x: x, y: y).symbolSize(compact ? 12 : i == index ? 52 : 19)
            .foregroundStyle(i == index ? FloppyStyle.link : ink)
        }
      }
    }
    .chartXScale(domain: window.domain, range: .plotDimension(startPadding: compact ? 2 : 6, endPadding: compact ? 2 : 6))
    .chartYScale(domain: lower...(high + pad))
    .chartXAxis {
      if !compact {
        AxisMarks(values: window.ticks) { tick in
          AxisGridLine(stroke: StrokeStyle(lineWidth: 0.6, dash: [3, 4]))
          AxisValueLabel(anchor: tick.index == 0 ? .topLeading : tick.index == window.ticks.count - 1 ? .topTrailing : .top, collisionResolution: .greedy) {
            if let time = tick.as(Date.self) { Text(label(time)).font(.caption.monospacedDigit()) }
          }.foregroundStyle(FloppyStyle.muted)
        }
      }
    }
    .chartYAxis {
      if !compact {
        AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { tick in
          AxisGridLine().foregroundStyle(FloppyStyle.ink.opacity(contrast == .increased ? 0.32 : 0.12))
          AxisValueLabel {
            if let gb = tick.as(Double.self) { Text(gb.formatted(.number.precision(.fractionLength(0...2))) + " GB").font(.caption.monospacedDigit()) }
          }.foregroundStyle(FloppyStyle.muted)
        }
      }
    }
    .accessibilityElement(children: .ignore).accessibilityLabel("Available disk space")
    .accessibilityValue(window.summary)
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
        Button("Review") { monitor.reviewCleanup() }.glassAction(primary: true).help("Open Free Up Space")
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
      .glassPlate(18, tint: FloppyStyle.sidebar)
  }
}

struct HourTrend: View {
  @ObservedObject var monitor: SpaceMonitor
  var body: some View {
    let samples = monitor.history.hour
    VStack(spacing: 3) {
      if let first = samples.first, let last = samples.last, first.date < last.date {
        let change = last.free - first.free
        SpaceGraph(window: SpaceWindow(monitor.history, days: 0), compact: true).frame(height: 24)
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
  private func total(_ count: Int, _ title: String, _ symbol: String, _ color: Color) -> some View {
    VStack(alignment: .leading, spacing: 3) {
      Label(title, systemImage: symbol).font(.callout.weight(.medium)).foregroundStyle(color)
      Text(count.formatted()).font(FloppyStyle.amount(21)).monospacedDigit()
    }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("Last four weeks").font(.title2.bold()).accessibilityAddTraits(.isHeader)
      HStack(spacing: 16) {
        total(weeks.reduce(0) { $0 + $1.moves }, "To Trash", "trash", FloppyStyle.link)
        Divider()
        total(weeks.reduce(0) { $0 + $1.restores }, "Put back", "arrow.uturn.backward", FloppyStyle.slate)
        Divider()
        total(weeks.reduce(0) { $0 + $1.deletions }, "Deleted", "trash.slash", FloppyStyle.amber)
      }.frame(height: 44).padding(.horizontal, 13).padding(.vertical, 10).glassPlate(15)
      let largest = max(1, weeks.map { $0.movedBytes + $0.deletedBytes }.max() ?? 0)
      VStack(spacing: 10) {
        ForEach(weeks.reversed()) { week in
          let end = Calendar.current.date(byAdding: .day, value: 6, to: week.id) ?? week.id
          VStack(alignment: .leading, spacing: 6) {
            HStack {
              Text(week.id.formatted(.dateTime.day().month(.abbreviated)) + " – " + end.formatted(.dateTime.day().month(.abbreviated)))
                .font(.headline)
              Spacer()
              Text(week.moves + week.deletions == 0 ? "No removals" :
                (week.movedBytes == 0 ? "0 bytes" : bytes(week.movedBytes)) + " to Trash · " +
                (week.deletedBytes == 0 ? "0 bytes" : bytes(week.deletedBytes)) + " deleted")
                .monospacedDigit().font(.callout)
            }
            GeometryReader { frame in
              let unit = frame.size.width / CGFloat(largest)
              HStack(spacing: 0) {
                Rectangle().fill(FloppyStyle.jade.gradient).frame(width: unit * CGFloat(week.movedBytes))
                Rectangle().fill(FloppyStyle.amber.gradient).frame(width: unit * CGFloat(week.deletedBytes))
                Spacer(minLength: 0)
              }.background(FloppyStyle.ink.opacity(0.08)).clipShape(Capsule())
            }.frame(height: 8).accessibilityHidden(true)
            Text("\(week.moves) moved  ·  \(week.restores) put back  ·  \(week.deletions) permanently deleted")
              .font(.callout).foregroundStyle(FloppyStyle.muted)
          }.accessibilityElement(children: .combine)
          if week.id != weeks.first?.id { Divider() }
        }
      }.padding(13)
      Text("Recorded by Floppy. Items in Trash still use space. The bars show recorded sizes, which can differ from free space gained.")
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
  @Local var days = 7
  @Local private var selectedDate: Date?
  @FocusState private var graphFocused: Bool
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Picker("Storage history", selection: $tab) {
        Text("Free space").tag(0)
        Text("Cleanup activity").tag(1)
        Text("Widget & alerts").tag(2)
        Text("Live status").tag(3)
      }.utilitySelector()
      Group {
        if tab == 1 { ScrollView { CleanupActivity() }.scrollWhenNeeded().frame(height: 396) }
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
        if tab == 0 {
          Button("Read summary", systemImage: "speaker.wave.2") {
            let current = SpaceWindow(monitor.history, days: days)
            let value = current.nearest(selectedDate).map { " " + description(current.points[$0]) } ?? ""
            AccessibilityNotification.Announcement(current.summary + value).post()
          }.help("Read the time period, high, low, change and selected reading with VoiceOver.")
        }
        Spacer()
        Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
      }
    }.padding(20).frame(width: 555)
      .onChange(of: monitor.history.points.isEmpty) { if monitor.history.points.isEmpty { selectedDate = nil } }
  }
  private func description(_ point: SpaceWindow.Point) -> String {
    let time = point.last.date.formatted(date: .abbreviated, time: .shortened)
    let range = days == 30 ? ". Low " + bytes(point.low) + ", high " + bytes(point.high) : ""
    return time + " · " + bytes(point.last.free) + " free" + range
  }
  private func inspect(_ window: SpaceWindow, _ index: Int) {
    guard window.points.indices.contains(index) else { return }
    let point = window.points[index]
    selectedDate = point.x
    AccessibilityNotification.Announcement("\(index + 1) of \(window.points.count). " + description(point)).post()
  }
  private func statistic(_ title: String, _ icon: String, _ value: String, _ color: Color) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Label(title, systemImage: icon).font(.callout.weight(.medium)).foregroundStyle(color)
      Text(value).font(FloppyStyle.amount(18)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
    }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
  }
  private var graph: some View {
    let window = SpaceWindow(monitor.history, days: days)
    let index = window.nearest(selectedDate)
    return VStack(alignment: .leading, spacing: 10) {
      HStack {
        VStack(alignment: .leading, spacing: 2) {
          Text((monitor.free.map(bytes) ?? "—") + " free").font(FloppyStyle.display(25)).monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.68).accessibilityAddTraits(.isHeader)
          Text(window.coverage).font(.callout).foregroundStyle(FloppyStyle.muted)
        }
        Spacer(minLength: 4)
        Picker("Period", selection: $days) {
          Text("1 hr").tag(0)
          Text("24 hrs").tag(1)
          Text("7 days").tag(7)
          Text("30 days").tag(30)
        }.pickerStyle(.segmented).labelsHidden().fixedSize().onChange(of: days) {
          selectedDate = nil
          AccessibilityNotification.Announcement(SpaceWindow(monitor.history, days: days).summary).post()
        }
      }
      if let index {
        VStack(alignment: .leading, spacing: 12) {
          HStack(spacing: 16) {
            statistic("Net change", "arrow.left.arrow.right", window.change, FloppyStyle.link)
            Divider()
            statistic("Lowest", "arrow.down.right", window.low.map(bytes) ?? "—", FloppyStyle.hasCustomSeries ? FloppyStyle.jade : FloppyStyle.amber)
            Divider()
            statistic("Highest", "arrow.up.right", window.high.map(bytes) ?? "—", FloppyStyle.link)
          }.frame(height: 44)
          SpaceGraph(window: window, selected: index, keyboardFocus: graphFocused)
            .chartXSelection(value: $selectedDate)
            .frame(height: 149).focusable().focused($graphFocused).focusEffectDisabled()
            .onKeyPress(.leftArrow) { inspect(window, index - 1); return .handled }
            .onKeyPress(.rightArrow) { inspect(window, index + 1); return .handled }
            .accessibilityAction(named: "Previous reading") { inspect(window, index - 1) }
            .accessibilityAction(named: "Next reading") { inspect(window, index + 1) }
            .accessibilityHint("Use Previous reading and Next reading to hear individual values.")
          HStack {
            Button("Previous reading", systemImage: "chevron.left") { inspect(window, index - 1) }
              .disabled(index == 0)
            Text(description(window.points[index])).font(.callout.monospacedDigit())
              .foregroundStyle(FloppyStyle.link).multilineTextAlignment(.center)
              .frame(maxWidth: .infinity).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            Button("Next reading", systemImage: "chevron.right") { inspect(window, index + 1) }
              .disabled(index + 1 >= window.points.count)
          }.labelStyle(.iconOnly).frame(height: 34)
        }.padding(15)
        HStack(spacing: 8) {
          Image(systemName: window.daily ? "chart.bar.fill" : "chart.xyaxis.line").foregroundStyle(FloppyStyle.link)
          Text(window.daily ? "Daily low to high. Dots show the last reading. Gaps mean no data."
               : days == 0 ? "One reading per minute while Floppy is open." : "Hourly readings. Gaps mean Floppy recorded no data.")
        }.font(.callout).foregroundStyle(FloppyStyle.muted).fixedSize(horizontal: false, vertical: true)
      } else {
        VStack(spacing: 12) {
          Image(systemName: "chart.xyaxis.line").font(.system(size: 34)).foregroundStyle(FloppyStyle.link)
          Text(monitor.recording ? "No readings for this period" : "Space history is off").font(.title3.bold())
          if !monitor.recording { Button("Widget & alerts") { tab = 2 }.glassAction() }
          else { Text("Keep Floppy open to collect free-space readings.").foregroundStyle(FloppyStyle.muted) }
        }.frame(maxWidth: .infinity).frame(height: 262)
      }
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
