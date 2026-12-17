import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments[1])
func color(_ v: Int) -> NSColor {
  NSColor(
    srgbRed: CGFloat(v >> 16) / 255, green: CGFloat((v >> 8) & 255) / 255,
    blue: CGFloat(v & 255) / 255, alpha: 1)
}
func rect(
  _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat, _ colors: [Int],
  angle: CGFloat = 90
) {
  let p = NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r)
  if colors.count > 1 {
    NSGradient(colors: colors.map(color))!.draw(in: p, angle: angle)
  } else {
    color(colors[0]).setFill()
    p.fill()
  }
}
func png(_ path: String, _ width: Int, _ height: Int, _ draw: () -> Void) {
  let bitmap = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
    samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
    bitsPerPixel: 0)!
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
  draw()
  NSGraphicsContext.restoreGraphicsState()
  try! bitmap.representation(using: .png, properties: [:])!.write(
    to: output.appendingPathComponent(path))
}

let bird = NSImage(contentsOfFile: "Sources/Floppy/Resources/FloppyBird.png")!
func icon() {
  let shadow = NSShadow()
  shadow.shadowColor = color(0x163986).withAlphaComponent(0.32)
  shadow.shadowBlurRadius = 24
  shadow.shadowOffset = NSSize(width: 0, height: -14)
  NSGraphicsContext.saveGraphicsState()
  shadow.set()
  rect(96, 96, 832, 832, 190, [0x5382e1])
  NSGraphicsContext.restoreGraphicsState()
  rect(96, 100, 832, 828, 190, [0x80b1ff, 0xf9feff], angle: 115)
  rect(102, 110, 820, 812, 184, [0x91bfff, 0xd9edff, 0xf4fbff], angle: 115)
  NSGraphicsContext.current?.imageInterpolation = .high
  shadow.shadowBlurRadius = 28
  shadow.shadowOffset = NSSize(width: 8, height: -24)
  shadow.set()
  bird.draw(in: NSRect(x: 110, y: 92, width: 804, height: 804))
}
for n in [16, 32, 128, 256, 512] {
  for scale in [1, 2] {
    let size = n * scale
    png("Floppy.iconset/icon_\(n)x\(n)" + (scale == 2 ? "@2x" : "") + ".png", size, size) {
      NSGraphicsContext.current!.cgContext.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
      icon()
    }
  }
}
