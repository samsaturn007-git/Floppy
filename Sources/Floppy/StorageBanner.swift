import Core
import SwiftUI

struct StorageBanner: View {
  @EnvironmentObject var m: Model
  @Environment(\.colorScheme) var scheme
  var used: Int64 { max(0, m.capacity - m.free) }
  var fraction: Double { min(1, Double(used) / Double(max(1, m.capacity))) }

  var body: some View {
    GeometryReader { bounds in
      let width = bounds.size.width
      let artSize = min(width * 0.33, 202)
      ZStack(alignment: .leading) {
        LinearGradient(
          colors: scheme == .dark
            ? [Color.indigo.opacity(0.68), Color.blue.opacity(0.65)]
            : [
              Color(red: 0.22, green: 0.27, blue: 0.80), Color(red: 0.22, green: 0.42, blue: 0.98),
              Color(red: 0.32, green: 0.70, blue: 1),
            ],
          startPoint: .leading, endPoint: .trailing)
        FlightPath()
        Mascot(size: artSize)
          .shadow(color: .indigo.opacity(0.42), radius: 9, y: 10)
          .position(x: width * 0.785, y: bounds.size.height * 0.49)
        VStack(alignment: .leading, spacing: 0) {
          Label(fm.displayName(atPath: "/"), systemImage: "internaldrive.fill")
            .font(.system(size: 15, weight: .semibold)).lineLimit(1)
          if m.capacity > 0 {
            HStack(alignment: .firstTextBaseline, spacing: 9) {
              Text(bytes(m.free)).font(.system(size: 46, weight: .bold, design: .rounded))
              Text("available").font(.system(size: 17, weight: .medium)).opacity(0.90)
            }.lineLimit(1).minimumScaleFactor(0.63).padding(.vertical, 12)
            GeometryReader { bar in
              Capsule().fill(.white.opacity(0.24))
                .overlay(alignment: .leading) {
                  Rectangle().fill(.white).frame(width: bar.size.width * fraction)
                }.clipShape(Capsule())
            }.frame(height: 10).padding(.top, 6)
            HStack {
              Text("\(bytes(used)) of \(bytes(m.capacity)) used")
              Spacer()
              Text(fraction, format: .percent.precision(.fractionLength(0))).bold()
            }.lineLimit(1).minimumScaleFactor(0.8).padding(.top, 11)
          } else {
            Text("Storage unavailable").font(.title2.bold()).padding(.top, 16)
            Button("Refresh") { m.refresh() }.padding(.top, 10)
          }
        }.foregroundStyle(.white).frame(width: width * 0.49, alignment: .leading)
          .padding(.leading, width < 600 ? 20 : 30).accessibilityElement(children: .combine)
      }
      .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
      .shadow(color: FloppyStyle.blue.opacity(0.21), radius: 10, y: 6)
    }.frame(height: 213)
  }
}

// Normalized coordinates keep the clouds and trail behind the bird when resizing.
private struct FlightPath: View {
  var body: some View {
    Canvas { context, size in
      let w = size.width
      let h = size.height
      func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * w, y: y * h) }
      var trail = Path()
      trail.move(to: point(0.48, -0.05))
      trail.addCurve(
        to: point(0.59, 0.40), control1: point(0.59, 0.05), control2: point(0.65, 0.45))
      trail.addCurve(
        to: point(0.74, 0.55), control1: point(0.52, 0.33), control2: point(0.63, 0.11))
      context.stroke(
        trail, with: .color(.white.opacity(0.55)),
        style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [5, 6]))
      func bank(_ x: CGFloat, _ y: CGFloat, _ scale: CGFloat, _ opacity: Double) {
        var cloud = Path()
        let base = point(x, y)
        for (dx, dy, r): (CGFloat, CGFloat, CGFloat) in [
          (0, 0, 44), (68, -18, 60), (144, 4, 52), (222, -26, 73), (289, -50, 48),
        ] {
          cloud.addEllipse(
            in: CGRect(
              x: base.x + (dx - r) * scale, y: base.y + (dy - r) * scale, width: 2 * r * scale,
              height: 2 * r * scale))
        }
        context.fill(cloud, with: .color(.white.opacity(opacity)))
      }
      bank(0.60, 1.17, w / 800, 0.19)
      bank(0.74, 1.19, w / 790, 0.33)
      bank(0.88, 1.17, w / 800, 0.64)
      bank(0.973, 0.02, 0.65, 0.16)
      for (x, y, r): (CGFloat, CGFloat, CGFloat) in [
        (0.49, 0.29, 6), (0.66, 0.12, 8), (0.61, 0.71, 5), (0.94, 0.29, 9), (0.93, 0.70, 5),
      ] {
        let p = point(x, y)
        var star = Path()
        star.move(to: CGPoint(x: p.x, y: p.y - r))
        for (dx, dy): (CGFloat, CGFloat) in [(1, 0), (0, 1), (-1, 0), (0, -1)] {
          star.addQuadCurve(to: CGPoint(x: p.x + dx * r, y: p.y + dy * r), control: p)
        }
        context.fill(star, with: .color(.white.opacity(0.88)))
      }
    }.accessibilityHidden(true)
  }
}
