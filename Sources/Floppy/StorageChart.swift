import Core
import SwiftUI

extension DiskGroup {
  var tint: Color {
    switch self {
    case .developer: Color(light: 0x048161, dark: 0x58D9A3)
    case .system: Color(light: 0x366ACB, dark: 0x77A3FF)
    case .support: Color(light: 0x8A56CE, dark: 0xC29AF9)
    case .home: Color(light: 0x007F9E, dark: 0x68D2EB)
    case .apps: Color(light: 0xC34A6E, dark: 0xFC96B2)
    case .media: Color(light: 0x779603, dark: 0xC7DE72)
    case .caches: Color(light: 0xBA6C10, dark: 0xF9BE6E)
    case .containers: Color(light: 0xA14494, dark: 0xEA92DC)
    case .trash: Color(light: 0xB95132, dark: 0xFF916E)
    case .remainder: Color(light: 0x737C87, dark: 0x929EAC)
    }
  }

  var icon: String {
    switch self {
    case .developer: "chevron.left.forwardslash.chevron.right"
    case .system: "gearshape.fill"
    case .support: "externaldrive.fill"
    case .home: "house.fill"
    case .apps: "square.grid.2x2.fill"
    case .media: "photo.on.rectangle.angled"
    case .caches: "clock.arrow.circlepath"
    case .containers: "shippingbox.fill"
    case .trash: "trash.fill"
    case .remainder: "tray.full.fill"
    }
  }

  var caption: String {
    switch self {
    case .developer: "Development tools, local packages, build caches and project folders."
    case .system: "APFS system volumes, shared Library files and local system resources."
    case .support:
      "Application Support, preferences, hidden home items and other local Library data."
    case .home:
      "Desktop, Documents, Downloads and other visible home files, plus the Shared folder."
    case .apps:
      "Local files in your personal and shared Applications folders, including utilities and supporting files."
    case .media:
      "Local files in Music, Movies and Pictures, including readable photo libraries. Cloud-only originals use no local file blocks."
    case .caches: "Caches, temporary files and logs. Apps may still be using these files."
    case .containers:
      "Private and shared app storage in your Library. Expand a folder to see the largest readable app containers."
    case .trash:
      "Files still stored in your Bin on this disk. Their space stays in use until they’re removed."
    case .remainder:
      "Space reported as used that Floppy could not attribute to individual locations."
    }
  }
}

extension DiskSlice {
  func label(_ busy: Bool) -> String {
    id == .remainder && busy ? "Remaining" : id.rawValue
  }
  fileprivate func percentage(of total: Int64) -> String {
    let value = share(of: total)
    return value > 0 && value < 0.001
      ? "<0.1%" : value.formatted(.percent.precision(.fractionLength(1)))
  }
  fileprivate func share(of total: Int64) -> Double { Double(size) / Double(max(1, total)) }
}

private struct RingArc: Shape {
  var start: Double
  var end: Double
  var animatableData: AnimatablePair<Double, Double> {
    get { .init(start, end) }
    set {
      start = newValue.first
      end = newValue.second
    }
  }
  func path(in rect: CGRect) -> Path {
    let center = CGPoint(x: rect.midX, y: rect.midY)
    let radius = min(rect.width, rect.height) / 2
    let gap = end - start >= 0.99999 ? 0 : min(0.003, (end - start) * 0.12)
    let a = Angle.degrees(360 * (start + gap) - 90)
    let b = Angle.degrees(360 * (end - gap) - 90)
    var path = Path()
    path.addArc(center: center, radius: radius, startAngle: a, endAngle: b, clockwise: false)
    path.addArc(center: center, radius: radius * 0.74, startAngle: b, endAngle: a, clockwise: true)
    path.closeSubpath()
    return path
  }
}

struct StorageChart: View {
  @EnvironmentObject private var m: Model
  @ReducedMotion private var reduce: Bool
  @Local private var hover: DiskGroup?
  @Local private var selected: DiskGroup?
  let height: CGFloat
  var bars = false
  private var used: Int64 { max(0, m.capacity - m.free) }
  private var busy: Bool { m.diskUsage.current != nil }
  private var slices: [DiskSlice] { m.diskUsage.slices(used: used) }

