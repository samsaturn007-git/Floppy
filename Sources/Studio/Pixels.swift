import AppKit
import Core
import CoreImage
import ImageIO
import UniformTypeIdentifiers
import Vision

let invalidImage = Problem(
  "Could not decode this image. Use a supported image up to 48 megapixels.")
let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
let renderer = CIContext(options: [.cacheIntermediates: false])

func canvas(_ w: Int, _ h: Int, alpha: Bool = false) throws -> CGContext {
  guard w > 0, h > 0, w <= 16384, h <= 16384, w <= 48_000_000 / h,
    let c = CGContext(
      data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: rgb,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
  else { throw invalidImage }
  if !alpha {
    c.setFillColor(gray: 1, alpha: 1)
    c.fill(CGRect(x: 0, y: 0, width: w, height: h))
  }
  c.interpolationQuality = .high
  return c
}
func readImage(_ url: URL, edge: Int = 8192) throws -> CGImage {
  guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
    CGImageSourceGetStatus(src) == .statusComplete,
    let type = CGImageSourceGetType(src) as String?,
    [UTType.jpeg, .png, .heic, .heif, .webP, .tiff, .gif].contains(where: { $0.identifier == type }
    ),
    let info = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
    let w = info[kCGImagePropertyPixelWidth] as? Int,
    let h = info[kCGImagePropertyPixelHeight] as? Int,
    w > 0, h > 0, w <= 48_000_000 / h,
    let im = CGImageSourceCreateThumbnailAtIndex(
      src, 0,
      [
        kCGImageSourceThumbnailMaxPixelSize: min(max(w, h), edge),
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceCreateThumbnailFromImageAlways: true,
      ] as CFDictionary)
  else { throw invalidImage }
  return im
}
func fit(_ size: CGSize, _ box: CGRect, fill: Bool = false) -> CGRect {
  let sx = box.width / size.width
  let sy = box.height / size.height
  let factor = fill ? max(sx, sy) : min(sx, sy)
  let w = size.width * factor
  let h = size.height * factor
  return CGRect(x: box.midX - w / 2, y: box.midY - h / 2, width: w, height: h)
}
extension CGImage {
  var size: CGSize { CGSize(width: width, height: height) }
}
func label(
  _ c: CGContext, _ text: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat,
  maxWidth: CGFloat = 10000, white: Bool = false, bold: Bool = false
) {
  guard !text.isEmpty else { return }
  let font = bold ? NSFont.boldSystemFont(ofSize: size) : NSFont.systemFont(ofSize: size)
  let line = CTLineCreateWithAttributedString(
    NSAttributedString(
      string: text,
      attributes: [
        .font: font, .foregroundColor: white ? NSColor.white : NSColor.black,
      ]))
  let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
  c.saveGState()
  c.translateBy(x: x, y: y)
  let scale = min(1, maxWidth / max(1, width))
  c.scaleBy(x: scale, y: scale)
  c.textMatrix = .identity
  c.textPosition = .zero
  CTLineDraw(line, c)
  c.restoreGState()
}
func pixels(_ ci: CIImage) throws -> CGImage {
  let box = ci.extent.integral
  guard box.width > 0, box.height > 0, box.width * box.height <= 48_000_000,
    let img = renderer.createCGImage(ci, from: box, format: .RGBA8, colorSpace: rgb)
  else { throw invalidImage }
  return img
}
func encode(_ im: CGImage, _ type: UTType, _ quality: Int, dpi: Int = 300) throws -> Data {
  let buffer = NSMutableData()
  guard let dest = CGImageDestinationCreateWithData(buffer, type.identifier as CFString, 1, nil)
  else {
    throw Problem("This Mac lacks the selected image encoder.")
  }
  let opts: [CFString: Any] = [
    kCGImageDestinationLossyCompressionQuality: Double(quality) / 100,
    kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi,
    kCGImageDestinationEmbedThumbnail: false,
  ]
  CGImageDestinationAddImage(dest, im, opts as CFDictionary)
  try check(CGImageDestinationFinalize(dest), "Could not encode this image format.")
  return buffer as Data
}
// ImageIO may synthesize an EXIF block even for a fresh bitmap. For a privacy export,
// keep only the pixel stream, its framing and the standard sRGB intent.
private func privatePNG(_ data: Data) throws -> Data {
  var result = Data(data.prefix(8))
  var offset = 8
  while offset + 12 <= data.count {
    let size = data[offset..<offset + 4].reduce(0) { $0 * 256 + Int($1) }
    let next = offset + size + 12
    try check(next <= data.count, "Invalid PNG chunk.")
    let type = String(decoding: data[offset + 4..<offset + 8], as: UTF8.self)
    if ["IHDR", "sRGB", "IDAT", "IEND"].contains(type) { result.append(data[offset..<next]) }
    if type == "IEND" { return result }
    offset = next
  }
  throw invalidImage
}
struct Reading {
  var lines = [(String, CGRect)](), masks = [CGRect](), codes = [String]()
  var text: String { String((lines.map(\.0) + codes).joined(separator: "\n").prefix(32_000)) }
}
func recognize(_ im: CGImage, privacy: Bool = false) throws -> Reading {
  var text = VNRecognizeTextRequest()
  text.recognitionLevel = .accurate
  let faces = VNDetectFaceRectanglesRequest()
  let qr = VNDetectBarcodesRequest()
  qr.symbologies = [.qr]
  let handler = VNImageRequestHandler(cgImage: im)
  do { try handler.perform([text]) } catch {
    text = VNRecognizeTextRequest()
    text.recognitionLevel = .fast
    try handler.perform([text])
  }
  if privacy {
    try? handler.perform([faces])
    try? handler.perform([qr])
  }
  var r = Reading()
  for line in text.results ?? [] {
    guard let value = line.topCandidates(1).first?.string else { continue }
    r.lines.append((value, line.boundingBox))
    // Suggest a whole line, including punctuation near a sensitive number or address.
    if privacy
      && value.range(
        of:
          #"(?i)@|(?:\d[ ()+./-]*){4}|https?://|\b(name|address|email|dob|phone|password|account|street|passport|gstin|pan|aadhaar)\b"#,
        options: .regularExpression) != nil
    {
      r.masks.append(line.boundingBox)
    }
  }
  if privacy {
    r.masks += (faces.results ?? []).map(\.boundingBox)
    for code in qr.results ?? [] {
      if let s = code.payloadStringValue { r.codes.append(s) }
      r.masks.append(code.boundingBox)
    }
    r.masks = r.masks.map {
      $0.insetBy(dx: -0.012, dy: -0.012).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
    }
  }
  return r
}

extension Job {
  func adjust(_ im: CGImage) throws -> CGImage {
    var ci = CIImage(cgImage: im)
    if o.deskew {
      let req = VNDetectRectanglesRequest()
      req.maximumObservations = 1
      req.minimumConfidence = 0.5
      try VNImageRequestHandler(cgImage: im).perform([req])
      guard let rect = req.results?.first else {
        throw Problem("No clear document edges. Uncheck deskew or try another photo.")
      }
      func vector(_ p: CGPoint) -> CIVector {
        CIVector(x: p.x * im.size.width, y: p.y * im.size.height)
      }
      ci = ci.applyingFilter(
        "CIPerspectiveCorrection",
        parameters: [
          "inputTopLeft": vector(rect.topLeft),
          "inputTopRight": vector(rect.topRight), "inputBottomLeft": vector(rect.bottomLeft),
          "inputBottomRight": vector(rect.bottomRight),
        ])
    }
    if o.clean { ci = ci.applyingFilter("CIDocumentEnhancer", parameters: ["inputAmount": 1.0]) }
    if o.background == "Key white" || o.background == "Key to blue" {
      // Manual fallback for plain white or near-white studio backgrounds.
      let input = try pixels(ci)
      let buffer = try canvas(input.width, input.height, alpha: true)
      buffer.draw(input, in: CGRect(origin: .zero, size: input.size))
      guard let raw = buffer.data else { throw invalidImage }
      for y in 0..<input.height {
        let row = raw.advanced(by: y * buffer.bytesPerRow).assumingMemoryBound(to: UInt8.self)
        for x in 0..<input.width {
          let p = row.advanced(by: x * 4)
          if min(p[0], p[1], p[2]) > 229 {
            p[0] = 0
            p[1] = 0
            p[2] = 0
            p[3] = 0
          }
        }
      }
      guard let matte = buffer.makeImage() else { throw invalidImage }
      ci = CIImage(cgImage: matte)
    } else if o.background != "Keep" {
      let req = VNGenerateForegroundInstanceMaskRequest()
      let handler = VNImageRequestHandler(ciImage: ci)
      do {
        try handler.perform([req])
        guard let obs = req.results?.first, !obs.allInstances.isEmpty else { throw invalidImage }
        let buf = try obs.generateMaskedImage(
          ofInstances: obs.allInstances, from: handler, croppedToInstancesExtent: false)
        ci = CIImage(cvPixelBuffer: buf)
      } catch {
        throw Problem(
          "Foreground isolation is unavailable or no subject was found. Try Key white on a plain background."
        )
      }
    }
    let orientation: CGImagePropertyOrientation =
      o.rotation == 90 ? .right : o.rotation == 180 ? .down : o.rotation == 270 ? .left : .up
    return try pixels(ci.oriented(orientation))
  }
  func styled(_ im: CGImage) throws -> CGImage {
    let photo = o.recipe == .passport
    let w = photo ? Int((Double(o.width) * Double(o.dpi) / 25.4).rounded()) : o.width
    let h = photo ? Int((Double(o.height) * Double(o.dpi) / 25.4).rounded()) : o.height
    let ratios = ["1:1": 1.0, "4:3": 4.0 / 3, "3:2": 1.5, "16:9": 16.0 / 9, "9:16": 9.0 / 16]
    let ratio =
      w > 0 && h > 0 ? CGFloat(w) / CGFloat(h) : ratios[o.crop] ?? im.size.width / im.size.height
    let width =
      w > 0
      ? w
      : h > 0 ? Int((CGFloat(h) * ratio).rounded()) : min(im.width, Int(CGFloat(im.height) * ratio))
    let height = h > 0 ? h : Int((CGFloat(width) / ratio).rounded())
    let rect = CGRect(x: 0, y: 0, width: width, height: height)
    let c = try canvas(
      width, height,
      alpha: o.format != "JPEG" && ["Keep", "Remove", "Key white"].contains(o.background))
    if o.background == "Blue" || o.background == "Key to blue" {
      c.setFillColor(red: 0.23, green: 0.49, blue: 0.78, alpha: 1)
      c.fill(rect)
    }
    let pad = o.shadow ? min(rect.width, rect.height) * 0.055 : 0
    c.saveGState()
    if o.shadow { c.setShadow(offset: CGSize(width: pad / 4, height: -pad / 3), blur: pad * 0.65) }
    let box = rect.insetBy(dx: pad, dy: pad)
    let crop = fit(box.size, CGRect(origin: .zero, size: im.size))
    guard let cut = im.cropping(to: crop.integral) else { throw invalidImage }
    c.draw(cut, in: box)
    c.restoreGState()
    let size = max(8, min(rect.width, rect.height) * 0.055)
    if !o.annotation.isEmpty {
      c.setFillColor(gray: 0, alpha: 0.78)
      c.fill(CGRect(x: 0, y: 0, width: rect.width, height: size * 1.9))
      label(
        c, o.annotation, size * 0.4, size * 0.55, size, maxWidth: rect.width - size, white: true,
        bold: true)
    }
    if !o.watermark.isEmpty {
      c.setAlpha(0.66)
      c.setShadow(offset: .zero, blur: 4)
      label(
        c, o.watermark, rect.width * 0.1, rect.midY, size, maxWidth: rect.width * 0.8, white: true,
        bold: true)
    }
    guard let out = c.makeImage() else { throw invalidImage }
    return out
  }

  mutating func saveImage(_ im: CGImage, format: String, input: Int = 0) throws {
    let type: UTType =
      format == "JPEG" ? .jpeg : format == "HEIC" ? .heic : format == "WebP" ? .webP : .png
    let url = next(type == .jpeg ? "jpg" : type.preferredFilenameExtension ?? "png")
    var best: Data?
    let temp = root.child("raw.png")
    if type == .webP { try encode(im, .png, 100).write(to: temp) }
    defer { if type == .webP { try? fm.removeItem(at: temp) } }
    var lo = o.limit == 0 || type == .png ? o.quality : 30
    var hi = o.quality
    while lo <= hi {
      let q = (lo + hi) / 2
      let data: Data
      if type == .webP {
        try tool("cwebp", ["-quiet", "-q", String(q), temp.path, "-o", url.path])
        data = try Data(contentsOf: url)
        try fm.removeItem(at: url)
      } else {
        data = try encode(im, type, q, dpi: o.dpi)
      }
      if o.limit == 0 || data.count <= o.limit {
        best = data
        lo = q + 1
      } else {
        hi = q - 1
      }
    }
    guard let best else {
      throw Problem(
        "No acceptable quality fits this byte limit. Choose fewer pixels or a larger limit.")
    }
    let output = try o.recipe == .redact ? privatePNG(best) : best
    try output.write(to: url, options: .withoutOverwriting)
    let decoded = try readImage(url, edge: 16384)
    try check(decoded.size == im.size, "Exported dimensions changed.")
    try record(url, "\(im.width) × \(im.height) px · \(format)", input: input)
    if o.recipe == .redact {
      do {
        let pass = try recognize(decoded, privacy: true)
        result.text = pass.text
        result.note =
          "Second scan found \(pass.lines.count) text lines, \(pass.codes.count) QR codes. Check the pixels yourself."
      } catch { result.note = "Second scan unavailable. Check the pixels manually before sharing." }
    }
  }
  mutating func images() throws {
    switch o.recipe {
    case .inspect, .redact:
      let im = try readImage(sources[0])
      let c = try canvas(im.width, im.height)
      c.draw(im, in: CGRect(origin: .zero, size: im.size))
      if o.recipe == .inspect {
        do {
          let reading = try recognize(im, privacy: true)
          result.text = reading.text
          result.masks = reading.masks
          result.note =
            "\(reading.lines.count) text lines · \(reading.codes.count) QR codes · \(reading.masks.count) suggestions"
        } catch { result.note = "Detection unavailable. Add masks manually." }
      } else {
        try check(!o.masks.isEmpty, "Add a mask before exporting.")
        c.setShouldAntialias(false)
        c.setFillColor(gray: 0, alpha: 1)
        for rect in o.masks {
          try check(
            !rect.isEmpty && CGRect(x: 0, y: 0, width: 1, height: 1).contains(rect),
            "Mask outside the image.")
          c.fill(rect.applying(.init(scaleX: im.size.width, y: im.size.height)).integral)
        }
      }
      guard let out = c.makeImage() else { throw invalidImage }
      try saveImage(out, format: "PNG")
    case .sheet, .cards, .collage:
      try montage()
    default:
      for (i, url) in sources.enumerated() {
        try autoreleasepool {
          let out = try styled(adjust(readImage(url)))
          try saveImage(out, format: o.format, input: i)
        }
      }
    }
  }
  mutating func montage() throws {
    let sheet = o.recipe == .sheet
    let cards = o.recipe == .cards
    let dpi = CGFloat(o.dpi)
    let mm = dpi / 25.4
    let size =
      sheet
      ? CGSize(width: 4 * dpi, height: 6 * dpi)
      : cards
        ? CGSize(width: 210 * mm, height: 297 * mm)
        : CGSize(width: 2400, height: 1200 * ((sources.count + 1) / 2))
    let c = try canvas(Int(size.width.rounded()), Int(size.height.rounded()))
    let count = sheet ? 8 : sources.count
    for i in 0..<count {
      try autoreleasepool {
        let im = try adjust(readImage(sources[sheet ? 0 : i], edge: 3000))
        let slot: CGRect
        if sheet {
          // Two columns, four rows, photos turned sideways. 4 × 35 fits along 152.4 mm.
          let w = CGFloat(o.height) * mm
          let h = CGFloat(o.width) * mm
          try check(
            min(w, h) > 0 && w * 2 <= size.width && h * 4 <= size.height,
            "These eight photos will not fit on 4 × 6 inches.")
          let x = size.width * (CGFloat(i % 2) + 0.5) / 2
          let y = size.height * (3.5 - CGFloat(i / 2)) / 4
          c.saveGState()
          c.translateBy(x: x, y: y)
          c.rotate(by: .pi / 2)
          slot = CGRect(x: -h / 2, y: -w / 2, width: h, height: w)
        } else if cards {
          slot = CGRect(
            x: 62.2 * mm, y: (i == 0 ? 174 : 68) * mm, width: 85.6 * mm, height: 54 * mm)
        } else {
          slot = CGRect(
            x: CGFloat(i % 2) * 1200 + 12, y: size.height - CGFloat(i / 2 + 1) * 1200 + 12,
            width: 1176, height: 1176)
        }
        c.saveGState()
        c.clip(to: slot)
        c.draw(im, in: fit(im.size, slot, fill: !cards))
        c.restoreGState()
        if sheet { c.restoreGState() }
      }
    }
    guard let im = c.makeImage() else { throw invalidImage }
    if sheet || cards {
      let url = next("pdf")
      try pdfFile(
        url, pageSizes: [CGSize(width: size.width * 72 / dpi, height: size.height * 72 / dpi)]
      ) { c, _, box in c.draw(im, in: box) }
      try record(
        url, sheet ? "8 photos · 4 × 6 in · actual size" : "A4 · front and back · actual size")
    } else {
      try saveImage(im, format: o.format)
    }
  }
}
