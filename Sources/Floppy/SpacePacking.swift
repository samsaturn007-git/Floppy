import Foundation

/// Pack a small set of disks without changing their relative areas. Input order is preserved.
enum SpacePacking {
  static func frames(_ weights: [Int64], in size: CGSize) -> [CGRect] {
    guard let largest = weights.max(), largest > 0, size.width > 0, size.height > 0 else {
      return []
    }
    let radii = weights.map { sqrt(Double(max(0, $0)) / Double(largest)) }
    let order = weights.indices.sorted { weights[$0] > weights[$1] }
    let gap = 0.075
    var centers = Array(repeating: CGPoint.zero, count: weights.count)
    var placed = [Int]()
    let aspect = max(0.65, min(1.6, size.width / size.height))
    for i in order {
      var best = Double.infinity
      func consider(_ x: Double, _ y: Double) {
        let score = x * x / aspect + y * y * aspect
        guard score < best else { return }
        for j in placed {
          let dx = x - centers[j].x
          let dy = y - centers[j].y
          let span = radii[i] + radii[j] + gap
          if dx * dx + dy * dy < span * span - 1e-8 { return }
        }
        best = score
        centers[i] = CGPoint(x: x, y: y)
      }
      for (index, j) in placed.enumerated() {
        let a = centers[j]
        let r = radii[i] + radii[j] + gap
        // Cardinal positions also handle one previous disk and nearly collinear layouts.
        consider(a.x + r, a.y)
        consider(a.x, a.y + r)
        consider(a.x - r, a.y)
        consider(a.x, a.y - r)
        for k in placed.prefix(index) {
          let dx = centers[k].x - a.x
          let dy = centers[k].y - a.y
          let d = hypot(dx, dy)
          let s = radii[i] + radii[k] + gap
          guard d <= r + s else { continue }
          // The two intersections are tangent to both existing circles.
          let t = (r * r - s * s + d * d) / (2 * d)
          let h = sqrt(max(0, r * r - t * t))
          let x = a.x + dx * t / d
          let y = a.y + dy * t / d
          consider(x - dy * h / d, y + dx * h / d)
          consider(x + dy * h / d, y - dx * h / d)
        }
      }
      placed.append(i)
    }

    // Pick an orientation that makes good use of this particular window.
    var scale = 0.0
    var result = [CGRect]()
    for step in 0..<36 {
      let angle = Double(step) * .pi / 36
      let c = cos(angle)
      let s = sin(angle)
      let rects = centers.indices.map { i in
        let p = centers[i]
        let r = radii[i]
        return CGRect(
          x: p.x * c - p.y * s - r, y: p.x * s + p.y * c - r,
          width: 2 * r, height: 2 * r)
      }
      let bounds = rects.reduce(CGRect.null) { $0.union($1) }
      let fit = min(size.width / bounds.width, size.height / bounds.height)
      if fit > scale {
        scale = fit
        result = rects.map {
          CGRect(
            x: size.width / 2 + ($0.minX - bounds.midX) * fit,
            y: size.height / 2 + ($0.minY - bounds.midY) * fit,
            width: $0.width * fit, height: $0.height * fit)
        }
      }
    }
    return result
  }
}
