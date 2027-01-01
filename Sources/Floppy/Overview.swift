import Core
import SwiftUI

private struct FileAction: View {
  let art: ActionArtwork.Kind
  let title: String
  let detail: String
  let shortcut: String
  let compact: Bool
  let go: () -> Void
  @Local private var hovered = false

  var body: some View {
    Button(action: go) {
      HStack(spacing: compact ? 5 : 12) {
        ActionArtwork(kind: art, raised: hovered)
          .scaleEffect(compact ? 0.76 : 1).frame(width: compact ? 39 : 50)
        VStack(alignment: .leading, spacing: 4) {
          Text(title).font(.system(size: compact ? 13 : 15, weight: .semibold))
            .foregroundStyle(FloppyStyle.ink).lineLimit(1).minimumScaleFactor(0.86)
          Text(shortcut).font(.system(size: 11, weight: .medium, design: .rounded))
            .foregroundStyle(FloppyStyle.muted)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(FloppyStyle.surface, in: RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(FloppyStyle.hairline))
            .accessibilityHidden(true)
        }
        Spacer(minLength: 0)
        if !compact {
          Image(systemName: "chevron.right").font(.callout.weight(.medium))
            .foregroundStyle(hovered ? art.tint : FloppyStyle.muted)
        }
      }.padding(.horizontal, compact ? 8 : 14).padding(.vertical, compact ? 5 : 12)
        .frame(maxWidth: .infinity)
    }
    .buttonStyle(RowButton(radius: 14))
    .background(.linearGradient(colors: [art.tint.opacity(hovered ? 0.17 : 0.085), .clear], startPoint: .leading, endPoint: .trailing),
                in: RoundedRectangle(cornerRadius: 14))
    .glassPlate(14, interactive: true)
    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(art.tint.opacity(hovered ? 0.45 : 0)))
    .onHover { hovered = $0 }
    .help(detail + " (" + shortcut + ")").accessibilityHint(detail)
  }
}

private func overviewHeading(_ title: String) -> some View {
  Text(title).font(.system(size: 17, weight: .semibold))
    .foregroundStyle(FloppyStyle.ink).accessibilityAddTraits(.isHeader)
}

struct Overview: View {
  @EnvironmentObject var m: Model
  @ObservedObject private var cloud = CloudHub.shared
  @Local private var section = 0
  @AppStorage("showStorageBars") private var bars = false
  @Local private var showingCoverage = false
  private var attention: Int { m.pending.count + m.interrupted.count }

