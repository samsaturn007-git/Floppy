import Core
import Observation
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
  static let initial: Self = .system

  static func load(from defaults: UserDefaults = .standard) -> Self {
    let saved = defaults.string(forKey: "appearance") ?? ""
    guard !saved.isEmpty else { return .initial }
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
    ThemeSelection.shared.observeAppearance(of: NSApp)
  }
}

/// Each color theme has a daylight and a night palette. The system resolves
/// the pair per window, including when macOS switches appearance while open.
enum ColorTheme: String, CaseIterable, Identifiable {
  case emerald = "Emerald", ocean = "Ocean", jade = "Jade", iris = "Iris"
  case pastel = "Pastel", rosewater = "Rosewater", classic = "Classic", retroBeige = "Retro Beige"
  static let lightDefault: Self = .retroBeige
  static let darkDefault: Self = .emerald
  var id: Self { self }
  var description: String {
    switch self {
    case .emerald: "Emerald green with AMOLED black in Dark Mode"
    case .ocean: "Sapphire blue and turquoise"
    case .jade: "Teal and mint"
    case .iris: "Violet and orchid"
    case .pastel: "Soft lavender, peach and mint"
    case .rosewater: "Blush pink, raspberry and rosewood"
    case .classic: "Silver, graphite and cobalt blue"
    case .retroBeige: "Warm ivory, burnt orange and vintage teal"
    }
  }
  var colors: ThemeColors {
    switch self {
    case .emerald: Self.emeraldColors
    case .ocean: Self.blue
    case .jade: Self.green
    case .iris: Self.purple
    case .pastel: Self.pastelColors
    case .rosewater: Self.rosewaterColors
    case .classic: Self.classicColors
    case .retroBeige: Self.retroColors
    }
  }