  var body: some View {
    let data = slices
    let total = data.reduce(0) { $0 + $1.size }
    GeometryReader { frame in
      let narrow = frame.size.width < 605
      let side = min(height - 18, frame.size.width * (narrow ? 0.37 : 0.265))
      if m.capacity <= 0 || used == 0 {
        Label(
          m.capacity <= 0 ? "Storage unavailable" : "No space in use", systemImage: "internaldrive"
        )
        .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
      } else if m.diskUsage.finished == nil && m.diskUsage.current == nil
        && !m.diskUsage.interrupted
      {
        VStack(spacing: 12) {
          Label("See what’s using space on your Mac", systemImage: "chart.pie.fill").font(.headline)
          Button("Measure Storage") { m.measureStorage() }.glassAction(primary: true)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
      } else if bars {
        barChart(data, total: total, narrow: narrow)
      } else {
        HStack(spacing: narrow ? 8 : 16) {
          ring(data, total: total, side: side)
            .frame(width: side, height: side).padding(.leading, narrow ? 4 : 8)
          if narrow {
            VStack(spacing: 0) {
              ForEach(data) { slice in
                key(slice, total: total, small: true).frame(
                  height: (height - 6) / CGFloat(max(8, data.count)))
              }
            }
          } else {
            let rows = (data.count + 1) / 2
            HStack(spacing: 12) {
              column(Array(data.prefix(rows)), total: total, rows: rows)
              column(Array(data.dropFirst(rows)), total: total, rows: rows)
            }
          }
        }.padding(.horizontal, narrow ? 6 : 14).frame(width: frame.size.width, height: height)
      }
    }.frame(height: height).card()
      .sheet(item: $selected) { id in
        if id == .remainder {
          StorageCoverage().environmentObject(m)
        } else {
          StorageExplorer(group: id).environmentObject(m)
        }
      }
  }

  private func barChart(_ data: [DiskSlice], total: Int64, narrow: Bool) -> some View {
    let rows = max(1, (data.count + 1) / 2)
    let largest = max(1, data.map(\.size).max() ?? 1)
    let columns = Array(repeating: GridItem(.flexible(), spacing: narrow ? 12 : 22), count: 2)
    return LazyVGrid(columns: columns, spacing: 0) {
      ForEach(data) { slice in
        Button { selected = slice.id } label: {
          VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
              Text(slice.label(busy)).fontWeight(.medium)
              Spacer(minLength: 1)
              if !narrow {
                Text(slice.percentage(of: total)).foregroundStyle(FloppyStyle.muted)
              }
              Text(bytes(slice.size)).fontWeight(.semibold).monospacedDigit()
            }.lineLimit(1).minimumScaleFactor(0.78).font(narrow ? .callout : .body)
            UsageBar(fraction: Double(slice.size) / Double(largest), color: slice.id.tint)
          }
          .padding(.horizontal, 6).frame(height: (height - 12) / CGFloat(max(4, rows)))
          .contentShape(Rectangle())
        }.buttonStyle(RowButton(radius: 8))
          .help(slice.id.caption + " " + slice.percentage(of: total))
      }
    }.padding(.horizontal, narrow ? 8 : 14).frame(maxHeight: .infinity)
  }

  private func column(_ items: [DiskSlice], total: Int64, rows: Int) -> some View {
    VStack(spacing: 0) {
      ForEach(items) { slice in
        key(slice, total: total, small: false).frame(height: (height - 12) / CGFloat(max(4, rows)))
      }
    }.frame(maxWidth: .infinity)
  }

  private func ring(_ data: [DiskSlice], total: Int64, side: CGFloat) -> some View {
    let active = data.first { $0.id == hover }
    return ZStack {
      ForEach(data) { slice in
        let offset = data.prefix { $0.id != slice.id }.reduce(0.0) { $0 + $1.share(of: total) }
        let shape = RingArc(start: offset, end: offset + slice.share(of: total))
        let focus = slice.id == hover
        shape.fill(
          LinearGradient(
            colors: [slice.id.tint, slice.id.tint.opacity(0.82)],
            startPoint: .topLeading, endPoint: .bottomTrailing)
        )
        .contentShape(shape)
        .opacity(hover == nil || focus ? 1 : 0.48)
        .scaleEffect(focus && !reduce ? 1.055 : 1)
        .onHover { highlight($0, slice.id) }
        .onTapGesture { selected = slice.id }
        .accessibilityHidden(true)
      }
      VStack(spacing: 2) {
        if let active {
          Text(active.label(busy)).font(.callout.weight(.medium)).foregroundStyle(active.id.tint)
        } else if side >= 175 {
          Image(systemName: "internaldrive.fill").font(.system(size: side * 0.104)).foregroundStyle(
            FloppyStyle.muted)
        }
        Text(bytes(active?.size ?? used)).font(.system(size: side * 0.126, weight: .semibold))
          .tracking(-0.6).contentTransition(reduce ? .opacity : .numericText())
        Text(
          active.map { $0.percentage(of: total) }
            ?? (total > used ? "Used · estimates" : "Used space")
        )
        .font(.callout).foregroundStyle(FloppyStyle.muted)
        if active == nil {
          Button { m.route = .page(.spaceMap) } label: {
            HStack(spacing: 3) {
              Text("Space Map")
              Image(systemName: "arrow.up.right").font(.caption2.bold())
            }.font(.callout.bold()).foregroundStyle(FloppyStyle.link)
          }.buttonStyle(.plain).help("Explore storage by size")
        }
      }.lineLimit(1).minimumScaleFactor(0.68).frame(width: side * 0.59)
    }.padding(5).animation(reduce ? nil : FloppyStyle.response, value: hover)
      .animation(reduce ? nil : .easeOut(duration: 0.28), value: data.map(\.size))
      .onChange(of: data.map(\.id)) { hover = nil }
  }

  private func key(_ slice: DiskSlice, total: Int64, small: Bool) -> some View {
    let focus = slice.id == hover
    let color = slice.id.tint
    return Button {
      selected = slice.id
    } label: {
      VStack(spacing: 6) {
        HStack(spacing: 6) {
          if small {
            Circle().fill(color).frame(width: 8, height: 8)
          } else {
            Image(systemName: slice.id.icon).font(.system(size: 12, weight: .semibold))
              .foregroundStyle(color).frame(width: 16).accessibilityHidden(true)
          }
          Text(slice.label(busy)).fontWeight(.medium)
          Spacer(minLength: 1)
          Text(bytes(slice.size)).monospacedDigit().foregroundStyle(FloppyStyle.ink).fontWeight(
            .semibold
          )
          .contentTransition(reduce ? .opacity : .numericText())
        }.font(small ? .callout : .body).lineLimit(1).minimumScaleFactor(0.8)
        if !small {
          UsageBar(fraction: slice.share(of: total), color: color).padding(.leading, 22)
        }
      }.padding(.horizontal, 8).frame(maxHeight: .infinity)
        .background(focus ? color.opacity(0.11) : .clear, in: RoundedRectangle(cornerRadius: 9))
        .contentShape(Rectangle())
    }.buttonStyle(.plain)
      .onHover { highlight($0, slice.id) }
      .accessibilityValue(slice.percentage(of: total))
      .help("Explore " + slice.label(busy))
  }

  private func highlight(_ inside: Bool, _ id: DiskGroup) {
    if inside { hover = id } else if hover == id { hover = nil }
  }
}

