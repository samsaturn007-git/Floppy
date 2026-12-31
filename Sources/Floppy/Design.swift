import Core
import SwiftUI

extension Location {
  var symbol: String { vault ? "lock.shield" : sync ? "cloud" : "externaldrive" }
  var displayType: String { vault ? "Private vault" : sync ? "Cloud folder" : "Folder or disk" }
}

@propertyWrapper struct ReducedMotion: DynamicProperty {
  @Environment(\.accessibilityReduceMotion) private var system
  @AppStorage("reduceFloppyMotion") private var preference = false
  var wrappedValue: Bool { system || preference }
}

enum FloppyAppearance: String, CaseIterable {
  case dark = "Dark Mode"
  case light = "Light Mode"
  case system = "System"

  static func load(from defaults: UserDefaults = .standard) -> Self {
    let saved = defaults.string(forKey: "appearance") ?? ""
    guard !saved.isEmpty else { return .system }
    if let style = Self(rawValue: saved) { return style }
    let style: Self = saved == "Match Mac" ? .system : saved == "Light" ? .light : .dark
    if !saved.isEmpty { defaults.set(style.rawValue, forKey: "appearance") }
    return style
  }

  @MainActor func apply() {
    switch self {
    case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
    case .light: NSApp.appearance = NSAppearance(named: .aqua)
    case .system: NSApp.appearance = nil
    }
  }
}

enum FloppyStyle {
  // The filled controls keep white text in both appearances. Use link for foregrounds.
  static let accent = Color(light: 0x00745E, dark: 0x126C36)
  static let jade = Color(light: 0x078069, dark: 0x58C77C)
  static let link = Color(light: 0x006551, dark: 0x85E699)
  static let slate = Color(light: 0x4F648A, dark: 0xB6C6C2)
  static let amber = Color(light: 0xA35B14, dark: 0xF1BE72)
  static let canvas = Color(light: 0xF7F8F7, dark: 0x000000)
  static let sidebar = Color(light: 0xEDF0EE, dark: 0x080A09)
  static let surface = Color(light: 0xFFFFFF, dark: 0x111412)
  static let ink = Color(light: 0x192621, dark: 0xEFF3F0)
  static let muted = Color(light: 0x5A6863, dark: 0xA3AEA7)
  static let selected = Color(light: 0xCDE9DE, dark: 0x113720)
  static let greenHighlight = Color(light: 0x54CBB0, dark: 0x9BEBA1)
  static let greenMidtone = Color(light: 0x00997F, dark: 0x48BD6A)
  static let greenShadow = Color(light: 0x00604C, dark: 0x1B8544)
  static let hairline = ink.opacity(0.105)
  static let response = Animation.spring(response: 0.28, dampingFraction: 1)
}

extension Color {
  init(light: Int, dark: Int) {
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
    Image(nsImage: Self.artwork).renderingMode(.template)
      .resizable().interpolation(.high).scaledToFit().frame(width: size, height: size)
      .foregroundStyle(.primary)
      .accessibilityHidden(true)
  }
}

private struct Surface: ViewModifier {
  @Environment(\.colorSchemeContrast) var contrast
  let radius: CGFloat

  func body(content: Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
    content.background {
      shape.fill(FloppyStyle.surface)
        .shadow(color: .black.opacity(0.06), radius: 6, y: 2)
    }
    .overlay {
      shape.strokeBorder(FloppyStyle.ink.opacity(contrast == .increased ? 0.48 : 0.10))
        .allowsHitTesting(false)
    }
  }
}

extension View {
  func card(_ radius: CGFloat = 16) -> some View { modifier(Surface(radius: radius)) }

  func sheetStyle() -> some View {
    tint(FloppyStyle.link).background(FloppyStyle.canvas)
  }

  func listSurface() -> some View {
    scrollBounceBehavior(.basedOnSize).scrollContentBackground(.hidden).clipShape(
      RoundedRectangle(cornerRadius: 14)
    ).card(14)
  }

  func glassAction(primary: Bool = false) -> some View {
    modifier(GlassAction(primary: primary))
  }
}

private struct GlassAction: ViewModifier {
  let primary: Bool
  @Environment(\.accessibilityReduceTransparency) var opaque
  @Environment(\.colorSchemeContrast) var contrast

  @ViewBuilder func body(content: Content) -> some View {
    if opaque || contrast == .increased {
      if primary {
        content.buttonStyle(.borderedProminent).tint(FloppyStyle.accent)
      } else {
        content.buttonStyle(.bordered).tint(nil as Color?)
      }
    } else if primary {
      // Keep the primary label legible on both opaque and translucent sheets.
      content.buttonStyle(WorkspaceAction())
    } else {
      content.buttonStyle(.glass).tint(nil as Color?)
    }
  }
}

struct Tile: View {
  let icon: String, color: Color
  var size: CGFloat = 40
  var body: some View {
    Image(systemName: icon)
      .symbolRenderingMode(.hierarchical)
      .font(.system(size: size * 0.55, weight: .medium))
      .foregroundStyle(color)
      .frame(width: size, height: size)
      .background(
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
          .fill(
            .linearGradient(
              colors: [color.opacity(0.19), color.opacity(0.075)],
              startPoint: .topLeading, endPoint: .bottomTrailing)
          )
          .overlay(RoundedRectangle(cornerRadius: size * 0.28).strokeBorder(color.opacity(0.12)))
      )
      .accessibilityHidden(true)
  }
}