  private static let emeraldColors = ThemeColors(
    accent: Color(light: 0x00745E, dark: 0x126C36),
    end: Color(light: 0x00604C, dark: 0x085C32),
    link: Color(light: 0x006551, dark: 0x85E699),
    selected: Color(light: 0xCDE9DE, dark: 0x113720),
    sidebar: Color(light: 0xEDF0EE, dark: 0x060807),
    surface: Color(light: 0xFFFFFF, dark: 0x0E110F),
    backdrop: Color(light: 0xF7F8F7, dark: 0x000000),
    glow: Color(light: 0xEAF4F0, dark: 0x103C21),
    bloom: Color(light: 0xF3F6F5, dark: 0x092518),
    highlight: Color(light: 0x54CBB0, dark: 0x9BEBA1),
    graph: EmeraldSeries.fern,
    ink: Color(light: 0x192621, dark: 0xEFF3F0),
    muted: Color(light: 0x5A6863, dark: 0xA3AEA7),
    jade: Color(light: 0x00745E, dark: 0x58C77C),
    slate: Color(light: 0x49645C, dark: 0xB6C6C2),
    amber: Color(light: 0xA35B14, dark: 0xF1BE72),
    storage: ThemeSeries(
      secondary: Color(light: 0x2864A0, dark: 0x67AEFA),
      warm: Color(light: 0xC97C11, dark: 0xF4BA52),
      cool: Color(light: 0x118786, dark: 0x55E1DF),
      tertiary: Color(light: 0x7950AC, dark: 0xB69AF9),
      bright: Color(light: 0xB44678, dark: 0xF68CBF),
      deep: Color(light: 0xC14934, dark: 0xFA806A),
      soft: Color(light: 0x789833, dark: 0xB3D868),
      pale: Color(light: 0x916144, dark: 0xD1A47F),
      neutral: Color(light: 0x738B84, dark: 0x627872)))
  private static let blue = ThemeColors(
    accent: Color(light: 0x2553CA, dark: 0x375CD1),
    end: Color(light: 0x443CCC, dark: 0x5142C8),
    link: Color(light: 0x1E4CAD, dark: 0xA1CCFF),
    selected: Color(light: 0xC2DBFF, dark: 0x213E6C),
    sidebar: Color(light: 0xEAF1FE, dark: 0x101C35),
    surface: Color(light: 0xFEFEFF, dark: 0x16243D),
    backdrop: Color(light: 0xF1F5FD, dark: 0x0A1224),
    glow: Color(light: 0xA6DAFF, dark: 0x174980),
    bloom: Color(light: 0xCCC3FB, dark: 0x443376),
    highlight: Color(light: 0x5DBEF5, dark: 0x85DFFF),
    graph: Color(light: 0x3263D6, dark: 0x6DA9FF),
    storage: ThemeSeries(
      secondary: Color(light: 0x6A59BB, dark: 0xA89BFF),
      warm: Color(light: 0xE27734, dark: 0xFF9F66),
      cool: Color(light: 0x008FAD, dark: 0x50DAEE),
      tertiary: Color(light: 0xBA4B86, dark: 0xFA90C1),
      bright: Color(light: 0xC1941A, dark: 0xFFD36C),
      deep: Color(light: 0xCB5651, dark: 0xFF807F),
      soft: Color(light: 0x279D7E, dark: 0x6EDDB2),
      pale: Color(light: 0x74863E, dark: 0xC7D979),
      neutral: Color(light: 0x798EAC, dark: 0x7087A5)))
  private static let green = ThemeColors(
    accent: Color(light: 0x006E5F, dark: 0x007462),
    end: Color(light: 0x005E69, dark: 0x075B76),
    link: Color(light: 0x005C4A, dark: 0x7DE9C9),
    selected: Color(light: 0xC5ECE2, dark: 0x11463F),
    sidebar: Color(light: 0xE9F5F1, dark: 0x0E2626),
    surface: Color(light: 0xFEFFFE, dark: 0x152F30),
    backdrop: Color(light: 0xF1F8F6, dark: 0x081B1D),
    glow: Color(light: 0x91EAC9, dark: 0x035F54),
    bloom: Color(light: 0xA4D5F1, dark: 0x144668),
    highlight: Color(light: 0x52DAC3, dark: 0x8DF3D5),
    graph: Color(light: 0x008371, dark: 0x49D7B8),
    storage: ThemeSeries(
      secondary: Color(light: 0x365CAB, dark: 0x80A0FF),
      warm: Color(light: 0xC8712C, dark: 0xFFAA60),
      cool: Color(light: 0x1484BD, dark: 0x61CCFF),
      tertiary: Color(light: 0x7D57AC, dark: 0xC299F4),
      bright: Color(light: 0xA78C20, dark: 0xF4D86B),
      deep: Color(light: 0xC9516E, dark: 0xFA86A2),
      soft: Color(light: 0x70A33B, dark: 0xAFDF72),
      pale: Color(light: 0x965638, dark: 0xD39A76),
      neutral: Color(light: 0x759392, dark: 0x688B89)))
  private static let purple = ThemeColors(
    accent: Color(light: 0x6836C5, dark: 0x7440C5),
    end: Color(light: 0x90316D, dark: 0x8B377E),
    link: Color(light: 0x6032A7, dark: 0xD6B9FF),
    selected: Color(light: 0xE9DDFF, dark: 0x473061),
    sidebar: Color(light: 0xF3EEFD, dark: 0x221A36),
    surface: Color(light: 0xFFFEFF, dark: 0x2A2240),
    backdrop: Color(light: 0xF8F4FD, dark: 0x161127),
    glow: Color(light: 0xC8B0FF, dark: 0x53297D),
    bloom: Color(light: 0xFFC6DB, dark: 0x702B57),
    highlight: Color(light: 0xD19AFF, dark: 0xECB7FA),
    graph: Color(light: 0x7A46CC, dark: 0xBD90FC),
    storage: ThemeSeries(
      secondary: Color(light: 0x356FC0, dark: 0x78B6FF),
      warm: Color(light: 0xCA7431, dark: 0xFBA057),
      cool: Color(light: 0x128C97, dark: 0x58D4DE),
      tertiary: Color(light: 0xC23986, dark: 0xFA84C1),
      bright: Color(light: 0xCC9829, dark: 0xFFCD61),
      deep: Color(light: 0xC1545A, dark: 0xFF8882),
      soft: Color(light: 0x379164, dark: 0x69DA9D),
      pale: Color(light: 0x6557BC, dark: 0x9395FF),
      neutral: Color(light: 0x877B9E, dark: 0x867894)))
  private static let pastelColors = ThemeColors(
    accent: Color(light: 0x7054B4, dark: 0x7051B4),
    end: Color(light: 0x924E8F, dark: 0x914887),
    link: Color(light: 0x59408E, dark: 0xE1C4FF),
    selected: Color(light: 0xE7DBFF, dark: 0x49375E),
    sidebar: Color(light: 0xF2EDFE, dark: 0x2C253E),
    surface: Color(light: 0xFFFBFF, dark: 0x382D48),
    backdrop: Color(light: 0xFBF6FF, dark: 0x211B30),
    glow: Color(light: 0xE0CEFF, dark: 0x553B75),
    bloom: Color(light: 0xFFD1C1, dark: 0x63354B),
    highlight: Color(light: 0xF5AFD5, dark: 0xF7B9E0),
    graph: Color(light: 0xA38ADE, dark: 0xCCA9FF),
    ink: Color(light: 0x302443, dark: 0xFBF4FF),
    muted: Color(light: 0x635572, dark: 0xD4C5E2),
    jade: Color(light: 0x216C69, dark: 0x8CE4CE),
    slate: Color(light: 0x605685, dark: 0xC4C7F0),
    amber: Color(light: 0x86460B, dark: 0xFFC489),
    storage: ThemeSeries(
      secondary: Color(light: 0xF3A5BE, dark: 0xFFAEC9),
      warm: Color(light: 0xF4B184, dark: 0xFFC29C),
      cool: Color(light: 0x5CBFAB, dark: 0x86DAC7),
      tertiary: Color(light: 0x88B4E9, dark: 0xA5D0FF),
      bright: Color(light: 0xEAC66D, dark: 0xF8D988),
      deep: Color(light: 0xD7829A, dark: 0xE28BA2),
      soft: Color(light: 0xA7C99A, dark: 0xBBDDA2),
      pale: Color(light: 0x8781C5, dark: 0xA291F8),
      neutral: Color(light: 0xB8AECA, dark: 0x897D9D)))

