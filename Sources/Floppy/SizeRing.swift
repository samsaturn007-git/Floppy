import Core
import SwiftUI

/// Each wedge describes a disjoint part of the supplied total. Never feed
/// overlapping review groups to this chart.
struct SizeWedge: Identifiable {
  let id: String
  let title: String
  let size: Int64
  // Keep category identity across theme changes, including a retained chart.
  enum Source { case disk(DiskGroup), fileType, used, free }
  let source: Source

  func color(in palette: ThemeColors) -> Color {
    switch source {
    case .disk(let group): group.color(in: palette)
    case .fileType: FileGlyph.style(id, palette: palette).color
    case .used: palette.graph
    case .free: palette.freeSpace
    }
  }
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
  @FocusState private var keyboard: Bool
  @Local private var pointer: String?
  @Environment(\.colorSchemeContrast) private var contrast
  @Environment(\.colorScheme) private var scheme
  @Environment(\.accessibilityReduceTransparency) private var opaque
  private var solid: Bool { opaque || contrast == .increased }

  // Paint the whole lower face before any top face. Drawing the sides
  // wedge-by-wedge would cover adjacent slices at the back of the ring.
  private func sides(depth: CGFloat, layout: RingLayout, colors: [Color]) -> some View {
    let shade = FloppyStyle.colors.end.mix(with: .black, by: scheme == .dark ? 0.76 : 0.56, in: .device)
    let stops = solid ? [0.42, 0.34] : [0.52, 0.18, 0.33, 0.12, 0.38, 0.25, 0.49]
    return Canvas { context, size in
      let bounds = CGRect(x: 0, y: 0, width: size.width, height: max(1, size.height - depth))
      let sections = colors.enumerated().map { index, color in
        let path = Sector(start: layout.bounds[index], end: layout.bounds[index + 1]).path(in: bounds)
        let side = Gradient(colors: stops.map { color.mix(with: shade, by: $0, in: .device) })
        return (path, GraphicsContext.Shading.linearGradient(side, startPoint: .zero,
                     endPoint: CGPoint(x: bounds.width, y: 0)))
      }
      for y in stride(from: depth, through: 0, by: -1) {
        for (path, color) in sections {
          context.fill(path.offsetBy(dx: 0, dy: y), with: color)
        }
      }
    }.allowsHitTesting(false).accessibilityHidden(true)
  }

  private func face(_ shape: Sector, color: Color, focus: Bool) -> some View {
    let light = color.mix(with: .white, by: scheme == .dark ? 0.34 : 0.27, in: .device)
    let shadow = color.mix(with: FloppyStyle.colors.end, by: 0.23, in: .device)
    let top = LinearGradient(stops: [
      .init(color: light, location: 0), .init(color: color, location: 0.25),
      .init(color: color, location: 0.51), .init(color: light, location: 0.66),
      .init(color: color, location: 0.81), .init(color: shadow, location: 1)
    ], startPoint: .topLeading, endPoint: .bottomTrailing)
    return shape.fill(solid ? AnyShapeStyle(color) : AnyShapeStyle(top))
      .overlay {
        if !solid {
          shape.stroke(FloppyStyle.rim(scheme, primary: true), lineWidth: 1.15)
          shape.stroke(.white.opacity(focus ? 0.34 : 0.13), lineWidth: 5).clipShape(shape)
        }
        if focus || contrast == .increased {
          shape.stroke(FloppyStyle.ink, lineWidth: focus ? 2.5 : 1)
          if focus && keyboard {
            shape.stroke(FloppyStyle.canvas, style: StrokeStyle(lineWidth: 1.25, dash: [4, 3]))
          }
        }
      }
      .opacity(highlight == nil || focus || solid ? 1 : 0.80)
      .offset(y: focus && !reduce ? -3 : 0)
      .zIndex(focus ? 1 : 0)
  }