  var body: some View {
    GeometryReader { frame in
      let compact = frame.size.width < 710
      let short = frame.size.height < 638
      let hasScanStatus = m.savedDiskDate != nil || m.savedFileDate != nil || m.restoringSnapshots || m.snapshotProblem != nil
      let tight = short && hasScanStatus
      let inset: CGFloat = tight ? 7 : short ? 11 : compact ? 14 : 20
      let spacing: CGFloat = tight ? 7 : short ? 10 : 14
      let showSystem = !compact && frame.size.height >= (m.selectionRoot == nil ? 695 : 790)
      ScrollView {
        VStack(alignment: .leading, spacing: spacing) {
          if let message = m.snapshotProblem {
            Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(FloppyStyle.amber)
          } else if m.restoringSnapshots {
            Label("Opening saved scans…", systemImage: "clock.arrow.circlepath").foregroundStyle(FloppyStyle.muted)
          } else if let date = m.savedDiskDate ?? m.savedFileDate {
            HStack {
              Label((m.savedDiskDate != nil ? "Saved disk usage · " : "Saved files · ") + date.formatted(),
                    systemImage: "clock.arrow.circlepath").foregroundStyle(FloppyStyle.muted)
              Spacer()
              Button("Refresh scans", systemImage: "arrow.clockwise") { m.refreshPage() }
                .buttonStyle(.plain).foregroundStyle(FloppyStyle.link).disabled(m.busy != nil || m.diskTask != nil || m.folderLoading)
            }.font(.callout)
          }
          if cloud.pending > 0 || cloud.needsAttention {
            Button {
              m.route = .page(.cloudDrive)
            } label: {
              HStack {
                Label("Cloud Drive · " + cloud.shortStatus, systemImage: "icloud.and.arrow.up").font(.headline)
                Spacer()
                Text("Review saves").foregroundStyle(FloppyStyle.link)
                Image(systemName: "chevron.forward").font(.caption)
              }.padding(12).contentShape(Rectangle())
            }.buttonStyle(RowButton()).card()
          }
          if attention > 0 {
            Button {
              m.route = .page(.activity)
            } label: {
              HStack {
                Label(
                  "\(attention) unfinished \(attention == 1 ? "task" : "tasks")",
                  systemImage: "exclamationmark.circle.fill"
                ).font(.headline)
                  .foregroundStyle(FloppyStyle.amber)
                Spacer()
                Label("Review", systemImage: "chevron.forward").foregroundStyle(FloppyStyle.link)
              }.padding(14)
            }.buttonStyle(RowButton()).card()
          }
          HStack {
            Text(fm.displayName(atPath: "/")).font(FloppyStyle.display(short ? 25 : 30)).foregroundStyle(FloppyStyle.ink)
              .tracking(-0.45).lineLimit(1).truncationMode(.middle).accessibilityAddTraits(.isHeader)
            Spacer()
            RoomEntryPoint()
          }
          StorageBanner(compact: compact || short)
          // Leave room for the snapshot row and footer before sizing the graph.
          let reserved: CGFloat = short ? 335 : 416
          let status: CGFloat = hasScanStatus ? (short ? 14 : 36) : 0
          let footer: CGFloat = showSystem ? 15 : 0
          let height = min(300, max(183, frame.size.height - reserved - status - footer))
          VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
              Picker("Overview section", selection: $section) {
                Text("Disk usage").tag(0)
                Text("Scan details").tag(1)
                Text("Suggestions").tag(2)
              }.utilitySelector().fixedSize()
              Spacer(minLength: 0)
              Button("Free space history", systemImage: "chart.xyaxis.line") {
                m.showingSpaceHistory = true
              }.labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(FloppyStyle.link)
                .help("Free space history, widget and alerts")
              if section == 0 {
                storageStatus(compact: compact)
                Button("Space Map", systemImage: "circle.hexagongrid") { m.route = .page(.spaceMap) }
                  .labelStyle(CompactLabel(iconOnly: compact)).buttonStyle(.plain).foregroundStyle(FloppyStyle.link).help("Space Map")
              }
            }.frame(height: 28)
            switch section {
            case 1: StorageDetails()
            case 2: Recommendations()
            default: StorageChart(height: height, bars: bars)
            }
          }
          quickActions(
            compact: frame.size.width < 810 || short, showHeading: frame.size.height >= 800)
          if showSystem { SystemInfo(compact: false) }
          if !m.receipts.isEmpty { activity }
          if !m.drives.isEmpty { locations }
          if !m.pins.isEmpty { OfflineList() }
        }
        .frame(maxWidth: 1020)
        .padding(.horizontal, compact ? 16 : 22)
        .padding(.vertical, inset)
        .frame(maxWidth: .infinity)
      }
      .sheet(isPresented: $showingCoverage) { StorageCoverage().environmentObject(m) }
      .sheet(isPresented: $m.showingSpaceHistory) { SpaceHistoryView(monitor: m.space).sheetStyle() }
      .scrollWhenNeeded()
    }
  }

  @ViewBuilder private func storageStatus(compact: Bool) -> some View {
    if let path = m.diskUsage.current {
      ScanIndicator(fraction: m.diskUsage.fraction)
      Text(m.diskUsage.fraction.map { "\(Int($0 * 100))%" + (compact ? "" : " · " + path) } ?? "Measuring…")
        .accessibilityLabel("Measuring " + path + ", " + m.diskUsage.progressText)
        .help(
          "Measuring " + path + ". If macOS asks for access, respond to the prompt to continue."
        )
        .font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
      Button {
        m.stopStorage()
      } label: {
        Image(systemName: "stop.circle")
      }
      .buttonStyle(.plain).help("Stop measuring Mac storage").accessibilityLabel(
        "Stop measuring Mac storage")
    } else if m.checkingApps {
      ScanIndicator()
      Text(m.apps.isEmpty ? "Checking apps…" : "\(m.appsChecked) of \(m.apps.count) apps").font(.callout).foregroundStyle(.secondary)
    } else if m.diskUsage.finished != nil || m.diskUsage.interrupted {
      HStack(spacing: 6) {
        if m.diskUsage.interrupted {
          Text("Partial results")
        } else if let time = m.diskUsage.finished {
          Button {
            showingCoverage = true
          } label: {
            Label("Scan coverage", systemImage: "chart.pie")
              .labelStyle(CompactLabel(iconOnly: compact))
              .foregroundStyle(FloppyStyle.link).padding(.horizontal, 4).frame(height: 24)
          }.buttonStyle(RowButton()).help("Check measured space, access limits and APFS volumes")
          if !compact {
            Text(time.formatted(date: .omitted, time: .shortened)).help("Last updated")
          }
        }
        Button {
          m.measureStorage()
          m.loadApplications()
        } label: {
          Image(systemName: "arrow.clockwise").frame(width: 22, height: 22)
        }.buttonStyle(RowButton()).accessibilityLabel("Refresh disk usage").help(
          "Refresh disk usage")
      }.font(.callout).foregroundStyle(FloppyStyle.muted)
    }
  }

  private func quickActions(compact: Bool, showHeading: Bool) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      if showHeading { overviewHeading("Quick actions") }
      HStack(spacing: compact ? 8 : 14) {
        FileAction(
          art: .copy, title: "Copy files",
          detail: "Drop files here or choose them from your Mac.", shortcut: "⌘U", compact: compact
        ) {
          m.prepare(choose("Review Copy", files: true, multiple: true))
        }
        FileAction(
          art: .drive, title: "Connect a drive",
          detail: "Add a folder, disk, cloud drive or vault.", shortcut: "⌘K", compact: compact
        ) {
          m.plan = []
          m.panel = .connect
        }
        FileAction(
          art: .restore, title: "Restore files",
          detail: "Find a copy and choose where to save it.", shortcut: "⇧⌘R", compact: compact
        ) {
          m.panel = .restore
        }
      }.disabled(m.busy != nil)
    }
  }

  private var activity: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        overviewHeading("Recent activity")
        Spacer()
        Button("View All") { m.route = .page(.activity) }
          .buttonStyle(.plain).foregroundStyle(FloppyStyle.link)
      }
      VStack(spacing: 1) {
        ForEach(m.receipts.prefix(4)) { r in
          Button {
            m.route = .page(.activity)
          } label: {
            ReceiptLine(r: r).padding(.horizontal, 14).padding(.vertical, 6)
          }.buttonStyle(RowButton())
        }
      }.padding(4).card()
    }
  }

  private var locations: some View {
    VStack(alignment: .leading, spacing: 10) {
      overviewHeading("Locations")
      VStack(spacing: 1) {
        ForEach(m.drives) { d in
          Button {
            m.route = .drive(d.id)
          } label: {
            HStack(spacing: 14) {
              Tile(
                icon: d.symbol,
                color: FloppyStyle.jade)
              VStack(alignment: .leading) {
                Text(d.title).font(.headline).lineLimit(1).truncationMode(.middle)
                Text(d.displayType).foregroundStyle(.secondary)
              }
              Spacer()
              if d.connected {
                let free = d.url.free
                Text(free < 0 ? "Connected" : bytes(free) + " free")
              } else {
                Text("Reconnect").foregroundStyle(.secondary)
              }
              Image(systemName: "chevron.right").foregroundStyle(.tertiary)
            }.padding(12)
          }.buttonStyle(RowButton())
        }
      }.padding(4).card()
    }
  }
}