struct UsageBar: View {
  @ReducedMotion private var reduce: Bool
  let fraction: Double
  let color: Color
  var body: some View {
    GeometryReader { size in
      Capsule().fill(FloppyStyle.ink.opacity(0.09))
        .overlay(alignment: .leading) {
          Capsule().fill(color).frame(width: max(0, min(1, fraction)) * size.size.width)
            .animation(reduce ? nil : FloppyStyle.response, value: fraction)
        }
    }.frame(height: 4)
  }
}

private struct StorageExplorer: View {
  @EnvironmentObject var m: Model
  @Environment(\.dismiss) private var dismiss
  @Local var group: DiskGroup
  @Local private var expanded = Set<String>()

  var body: some View {
    let used = max(0, m.capacity - m.free)
    let all = m.diskUsage.slices(used: used)
    let total = all.reduce(0) { $0 + $1.size }
    let item = all.first { $0.id == group }
    let busy = m.diskUsage.current != nil
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Tile(icon: group.icon, color: group.tint, size: 42)
        VStack(alignment: .leading, spacing: 3) {
          Menu {
            ForEach(all.filter { $0.id != .remainder }) { entry in
              Button(entry.label(busy)) {
                group = entry.id
                expanded = []
              }
            }
          } label: {
            HStack {
              Text(item?.label(busy) ?? group.rawValue).font(.title2.bold())
              Image(systemName: "chevron.down")
            }
          }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
          if let item {
            Text(
              bytes(item.size) + " · "
                + item.percentage(of: total)
                + (total > used ? " of estimates" : " of used space")
            )
            .foregroundStyle(.secondary).monospacedDigit()
          }
        }
        Spacer()
        Button("Space Map", systemImage: Page.spaceMap.icon) {
          m.initialMapGroup = group
          dismiss()
          m.route = .page(.spaceMap)
        }.glassAction().help("Explore this category in Space Map")
        Button("Done") { dismiss() }.keyboardShortcut(.defaultAction).glassAction(primary: true)
      }
      Text(
        group == .remainder && busy
          ? "Floppy is still measuring this space. Categories update as the scan progresses."
          : group.caption
      )
      .fixedSize(horizontal: false, vertical: true)
      if let item, !item.entries.isEmpty {
        ScrollView {
          LazyVStack(spacing: 0) {
            ForEach(item.entries) { entry in
              row(entry, of: item.size, child: false)
              if expanded.contains(entry.id) {
                ForEach(entry.children) { part in row(part, of: entry.size, child: true) }
              }
            }
          }.padding(6)
        }.scrollBounceBehavior(.basedOnSize).card(14).id(group)
      } else {
        VStack(spacing: 12) {
          if busy {
            ScanIndicator()
          } else {
            Image(systemName: "internaldrive").font(.largeTitle).foregroundStyle(FloppyStyle.muted)
          }
          Button("Open Storage Settings", systemImage: "arrow.up.right") {
            NSWorkspace.shared.open(
              URL(string: "x-apple.systempreferences:com.apple.settings.Storage")!)
          }.glassAction()
        }.frame(maxWidth: .infinity, maxHeight: .infinity).card()
      }
      if total > used {
        Text(
          "Estimates exceed disk usage. APFS clones can share blocks. Percentages use the sum of the estimates."
        ).foregroundStyle(FloppyStyle.amber).font(.callout)
      } else {
        Text(
          "Sizes estimate space on disk. Expand a folder to see up to 25 of its largest items. Shared blocks can affect totals."
        )
        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      }
    }.padding(24).frame(width: 580, height: 490).sheetStyle()
  }

  private func row(_ entry: DiskEntry, of total: Int64, child: Bool) -> some View {
    let open = expanded.contains(entry.id)
    return HStack(spacing: 10) {
      Button {
        if open { expanded.remove(entry.id) } else { expanded.insert(entry.id) }
      } label: {
        HStack(spacing: 8) {
          if !child {
            Image(systemName: open ? "chevron.down" : "chevron.right").font(.caption.bold()).frame(
              width: 12
            )
            .opacity(entry.children.isEmpty ? 0 : 1)
          }
          VStack(alignment: .leading, spacing: 5) {
            HStack {
              Text(entry.name).fontWeight(child ? .regular : .medium).lineLimit(1).truncationMode(
                .middle)
              Spacer()
              Text(bytes(entry.size)).monospacedDigit().fixedSize()
            }
            UsageBar(
              fraction: Double(entry.size) / Double(max(1, total)),
              color: group.tint.opacity(child ? 0.65 : 1))
          }
        }.padding(8).foregroundStyle(FloppyStyle.ink).contentShape(Rectangle())
      }.buttonStyle(.plain).disabled(entry.children.isEmpty)
        .help(entry.url?.path ?? entry.name)
      if let url = entry.url {
        Button {
          NSWorkspace.shared.activateFileViewerSelecting([url])
        } label: {
          Image(systemName: "magnifyingglass").frame(width: 25, height: 25)
        }.buttonStyle(RowButton()).accessibilityLabel("Show " + entry.name + " in Finder")
          .help("Show in Finder")
      }
    }.padding(.leading, child ? 38 : 0).padding(.trailing, 6)
      .background(child ? group.tint.opacity(0.055) : .clear)
  }
}

