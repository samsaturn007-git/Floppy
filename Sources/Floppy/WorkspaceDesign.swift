import SwiftUI

/// The same typographic title and short context line on every workspace.
struct WorkspaceBanner: View {
  @Environment(\.smallWorkspace) private var small
  let identity: BannerIdentity
  let title: String
  var detail = ""
  var roomy = false

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(title).font(FloppyStyle.display(small ? 25 : roomy ? 32 : 29))
        .tracking(-0.55).lineLimit(roomy ? 2 : 1).truncationMode(.middle)
        .minimumScaleFactor(0.8).accessibilityAddTraits(.isHeader)
        .accessibilityLabel(identity.label + ", " + title)
      if !detail.isEmpty {
        Text(detail).font(.body).foregroundStyle(FloppyStyle.muted)
          .lineLimit(2).fixedSize(horizontal: false, vertical: true)
      }
    }
    .foregroundStyle(FloppyStyle.ink)
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

struct WorkspaceBackground: View {
  @Environment(\.colorScheme) private var scheme
  @Environment(\.colorSchemeContrast) private var contrast
  @Environment(\.accessibilityReduceTransparency) private var opaque

  var body: some View {
    FloppyStyle.canvas.overlay {
      if scheme == .light && contrast != .increased && !opaque {
        LinearGradient(colors: [Color(rgb: 0xEAF4F0), Color(rgb: 0xF6F8F7), Color(rgb: 0xF3F6F5)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
      }
    }.allowsHitTesting(false).accessibilityHidden(true)
  }
}

private struct SmallWorkspace: EnvironmentKey {
  static let defaultValue = false
}

extension EnvironmentValues {
  var smallWorkspace: Bool {
    get { self[SmallWorkspace.self] }
    set { self[SmallWorkspace.self] = newValue }
  }
}

/// Plain pages share the same inset and reading width. Tables use the full window.
struct WorkspacePage<Content: View>: View {
  @ViewBuilder let content: Content
  var body: some View {
    GeometryReader { proxy in
      let compact = proxy.size.width < 710
      ScrollView {
        VStack(alignment: .leading, spacing: compact ? 10 : 14) { content }
          .environment(\.smallWorkspace, compact)
          .frame(maxWidth: 1020, alignment: .leading)
          .padding(.horizontal, compact ? 16 : 22)
          .padding(.vertical, compact ? 14 : 20)
          .frame(maxWidth: .infinity)
      }.scrollBounceBehavior(.basedOnSize)
    }
  }
}

struct ResponsiveColumns<Content: View>: View {
  @ViewBuilder let content: Content
  @Environment(\.smallWorkspace) private var stacked

  var body: some View {
    let layout =
      stacked
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
      : AnyLayout(HStackLayout(alignment: .top, spacing: 16))
    layout { content }
      .frame(maxWidth: .infinity, alignment: .leading)
  }
}

struct WorkspaceAction: ButtonStyle {
  var primary = true
  @Environment(\.colorScheme) private var scheme
  @Environment(\.colorSchemeContrast) private var contrast
  @Environment(\.controlSize) private var size
  @Environment(\.isEnabled) private var enabled
  @Environment(\.accessibilityReduceTransparency) private var opaque
  @ReducedMotion private var reduce: Bool

  func makeBody(configuration: Configuration) -> some View {
    let fill = configuration.role == .destructive ? Color.red : FloppyStyle.accent
    let solid = opaque || contrast == .increased
    let glass = Glass.regular
    let plate = reduce || !enabled ? glass : glass.interactive()
    return configuration.label
      .font(.system(size: 13, weight: .semibold))
      .foregroundStyle(primary ? Color.white : FloppyStyle.ink)
      .padding(.horizontal, size == .large ? 16 : 12)
      .frame(minHeight: size == .large ? 36 : 29)
      .background {
        if solid {
          Capsule().fill(primary ? fill : FloppyStyle.surface)
        } else {
          Capsule().fill(primary ? fill : FloppyStyle.surface.opacity(0.64))
            .overlay(Capsule().fill(LinearGradient(
              colors: [Color.white.opacity(primary ? 0.105 : 0.06), .clear],
              startPoint: .top, endPoint: .bottom)))
            .glassEffect(plate, in: Capsule())
        }
      }
      .overlay {
        if solid {
          Capsule().strokeBorder(contrast == .increased ? FloppyStyle.ink : FloppyStyle.hairline)
        } else {
          Capsule().strokeBorder(FloppyStyle.rim(scheme, primary: primary))
        }
      }
      .contentShape(Capsule())
      .opacity(!enabled ? 0.48 : configuration.isPressed ? 0.76 : 1)
      .scaleEffect(configuration.isPressed && !reduce ? 0.97 : 1)
      .animation(reduce ? nil : FloppyStyle.response, value: configuration.isPressed)
  }
}

/// Unknown totals use an open arc. Only a measured fraction fills the ring.
struct ScanIndicator: View {
  var color = FloppyStyle.jade
  var fraction: Double? = nil
  @ReducedMotion private var reduce: Bool

  var body: some View {
    ZStack {
      Circle().stroke(color.opacity(0.18), lineWidth: 2.5)
      if let fraction {
        Circle().trim(from: 0, to: min(1, max(0, fraction)))
          .stroke(color, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
          .rotationEffect(.degrees(-90))
          .animation(reduce ? nil : FloppyStyle.response, value: fraction)
      } else if reduce {
        Image(systemName: "hourglass").font(.caption2).foregroundStyle(color)
      } else {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
          let turn = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(
            dividingBy: 1.2)
          Circle().trim(from: 0.04, to: 0.96)
            .stroke(
              AngularGradient(colors: [color.opacity(0), color], center: .center),
              style: StrokeStyle(lineWidth: 2.5, lineCap: .round)
            )
            .rotationEffect(.degrees(turn * 300))
        }
      }
    }.frame(width: 18, height: 18).accessibilityHidden(true)
  }
}

/// Preserve access to the exact location even when the middle of a long path is hidden.
struct WorkspacePath: View {
  let title: String
  let path: String
  var query = ""
  @Local private var expanded = false

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      Text(title).fontWeight(.medium).foregroundStyle(FloppyStyle.muted)
        .frame(width: 42, alignment: .leading)
      MatchHighlight(path, query: query)
        .lineLimit(expanded ? nil : 1).truncationMode(.middle)
        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading).help(path)
      Button {
        expanded.toggle()
      } label: {
        Image(systemName: expanded ? "chevron.up" : "chevron.down")
          .font(.caption.bold()).frame(width: 20, height: 20).contentShape(Rectangle())
      }
      .buttonStyle(RowButton(radius: 6)).foregroundStyle(FloppyStyle.muted)
      .accessibilityLabel(expanded ? "Collapse path" : "Show full path")
      .help(expanded ? "Collapse path" : "Show full path")
    }
    .font(.callout).padding(.leading, 8).padding(.trailing, 4).padding(.vertical, 3)
    .background(FloppyStyle.ink.opacity(0.045), in: RoundedRectangle(cornerRadius: 7))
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
