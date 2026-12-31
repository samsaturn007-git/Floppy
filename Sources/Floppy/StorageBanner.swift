import Core
import SwiftUI

struct StorageBanner: View {
  @EnvironmentObject var m: Model
  @ReducedMotion private var reduce: Bool
  let compact: Bool
  var short = false

  private var used: Int64 { max(0, m.capacity - m.free) }
  private var fraction: Double { min(1, Double(used) / Double(max(1, m.capacity))) }
  @Local private var sample = false
  @Local private var scope = false
  private var scanned: Bool { m.selectionRoot != nil && !m.folderLoading }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
    VStack(spacing: 0) {
      VStack(alignment: .leading, spacing: 0) {
        Label(fm.displayName(atPath: "/"), systemImage: "internaldrive.fill")
          .font(.system(size: 14, weight: .semibold)).lineLimit(1)
        if m.capacity > 0 {
          capacity
        } else {
          Text("Storage unavailable").font(.title2.weight(.semibold)).padding(.top, 12)
        }
      }
      .frame(width: compact ? 252 : 320, alignment: .leading)
      .padding(.horizontal, compact ? 20 : 28).padding(.vertical, short ? 11 : scanned ? 16 : 24)
      .frame(maxWidth: .infinity, alignment: .leading)
      .foregroundStyle(.white)
      .background(Landscape(scene: Page.overview.scenery, textWidth: compact ? 274 : 352))
      .overlay(alignment: .trailing) { RoomEntryPoint(banner: true).padding(.trailing, compact ? 14 : 22) }
      actions
      if !short && !scanned {
        Divider().padding(.horizontal, 18)
        SystemInfo(compact: compact)
      }
    }
    .clipShape(shape).card(20)
    .sheet(isPresented: $sample) { CleanupWalkthrough().sheetStyle() }
    .confirmationDialog("Scan your personal folders?", isPresented: $scope) {
      Button("Scan My Files") { m.scanPersonalFiles() }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text(LaunchScan.personal.detail + " Floppy skips excluded folders. Scanning leaves your files in place.")
    }
    .onAppear { m.refreshCapacity() }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification))
    {
      _ in m.refreshCapacity()
    }
  }

  private var capacity: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        Text(bytes(m.free)).font(.system(size: compact ? 36 : 46, weight: .semibold))
          .tracking(-1.2)
          .contentTransition(reduce ? .opacity : .numericText(value: Double(m.free)))
          .animation(reduce ? nil : FloppyStyle.response, value: m.free)
        Text("free").font(.title2.weight(.medium)).foregroundStyle(.white.opacity(0.85))
      }.lineLimit(1).minimumScaleFactor(0.65).padding(.top, 3)
        .accessibilityElement(children: .combine)
      GeometryReader { bar in
        Capsule().fill(.white.opacity(0.22))
          .overlay(alignment: .leading) {
            Capsule().fill(
              .linearGradient(
                colors: [
                  Color(red: 0.31, green: 0.83, blue: 0.67), Color(red: 0.78, green: 1, blue: 0.66),
                ],
                startPoint: .leading, endPoint: .trailing)
            )
            .frame(width: bar.size.width * fraction)
            .animation(reduce ? nil : FloppyStyle.response, value: fraction)
          }.clipShape(Capsule())
      }.frame(height: 7).padding(.top, compact ? 10 : 14)
      HStack {
        Text("\(bytes(used)) of \(bytes(m.capacity)) used")
        Spacer(minLength: 5)
        Text(fraction, format: .percent.precision(.fractionLength(0))).bold()
      }.font(.system(size: compact ? 12 : 13)).lineLimit(1).minimumScaleFactor(0.8)
        .padding(.top, 7).accessibilityElement(children: .combine)
    }
  }

  @ViewBuilder private var actions: some View {
    HStack(spacing: compact ? 10 : 16) {
      if scanned {
        let count = m.ideas.reviewPlan?.items.count ?? 0
        let top = m.ideas.rankedGroups.first.flatMap { m.ideas.review[$0] == nil ? nil : $0 }
        if !compact { Tile(icon: "checklist", color: FloppyStyle.jade, size: 36) }
        VStack(alignment: .leading, spacing: 4) {
          Text(count > 0 ? bytes(m.ideas.reviewBytes) + " to review" : m.scanTitle)
            .font(.title3.weight(.semibold)).monospacedDigit()
          let scope = m.scan.files.count.formatted() + " files · " + m.scan.skipped.formatted() + " skipped"
          Text(top.map { $0.title + " · " + scope } ?? scope)
            .font(.callout).foregroundStyle(FloppyStyle.muted)
        }.lineLimit(1).truncationMode(.middle).accessibilityElement(children: .combine)
        Spacer(minLength: 0)
        Button("Choose Folder…", systemImage: "folder.badge.plus") { m.chooseScan() }
          .labelStyle(CompactLabel(iconOnly: compact)).help("Choose Folder")
        Button("Free Up Space", systemImage: "checklist") { m.route = .page(.clean) }
          .buttonStyle(WorkspaceAction())
      } else if m.folderLoading {
        ScanIndicator()
        Text(m.folderPhase?.label ?? "Checking folders…").lineLimit(1)
        Spacer()
        Button("Stop") { if m.busy == nil { m.stopStartupFolder() } else { m.cancel() } }
      } else {
        Button("Scan My Files", systemImage: "doc.text.magnifyingglass") { scope = true }
          .buttonStyle(WorkspaceAction())
          .help(LaunchScan.personal.detail)
        Button("Choose Folder…", systemImage: "folder") { m.chooseScan() }
        Spacer(minLength: 0)
        Button("Try Sample", systemImage: "play.circle") { sample = true }
          .buttonStyle(.link).foregroundStyle(FloppyStyle.link)
      }
    }.controlSize(short ? .regular : .large).disabled(m.busy != nil && !m.folderLoading)
      .padding(.horizontal, compact ? 15 : 22).padding(.vertical, short ? 10 : 15)
  }
}

