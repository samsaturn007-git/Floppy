import Core
import SwiftUI

/// Physical capacity stays independent of scan estimates. APFS blocks can be
/// shared, and a chosen folder may even live on a different disk.
struct StorageBanner: View {
  @EnvironmentObject private var m: Model
  @ReducedMotion private var reduce: Bool
  let compact: Bool
  var cleanup = false
  @Local private var sample = false
  @Local private var options = false

  private var used: Int64 { max(0, m.capacity - m.free) }
  private var fraction: Double { min(1, Double(used) / Double(max(1, m.capacity))) }
  // The overview uses the same colors as the chart. If APFS estimates
  // exceed physical usage, show only the actual used/free split.
  private var breakdown: [DiskSlice] {
    guard !cleanup, m.diskUsage.measured > 0, m.diskUsage.measured <= used else { return [] }
    return m.diskUsage.slices(used: used).filter { $0.size > 0 }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: compact ? 10 : 14) {
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 12) {
          capacity.fixedSize()
          Spacer(minLength: 0)
          actions.fixedSize()
        }
        VStack(alignment: .leading, spacing: 10) {
          capacity
          actions
        }
      }
      if m.capacity > 0 {
        let slices = breakdown
        GeometryReader { proxy in
          let width = proxy.size.width
          HStack(spacing: 0) {
            if slices.isEmpty {
              segment(used, width: width, color: DiskGroup.developer.tint, title: "In use")
            } else {
              ForEach(slices) { slice in
                segment(slice.size, width: width, color: slice.id.tint, title: slice.label(m.diskUsage.current != nil))
                  .onTapGesture {
                    m.initialMapGroup = slice.id == .remainder ? nil : slice.id
                    m.route = .page(.spaceMap)
                  }
              }
            }
            FloppyStyle.ink.opacity(0.115).frame(width: max(0, width * (1 - fraction)))
              .help(bytes(m.free) + " free")
          }
          .clipShape(RoundedRectangle(cornerRadius: 7))
          .animation(reduce ? nil : .easeOut(duration: 0.22), value: slices.map(\.size))
        }.frame(height: compact ? 18 : 24).accessibilityHidden(true)
        HStack(spacing: compact ? 12 : 18) {
          if slices.isEmpty {
            key("In use", used, DiskGroup.developer.tint)
          } else {
            Text(bytes(used) + " in use").fontWeight(.medium)
            if let missing = slices.first(where: { $0.id == .remainder }) {
              key(missing.label(m.diskUsage.current != nil), missing.size, missing.id.tint)
            }
          }
          key("Free", m.free, FloppyStyle.ink.opacity(0.15))
          Spacer(minLength: 0)
          if cleanup && !compact {
            Text("Quick Scan checks six personal folders.").foregroundStyle(FloppyStyle.muted)
          } else if !cleanup {
            Button("Try Sample", systemImage: "play.circle") { sample = true }
              .buttonStyle(.plain).foregroundStyle(FloppyStyle.link)
              .labelStyle(CompactLabel(iconOnly: compact)).help("Try Sample")
          }
        }.font(.callout).lineLimit(1).minimumScaleFactor(0.83)
      }
      if !cleanup && m.selectionRoot != nil && !m.folderLoading {
        Divider()
        HStack {
          Image(systemName: "folder").foregroundStyle(FloppyStyle.link)
          Text(m.scanTitle).font(.headline).lineLimit(1).truncationMode(.middle)
          if m.ideas.reviewBytes > 0 {
            Text(bytes(m.ideas.reviewBytes) + " to review").foregroundStyle(FloppyStyle.muted)
          }
          Spacer()
          Button("Free Up Space", systemImage: "chevron.forward") { m.route = .page(.clean) }
            .buttonStyle(.plain).foregroundStyle(FloppyStyle.link).fixedSize()
        }
      }
    }.padding(compact ? 14 : 18).card(17)
      .sheet(isPresented: $sample) { CleanupWalkthrough().sheetStyle() }
      .sheet(isPresented: $options) { ScanOptionsView().sheetStyle() }
      .onAppear { m.refreshCapacity() }
      .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) {
        _ in m.refreshCapacity()
      }
  }

  private func segment(_ amount: Int64, width: CGFloat, color: Color, title: String) -> some View {
    let size = width * Double(amount) / Double(max(1, m.capacity))
    return color.clipShape(RoundedRectangle(cornerRadius: 3))
      .padding(.trailing, min(2, size * 0.1)).frame(width: max(0, size))
      .help(title + " · " + bytes(amount))
  }

  private func key(_ title: String, _ size: Int64, _ color: Color) -> some View {
    HStack(spacing: 5) {
      RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 9, height: 9)
      Text(title).foregroundStyle(FloppyStyle.muted)
      Text(bytes(size)).fontWeight(.semibold).monospacedDigit()
    }.accessibilityElement(children: .combine)
  }

  @ViewBuilder private var capacity: some View {
    if m.capacity > 0 {
      HStack(alignment: .firstTextBaseline, spacing: 6) {
        Text(bytes(m.free)).font(FloppyStyle.amount(compact ? 26 : 31)).tracking(-0.65)
          .contentTransition(reduce ? .opacity : .numericText(value: Double(m.free)))
        Text("free of " + bytes(m.capacity)).foregroundStyle(FloppyStyle.muted)
        Text("·")
        Text(fraction.formatted(.percent.precision(.fractionLength(0))) + " used")
          .foregroundStyle(fraction > 0.9 ? FloppyStyle.amber : FloppyStyle.muted)
      }.lineLimit(1).accessibilityElement(children: .combine)
    } else {
      Text("Storage unavailable").font(.title2.weight(.medium))
    }
  }

  @ViewBuilder private var actions: some View {
    HStack(spacing: compact ? 11 : 16) {
      if m.folderLoading {
        ScanIndicator()
        Text(m.folderPhase?.label ?? "Scanning…").foregroundStyle(FloppyStyle.muted)
        Button("Stop") { if m.selectionRoot == nil { m.stopStartupFolder() } else { m.cancel() } }
      } else {
        Button("Choose Folder…") { m.chooseScan() }.buttonStyle(.plain)
        Button("Scan This Mac") { m.scanThisMac() }.buttonStyle(.plain)
          .help("Measure storage and review " + LaunchScan.mac.detail.lowercased())
        Button("Quick Scan", systemImage: "viewfinder") { m.scanPersonalFiles() }
          .buttonStyle(WorkspaceAction()).controlSize(.large)
          .help("Quick Scan · " + LaunchScan.personal.detail)
          .accessibilityHint(LaunchScan.personal.detail)
        Button("Scan Options", systemImage: "slider.horizontal.3") { options = true }
          .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(FloppyStyle.muted)
          .help("Scan options and exclusions")
      }
    }.font(.system(size: 13, weight: .medium)).disabled(m.busy != nil && !m.folderLoading)
  }
}

struct SystemInfo: View {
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
