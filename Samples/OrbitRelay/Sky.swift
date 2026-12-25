import AppKit

// Bake an independent star field for each level. The game only opens the
// current sector's map and texture.
var seed: UInt64 = 5911
func randomUnit() -> Double {
  seed = seed &* 6_364_136_223_846_793_005 &+ 1
  return Double(seed >> 32) / 4_294_967_296
}
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
let width = 1155
let height = 908
for sector in 1...6 {
  let image = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
    samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
    bytesPerRow: width * 4, bitsPerPixel: 32)!
  let pixel = image.bitmapData!
  for y in 0..<height {
    let t = Double(y) / Double(height)
    for x in 0..<width {
      let u = Double(x) / Double(width)
      let band = (t - (0.79 - 0.55 * u + 0.09 * sin(7 * u + Double(sector)))) * 5.3
      let dust = exp(-band * band) * (0.75 + randomUnit() * 0.25 + 0.08 * cos(50 * u + 90 * t))
      let noise = randomUnit() * 5
      let i = 4 * (y * width + x)
      pixel[i] = UInt8(6 + noise + dust * (sector % 2 == 0 ? 21 : 40))
      pixel[i + 1] = UInt8(10 + noise + dust * (sector % 2 == 0 ? 45 : 19))
      pixel[i + 2] = UInt8(26 + noise + dust * (55 + Double(sector) * 3))
      pixel[i + 3] = 255
    }
  }
  for _ in 0..<2400 {
    let i = 4 * Int(randomUnit() * Double(width * height))
    let k = UInt8(70 + randomUnit() * 175)
    pixel[i] = k - 32
    pixel[i + 1] = k - 14
    pixel[i + 2] = k
  }
  try image.representation(using: .png, properties: [:])!.write(
    to: folder.appendingPathComponent("sector\(sector).png"))
}
