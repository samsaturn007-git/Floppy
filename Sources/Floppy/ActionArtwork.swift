import SwiftUI

/// Small, resolution-independent illustrations for the three main file actions.
struct ActionArtwork: View {
  enum Kind {
    case copy, drive, restore

    var tint: Color {
      switch self {
      case .copy: FloppyStyle.colors.graph
      case .drive: FloppyStyle.greenMidtone
      case .restore: FloppyStyle.artworkSeries?.secondary ?? FloppyStyle.amber
      }
    }
  }
  let kind: Kind
  var raised = false
  @ReducedMotion private var reduce: Bool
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
              FloppyStyle.colors.highlight, FloppyStyle.accent,
            ],
            startPoint: .top, endPoint: .bottom)
        )
        .overlay(
          RoundedRectangle(cornerRadius: 5).strokeBorder(.white.opacity(0.4), lineWidth: 0.8)
        )
        .frame(width: 44, height: 26)
        .shadow(color: .black.opacity(0.14), radius: 1, y: -0.5)
        .scaleEffect(x: lifted ? 1.05 : 1, y: lifted ? 0.79 : 1, anchor: .bottom)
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
              FloppyStyle.greenMidtone, FloppyStyle.greenMidtone.mix(with: .white, by: 0.75, in: .device),
              FloppyStyle.greenShadow,
            ],
            startPoint: .topLeading, endPoint: .bottomTrailing)
        )
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.white.opacity(0.8)))
        .overlay(
          Image(systemName: "plus").font(.system(size: 15, weight: .bold))
            .foregroundStyle(FloppyStyle.colors.end)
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
            FloppyStyle.artworkSeries?.secondary ?? Color(rgb: 0xFFCA64),
            FloppyStyle.hasCustomSeries ? FloppyStyle.colors.end : Color(rgb: 0xD85A18),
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

  static func style(_ category: String, palette: ThemeColors = FloppyStyle.colors) -> (symbol: String, color: Color) {
    let series = palette.storage
    return switch category {
    case "Documents": ("doc.text.fill", series.cool)
    case "Images": ("photo.fill", series.bright)
    case "Videos": ("film.fill", series.secondary)
    case "Audio": ("music.note", series.soft)
    case "Archives": ("doc.zipper", series.tertiary)
    case "Installers": ("shippingbox.fill", series.warm)
    case "Developer": ("chevron.left.forwardslash.chevron.right", palette.graph)
    case "Caches & logs": ("clock.fill", series.deep)
    default: ("doc.fill", series.neutral)
    }
  }

  var body: some View {
    let mark = Self.style(category)
    Image(systemName: mark.symbol).symbolRenderingMode(.hierarchical)
      .foregroundStyle(mark.color).frame(width: 18).accessibilityHidden(true)
  }
}
