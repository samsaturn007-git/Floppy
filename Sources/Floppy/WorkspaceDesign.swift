import SwiftUI

struct Landscape: View {
  let scene: Scenery
  var textWidth: CGFloat? = nil
  @Environment(\.colorSchemeContrast) private var contrast

  var body: some View {
    GeometryReader { geometry in
      let size = geometry.size
      let width = max(1, size.width)
      let end = min(0.84, (textWidth ?? (width * 0.55 + 22)) / width)
      let shade = scene.palette.shadow
      ZStack(alignment: .trailing) {
        shade
        switch scene {
        case .landscape(let art):
          if let image = art.image {
            // Limit the crop on shallow tables and blend the left edge into the text field.
            let artWidth = min(width, max(width * 0.55, size.height * 5.1))
            let scaledHeight = artWidth * image.size.height / max(1, image.size.width)
            Image(nsImage: image).resizable().interpolation(.high).scaledToFill()
              .frame(width: artWidth, height: size.height, alignment: .topTrailing)
              .offset(y: -max(0, scaledHeight - size.height) * art.horizon)
              .mask(
                LinearGradient(
                  colors: [.clear, .black], startPoint: .leading,
                  endPoint: UnitPoint(x: 0.26, y: 0.5)))
          }
        default:
          CanvasArtwork(scene: scene)
        }
        LinearGradient(
          stops: [
            .init(color: shade.opacity(0.75), location: 0),
            .init(color: shade.opacity(contrast == .increased ? 0.97 : 0.74), location: end),
            .init(color: shade.opacity(0), location: min(1, end + 0.18)),
          ], startPoint: .leading, endPoint: .trailing)
      }.clipped()
    }.accessibilityHidden(true).allowsHitTesting(false)
  }
}

/// Use a short strip above tables and a taller illustration when introducing a task.
struct WorkspaceBanner: View {
  @Environment(\.smallWorkspace) private var small
  @Environment(\.colorSchemeContrast) private var contrast
  let identity: BannerIdentity
  let title: String
  var detail = ""
  var roomy = false
  var joined = false

  var body: some View {
    let large = roomy && !small
    let shape = UnevenRoundedRectangle(
      topLeadingRadius: 18, bottomLeadingRadius: joined ? 0 : 18,
      bottomTrailingRadius: joined ? 0 : 18, topTrailingRadius: 18)
    GeometryReader { geometry in
      VStack(alignment: .leading, spacing: large ? 10 : 5) {
        Label(identity.label, systemImage: identity.icon)
          .font(.system(size: 13, weight: .semibold))
          .foregroundStyle(contrast == .increased ? Color.white : identity.scene.palette.highlight)
        Text(title).font(.system(size: large ? 30 : 24, weight: .semibold))
          .tracking(-0.55).lineLimit(roomy ? 2 : 1).truncationMode(.middle)
          .minimumScaleFactor(0.78).accessibilityAddTraits(.isHeader)
        if !detail.isEmpty {
          Text(detail).font(.body.weight(.medium)).lineLimit(2)
            .foregroundStyle(.white.opacity(0.94))
        }
      }
      .foregroundStyle(.white)
      .shadow(color: .black.opacity(0.26), radius: 2, y: 1)
      .frame(width: min(550, max(240, geometry.size.width * 0.55)), alignment: .leading)
      .padding(.horizontal, roomy ? 26 : 20)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
    .frame(height: large ? (joined ? 202 : 182) : detail.isEmpty ? 86 : 108)
    .background(Landscape(scene: identity.scene))
    .clipShape(shape)
    .overlay(shape.strokeBorder(.white.opacity(0.12)))
  }
}

/// The scene stays local to the detail pane. Sheets and menus keep Floppy's default tint.
struct WorkspaceBackground: View {
  let scene: Scenery
  @Environment(\.colorSchemeContrast) private var contrast
  @Environment(\.accessibilityReduceTransparency) private var opaque

  var body: some View {
    FloppyStyle.canvas.overlay {
      if contrast != .increased && !opaque {
        EllipticalGradient(
          colors: [scene.palette.accent.opacity(0.105), .clear],
          center: UnitPoint(x: 0.76, y: 0), endRadiusFraction: 0.8)
      }
    }.allowsHitTesting(false).accessibilityHidden(true)
  }
}

private struct SmallWorkspace: EnvironmentKey {
  static let defaultValue = false
}

private struct WorkspaceScene: EnvironmentKey {
  static let defaultValue: Scenery? = nil
}

extension EnvironmentValues {
  var workspaceScene: Scenery? {
    get { self[WorkspaceScene.self] }
    set { self[WorkspaceScene.self] = newValue }
  }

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
        VStack(alignment: .leading, spacing: compact ? 12 : 16) { content }
          .environment(\.smallWorkspace, compact)
          .frame(maxWidth: 1020, alignment: .leading)
          .padding(.horizontal, compact ? 16 : 28)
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
  var jade = false
  @Environment(\.workspaceScene) private var scene
  @Environment(\.colorSchemeContrast) private var contrast
  @Environment(\.controlSize) private var size
  @Environment(\.isEnabled) private var enabled
  @ReducedMotion private var reduce: Bool

  func makeBody(configuration: Configuration) -> some View {
    let palette = scene?.palette
    let fill = jade ? FloppyStyle.accent : (palette?.action ?? FloppyStyle.accent)
    let tint = palette?.accent ?? FloppyStyle.link
    let secondary = palette == nil ? FloppyStyle.selected : tint.opacity(0.12)
    return configuration.label
      .font(.system(size: 13, weight: .semibold))
      .foregroundStyle(primary ? Color.white : FloppyStyle.ink)
      .padding(.horizontal, size == .large ? 16 : 12)
      .frame(minHeight: size == .large ? 34 : 28)
      .background(primary ? fill : secondary, in: Capsule())
      .overlay {
        Capsule().strokeBorder(
          contrast == .increased ? FloppyStyle.ink : (primary ? Color.white : tint).opacity(0.24))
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
