import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments[1])
let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
  CGColor(
    colorSpace: rgb,
    components: [
      CGFloat(hex >> 16) / 255, CGFloat(hex >> 8 & 255) / 255, CGFloat(hex & 255) / 255, alpha,
    ])!
}

// The folded wing and tail use matching quarter circles on an 18-point grid.
func bird(in c: CGContext, ink: CGColor, weight: CGFloat) {
  let wing = CGMutablePath()
  wing.move(to: CGPoint(x: 1.75, y: 6))
  wing.addLine(to: CGPoint(x: 6.25, y: 6))
  wing.addArc(
    center: CGPoint(x: 6.25, y: 11), radius: 5, startAngle: -.pi / 2, endAngle: 0, clockwise: false)
  wing.addLine(to: CGPoint(x: 6.75, y: 11))
  wing.addArc(
    center: CGPoint(x: 6.75, y: 6), radius: 5, startAngle: .pi / 2, endAngle: .pi, clockwise: false)
  wing.closeSubpath()

  let body = CGMutablePath()
  body.move(to: CGPoint(x: 6.75, y: 6))
  body.addCurve(
    to: CGPoint(x: 14.4, y: 3.4), control1: CGPoint(x: 7.23, y: 2.17),
    control2: CGPoint(x: 11.55, y: 0.55))
  body.addLine(to: CGPoint(x: 16.75, y: 5.75))
  body.addLine(to: CGPoint(x: 15.25, y: 7.25))
  body.addLine(to: CGPoint(x: 15.25, y: 8.25))
  body.addArc(
    center: CGPoint(x: 7.5, y: 8.25), radius: 7.75, startAngle: 0, endAngle: .pi / 2,
    clockwise: false)
  body.addLine(to: CGPoint(x: 1.75, y: 16))
  body.addArc(
    center: CGPoint(x: 6.75, y: 16), radius: 5, startAngle: .pi, endAngle: 1.5 * .pi,
    clockwise: false)
  c.setLineWidth(weight)
  c.setLineJoin(.round)
  c.setStrokeColor(ink)
  c.addPath(body)
  c.addPath(wing)
  c.strokePath()
  c.setFillColor(ink)
  c.fillEllipse(in: CGRect(x: 10.5, y: 4.75, width: 1.65, height: 1.65))
}

func dock(in c: CGContext, size: Int) {
  // Continuous corners on a 512-point macOS icon canvas.
  let tile = CGMutablePath()
  tile.move(to: CGPoint(x: 256, y: 48))
  var rotation = CGAffineTransform.identity
  for _ in 0..<4 {
    tile.addCurve(
      to: CGPoint(x: 435, y: 77), control1: CGPoint(x: 367, y: 48),
      control2: CGPoint(x: 403, y: 45), transform: rotation)
    tile.addCurve(
      to: CGPoint(x: 464, y: 256), control1: CGPoint(x: 467, y: 109),
      control2: CGPoint(x: 464, y: 145), transform: rotation)
    rotation = rotation.concatenating(CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 512, ty: 0))
  }
  tile.closeSubpath()
  c.saveGState()
  let scale = CGFloat(size) / 512
  c.setShadow(offset: CGSize(width: 0, height: -5 * scale), blur: 9 * scale, color: color(0, 0.27))
  c.addPath(tile)
  c.setFillColor(color(0x171f1c))
  c.fillPath()
  c.restoreGState()

  let colors = [0x0A2321, 0x051312]
  let ink = 0xFFFFFF
  c.saveGState()
  c.addPath(tile)
  c.clip()
  c.drawLinearGradient(
    CGGradient(colorsSpace: rgb, colors: colors.map { color($0) } as CFArray, locations: nil)!,
    start: CGPoint(x: 256, y: 48), end: CGPoint(x: 256, y: 464), options: [])
  c.addPath(tile)
  c.setStrokeColor(color(0xFFFFFF, 0.3))
  c.setLineWidth(4)
  c.strokePath()
  c.restoreGState()
  let side: CGFloat = size <= 32 ? 332 : 300
  c.translateBy(x: 256 - side / 2, y: 256 - side / 2)
  c.scaleBy(x: side / 18, y: side / 18)
  bird(in: c, ink: color(ink), weight: size <= 32 ? 1.85 : 1.55)
}

func png(_ size: Int, ink: Int? = nil) -> Data {
  let c = CGContext(
    data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
    space: rgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  c.translateBy(x: 0, y: CGFloat(size))
  let scale = CGFloat(size) / (ink == nil ? 512 : 18)
  c.scaleBy(x: scale, y: -scale)
  if let ink {
    bird(in: c, ink: color(ink), weight: 1.5)
  } else {
    dock(in: c, size: size)
  }
  return NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
}
for n in [16, 32, 128, 256, 512] {
  for scale in [1, 2] {
    let name = "Floppy.iconset/icon_\(n)x\(n)" + (scale == 2 ? "@2x" : "") + ".png"
    try png(n * scale).write(to: output.appendingPathComponent(name))
  }
}
try png(1024, ink: 0x168274).write(to: output.appendingPathComponent("FloppyBird.png"))
try png(64, ink: 0xE6F0EB).write(to: output.appendingPathComponent("Reader.png"))

// Keep SwiftPM and the standalone HTML usable without running the release build.
if CommandLine.arguments.contains("--update") {
  let bird = URL(fileURLWithPath: "Sources/Floppy/Resources/FloppyBird.png")
  try Data(contentsOf: output.appendingPathComponent("FloppyBird.png")).write(
    to: bird, options: .atomic)
  let reader = URL(fileURLWithPath: "Companion/Floppy-Recovery.html")
  var html = try String(contentsOf: reader, encoding: .utf8)
  let embedded = try Data(contentsOf: output.appendingPathComponent("Reader.png"))
    .base64EncodedString()
  guard let start = html.range(of: #"const markURL=URL.createObjectURL(new Blob([decode(""#),
    let end = html.range(of: #"")],{type:"image/png"}));"#, range: start.upperBound..<html.endIndex)
  else { fatalError("Missing recovery reader mark") }
  html.replaceSubrange(start.upperBound..<end.lowerBound, with: embedded)
  try html.write(to: reader, atomically: true, encoding: .utf8)
}