  private static let rosewaterColors = ThemeColors(
    accent: Color(light: 0xA43863, dark: 0xAA365D),
    end: Color(light: 0x873855, dark: 0x86304D),
    link: Color(light: 0x8C2852, dark: 0xFFB4CD),
    selected: Color(light: 0xFAD9E2, dark: 0x612B42),
    sidebar: Color(light: 0xFAE9ED, dark: 0x321D29),
    surface: Color(light: 0xFFFBFA, dark: 0x402431),
    backdrop: Color(light: 0xFFF5F5, dark: 0x24141F),
    glow: Color(light: 0xF9CBD9, dark: 0x692C49),
    bloom: Color(light: 0xF7DFC3, dark: 0x673833),
    highlight: Color(light: 0xEC8DA6, dark: 0xFFA8C8),
    graph: Color(light: 0xD66D8C, dark: 0xF894B0),
    ink: Color(light: 0x3B1D2C, dark: 0xFFF0F3),
    muted: Color(light: 0x71485E, dark: 0xE0BCC9),
    jade: Color(light: 0x486B59, dark: 0xA4D9BA),
    slate: Color(light: 0x755769, dark: 0xE3C3D1),
    amber: Color(light: 0x884618, dark: 0xFFC18F),
    storage: ThemeSeries(
      secondary: Color(light: 0xAA78B5, dark: 0xD0A8DC),
      warm: Color(light: 0xF0A66B, dark: 0xF9AD80),
      cool: Color(light: 0x5AA698, dark: 0x76C9B1),
      tertiary: Color(light: 0x9A4674, dark: 0xDB7DA6),
      bright: Color(light: 0xECC070, dark: 0xF6D59A),
      deep: Color(light: 0xBE5357, dark: 0xE47772),
      soft: Color(light: 0x94B38A, dark: 0xA7D7A0),
      pale: Color(light: 0xCB92A7, dark: 0xF4B9C9),
      neutral: Color(light: 0xBBA2A8, dark: 0x967581)))

  private static let classicColors = ThemeColors(
    accent: Color(light: 0x1855AA, dark: 0x1658BB),
    end: Color(light: 0x1E4092, dark: 0x20439C),
    link: Color(light: 0x154587, dark: 0xA9D4FF),
    selected: Color(light: 0xCFDEF5, dark: 0x233F65),
    sidebar: Color(light: 0xE7EBF1, dark: 0x191D24),
    surface: Color(light: 0xFEFEFF, dark: 0x222831),
    backdrop: Color(light: 0xF3F5F8, dark: 0x111419),
    glow: Color(light: 0xD1DEF1, dark: 0x243145),
    bloom: Color(light: 0xE6E9EF, dark: 0x292E35),
    highlight: Color(light: 0x8FBCFA, dark: 0x99CAFF),
    graph: Color(light: 0x387BD9, dark: 0x66A5FF),
    ink: Color(light: 0x1B2534, dark: 0xF6F8FC),
    muted: Color(light: 0x445064, dark: 0xC0CAD9),
    jade: Color(light: 0x216852, dark: 0x75DFBE),
    slate: Color(light: 0x3F516C, dark: 0xB7C9DF),
    amber: Color(light: 0x8D4806, dark: 0xFFC47D),
    storage: ThemeSeries(
      secondary: Color(light: 0x64768F, dark: 0xA0B0C7),
      warm: Color(light: 0xD99030, dark: 0xF9B35D),
      cool: Color(light: 0x319F94, dark: 0x51C3AA),
      tertiary: Color(light: 0x835FB8, dark: 0xB798F9),
      bright: Color(light: 0xDDB440, dark: 0xF5D06F),
      deep: Color(light: 0xD86457, dark: 0xF29182),
      soft: Color(light: 0x73A65A, dark: 0x9ECD7E),
      pale: Color(light: 0x4CAACD, dark: 0x87DDEE),
      neutral: Color(light: 0x9BA7B7, dark: 0x737E8F)))