struct ReceiptLine: View {
  let r: Receipt
  var query = ""
  var body: some View {
    HStack(spacing: 11) {
      Tile(
        icon: r.restored != nil || r.kind == "Restore"
          ? "clock.arrow.circlepath"
          : r.trash != nil ? "trash" : "checkmark.circle",
        color: r.trash != nil && r.restored == nil ? FloppyStyle.amber : FloppyStyle.jade, size: 34)
      VStack(alignment: .leading, spacing: 3) {
        MatchHighlight(r.trash == nil ? r.target.name : r.source.name, query: query).font(.headline)
          .lineLimit(1).truncationMode(
            .middle)
        Text(
          r.kind + " · "
            + (r.outputUndone != nil ? "Undone" : r.restored != nil
              ? "Restored"
              : r.trash != nil
                ? "Sent to Trash" : r.location?.sync == true ? "Saved locally" : "Verified")
            + " · " + bytes(r.after.size)
        ).foregroundStyle(.secondary)
      }
      Spacer()
      RelativeTime(date: r.time).foregroundStyle(.secondary).font(.callout)
    }.padding(.vertical, 4)
  }
}

private struct StorageDetails: View {
  @EnvironmentObject var m: Model
  @ObservedObject private var hub = CloudHub.shared

  var body: some View {
    VStack(spacing: 0) {
      folder
      Divider().padding(.leading, 58)
      applications
      Divider().padding(.leading, 58)
      cloud
    }.padding(4).card()
  }

