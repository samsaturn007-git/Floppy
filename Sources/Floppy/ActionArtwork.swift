import SwiftUI

/// Small, resolution-independent illustrations for the three main file actions.
struct ActionArtwork: View {
  enum Kind {
    case copy, drive, restore

    var tint: Color {
      switch self {
      case .copy: FloppyStyle.jade
      case .drive: Color(light: 0x2F64AF, dark: 0x78B8FF)
      case .restore: FloppyStyle.amber
      }
    }
  }
  let kind: Kind
  var raised = false
  @Environment(\.accessibilityReduceMotion) private var reduce
  private var lifted: Bool { raised && !reduce }

  var body: some View {
    Group {
      switch kind {
      case .copy: folder
      case .drive: drive
      case .restore: clock
      }
    }
    .frame(width: 50, height: 50)
    .shadow(color: .black.opacity(0.13), radius: 1.5, y: 1.6)
    .animation(reduce ? nil : FloppyStyle.response, value: raised)
    .accessibilityHidden(true)
  }

  private var folder: some View {
    ZStack(alignment: .bottom) {
      UnevenRoundedRectangle(
        topLeadingRadius: 4, bottomLeadingRadius: 4,
        bottomTrailingRadius: 4, topTrailingRadius: 6
      )
      .fill(FloppyStyle.accent)
      .frame(width: 42, height: 31)
      .overlay(alignment: .topLeading) {
        RoundedRectangle(cornerRadius: 4).fill(FloppyStyle.accent)
          .frame(width: 19, height: 10).offset(y: -4)
      }
      RoundedRectangle(cornerRadius: 3)
        .fill(
          .linearGradient(
            colors: [.white, .init(white: 0.84)], startPoint: .top, endPoint: .bottom)
        )
        .frame(width: 34, height: 28).rotationEffect(.degrees(lifted ? -10 : -4))
        .shadow(color: .black.opacity(0.18), radius: 1).offset(y: lifted ? -12 : -6)
      RoundedRectangle(cornerRadius: 3).fill(.white)
        .frame(width: 36, height: 28).rotationEffect(.degrees(lifted ? 9 : 3))
        .shadow(color: .black.opacity(0.14), radius: 1).offset(y: lifted ? -8 : -3)
      RoundedRectangle(cornerRadius: 5)
        .fill(
          .linearGradient(
            colors: [
              FloppyStyle.greenHighlight, FloppyStyle.greenShadow,
            ],
            startPoint: .top, endPoint: .bottom)
        )
        .overlay(
          RoundedRectangle(cornerRadius: 5).strokeBorder(.white.opacity(0.4), lineWidth: 0.8)
        )
        .frame(width: 44, height: 26)
        .shadow(color: .black.opacity(0.14), radius: 1, y: -0.5)
        .rotation3DEffect(.degrees(lifted ? -27 : -5), axis: (1, 0, 0), anchor: .bottom)
    }.offset(y: 2)
  }

  private var drive: some View {
    ZStack(alignment: .bottom) {
      RoundedRectangle(cornerRadius: 7)
        .fill(
          .linearGradient(
            colors: [.init(white: 0.38), .init(white: 0.16), .init(white: 0.36)],
            startPoint: .leading, endPoint: .trailing)
        )
        .frame(width: 39, height: 28)
      RoundedRectangle(cornerRadius: 7)
        .fill(
          .linearGradient(
            colors: [
              Color(rgb: 0x73ABEE), Color(rgb: 0xDAF2FF),
              Color(rgb: 0x4A89DC),
            ],
            startPoint: .topLeading, endPoint: .bottomTrailing)
        )
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.white.opacity(0.8)))
        .overlay(
          Image(systemName: "plus").font(.system(size: 15, weight: .bold))
            .foregroundStyle(Color(rgb: 0x225592))
        )
        .frame(width: 39, height: 31).offset(y: lifted ? -12 : -8)
      HStack(spacing: 10) {
        Capsule().fill(.black.opacity(0.85)).frame(width: 12, height: 3)
        Circle().fill(FloppyStyle.greenHighlight).frame(width: 3).shadow(
          color: FloppyStyle.jade, radius: lifted ? 4 : 1)
      }.padding(.bottom, 3)
    }
  }

  private var clock: some View {
    ZStack {
      Circle().fill(
        .linearGradient(
          colors: [
            Color(rgb: 0xFFCA64),
            Color(rgb: 0xD85A18),
          ],
          startPoint: .top, endPoint: .bottom)
      )
      .overlay(Circle().strokeBorder(.white.opacity(0.45)))
      Image(systemName: "clock.arrow.circlepath")
        .font(.system(size: 25, weight: .bold)).foregroundStyle(.white)
        .shadow(color: .black.opacity(0.35), radius: 1, y: 1)
        .rotationEffect(.degrees(lifted ? -22 : 0))
    }.frame(width: 40, height: 40)
  }
}

/// Use the same symbol and color in the scan legend, file table and copy review.
struct FileGlyph: View {
  let category: String

  static func style(_ category: String) -> (symbol: String, color: Color) {
    switch category {
    case "Documents": ("doc.text.fill", FloppyStyle.jade)
    case "Images": ("photo.fill", Color(light: 0xBB641F, dark: 0xF4AC67))
    case "Videos": ("film.fill", Color(light: 0x7957AF, dark: 0xC3A0FB))
    case "Audio": ("music.note", Color(light: 0xB34D68, dark: 0xF399B2))
    case "Archives": ("doc.zipper", FloppyStyle.amber)
    case "Installers": ("shippingbox.fill", FloppyStyle.slate)
    case "Developer":
      ("chevron.left.forwardslash.chevron.right", Color(light: 0x2E76B0, dark: 0x87C4F2))
    case "Caches & logs": ("clock.fill", FloppyStyle.muted)
    default: ("doc.fill", FloppyStyle.muted)
    }
  }

  var body: some View {
    let mark = Self.style(category)
    Image(systemName: mark.symbol).symbolRenderingMode(.hierarchical)
      .foregroundStyle(mark.color).frame(width: 18).accessibilityHidden(true)
  }
}