  private static let retroColors = ThemeColors(
    accent: Color(light: 0x9D4322, dark: 0xAA4923),
    end: Color(light: 0x833D1E, dark: 0x87341D),
    link: Color(light: 0x803718, dark: 0xFFBD84),
    selected: Color(light: 0xF2D2AA, dark: 0x623922),
    sidebar: Color(light: 0xEFE1C8, dark: 0x352B22),
    surface: Color(light: 0xFFF9EC, dark: 0x403329),
    backdrop: Color(light: 0xF9F1DB, dark: 0x241D18),
    glow: Color(light: 0xE8C28C, dark: 0x61412E),
    bloom: Color(light: 0xF5CF9F, dark: 0x513A21),
    highlight: Color(light: 0xF6BD70, dark: 0xF7C27B),
    graph: Color(light: 0xDB713B, dark: 0xFF9D61),
    ink: Color(light: 0x352719, dark: 0xFFF0D6),
    muted: Color(light: 0x68513B, dark: 0xDFC9A8),
    jade: Color(light: 0x12625B, dark: 0x8CD5BC),
    slate: Color(light: 0x594F41, dark: 0xCEBC9F),
    amber: Color(light: 0x8B4611, dark: 0xF8C275),
    storage: ThemeSeries(
      secondary: Color(light: 0xD8A633, dark: 0xF3C465),
      warm: Color(light: 0x989744, dark: 0xB6BB74),
      cool: Color(light: 0x328780, dark: 0x60BCA9),
      tertiary: Color(light: 0x5579A1, dark: 0x8DB5D8),
      bright: Color(light: 0x9270A3, dark: 0xBE93CE),
      deep: Color(light: 0xBC5142, dark: 0xE77F63),
      soft: Color(light: 0x6A9F72, dark: 0x90C790),
      pale: Color(light: 0xB58358, dark: 0xE0AE83),
      neutral: Color(light: 0xAA9680, dark: 0x99816A)))
}

/// Corresponding colors for a chart, its legend and the color samples in Settings.
struct ThemeSeries {
  let secondary, warm, cool, tertiary, bright, deep, soft, pale, neutral: Color
}

struct ThemeColors {
  let accent, end, link, selected, sidebar, surface, backdrop, glow, bloom, highlight, graph: Color
  var ink = Color(light: 0x13203A, dark: 0xF5F8FF)
  var muted = Color(light: 0x435471, dark: 0xBBCBE2)
  var jade = Color(light: 0x006B5D, dark: 0x5BDCC0)
  var slate = Color(light: 0x425A73, dark: 0xBCD0E5)
  var amber = Color(light: 0x934605, dark: 0xFFC27A)
  let storage: ThemeSeries
  var freeSpace: Color { surface.mix(with: storage.neutral, by: 0.38, in: .device) }
  var samples: [Color] { [graph, storage.secondary, storage.warm, storage.cool, storage.tertiary] }
  var gradient: LinearGradient {
    LinearGradient(colors: [accent, end], startPoint: .topLeading, endPoint: .bottomTrailing)
  }
}

