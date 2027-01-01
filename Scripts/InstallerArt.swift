import AppKit

// Finder uses the image's point size. Include both densities in a single TIFF.
let size = NSSize(width: 680, height: 428)
let image = NSImage(size: size)
let mark = NSImage(contentsOfFile: "Sources/Floppy/Resources/FloppyBird.png")!
func ink(_ rgb: Int, _ alpha: CGFloat = 1) -> NSColor {
  NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
          blue: CGFloat(rgb & 255) / 255, alpha: alpha)
}
func draw() {
  let canvas = NSRect(origin: .zero, size: size)
  NSGradient(colors: [ink(0x07342f), ink(0x021615), ink(0x041f1b)])!.draw(in: canvas, angle: -90)
  func glow(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ color: NSColor) {
    NSGradient(starting: color, ending: color.withAlphaComponent(0))!
      .draw(fromCenter: CGPoint(x: x, y: y), radius: 0, toCenter: CGPoint(x: x, y: y), radius: radius, options: [])
  }
  glow(340, 438, 290, ink(0x00e793, 0.2))
  glow(0, 130, 210, ink(0x04c698, 0.17))
  glow(670, 70, 255, ink(0x00d58c, 0.24))
  // Two intersecting ribbons, drawn as fine contours to stay sharp on Retina displays.
  for layer in 0..<2 {
    for i in 0...70 {
      let t = CGFloat(i) / 70
      let line = NSBezierPath()
      line.move(to: CGPoint(x: -4, y: layer == 0 ? 167 - 175*t : 64 - 93*t))
      if layer == 0 {
        line.curve(to: CGPoint(x: 685, y: 99 - 147*t),
          controlPoint1: CGPoint(x: 184, y: -75 + 143*t),
          controlPoint2: CGPoint(x: 395, y: 153 - 260*t))
      } else {
        line.curve(to: CGPoint(x: 685, y: 192 - 215*t),
          controlPoint1: CGPoint(x: 188, y: 155 - 188*t),
          controlPoint2: CGPoint(x: 465, y: -125 + 200*t))
      }
      ink(layer == 0 ? 0x23e6cb : 0x50ff9f, 0.38 * (1-t) + 0.035).setStroke()
      line.lineWidth = 0.68
      line.stroke()
    }
  }
  func label(_ text: String, y: CGFloat, font: NSFont, color: NSColor) {
    let attributed = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
    attributed.draw(at: CGPoint(x: (size.width - attributed.size().width) / 2, y: y))
  }
  let logo = NSRect(x: 316, y: 349, width: 48, height: 48)
  let tint = NSImage(size: logo.size, flipped: false) { rect in
    mark.draw(in: rect)
    ink(0x78ffc4).setFill()
    rect.fill(using: .sourceIn)
    return true
  }
  tint.draw(in: logo)
  label("Install Floppy", y: 299, font: .systemFont(ofSize: 34, weight: .bold), color: .white)
  label("Drag Floppy into the Applications folder.", y: 271,
        font: .systemFont(ofSize: 16, weight: .medium), color: ink(0xc1e6da))
  for x in [CGFloat(176), 504] {
    let rect = NSRect(x: x - 83, y: 81, width: 166, height: 158)
    let glass = NSBezierPath(roundedRect: rect, xRadius: 33, yRadius: 33)
    NSGradient(starting: ink(0xbaffe9, 0.15), ending: ink(0x73ffcd, 0.05))!.draw(in: glass, angle: -90)
    ink(0xc4ffed, 0.24).setStroke()
    glass.lineWidth = 1
    glass.stroke()
    // Finder draws black filenames over custom images even in dark mode.
    let label = NSBezierPath(roundedRect: NSRect(x: x - 67, y: 93, width: 134, height: 27),
                             xRadius: 13.5, yRadius: 13.5)
    ink(0xc4f9e5, 0.91).setFill()
    label.fill()
  }
  glow(340, 174, 65, ink(0x00ed95, 0.13))
  let arrow = NSBezierPath()
  arrow.move(to: CGPoint(x: 302, y: 174))
  arrow.line(to: CGPoint(x: 377, y: 174))
  arrow.move(to: CGPoint(x: 359, y: 192))
  arrow.line(to: CGPoint(x: 377, y: 174))
  arrow.line(to: CGPoint(x: 359, y: 156))
  arrow.lineCapStyle = .round
  arrow.lineJoinStyle = .round
  arrow.lineWidth = 5
  ink(0x78ffc4).setStroke()
  arrow.stroke()
}
for scale in [1, 2] {
  let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width)*scale,
    pixelsHigh: Int(size.height)*scale, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
    isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
  rep.size = size
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
  draw()
  NSGraphicsContext.restoreGraphicsState()
  image.addRepresentation(rep)
}
try image.tiffRepresentation!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