private struct SystemInfo: View {
  let compact: Bool

  private static let chip: String? = {
    var length = 0
    let key = "machdep.cpu.brand_string"
    guard sysctlbyname(key, nil, &length, nil, 0) == 0, length > 0 else { return nil }
    var name = [CChar](repeating: 0, count: length)
    guard sysctlbyname(key, &name, &length, nil, 0) == 0 else { return nil }
    return String(cString: name)
  }()
  private static let memory = ByteCountFormatter.string(
    fromByteCount: Int64(ProcessInfo.processInfo.physicalMemory), countStyle: .memory)
  private static let os = ProcessInfo.processInfo.operatingSystemVersion

  var body: some View {
    HStack(spacing: compact ? 12 : 20) {
      if let chip = Self.chip {
        Label(chip, systemImage: "cpu").lineLimit(1).help(chip)
      }
      Label(Self.memory + (compact ? "" : " memory"), systemImage: "memorychip").fixedSize()
      Label("macOS \(Self.os.majorVersion).\(Self.os.minorVersion)", systemImage: "apple.logo")
        .fixedSize()
      Spacer(minLength: 0)
      Button {
        NSWorkspace.shared.open(
          URL(string: "x-apple.systempreferences:com.apple.settings.Storage")!)
      } label: {
        HStack(spacing: 4) {
          Text(compact ? "Storage" : "Storage Settings")
          Image(systemName: "arrow.up.right").font(.caption.bold())
        }
      }.buttonStyle(.plain).fixedSize().foregroundStyle(FloppyStyle.link)
        .accessibilityLabel("Open Storage Settings")
    }
    .font(.callout.weight(.medium)).foregroundStyle(FloppyStyle.muted)
    .padding(.horizontal, compact ? 16 : 24).frame(height: compact ? 40 : 46)
  }
}