/// Observation updates open windows and popovers in place without resetting
/// a workspace, its keyboard focus, scroll position, or an active operation.
@Observable final class ThemeSelection {
  static let shared = ThemeSelection()
  private let defaults: UserDefaults
  @ObservationIgnored private var observation: NSKeyValueObservation?
  private(set) var scheme: ColorScheme = .dark
  private(set) var light: ColorTheme {
    didSet { defaults.set(light.rawValue, forKey: "lightColorTheme") }
  }
  private(set) var dark: ColorTheme {
    didSet { defaults.set(dark.rawValue, forKey: "darkColorTheme") }
  }

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    // Keep an existing single-theme choice in the mode it was used in.
    let previous = defaults.string(forKey: "colorTheme").flatMap(ColorTheme.init(rawValue:))
    let mode = FloppyAppearance.load(from: defaults)
    let savedLight = defaults.string(forKey: "lightColorTheme")
    let savedDark = defaults.string(forKey: "darkColorTheme")
    let migrate = savedLight == nil && savedDark == nil && previous != nil
    light = savedLight.flatMap(ColorTheme.init(rawValue:))
      ?? (migrate && mode != .dark ? previous : nil) ?? .lightDefault
    dark = savedDark.flatMap(ColorTheme.init(rawValue:))
      ?? (migrate && mode != .light ? previous : nil) ?? .darkDefault
    if migrate {
      defaults.set(light.rawValue, forKey: "lightColorTheme")
      defaults.set(dark.rawValue, forKey: "darkColorTheme")
    }
  }

  var assignments: String { "Light theme, " + light.rawValue + ". Dark theme, " + dark.rawValue + "." }
  var theme: ColorTheme { theme(for: scheme) }
  func theme(for scheme: ColorScheme) -> ColorTheme { scheme == .dark ? dark : light }
  func select(_ theme: ColorTheme, for scheme: ColorScheme) {
    if scheme == .dark { dark = theme } else { light = theme }
  }
  func reset() {
    light = .lightDefault
    dark = .darkDefault
  }

  // Observe the application even when only the menu extra is running.
  // Updating the scheme never changes the user's System/Light/Dark setting.
  @MainActor func observeAppearance(of app: NSApplication) {
    guard observation == nil else { return }
    let update: @MainActor @Sendable (NSApplication) -> Void = { [weak self] app in
      let dark = app.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
      self?.scheme = dark ? .dark : .light
    }
    observation = app.observe(\.effectiveAppearance, options: [.initial, .new]) { app, _ in
      MainActor.assumeIsolated { update(app) }
    }
  }
}

/// Emerald artwork keeps its green accents alongside the multicolor storage charts.
enum EmeraldSeries {
  static let artwork = ThemeSeries(secondary: mint, warm: pine, cool: lime,
    tertiary: ice, bright: moss, deep: sea,
    soft: sage, pale: leaf, neutral: stone)

  static let fern = Color(light: 0x177348, dark: 0x33D682)
  static let mint = Color(light: 0x00866A, dark: 0x8DF5C4)
  static let pine = Color(light: 0x075948, dark: 0x239A73)
  static let lime = Color(light: 0x527719, dark: 0xB6E887)
  static let sea = Color(light: 0x006D70, dark: 0x50CEC5)
  static let sage = Color(light: 0x53735E, dark: 0x81AE97)
  static let leaf = Color(light: 0x308039, dark: 0x68CB5F)
  static let ice = Color(light: 0x386966, dark: 0xCEEFE4)
  static let moss = Color(light: 0x646D38, dark: 0x96AC5C)
  static let stone = Color(light: 0x778A83, dark: 0x657A72)
}

enum FloppyStyle {
  // Keep the original artwork accents independent of the multicolor storage key.
  static var artworkSeries: ThemeSeries? {
    switch ThemeSelection.shared.theme {
    case .emerald: EmeraldSeries.artwork
    case .ocean, .jade, .iris: nil
    default: colors.storage
    }
  }
  static var hasCustomSeries: Bool { artworkSeries != nil }
  static var colors: ThemeColors { ThemeSelection.shared.theme.colors }
  static var accent: Color { colors.accent }
  static var link: Color { colors.link }
  static var selected: Color { colors.selected }
  static var surface: Color { colors.surface }
  static var sidebar: Color { colors.sidebar }
  // Semantic colors remain recognizable across themes.
  static var jade: Color { colors.jade }
  static var slate: Color { colors.slate }
  static var amber: Color { colors.amber }
  static var canvas: Color { colors.backdrop }
  static var ink: Color { colors.ink }
  static var muted: Color { colors.muted }
  static var greenHighlight: Color { colors.highlight }
  static var greenMidtone: Color { artworkSeries?.cool ?? colors.jade }
  static var greenShadow: Color { colors.end }
  static var hairline: Color { ink.opacity(0.115) }
  static func rim(_ scheme: ColorScheme, primary: Bool = false) -> LinearGradient {
    let dark = scheme == .dark
    let light = Color.white.opacity(primary ? 0.55 : dark ? 0.43 : 0.98)
    let tint = primary ? Color.white : colors.highlight
    let edge = primary ? Color.white.opacity(0.12) : ink.opacity(dark ? 0.12 : 0.17)
    return LinearGradient(stops: [
      .init(color: light, location: 0),
      .init(color: tint.opacity(dark ? 0.24 : 0.46), location: 0.17),
      .init(color: edge, location: 0.34),
      .init(color: light.opacity(0.55), location: 0.52),
      .init(color: edge, location: 0.69),
      .init(color: tint.opacity(dark ? 0.28 : 0.49), location: 0.90),
      .init(color: light.opacity(0.82), location: 1)
    ], startPoint: .topLeading, endPoint: .bottomTrailing)
  }