struct PanelHeading: View {
  let title: String
  let detail: String
  let icon: String
  var color = FloppyStyle.jade
  var body: some View {
    HStack(alignment: .top, spacing: 14) {
      Tile(icon: icon, color: color, size: 44)
      VStack(alignment: .leading, spacing: 5) {
        Text(title).font(.system(size: 17, weight: .semibold)).tracking(-0.2).foregroundStyle(
          FloppyStyle.ink
        )
        .accessibilityAddTraits(.isHeader)
        Text(detail).foregroundStyle(FloppyStyle.muted).lineSpacing(2)
          .fixedSize(horizontal: false, vertical: true)
      }
    }.frame(maxWidth: .infinity, alignment: .leading)
  }
}

// A full-width target with feedback on mouse-down, shared by lists and the menu extra.
struct RowButton: ButtonStyle {
  var radius: CGFloat = 9
  var selected = false

  func makeBody(configuration: Configuration) -> some View {
    Feedback(configuration: configuration, radius: radius, selected: selected)
  }

  private struct Feedback: View {
    let configuration: ButtonStyle.Configuration
    let radius: CGFloat
    let selected: Bool
    @ReducedMotion var reduce: Bool
    @Environment(\.isEnabled) var enabled
    @Local private var over = false

    var body: some View {
      configuration.label
        .contentShape(Rectangle())
        .background(
          FloppyStyle.jade.opacity(
            !enabled ? 0 : configuration.isPressed ? 0.16 : (over && !selected) ? 0.075 : 0),
          in: RoundedRectangle(cornerRadius: radius)
        )
        .opacity(enabled ? 1 : 0.45)
        .scaleEffect(!reduce && enabled && configuration.isPressed ? 0.987 : 1)
        .animation(reduce ? nil : FloppyStyle.response, value: configuration.isPressed)
        .animation(reduce ? nil : FloppyStyle.response, value: over)
        .onHover { over = $0 }
    }
  }
}

struct StartPanel<Actions: View>: View {
  let title: String
  let detail: String
  let identity: BannerIdentity
  @ViewBuilder var actions: Actions

  var body: some View {
    GeometryReader { proxy in
      ScrollView {
        VStack(alignment: .leading, spacing: 0) {
          WorkspaceBanner(identity: identity, title: title, roomy: true, joined: true)
          VStack(alignment: .leading, spacing: 16) {
            Text(detail).font(.system(size: 15)).foregroundStyle(FloppyStyle.ink)
              .lineSpacing(4).fixedSize(horizontal: false, vertical: true)
            Divider()
            GlassEffectContainer(spacing: 10) {
              ActionRows(spacing: 12) { actions }.controlSize(.large)
            }
          }
          .padding(.horizontal, 26).padding(.vertical, 22)
          .background(
            LinearGradient(colors: [identity.scene.palette.accent.opacity(0.065), .clear],
                           startPoint: .topLeading, endPoint: .bottomTrailing))
        }
        .frame(maxWidth: 772, alignment: .leading)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .card(18)
        .background {
          RoundedRectangle(cornerRadius: 18, style: .continuous)
            .fill(FloppyStyle.surface)
            .shadow(color: identity.scene.palette.accent.opacity(0.11), radius: 20, y: 4)
        }
        .padding(.horizontal, 18).padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: proxy.size.height)
      }.scrollBounceBehavior(.basedOnSize)
    }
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
        .onGeometryChange(for: CGFloat.self) {
          $0.size.height
        } action: {
          height = $0.rounded(.up)
        }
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
    var x: CGFloat = 0
    var y: CGFloat = 0
    var tallest: CGFloat = 0
    var used: CGFloat = 0
    var first = 0
    func centerRow() {
      for index in first..<points.count { points[index].y = y + tallest / 2 }
      first = points.count
    }
    for view in views {
      let size = view.sizeThatFits(.unspecified)
      if x > 0 && x + size.width > width {
        centerRow()
        y += tallest + spacing
        x = 0
        tallest = 0
      }
      points.append(CGPoint(x: x, y: y))
      used = max(used, x + size.width)
      x += size.width + spacing
      tallest = max(tallest, size.height)
    }
    centerRow()
    return (points, CGSize(width: used, height: y + tallest))
  }

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    rows(subviews, width: proposal.width ?? .infinity).1
  }

  func placeSubviews(
    in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
  ) {
    for (view, point) in zip(subviews, rows(subviews, width: bounds.width).0) {
      view.place(
        at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y),
        anchor: .leading, proposal: .unspecified)
    }
  }
}

// Child pages with their own data can opt into the window search field.
struct SearchScope: PreferenceKey {
  static let defaultValue: String? = nil
  static func reduce(value: inout String?, nextValue: () -> String?) {
    if let scope = nextValue() { value = scope }
  }
}

extension View {
  func searchScope(_ scope: String, available: Bool) -> some View {
    preference(key: SearchScope.self, value: available ? scope : nil)
  }
}

// Compact enough for a list with a fixed header and footer at minimum window height.
struct NoMatches: View {
  let items: String
  @Binding var query: String

  var body: some View {
    VStack(spacing: 8) {
      Label("No matching \(items)", systemImage: "magnifyingglass")
        .font(.headline).foregroundStyle(FloppyStyle.ink)
      Button("Clear Search", systemImage: "xmark.circle") { query = "" }
        .buttonStyle(.plain).foregroundStyle(FloppyStyle.link)
    }.frame(maxWidth: .infinity).padding(.vertical, 10)
  }
}

struct PanelSearch: View {
  let prompt: String
  @Binding var query: String

  var body: some View {
    HStack {
      Image(systemName: "magnifyingglass").foregroundStyle(FloppyStyle.muted)
      TextField(prompt, text: $query).textFieldStyle(.plain)
      if !query.isEmpty {
        Button("Clear Search", systemImage: "xmark.circle.fill") { query = "" }
          .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(FloppyStyle.muted)
      }
    }.padding(10).card(10)
  }
}