  private func graph(width: CGFloat, height: CGFloat, depth: CGFloat, total: Double) -> some View {
    let palette = FloppyStyle.colors
    let colors = wedges.map { $0.color(in: palette) }
    let layout = RingLayout(weights: wedges.map(\.size), width: width, height: height, depth: depth)
    let active = wedges.first { $0.id == highlight } ?? (keyboard ? wedges.first : nil)
    return ZStack {
      if depth > 0 {
        Circle().fill(.radialGradient(colors: [palette.graph.opacity(solid ? 0 : 0.15), .clear],
                                      center: .center, startRadius: 0, endRadius: width * 0.48))
          .frame(width: width, height: width)
          .scaleEffect(x: 1, y: height / width).offset(y: depth)
          .frame(width: width, height: height + depth)
          .accessibilityHidden(true).allowsHitTesting(false)
        sides(depth: depth, layout: layout, colors: colors)
          .shadow(color: palette.end.opacity(solid ? 0 : 0.25), radius: width * 0.025, y: width * 0.026)
      }
      ZStack {
        ForEach(Array(wedges.enumerated()), id: \.element.id) { index, wedge in
          let shape = Sector(start: layout.bounds[index], end: layout.bounds[index + 1])
          let focus = active?.id == wedge.id
          face(shape, color: colors[index], focus: focus)
        }
        VStack(spacing: 2) {
          Text(active.map { bytes($0.size) } ?? value)
            .font(FloppyStyle.amount(min(32, width * 0.112))).tracking(-0.6).monospacedDigit()
            .foregroundStyle(FloppyStyle.ink)
          Text(active.map { $0.title + " · " + (Double($0.size) / total).formatted(.percent.precision(.fractionLength(1))) } ?? caption)
            .font(.system(size: width < 212 ? 11 : 12)).foregroundStyle(FloppyStyle.muted)
        }
        .lineLimit(1).minimumScaleFactor(0.65).frame(width: max(1, width * 0.57))
        .offset(y: depth * 0.44)
      }.frame(width: width, height: height).padding(.bottom, depth)
    }
    .frame(width: width, height: height + depth)
    .animation(reduce ? nil : .easeOut(duration: 0.11), value: highlight)
    .contentShape(Rectangle())
    .onContinuousHover { event in
      let hit: String?
      if case .active(let point) = event, let index = layout.index(at: point) { hit = wedges[index].id }
      else { hit = nil }
      if hit != pointer {
        if hit != nil || highlight == pointer { highlight = hit }
        pointer = hit
      }
    }
    .onTapGesture { point in
      if let index = layout.index(at: point) { select(wedges[index].id) }
    }
    // Keep keyboard navigation on the chart. The active sector draws focus
    // along its own outline instead of outlining the rectangular hit region.
    .focusable().focused($keyboard).focusEffectDisabled()
    .onChange(of: keyboard) {
      if keyboard && highlight == nil { highlight = wedges.first?.id }
      if !keyboard && pointer == nil { highlight = nil }
    }
    .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .return, .space]) { event in
      guard !wedges.isEmpty else { return .ignored }
      let index = wedges.firstIndex { $0.id == highlight } ?? 0
      if event.key == .return || event.key == .space { select(wedges[index].id) }
      else {
        let direction = event.key == .leftArrow || event.key == .upArrow ? -1 : 1
        let next = wedges[(index + direction + wedges.count) % wedges.count]
        highlight = next.id
        AccessibilityNotification.Announcement(next.title + ", " + bytes(next.size)).post()
      }
      return .handled
    }
    .accessibilityRepresentation {
      HStack {
        ForEach(wedges) { wedge in
          Button(wedge.title) { select(wedge.id) }
            .accessibilityValue(bytes(wedge.size) + ", " +
              (Double(wedge.size) / total).formatted(.percent.precision(.fractionLength(1))))
            .accessibilityHint("Open details for " + wedge.title)
        }
      }.accessibilityElement(children: .contain).accessibilityLabel(caption + ", " + value)
    }
  }

  var body: some View {
    GeometryReader { frame in
      let ratio = flat ? 1.0 : 0.61
      let width = max(1, min(frame.size.width - 14, (frame.size.height - 16) / (flat ? 1 : 0.70)))
      graph(width: width, height: width * ratio, depth: flat ? 0 : width * 0.09,
            total: max(1, wedges.reduce(0.0) { $0 + Double($1.size) }))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .onChange(of: wedges.map(\.id)) { pointer = nil; highlight = nil }
    .onChange(of: flat) { pointer = nil; highlight = nil }
  }
}

/// A single stationary hit surface for all segments. Project points on the
/// exposed front and inner walls back to the matching arc on the top face.
struct RingLayout {
  let bounds: [Double]
  let width, height, depth: CGFloat

  init(weights: [Int64], width: CGFloat, height: CGFloat, depth: CGFloat) {
    self.width = width
    self.height = height
    self.depth = depth
    let total = max(1, weights.reduce(0.0) { $0 + Double(max(0, $1)) })
    var edges = [0.0]
    for weight in weights { edges.append(edges.last! + Double(max(0, weight)) / total) }
    bounds = edges
  }

  func index(at point: CGPoint) -> Int? {
    guard width > 0, height > 0 else { return nil }
    let x = point.x * 2 / width - 1
    var y = point.y * 2 / height - 1
    let r = hypot(x, y)
    if r > 1 {
      guard abs(x) <= 1, y > 0 else { return nil }
      let edge = sqrt(max(0, 1 - x * x))
      guard y - edge <= 2 * depth / height else { return nil }
      y = edge
    } else if r < 0.67 {
      let edge = -sqrt(max(0, 0.67 * 0.67 - x * x))
      guard y - edge <= 2 * depth / height else { return nil }
      y = edge
    }
    let angle = atan2(x, -y) / (2 * .pi)
    let fraction = angle < 0 ? angle + 1 : angle
    return bounds.dropFirst().firstIndex { $0 > fraction }.map { $0 - 1 }
  }
}