  /// The white reflection stays on the lip, clear of labels and icons.
  static func reflection(_ scheme: ColorScheme, primary: Bool = false) -> LinearGradient {
    let dark = scheme == .dark
    return LinearGradient(stops: [
      .init(color: .white.opacity(primary ? 0.24 : dark ? 0.13 : 0.58), location: 0),
      .init(color: .white.opacity(primary ? 0.035 : dark ? 0.023 : 0.12), location: 0.14),
      .init(color: .clear, location: 0.36),
      .init(color: .clear, location: 0.76),
      .init(color: colors.highlight.opacity(primary ? 0.065 : dark ? 0.056 : 0.103), location: 0.965),
      .init(color: colors.end.opacity(dark ? 0.14 : 0.10), location: 1)
    ], startPoint: .top, endPoint: .bottom)
  }
  static func display(_ size: CGFloat = 29) -> Font {
    .system(size: size, weight: .semibold)
  }
  static func amount(_ size: CGFloat) -> Font {
    .system(size: size, weight: .semibold, design: .rounded)
  }
  static let response = Animation.spring(response: 0.30, dampingFraction: 0.88)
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
  static let artwork = loadMark("FloppyBird")
  static let small = loadMark("FloppySmall")
  private static func loadMark(_ name: String) -> NSImage {
    var url = Bundle.main.url(forResource: name, withExtension: "png")
    #if SWIFT_PACKAGE
      if url == nil { url = Bundle.module.url(forResource: name, withExtension: "png") }
    #endif
    return url.flatMap(NSImage.init(contentsOf:)) ?? NSApp.applicationIconImage
  }
  let size: CGFloat
  var body: some View {
    Image(nsImage: size < 32 ? Self.small : Self.artwork).renderingMode(.original)
      .resizable().interpolation(.high).scaledToFit().frame(width: size, height: size)
      .foregroundStyle(.primary)
      .accessibilityHidden(true)
  }
}

/// Resolve appearance in the hosted view itself. A menu extra can inherit the
/// menu bar's contrasting appearance, and the nonactivating ring has no scene.
private struct FloatingGlass: ViewModifier {
  let radius: CGFloat
  @Environment(\.accessibilityReduceTransparency) private var opaque
  @Environment(\.colorSchemeContrast) private var contrast

  func body(content: Content) -> some View {
    let choice = ThemeSelection.shared
    let palette = choice.theme.colors
    let black = choice.scheme == .dark && choice.theme == .emerald
    let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
    return content
      .foregroundStyle(palette.ink).tint(palette.link)
      .background {
        if !opaque && contrast != .increased {
          shape.fill(LinearGradient(stops: [
            .init(color: palette.highlight.opacity(black ? 0.075 : 0.19), location: 0),
            .init(color: .clear, location: 0.32),
            .init(color: .clear, location: 0.72),
            .init(color: palette.graph.opacity(black ? 0.042 : 0.095), location: 1)
          ], startPoint: .topLeading, endPoint: .bottomTrailing))
        }
      }
      .glassPlate(radius, tint: black ? palette.backdrop : palette.sidebar)
      .background(palette.backdrop, in: shape)
      .environment(\.colorScheme, choice.scheme)
  }
}

/// The pointer reflection is confined to the glass. It has no hit target of
/// its own, so moving between a button's label and icon never changes focus.
private struct GlassHover<S: InsettableShape>: ViewModifier {
  let shape: S
  @Local private var point: CGPoint?
  @Environment(\.isEnabled) private var enabled
  @Environment(\.colorScheme) private var scheme
  @ReducedMotion private var reduce: Bool
  let solid: Bool

