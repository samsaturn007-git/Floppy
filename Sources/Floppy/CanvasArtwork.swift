import SwiftUI

/// Static artwork for the wide and compact headers. Coordinates are relative to the banner.
struct CanvasArtwork: View {
  let scene: Scenery

  var body: some View {
    Canvas { context, size in
      guard size.width > 0, size.height > 0 else { return }
      let art = Drawing(context: context, size: size)
      switch scene {
      case .orbit: art.orbit()
      case .prism: art.prism()
      case .ribbons: art.ribbons()
      case .sky: art.sky()
      case .landscape: break
      }
    }
  }

  static func drawStars(_ context: GraphicsContext, size: CGSize, opacity: Double) {
    var stars = Path()
    for i in 1...150 {
      let x = CGFloat(i * 313 % 701) / 701
      let y = CGFloat(i * i * 31 % 503) / 503
      let d: CGFloat = i.isMultiple(of: 13) ? 2.1 : 1
      stars.addEllipse(
        in: CGRect(
          origin: CGPoint(x: x * size.width, y: y * size.height), size: CGSize(width: d, height: d))
      )
    }
    context.fill(stars, with: .color(.white.opacity(opacity)))
  }

  private struct Drawing {
    let context: GraphicsContext
    let size: CGSize
    func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
      CGPoint(x: x * size.width, y: y * size.height)
    }

    func wash(_ colors: [Int], from: CGPoint, to: CGPoint, path: Path? = nil) {
      context.fill(
        path ?? Path(CGRect(origin: .zero, size: size)),
        with: .linearGradient(
          Gradient(colors: colors.map(Color.init(rgb:))), startPoint: from,
          endPoint: to))
    }

    func orbit() {
      wash([0x10152C, 0x393073, 0x9268CA], from: point(0.42, 1), to: point(1, 0))
      CanvasArtwork.drawStars(context, size: size, opacity: 0.6)
      var system = context
      system.translateBy(x: size.width * 0.81, y: size.height * 0.5)
      system.rotate(by: .degrees(-19))
      let r = min(size.height * 0.32, size.width * 0.081)
      let globe = Path(ellipseIn: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r))
      for ring in [2.9, 2.25, 1.85, 1.55] {
        let track = Path(
          ellipseIn: CGRect(
            x: -r * ring, y: -r * ring * 0.19,
            width: 2 * r * ring, height: 0.38 * r * ring))
        system.stroke(track, with: .color(.white.opacity(0.56)), lineWidth: 0.75)
      }
      system.fill(
        globe,
        with: .radialGradient(
          Gradient(colors: [
            Color(rgb: 0xFFECBD), Color(rgb: 0xFF9C8C), Color(rgb: 0x953D82),
            Color(rgb: 0x242053),
          ]), center: CGPoint(x: r * 0.56, y: -r * 0.65),
          startRadius: 0, endRadius: r * 1.65))
      var front = Path()
      front.move(to: CGPoint(x: -r * 2.25, y: 0))
      front.addCurve(
        to: CGPoint(x: r * 2.25, y: 0),
        control1: CGPoint(x: -r * 2.25, y: r * 0.55),
        control2: CGPoint(x: r * 2.25, y: r * 0.55))
      system.stroke(front, with: .color(.white.opacity(0.9)), lineWidth: r * 0.065)
      system.fill(
        Path(
          ellipseIn: CGRect(
            x: r * 1.34, y: -r * 0.59, width: r * 0.39,
            height: r * 0.39)), with: .color(.white))
    }

    func ribbons() {
      wash([0x10485A, 0x27BCAB, 0xF1F8AE], from: point(0.6, 0.75), to: point(1, 0))
      for layer in 0..<4 {
        let t = CGFloat(layer) * 0.21
        var wave = Path()
        wave.move(to: point(0, 1))
        wave.addCurve(
          to: point(1, 0.04 + t), control1: point(0.65, -1.65 + t),
          control2: point(0.58 + t * 0.45, 1.85 + t))
        wave.addLine(to: point(1, 1))
        wave.closeSubpath()
        wash(
          [0x092944, 0x096875, 0x66E5BD], from: point(0.7 + t * 0.24, 1),
          to: point(0.85 + t * 0.24, 0.18), path: wave)
        context.stroke(wave, with: .color(.white.opacity(0.38)), lineWidth: 0.8)
      }
    }

    func prism() {
      wash([0x193464, 0x2761A5, 0x8CE8F6], from: point(0.6, 0.9), to: point(1, 0))
      let facets = [
        point(0.51, 0), point(0.72, 0), point(0.88, 0), point(1, 0),
        point(1, 0.41), point(1, 1), point(0.92, 1), point(0.76, 1),
        point(0.63, 1), point(0.51, 0),
      ]
      let center = point(0.82, 0.48)
      let colors = [
        0x457CBF, 0x233D84, 0xAAC7FF, 0xCAFFFF, 0x4DA4DE, 0x163B8B,
        0x29265F, 0x5277CC, 0x2961BF,
      ]
      for i in colors.indices {
        var facet = Path()
        facet.addLines([center, facets[i], facets[i + 1]])
        facet.closeSubpath()
        wash([colors[i], colors[(i + 2) % colors.count]], from: center, to: facets[i], path: facet)
        context.stroke(facet, with: .color(.white.opacity(0.17)), lineWidth: 0.8)
      }
    }

    func sky() {
      wash([0x2167AA, 0x85D8FF, 0xFFE7CF], from: point(0.75, 0), to: point(0.8, 1))
      let r = size.height * 0.16
      let sun = point(0.81, 0.39)
      context.fill(
        Path(ellipseIn: CGRect(x: sun.x - r, y: sun.y - r, width: 2 * r, height: 2 * r)),
        with: .color(Color(rgb: 0xFFF4CF)))
      for layer in 0..<3 {
        var bank = Path()
        for i in 0...24 {
          let x = CGFloat(i) / 24
          let radius = CGFloat(24 + (i * 31 + layer * 43) % 39) * size.height / 100
          let y = 0.63 + CGFloat(layer) * 0.2 + 0.16 * sin(x * 19 + CGFloat(layer))
          let p = point(x, y)
          bank.addEllipse(
            in: CGRect(x: p.x - radius, y: p.y, width: 2 * radius, height: 2 * radius))
        }
        wash(
          [0xFFF8F0, 0x97BDDE, 0x4673B6], from: point(0, 0.46 + CGFloat(layer) * 0.2),
          to: point(0, 1.05), path: bank)
      }
    }
  }
}
