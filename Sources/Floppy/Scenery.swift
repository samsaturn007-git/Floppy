import Core
import SwiftUI

enum Wallpaper: String, CaseIterable {
  case lake = "Lake"
  case grove = "Grove"
  case coast = "Coast"
  case peaks = "Peaks"
  case dunes = "Dunes"
  case city = "City"
  case wind = "Wind"
  case aurora = "Aurora"
  case rail = "Rail"
  case blossom = "Blossom"
  case harbor = "Harbor"

  // A few recent full-resolution panoramas suffice, even when visiting every page.
  private static let cache: NSCache<NSString, NSImage> = {
    let cache = NSCache<NSString, NSImage>()
    cache.countLimit = 4
    return cache
  }()

  var image: NSImage? {
    let key = rawValue as NSString
    if let image = Self.cache.object(forKey: key) { return image }
    var url = Bundle.main.url(forResource: rawValue, withExtension: "jpg")
    #if SWIFT_PACKAGE
      if url == nil { url = Bundle.module.url(forResource: rawValue, withExtension: "jpg") }
    #endif
    guard let url, let image = NSImage(contentsOf: url) else { return nil }
    Self.cache.setObject(image, forKey: key)
    return image
  }

  /// Vertical focal point in the original panorama. Short headers crop around this line.
  var horizon: CGFloat {
    switch self {
    case .lake, .peaks: 0.30
    case .city, .dunes: 0.36
    case .wind: 0.22
    case .blossom, .aurora: 0.52
    default: 0.48
    }
  }
}

enum Scenery: Hashable {
  case landscape(Wallpaper)
  case orbit, prism, sky, ribbons

  var palette: ScenePalette {
    switch self {
    case .landscape(.lake): ScenePalette(0x04241F, 0x006551, 0x85E699)
    case .landscape(.grove): ScenePalette(0x102D22, 0x456720, 0xB6DB78)
    case .landscape(.coast): ScenePalette(0x07263A, 0x076582, 0x7DDAF3)
    case .landscape(.peaks): ScenePalette(0x192446, 0x4654AD, 0xAABEFF)
    case .landscape(.dunes): ScenePalette(0x371D30, 0x94451C, 0xFFB37E)
    case .landscape(.city): ScenePalette(0x2B1C3E, 0x764199, 0xD6A6FF)
    case .landscape(.wind): ScenePalette(0x162D26, 0x805509, 0xFFD16F)
    case .landscape(.aurora): ScenePalette(0x071B39, 0x036969, 0x69E4CC)
    case .landscape(.rail): ScenePalette(0x351B24, 0xA13828, 0xFF9B85)
    case .landscape(.blossom): ScenePalette(0x301C38, 0x963866, 0xFFACCE)
    case .landscape(.harbor): ScenePalette(0x09263C, 0x126185, 0x7BCEFF)
    case .orbit: ScenePalette(0x111735, 0x5545AD, 0xB9ADFF)
    case .prism: ScenePalette(0x122442, 0x3856A9, 0x92C9FF)
    case .sky: ScenePalette(0x103251, 0x126185, 0x90DBFF)
    case .ribbons: ScenePalette(0x102F36, 0x146455, 0x8CEBD2)
    }
  }
}

struct ScenePalette {
  let shadow: Color
  let accent: Color
  let action: Color
  let highlight: Color

  init(_ shade: Int, _ light: Int, _ dark: Int) {
    shadow = Color(rgb: shade)
    action = FloppyStyle.hasCustomSeries ? FloppyStyle.accent : Color(rgb: light)
    accent = FloppyStyle.hasCustomSeries ? FloppyStyle.link : Color(light: light, dark: dark)
    highlight = FloppyStyle.hasCustomSeries ? FloppyStyle.colors.highlight : Color(rgb: dark)
  }
}

extension Color {
  init(rgb: Int) {
    self.init(
      .sRGB, red: Double(rgb >> 16) / 255, green: Double(rgb >> 8 & 255) / 255,
      blue: Double(rgb & 255) / 255)
  }
}

extension Page {
  var scenery: Scenery {
    switch self {
    case .overview: .landscape(.lake)
    case .spaceMap: .orbit
    case .clean: .landscape(.dunes)
    case .organize: .landscape(.grove)
    case .shared: .landscape(.coast)
    case .cloudDrive: .landscape(.peaks)
    case .activity: .landscape(.rail)
    case .deleted: .landscape(.blossom)
    case .apps: .landscape(.city)
    case .automations: .landscape(.wind)
    case .agents: .landscape(.aurora)
    }
  }
}

extension Location {
  var scenery: Scenery { vault ? .prism : sync ? .sky : .landscape(.harbor) }
}

struct BannerIdentity {
  let scene: Scenery
  let label: String
  let icon: String

  static func page(_ page: Page) -> Self {
    Self(scene: page.scenery, label: page.rawValue, icon: page.icon)
  }

  static func location(_ drive: Location, icon: String? = nil) -> Self {
    Self(scene: drive.scenery, label: drive.displayType, icon: icon ?? drive.symbol)
  }

  static let settings = Self(scene: .ribbons, label: "Settings", icon: "gearshape")
}
