import SwiftUI

enum FloppyStyle {
  static let blue = Color(red: 0.20, green: 0.36, blue: 0.91)
  static let mint = Color(red: 0.02, green: 0.64, blue: 0.52)
  static let violet = Color(red: 0.52, green: 0.33, blue: 0.95)
  static let canvas = Color(light: 0xf4f6fc, dark: 0x171924)
  static let surface = Color(light: 0xffffff, dark: 0x252836)
  static let ink = Color(light: 0x172445, dark: 0xf1f4ff)
  static let muted = Color(light: 0x576681, dark: 0xb8c2db)
  static let link = Color(light: 0x294fd8, dark: 0x99baff)
}

extension Color {
  fileprivate init(light: Int, dark: Int) {
    self.init(
      nsColor: NSColor(name: nil) { appearance in
        let value = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        return NSColor(
          srgbRed: CGFloat(value >> 16) / 255,
          green: CGFloat(value >> 8 & 255) / 255, blue: CGFloat(value & 255) / 255, alpha: 1)
      })
  }
}

struct Mascot: View {
  // The packaged app embeds the PNG directly. SwiftPM provides a resource bundle for swift run.
  static let artwork: NSImage = {
    var url = Bundle.main.url(forResource: "FloppyBird", withExtension: "png")
    #if SWIFT_PACKAGE
      if url == nil { url = Bundle.module.url(forResource: "FloppyBird", withExtension: "png") }
    #endif
    return url.flatMap(NSImage.init(contentsOf:)) ?? NSApp.applicationIconImage
  }()
  let size: CGFloat
  var body: some View {
    Image(nsImage: Self.artwork).resizable().scaledToFit().frame(width: size, height: size)
      .accessibilityHidden(true)
  }
}

extension View {
  func card(_ radius: CGFloat = 18) -> some View {
    let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
    return self.background {
      shape.fill(FloppyStyle.surface)
        .overlay(shape.strokeBorder(FloppyStyle.ink.opacity(0.075)))
        .shadow(color: Color(red: 0.10, green: 0.19, blue: 0.39).opacity(0.07), radius: 7, y: 4)
    }
  }
}

struct Tile: View {
  let icon: String, color: Color
  var size: CGFloat = 40
  var body: some View {
    let shape = RoundedRectangle(cornerRadius: size * 0.30, style: .continuous)
    Image(systemName: icon)
      .font(.system(size: size * 0.49, weight: .semibold))
      .foregroundStyle(.white)
      .shadow(color: .black.opacity(0.14), radius: 1, y: 1)
      .frame(width: size, height: size)
      .background(shape.fill(color.gradient))
      .overlay(
        shape.strokeBorder(
          .linearGradient(
            colors: [.white.opacity(0.55), .clear, .black.opacity(0.09)], startPoint: .top,
            endPoint: .bottom), lineWidth: 1.5)
      )
      .shadow(color: color.opacity(0.23), radius: 4, y: 3)
      .accessibilityHidden(true)
  }
}

struct PanelHeading: View {
  let title: String
  let detail: String
  let icon: String
  var color = FloppyStyle.blue
  var body: some View {
    HStack(spacing: 16) {
      Tile(icon: icon, color: color, size: 46)
      VStack(alignment: .leading, spacing: 5) {
        Text(title).font(.system(size: 18, weight: .bold, design: .rounded)).foregroundStyle(
          FloppyStyle.ink)
        Text(detail).foregroundStyle(FloppyStyle.muted).fixedSize(horizontal: false, vertical: true)
      }
    }.frame(maxWidth: .infinity, alignment: .leading)
  }
}

struct CardButton: ButtonStyle {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .background(
        FloppyStyle.blue.opacity(configuration.isPressed ? 0.09 : 0),
        in: RoundedRectangle(cornerRadius: 18)
      )
      .card()
      .contentShape(RoundedRectangle(cornerRadius: 18))
      .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
      .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: configuration.isPressed)
  }
}

struct StartPanel<Actions: View>: View {
  let title: String
  let detail: String
  let icon: String
  let color: Color
  @ViewBuilder var actions: Actions
  var body: some View {
    VStack(spacing: 14) {
      Tile(icon: icon, color: color, size: 58).padding(.bottom, 6)
      Text(title).font(.system(size: 23, weight: .bold, design: .rounded)).foregroundStyle(
        FloppyStyle.ink)
      Text(detail).font(.system(size: 14)).foregroundStyle(FloppyStyle.muted)
        .multilineTextAlignment(.center).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
      HStack(spacing: 10) { actions }.controlSize(.large).padding(.top, 6)
    }.padding(32).frame(maxWidth: 450).card(24).padding(22)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

// Keep sheet actions outside the scroll area, even when a form expands after validation.
struct SheetBody<Content: View>: View {
  var limit: CGFloat = 416
  var spacing: CGFloat = 12
  @ViewBuilder var content: Content
  @Local private var height: CGFloat?

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: spacing) { content }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10).padding(.vertical, 6)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0.rounded(.up) }
    }
    .scrollBounceBehavior(.basedOnSize)
    .frame(height: min(height ?? limit, limit))
    .padding(.horizontal, -10).padding(.vertical, -6)
  }
}

// Flow whole buttons to the next line instead of compressing their labels.
struct ActionRows: Layout {
  var spacing: CGFloat = 8

  private func rows(_ views: Subviews, width: CGFloat) -> ([CGPoint], CGSize) {
    var points = [CGPoint]()
    var x: CGFloat = 0, y: CGFloat = 0, tallest: CGFloat = 0, used: CGFloat = 0
    for view in views {
      let size = view.sizeThatFits(.unspecified)
      if x > 0 && x + size.width > width {
        y += tallest + spacing
        x = 0
        tallest = 0
      }
      points.append(CGPoint(x: x, y: y))
      used = max(used, x + size.width)
      x += size.width + spacing
      tallest = max(tallest, size.height)
    }
    return (points, CGSize(width: used, height: y + tallest))
  }

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    rows(subviews, width: proposal.width ?? .infinity).1
  }

  func placeSubviews(
    in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
  ) {
    for (view, point) in zip(subviews, rows(subviews, width: bounds.width).0) {
      view.place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y),
                 anchor: .topLeading, proposal: .unspecified)
    }
  }
}
