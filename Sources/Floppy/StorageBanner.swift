import Core
import SwiftUI

struct StorageBanner: View {
  @EnvironmentObject var m: Model
  @ReducedMotion private var reduce: Bool
  let compact: Bool
  var short = false

  private var used: Int64 { max(0, m.capacity - m.free) }
  private var fraction: Double { min(1, Double(used) / Double(max(1, m.capacity))) }
  private let pine = Page.overview.scenery.palette.shadow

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
        actions.padding(.top, short ? 12 : compact ? 16 : 20)
      }
      .frame(width: compact ? 252 : 320, alignment: .leading)
      .padding(.horizontal, compact ? 20 : 28).padding(.vertical, short ? 12 : compact ? 18 : 24)
      .frame(maxWidth: .infinity, alignment: .leading)
      .foregroundStyle(.white)
      .background(Landscape(scene: Page.overview.scenery, textWidth: compact ? 274 : 352))
      SystemInfo(compact: compact)
    }
    .clipShape(shape).card(20)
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

  private var actions: some View {
    HStack(spacing: 16) {
      Button {
        m.route = .page(.clean)
      } label: {
        Label("Free Up Space", systemImage: "doc.text.magnifyingglass")
          .lineLimit(1).accessibilityLabel("Free Up Space")
          .font(.headline).foregroundStyle(pine).padding(.horizontal, 15).frame(height: 34)
          .background(.white, in: Capsule())
      }
      .help("Review files, caches and system storage")
      if m.capacity == 0 {
        Button("Refresh") { m.refreshCapacity() }
      } else if m.folderLoading && m.selectionRoot == nil {
        Button("Stop") { m.stopStartupFolder() }
          .help("Stop checking this folder in Floppy")
      } else {
        Button {
          m.chooseScan()
        } label: {
          HStack(spacing: 5) {
            Text(compact ? "Folder…" : "Scan Folder…").lineLimit(1).minimumScaleFactor(0.85)
            Image(systemName: "arrow.right").font(.caption.bold())
          }
        }
      }
    }.buttonStyle(.plain).font(.headline).disabled(m.busy != nil)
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