  private var folder: some View {
    let count = m.scan.files.count
    let total = m.ideas.categories.values.reduce(0, +)
    let skipped = m.scan.skipped == 0 ? "" : " · \(m.scan.skipped) skipped"
    let measuring = count > 0 && m.ideas.categories.isEmpty
    let summary = (measuring ? "Grouping files…" : "Scan complete") + skipped
    let waiting = m.folderPhase == .waiting
    let retry = m.folderIssue != nil || waiting
    let detail =
      (m.folderPhase == .scanning ? m.scanReading.status : m.folderPhase?.label) ?? m.folderIssue
      ?? (m.selectionRoot != nil ? summary : "Choose a folder to scan")
    let size = m.selectionRoot == nil || m.folderLoading || measuring ? "" : bytes(total)
    return OverviewRow(
      title: m.selectionRoot == nil ? (m.folderTarget?.name ?? "Folder scan") : m.scanTitle,
      icon: retry ? "folder.badge.questionmark" : "folder.fill",
      color: retry ? FloppyStyle.amber : FloppyStyle.link,
      detail: m.paused && m.folderLoading ? "Scan paused" : detail,
      value: retry && m.busy == nil ? "Choose…" : size,
      warning: retry, loading: (m.folderLoading || measuring) && !retry && !m.paused,
      fraction: m.folderLoading ? m.scanReading.fraction : nil
    ) {
      if m.selectionRoot == nil { m.chooseScan(stay: true) } else { m.route = .page(.clean) }
    }.help(
      waiting
        ? "Respond to the macOS folder prompt or choose the folder here."
        : m.selectionRoot?.path ?? detail)
  }

  private var applications: some View {
    let sizes = m.apps.compactMap(\.size)
    let count = m.apps.count
    let measured = sizes.count == count
    let summary = "\(count) \(count == 1 ? "app" : "apps")"
    let detail =
      m.checkingApps
      ? (count == 0 ? "Finding applications…" : "Checking \(m.appsChecked) of \(count) apps")
      : measured ? summary : "\(sizes.count) of \(count) apps measured"
    return OverviewRow(
      title: "Applications", icon: "square.grid.2x2.fill",
      color: FloppyStyle.artworkSeries?.deep ?? Color(light: 0x7957AF, dark: 0xC3A0FB), detail: detail,
      value: m.checkingApps || sizes.isEmpty ? "" : bytes(sizes.reduce(0, +)),
      loading: m.checkingApps,
      fraction: count > 0 && m.appsChecked > 0 ? Double(m.appsChecked) / Double(count) : nil
    ) { m.route = .page(.apps) }
  }

  private var cloud: some View {
    let count = hub.accounts.count
    let detail = hub.busy ?? (count == 0 ? "Access cloud files in Finder" : hub.status)
    let value = count == 0 ? "Set Up" : "\(count) \(count == 1 ? "account" : "accounts")"
    return OverviewRow(
      title: "Cloud Drive", icon: "cloud.fill",
      color: hub.needsAttention ? FloppyStyle.amber : FloppyStyle.jade, detail: detail,
      value: value, warning: hub.needsAttention, loading: hub.busy != nil || hub.refreshing
    ) { m.route = .page(.cloudDrive) }.help(detail)
  }
}

private struct OverviewRow: View {
  let title: String
  let icon: String
  let color: Color
  let detail: String
  let value: String
  var warning = false
  var loading = false
  var fraction: Double? = nil
  @ReducedMotion private var reduce: Bool
  let action: () -> Void
  var singleLine = false

