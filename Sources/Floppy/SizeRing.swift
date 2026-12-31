import Core
import SwiftUI

/// Each wedge describes a disjoint part of the supplied total. Never feed
/// overlapping review groups to this chart.
struct SizeWedge: Identifiable {
  let id: String
  let title: String
  let size: Int64
  let color: Color
}

private struct Sector: Shape {
  let start, end: Double

  func path(in rect: CGRect) -> Path {
    let radius = rect.width * 0.5
    guard radius > 0, end > start else { return Path() }
    let full = end - start >= 0.999999
    let gap = full ? 0 : min(0.015, (end - start) * 0.65)
    let a = start * 2 * .pi - .pi / 2 + gap
    let b = end * 2 * .pi - .pi / 2 - gap
    let center = CGPoint(x: rect.midX, y: rect.midY)
    let inner = radius * 0.67
    let corner = full ? 0 : min(radius * 0.048, inner * (b - a) * 0.32)
    func p(_ r: Double, _ theta: Double) -> CGPoint {
      CGPoint(x: center.x + r * cos(theta), y: center.y + r * sin(theta))
    }
    var path = Path()
    path.move(to: p(radius - corner, a))
    path.addQuadCurve(to: p(radius, a + corner / radius), control: p(radius, a))
    path.addArc(center: center, radius: radius, startAngle: .radians(a + corner / radius),
                endAngle: .radians(b - corner / radius), clockwise: false)
    path.addQuadCurve(to: p(radius - corner, b), control: p(radius, b))
    path.addLine(to: p(inner + corner, b))
    path.addQuadCurve(to: p(inner, b - corner / inner), control: p(inner, b))
    path.addArc(center: center, radius: inner, startAngle: .radians(b - corner / inner),
                endAngle: .radians(a + corner / inner), clockwise: true)
    path.addQuadCurve(to: p(inner + corner, a), control: p(inner, a))
    path.closeSubpath()
    return path.applying(CGAffineTransform(translationX: 0, y: rect.midY)
      .scaledBy(x: 1, y: rect.height / rect.width).translatedBy(x: 0, y: -rect.midY))
  }
}

struct SizeRing: View {
  let wedges: [SizeWedge]
  let value: String
  let caption: String
  @Binding var highlight: String?
  let select: (String) -> Void
  @AppStorage("flatStorageChart") private var flat = false
  @ReducedMotion private var reduce: Bool

  // Paint the whole lower face before any top face. Drawing the sides
  // wedge-by-wedge would cover adjacent slices at the back of the ring.
  private func sides(depth: CGFloat, total: Double) -> some View {
    Canvas { context, size in
      let bounds = CGRect(x: 0, y: 0, width: size.width, height: max(1, size.height - depth))
      var offset = 0.0
      let sections = wedges.map { wedge in
        let end = offset + Double(wedge.size) / total
        let path = Sector(start: offset, end: end).path(in: bounds)
        offset = end
        return (path, wedge.color.mix(with: .black, by: 0.30, in: .device))
      }
      for y in stride(from: depth, through: 0, by: -1) {
        for (path, color) in sections {
          context.fill(path.offsetBy(dx: 0, dy: y), with: .color(color))
        }
      }
    }.allowsHitTesting(false)
  }

  var body: some View {
    GeometryReader { frame in
      let available = max(1, frame.size.height - 35)
      let ratio = flat ? 1.0 : 0.6
      let width = max(1, min(frame.size.width - 12, available / (flat ? 1 : 0.69)))
      let height = width * ratio
      let depth = flat ? 0 : width * 0.09
      let total = Double(max(1, wedges.reduce(0) { $0 + $1.size }))
      let active = wedges.first { $0.id == highlight }
      VStack(spacing: 6) {
        ZStack {
          ForEach(wedges) { wedge in
            let offset = Double(wedges.prefix { $0.id != wedge.id }.reduce(0) { $0 + $1.size })
            let shape = Sector(start: offset / total, end: (offset + Double(wedge.size)) / total)
            let focus = highlight == wedge.id
            shape.fill(wedge.color.gradient)
              .contentShape(shape)
              .opacity(highlight == nil || focus ? 1 : 0.82)
              .offset(y: focus && !reduce ? -4 : 0)
              .onHover { inside in
                if inside { highlight = wedge.id } else if focus { highlight = nil }
              }
              .onTapGesture { select(wedge.id) }
              .help(wedge.title + " · " + bytes(wedge.size))
              .accessibilityLabel(wedge.title)
              .accessibilityValue(bytes(wedge.size))
              .accessibilityAddTraits(.isButton)
              .accessibilityAction { select(wedge.id) }
          }
          VStack(spacing: 1) {
            Text(active.map { bytes($0.size) } ?? value)
              .font(FloppyStyle.amount(min(32, width * 0.115))).tracking(-0.6)
            Text(active?.title ?? caption)
              .font(.system(size: width < 212 ? 11 : 12)).foregroundStyle(FloppyStyle.muted)
          }
          .lineLimit(1).minimumScaleFactor(0.72).frame(width: max(1, width * 0.56))
          .offset(y: depth * 0.5).allowsHitTesting(false).accessibilityElement(children: .combine)
        }
        .frame(width: max(1, width), height: max(1, height))
        .padding(.bottom, depth)
        .background {
          if depth > 0 { sides(depth: depth, total: total) }
        }
        .frame(maxHeight: .infinity)
        .animation(reduce ? nil : .easeOut(duration: 0.15), value: highlight)
        Picker("Chart perspective", selection: $flat) {
          Text("3D").tag(false)
          Text("Flat").tag(true)
        }.pickerStyle(.segmented).labelsHidden().frame(width: 99).controlSize(.small)
      }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }.onChange(of: wedges.map(\.id)) { highlight = nil }
  }
}