  func body(content: Content) -> some View {
    content.overlay {
      if let point, enabled {
        if solid || reduce {
          shape.strokeBorder(FloppyStyle.link.opacity(0.72), lineWidth: 1.5)
            .allowsHitTesting(false)
        } else {
          GeometryReader { proxy in
            let center = UnitPoint(x: point.x / max(1, proxy.size.width), y: point.y / max(1, proxy.size.height))
            let radius = min(104, max(46, proxy.size.width * 0.52))
            shape.fill(RadialGradient(colors: [FloppyStyle.colors.highlight.opacity(scheme == .dark ? 0.07 : 0.09), .clear],
                                      center: center, startRadius: 0, endRadius: radius))
              .overlay(shape.strokeBorder(RadialGradient(colors: [.white, FloppyStyle.link.opacity(0.58), .clear],
                center: center, startRadius: 0, endRadius: radius * 1.25), lineWidth: 1.5))
          }.allowsHitTesting(false).accessibilityHidden(true)
        }
      }
    }
    .onContinuousHover { phase in
      switch phase {
      case .active(let location): point = solid || reduce ? .zero : location
      case .ended: point = nil
      }
    }
  }
}

private struct GlassPlate<S: InsettableShape>: ViewModifier {
  let shape: S
  let tint: Color
  let interactive: Bool
  @Environment(\.accessibilityReduceTransparency) private var opaque
  @Environment(\.colorSchemeContrast) private var contrast
  @Environment(\.colorScheme) private var scheme
  @Environment(\.isEnabled) private var enabled
  @ReducedMotion private var reduce: Bool

  @ViewBuilder func body(content: Content) -> some View {
    let solid = opaque || contrast == .increased
    let dark = scheme == .dark
    let glass = Glass.regular
    let plate = content
      .background {
        if solid {
          shape.fill(tint)
        } else {
          // Keep tint in the shape. Tinted system glass clears the whole
          // backing store in offscreen macOS snapshots.
          shape.fill(.linearGradient(colors: [
            tint.opacity(dark ? 0.95 : 0.91), tint.opacity(dark ? 0.75 : 0.64),
            tint.opacity(dark ? 0.9 : 0.84)
          ], startPoint: .topLeading, endPoint: .bottomTrailing))
            .glassEffect(interactive && enabled && !reduce ? glass.interactive() : glass, in: shape)
            .overlay(shape.fill(FloppyStyle.reflection(scheme)))
            .shadow(color: FloppyStyle.colors.end.opacity(dark ? 0.11 : 0.065), radius: 5, y: 2)
            .shadow(color: Color.black.opacity(dark ? 0.29 : 0.062), radius: interactive ? 4 : 9, y: 3)
        }
      }
      .overlay {
        if solid {
          shape.strokeBorder(FloppyStyle.ink.opacity(contrast == .increased ? 0.7 : 0.22),
                             lineWidth: contrast == .increased ? 1.5 : 1).allowsHitTesting(false)
        } else {
          shape.strokeBorder(FloppyStyle.rim(scheme)).allowsHitTesting(false)
        }
      }
    if interactive { plate.modifier(GlassHover(shape: shape, solid: solid)) }
    else { plate }
  }
}

private struct Surface: ViewModifier {
  @Environment(\.colorScheme) private var scheme
  @Environment(\.accessibilityReduceTransparency) private var opaque
  @Environment(\.colorSchemeContrast) var contrast
  let radius: CGFloat

  func body(content: Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
    let solid = contrast == .increased || opaque
    return content.background {
      shape.fill(FloppyStyle.surface)
        .overlay {
          if !solid {
            shape.fill(.linearGradient(colors: [FloppyStyle.colors.glow.opacity(scheme == .dark ? 0.18 : 0.10),
              .clear, FloppyStyle.colors.bloom.opacity(0.08)], startPoint: .topLeading, endPoint: .bottomTrailing))
              .overlay(shape.fill(FloppyStyle.reflection(scheme)).opacity(0.54))
          }
        }
        .shadow(color: Color.black.opacity(solid ? 0 : scheme == .dark ? 0.19 : 0.07), radius: 11, y: 4)
    }
    .overlay {
      if solid {
        shape.strokeBorder(FloppyStyle.ink.opacity(contrast == .increased ? 0.60 : 0.16)).allowsHitTesting(false)
      } else {
        shape.strokeBorder(FloppyStyle.rim(scheme)).allowsHitTesting(false)
      }
    }
  }
}

/// Keep one native scroll view alive during resizes so selection, focus and
/// scroll position survive. Only react when the document starts or stops fitting.
private struct FittingScroll: ViewModifier {
  @Local private var overflows = false