struct StorageCoverage: View {
  @EnvironmentObject private var m: Model
  @Environment(\.dismiss) private var dismiss
  @Local private var selection = 0
  private var report: DiskUsage { m.diskUsage }
  private var used: Int64 { max(0, m.capacity - m.free) }
  private var gap: Int64 { max(0, used - report.measured) }
  private var pending: Bool { report.current != nil || report.interrupted }
  private var denied: Int { report.blocked.values.reduce(0, +) }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Tile(icon: "chart.pie.fill", color: FloppyStyle.jade, size: 42)
        VStack(alignment: .leading, spacing: 2) {
          Text("Scan coverage").font(.title2.bold())
          Text(
            report.current.map { "Measuring " + $0 + "…" }
              ?? (report.interrupted ? "Scan stopped" : fm.displayName(atPath: "/"))
          )
          .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
        }
        Spacer()
        Button("Done") { dismiss() }.keyboardShortcut(.defaultAction).glassAction(primary: true)
      }
      VStack(alignment: .leading, spacing: 10) {
        HStack {
          Text(bytes(report.measured) + " identified").font(.headline)
          Spacer()
          Text(
            report.measured > used
              ? bytes(report.measured - used) + " above disk total"
              : bytes(gap) + (pending ? " remaining" : " unmeasured")
          )
          .foregroundStyle(FloppyStyle.muted)
        }.monospacedDigit()
        UsageBar(fraction: Double(report.measured) / Double(max(1, used)), color: FloppyStyle.jade)
        Text(
          report.measured > used
            ? "Shared APFS blocks and files changing during a scan can cause estimates to exceed physical usage."
            : "Floppy subtracts measured locations from the " + bytes(used)
              + " in use. A gap can include protected files and filesystem metadata."
        )
        .font(.callout).foregroundStyle(FloppyStyle.muted).fixedSize(
          horizontal: false, vertical: true)
      }.padding(14).card()
      Picker("Coverage details", selection: $selection) {
        Text("Locations").tag(0)
        Text("Access limits").tag(1)
        Text("APFS volumes").tag(2)
      }.pickerStyle(.segmented).labelsHidden()
      ScrollView {
        VStack(alignment: .leading, spacing: 10) {
          if selection == 0 {
            let amount = report.additional.values.reduce(0, +)
            Text("Additional locations").font(.headline)
            Text(
              amount > 0
                ? bytes(amount)
                  + " already included in the chart. Open a category in Disk Usage to see the largest folders."
                : "No additional locations measured yet."
            )
            .foregroundStyle(FloppyStyle.muted).fixedSize(horizontal: false, vertical: true)
            ForEach(
              report.additional.keys.sorted {
                (report.additional[$0] ?? 0) > (report.additional[$1] ?? 0)
              },
              id: \.self
            ) { key in
              value(key, bytes(report.additional[key] ?? 0))
            }
          } else if selection == 1 {
            Text("Access denied").font(.headline)
            Text(
              denied == 0
                ? "No access denials recorded."
                : "macOS blocked \(denied.formatted()) items. Counts show access errors. Their sizes are unknown."
            )
            .foregroundStyle(FloppyStyle.muted).fixedSize(horizontal: false, vertical: true)
            ForEach(
              report.blocked.keys.sorted {
                let x = report.blocked[$0] ?? 0
                let y = report.blocked[$1] ?? 0
                return x == y ? $0 < $1 : x > y
              }, id: \.self
            ) { key in
              value(key, (report.blocked[key] ?? 0).formatted() + " blocked")
            }
            if !report.skipped.isEmpty || report.errors > 0 {
              Text("Outside this scan").font(.headline).padding(.top, 6)
              ForEach(report.skipped.keys.sorted(), id: \.self) { key in
                value(key, (report.skipped[key] ?? 0).formatted())
              }
              if report.errors > 0 { value("Read errors", report.errors.formatted()) }
            }
          } else {
            Text("Space reported by APFS").font(.headline)
            if let amount = report.accounting.dataBytes {
              Text(
                "The data volume contains your files, applications and other local data. These totals overlap the categories in Disk Usage."
              )
              .foregroundStyle(FloppyStyle.muted).fixedSize(horizontal: false, vertical: true)
              value("Data volume", bytes(amount))
              if let count = report.accounting.snapshots {
                value("Data volume snapshots", count.formatted())
              }
              ForEach(report.accounting.volumes.sorted { $0.size > $1.size }) { entry in
                value(entry.name, bytes(entry.size))
              }
            } else {
              Text("APFS volume information is unavailable for this disk.")
            }
          }
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
      }.scrollBounceBehavior(.basedOnSize).card(14).id(selection)
      HStack {
        if denied > 0 {
          Button("Full Disk Access…", systemImage: "lock.shield") {
            NSWorkspace.shared.open(
              URL(
                string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!
            )
          }.glassAction().help(
            "Optional. Allow Floppy to measure more protected data, then reopen Floppy. Some system locations stay restricted."
          )
        }
        Spacer()
        if selection != 1 && denied > 0 {
          Button("Review access limits") { selection = 1 }.buttonStyle(.plain).foregroundStyle(
            FloppyStyle.link)
        }
        Button("Rescan", systemImage: "arrow.clockwise") {
          m.measureStorage()
          dismiss()
        }.glassAction().disabled(report.current != nil)
      }
      if denied > 0 {
        Text(
          "Full Disk Access is optional and grants broad file access. Reopen Floppy after a change. System restrictions can still apply."
        )
        .font(.callout).foregroundStyle(FloppyStyle.muted).fixedSize(
          horizontal: false, vertical: true)
      }
    }.padding(22).frame(width: 570, height: 510).sheetStyle()
  }
  private func value(_ title: String, _ detail: String) -> some View {
    HStack {
      Text(title).lineLimit(1).truncationMode(.middle).help(title)
      Spacer()
      Text(detail).monospacedDigit().fontWeight(.medium)
    }.padding(.vertical, 2)
  }
}