  var body: some View {
    Button(action: action) {
      HStack(spacing: 12) {
        Tile(icon: icon, color: color, size: 34)
        VStack(alignment: .leading, spacing: 4) {
          Text(title).font(.headline).lineLimit(1).truncationMode(.middle)
          Text(detail).font(.callout).foregroundStyle(
            warning ? FloppyStyle.amber : FloppyStyle.muted
          )
          .contentTransition(reduce ? .opacity : .numericText())
          .animation(reduce ? nil : .easeOut(duration: 0.2), value: detail)
          .lineLimit(singleLine ? 1 : nil).truncationMode(.middle)
          .fixedSize(horizontal: false, vertical: true)
        }
        Spacer(minLength: 0)
        if loading {
          ScanIndicator(color: color, fraction: fraction)
        } else if !value.isEmpty {
          Text(value).font(.headline).monospacedDigit().fixedSize()
            .foregroundStyle(warning ? FloppyStyle.link : FloppyStyle.ink)
        }
        Image(systemName: "chevron.right").font(.callout).foregroundStyle(FloppyStyle.muted)
      }.foregroundStyle(FloppyStyle.ink).padding(.horizontal, 12).frame(minHeight: 60)
        .animation(reduce ? nil : FloppyStyle.response, value: loading)
    }.buttonStyle(RowButton())
  }
}

private struct Recommendations: View {
  @EnvironmentObject var m: Model
  @Local private var expanded = false

  private struct Idea: Identifiable {
    let title: String
    let icon: String
    let detail: String
    let value: String
    var hint = ""
    let action: () -> Void
    var id: String { title }
  }

  private var ideas: [Idea] {
    var result = [Idea]()
    let large = m.apps.filter(\.large)
    let total = large.compactMap(\.size).reduce(0, +)
    if !large.isEmpty {
      result.append(
        Idea(
          title: "Review large apps", icon: Page.apps.icon,
          detail: "\(large.count) \(large.count == 1 ? "app" : "apps") of 500 MB or more",
          value: bytes(total)
        ) {
          m.route = .page(.apps)
          m.appFilter = .large
        })
    }
    let fileIdeas = m.ideas.ranked.map { summary in
      let focus = summary.id
      let count = summary.count
      return Idea(
        title: focus.title, icon: focus.icon,
        detail: "\(count) \(count == 1 ? "file" : "files") in \(m.selectionRoot?.name ?? "scan")",
        value: focus == .loose ? "" : bytes(summary.allocated), hint: focus.detail
      ) { m.show(focus) }
    }
    result.insert(contentsOf: fileIdeas.filter { $0.id != FileFocus.loose.title }, at: 0)
    if m.ideas.possibleMatches && !m.compared && !m.comparingLocal {
      result.append(
        Idea(
          title: "Check for duplicates", icon: "doc.on.doc",
          detail: "Compare files of the same size",
          value: ""
        ) { m.requestComparison() })
    }
    if let loose = fileIdeas.first(where: { $0.id == FileFocus.loose.title }) {
      result.append(loose)
    }
    let pending = m.suggestions.values.reduce(0) { $0 + $1.count }
    if pending > 0 {
      result.insert(
        Idea(
          title: "Review suggested moves", icon: Page.automations.icon,
          detail: "\(pending) \(pending == 1 ? "match" : "matches") from folder rules", value: ""
        ) {
          m.route = .page(.automations)
        }, at: 0)
    }
    return result
  }

  var body: some View {
    let items = ideas
    if items.isEmpty {
      VStack(spacing: 10) {
        Image(systemName: "sparkles").font(.title).foregroundStyle(FloppyStyle.jade)
        Text("No suggestions yet").font(.headline)
        Text("Suggestions appear after Floppy checks your apps and selected folder.")
          .foregroundStyle(.secondary)
      }.frame(maxWidth: .infinity, minHeight: 166).card()
    } else {
      VStack(alignment: .leading, spacing: 10) {
        HStack {
          overviewHeading("Suggestions")
          Spacer()
          if items.count > 3 {
            Button(expanded ? "Show Less" : "Show All (\(items.count))") { expanded.toggle() }
              .buttonStyle(.plain).foregroundStyle(FloppyStyle.link)
          }
        }
        VStack(spacing: 0) {
          ForEach(items.prefix(expanded ? items.count : 3)) { item in
            if items.first?.id != item.id { Divider().padding(.leading, 58) }
            OverviewRow(
              title: item.title, icon: item.icon, color: FloppyStyle.jade,
              detail: item.detail, value: item.value, action: item.action, singleLine: true
            )
            .help(item.hint.isEmpty ? item.detail : item.hint)
            .accessibilityHint(item.hint)
          }
        }.padding(4).card()
      }.frame(maxWidth: .infinity)
    }
  }
}
