import AppKit

// Compile the supplied light/dark artwork sheet into platform icon sizes.
// All source rectangles use pixel coordinates from the top left of the sheet.
let output = URL(fileURLWithPath: CommandLine.arguments[1])
let sheet = NSBitmapImageRep(data: try Data(contentsOf: URL(fileURLWithPath: "Docs/Media/Floppy-Brand.png")))!.cgImage!
precondition(sheet.width == 1700 && sheet.height == 1300)
func sprite(_ x: Int, _ y: Int, _ w: Int, _ h: Int) -> CGImage {
  sheet.cropping(to: CGRect(x: x, y: y, width: w, height: h))!
}
let full = sprite(1230, 130, 220, 220)
let face = sprite(1230, 400, 90, 90)
func png(_ image: CGImage) -> Data {
  NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
}
func icon(_ size: Int, dock: Bool = false, compact: Bool = false) -> Data {
  let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  let inset = dock ? (CGFloat(size) * 0.09).rounded() : 0
  let frame = CGRect(x: 0, y: 0, width: size, height: size).insetBy(dx: inset, dy: inset)
  let small = compact || size <= 48
  let radius = frame.width * (small ? 0.21 : 0.22)
  let path = CGPath(roundedRect: frame, cornerWidth: radius, cornerHeight: radius, transform: nil)
  if dock {
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -inset / 8), blur: inset / 3,
      color: CGColor(gray: 0, alpha: 0.24))
    context.setFillColor(CGColor(gray: 1, alpha: 1))
    context.addPath(path)
    context.fillPath()
    context.restoreGState()
  }
  context.addPath(path)
  context.clip()
  context.interpolationQuality = .high
  context.draw(small ? face : full, in: frame)
  return png(context.makeImage()!)
}
let manager = FileManager.default
try manager.createDirectory(at: output.appendingPathComponent("Floppy.iconset"), withIntermediateDirectories: true)
for n in [16, 32, 128, 256, 512] {
  for scale in [1, 2] {
    let name = "Floppy.iconset/icon_\(n)x\(n)" + (scale == 2 ? "@2x" : "") + ".png"
    try icon(n * scale, dock: true).write(to: output.appendingPathComponent(name))
  }
}
if CommandLine.arguments.contains("--update") {
  func write(_ data: Data, _ path: String) throws {
    try data.write(to: URL(fileURLWithPath: path), options: .atomic)
  }
  try write(icon(256), "Windows/artwork/icon.png")
  for n in [16, 32, 48] { try write(icon(n), "Windows/artwork/icon-\(n).png") }
  try write(icon(256), "Sources/Floppy/Resources/FloppyBird.png")
  try write(icon(90, compact: true), "Sources/Floppy/Resources/FloppySmall.png")
  try write(icon(90, compact: true), "Website/floppy.png")
  for (name, offset) in [("Light", 0), ("Dark", 650)] {
    try write(png(sprite(0, offset + 92, 1200, 455)), "Docs/Media/Floppy-\(name).png")
  }
  let reader = URL(fileURLWithPath: "Companion/Floppy-Recovery.html")
  var html = try String(contentsOf: reader, encoding: .utf8)
  let embedded = icon(112).base64EncodedString()
  guard let start = html.range(of: #"const markURL=URL.createObjectURL(new Blob([decode(""#),
    let end = html.range(of: #"")],{type:"image/png"}));"#, range: start.upperBound..<html.endIndex)
  else { fatalError("Missing recovery reader mark") }
  html.replaceSubrange(start.upperBound..<end.lowerBound, with: embedded)
  try html.write(to: reader, atomically: true, encoding: .utf8)
}