  func body(content: Content) -> some View {
    content
      .scrollBounceBehavior(.basedOnSize, axes: .vertical)
      .scrollIndicators(overflows ? .automatic : .never, axes: .vertical)
      .onScrollGeometryChange(for: Bool.self) { geometry in
        let height = geometry.contentSize.height + geometry.contentInsets.top + geometry.contentInsets.bottom
        return height > geometry.containerSize.height + 0.5
      } action: { _, value in
        overflows = value
      }
  }
}

extension View {
  func scrollWhenNeeded() -> some View { modifier(FittingScroll()) }

  func floatingGlass(_ radius: CGFloat) -> some View {
    modifier(FloatingGlass(radius: radius))
  }

  func glassPlate(_ radius: CGFloat = 15, tint: Color = FloppyStyle.surface,
                  interactive: Bool = false) -> some View {
    modifier(GlassPlate(shape: RoundedRectangle(cornerRadius: radius, style: .continuous),
                        tint: tint, interactive: interactive))
  }

  func glassDisc(tint: Color = FloppyStyle.surface, interactive: Bool = false) -> some View {
    modifier(GlassPlate(shape: Circle(), tint: tint, interactive: interactive))
  }

  func utilitySelector() -> some View {
    pickerStyle(.segmented).labelsHidden()
      .padding(3).glassPlate(11)
  }

  func card(_ radius: CGFloat = 14) -> some View { modifier(Surface(radius: radius)) }

  func sheetStyle() -> some View {
    tint(FloppyStyle.link).background(WorkspaceBackground()).scrollBounceBehavior(.basedOnSize, axes: [.vertical, .horizontal])
  }

  func listSurface() -> some View {
    scrollWhenNeeded().scrollContentBackground(.hidden).clipShape(
      RoundedRectangle(cornerRadius: 14)
    ).card(14)
  }

  func glassAction(primary: Bool = false) -> some View {
    buttonStyle(WorkspaceAction(primary: primary))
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
        LinearGradient(colors: [color.opacity(0.18), color.opacity(0.075)],
                       startPoint: .topLeading, endPoint: .bottomTrailing),
        in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
      .overlay(RoundedRectangle(cornerRadius: size * 0.28).strokeBorder(color.opacity(0.09)))
      .accessibilityHidden(true)
  }
}

struct UtilityTitle: View {
  let title: String
  let icon: String

  var body: some View {
    HStack(spacing: 9) {
      Tile(icon: icon, color: FloppyStyle.jade, size: 30)
      Text(title).font(.system(size: 19, weight: .semibold)).tracking(-0.4)
        .foregroundStyle(FloppyStyle.ink).lineLimit(1).minimumScaleFactor(0.84)
        .accessibilityAddTraits(.isHeader)
    }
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
        Text(title).font(.system(size: 15, weight: .semibold)).tracking(-0.2).foregroundStyle(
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
    @Environment(\.isFocused) private var focused
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
      configuration.label
        .contentShape(Rectangle())
        .background(
          FloppyStyle.colors.graph.opacity(
            !enabled ? 0 : configuration.isPressed ? 0.21 : ((over || focused) && !selected) ? 0.105 : 0),
          in: RoundedRectangle(cornerRadius: radius)
        )
        .overlay {
          if enabled && (focused || over) {
            RoundedRectangle(cornerRadius: radius)
              .strokeBorder(FloppyStyle.link.opacity(focused || contrast == .increased ? 0.85 : 0.20),
                            lineWidth: focused ? 2 : 1)
              .allowsHitTesting(false)
          }
        }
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
      let short = proxy.size.height < 370
      ScrollView {
        VStack(spacing: short ? 12 : 18) {
          Image(systemName: identity.icon)
            .font(.system(size: short ? 29 : 38, weight: .regular))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(identity.scene.palette.accent)
            .frame(width: short ? 64 : 86, height: short ? 64 : 86)
            .glassDisc(tint: FloppyStyle.surface)
            .shadow(color: FloppyStyle.accent.opacity(0.09), radius: 12, y: 4)
            .accessibilityHidden(true)
          VStack(spacing: 8) {
            Text(title).font(FloppyStyle.display(short ? 25 : 31))
              .foregroundStyle(FloppyStyle.ink).accessibilityAddTraits(.isHeader)
            Text(detail).font(.system(size: 14)).foregroundStyle(FloppyStyle.muted)
              .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
              .frame(maxWidth: 405)
          }.multilineTextAlignment(.center)
          ActionRows(spacing: 10) { actions }.controlSize(.large).padding(.top, 4)
        }
        .padding(16).frame(maxWidth: .infinity, minHeight: proxy.size.height)
      }.scrollWhenNeeded()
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
    .scrollWhenNeeded()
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
