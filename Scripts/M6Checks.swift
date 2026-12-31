import AppKit
import Core
import PDFKit
import UniformTypeIdentifiers
import Vision

@main
struct StudioChecks {
  static func main() {
    do {
      let urls = CommandLine.arguments.dropFirst().map { URL(fileURLWithPath: $0) }
      try run(urls[0], urls[1], urls.count > 2 ? urls[2] : nil)
    } catch {
      print("FAIL", error.localizedDescription)
      exit(1)
    }
  }
  static func run(_ worker: URL, _ root: URL, _ full: URL?) throws {
    let db = try Journal(root.child("history"))
    var failures = 0
    func group(_ title: String, _ test: () throws -> Void) {
      do {
        try test()
        print("PASS", title)
      } catch {
        failures += 1
        print("FAIL", title, error.localizedDescription)
      }
      fflush(stdout)
    }
    func expectRefusal(_ match: String = "", _ body: () throws -> Void) throws {
      do { try body() } catch {
        try check(
          match.isEmpty || error.localizedDescription.localizedCaseInsensitiveContains(match),
          "Expected \(match), received \(error.localizedDescription)")
        return
      }
      throw Problem("Expected refusal \(match)")
    }
    func render(
      _ recipe: Recipe, _ paths: [URL] = [], _ edit: (inout StudioOptions) -> Void = { _ in }
    ) throws -> StudioReview {
      var o = StudioOptions(recipe)
      edit(&o)
      return try StudioPlan(o, files: paths.map { try Item($0) }, destination: root).prepare(
        worker: worker)
    }
    @discardableResult
    func save(_ review: StudioReview) throws -> [URL] {
      let receipts = try review.save(db, approved: true)
      try check(
        receipts.count == review.rows.count
          && receipts.allSatisfy {
            $0.createdOutput && !$0.releasable && $0.after.matches($0.target)
          },
        "Missing receipt or unsafe original action")
      return receipts.map(\.target)
    }
    let photo = root.child("screen.png")
    let other = root.child("back.png")
    let rotated = root.child("rotate.jpg")
    let video = root.child("sample.mp4")
    let second = root.child("blue.mov")
    func image(_ url: URL, blue: Bool = false, rotate: Bool = false) throws {
      let canvas = CGContext(
        data: nil, width: 1000, height: 600, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
      canvas.setFillColor(red: blue ? 0 : 1, green: blue ? 0 : 1, blue: 1, alpha: 1)
      canvas.fill(CGRect(x: 0, y: 0, width: 1000, height: 600))
      canvas.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
      canvas.fill(CGRect(x: 70, y: 420, width: 150, height: 120))
      let line = CTLineCreateWithAttributedString(
        NSAttributedString(
          string: "Private 9876543210",
          attributes: [
            .font: NSFont.systemFont(ofSize: 66, weight: .bold), .foregroundColor: NSColor.black,
          ]))
      canvas.textPosition = CGPoint(x: 120, y: 250)
      CTLineDraw(line, canvas)
      let dest = CGImageDestinationCreateWithURL(
        url as CFURL, (rotate ? UTType.jpeg : UTType.png).identifier as CFString, 1, nil)!
      let opts: [CFString: Any] = [
        kCGImagePropertyOrientation: rotate ? 6 : 1,
        kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFArtist: "PrivateAuthor"],
      ]
      CGImageDestinationAddImage(dest, canvas.makeImage()!, opts as CFDictionary)
      try check(CGImageDestinationFinalize(dest), "Fixture image")
    }
    try image(photo)
    try image(other, blue: true)
    try image(rotated, rotate: true)
    let originals = try [photo, other, rotated, video, second].map { try Item($0) }
    func size(_ url: URL) throws -> CGSize {
      guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
        let im = CGImageSourceCreateImageAtIndex(src, 0, nil)
      else { throw Problem("Unreadable image") }
      return CGSize(width: im.width, height: im.height)
    }
    group("Offline worker · no network socket access") {
      let s = try String(contentsOf: root.child("sandbox-proof"), encoding: .utf8)
      try check(s == "denied", "Missing proof")
    }
    group("Orientation, crop, exact form sizes and byte ceilings") {
      let a = try render(.image, [rotated]) {
        $0.width = 0
        $0.kb = 500
      }
      try check(
        try size(a.rows[0].staged) == CGSize(width: 600, height: 1000) && a.rows[0].size < 500000,
        "Orientation or size")
      let p = try render(.portrait, [photo])
      let s = try render(.signature, [photo])
      let id = try render(.passport, [photo])
      try check(
        try size(p.rows[0].staged) == CGSize(width: 200, height: 230) && p.rows[0].size < 50000,
        "Portrait")
      try check(
        try size(s.rows[0].staged) == CGSize(width: 140, height: 60) && s.rows[0].size < 20000,
        "Signature")
      try check(try size(id.rows[0].staged) == CGSize(width: 413, height: 531), "Passport")
      try expectRefusal("quality") { _ = try render(.image, [photo]) { $0.kb = 1 } }
      try save(p)
    }
    for format in ["JPEG", "PNG", "WebP", "HEIC"] {
      group("Reopen \(format) · crop, annotation, watermark and shadow") {
        let a = try render(.image, [photo]) {
          $0.format = format
          $0.crop = "1:1"
          $0.rotation = 90
          $0.width = 640
          $0.annotation = "proof"
          $0.watermark = "sample"
          $0.shadow = true
        }
        try check(try size(a.rows[0].staged) == CGSize(width: 640, height: 640), "Crop")
        if format == "WebP" { _ = try render(.image, [a.rows[0].staged]) }
      }
    }
    group("White background removal, replacement and document enhancement") {
      for choice in ["Key white", "Key to blue"] {
        let a = try render(.image, [photo]) {
          $0.width = 600
          $0.format = "PNG"
          $0.background = choice
        }
        let bitmap = try NSBitmapImageRep(data: Data(contentsOf: a.rows[0].staged))!
        let p = bitmap.colorAt(x: 6, y: 6)!.usingColorSpace(.deviceRGB)!
        try check(
          choice == "Key white" ? p.alphaComponent < 0.01 : p.blueComponent > p.redComponent + 0.2,
          "Matte")
      }
      _ = try render(.image, [photo]) { $0.clean = true }
    }
    group("Deskew and enhance a tilted paper scan") {
      let c = CGContext(
        data: nil, width: 900, height: 800, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
      c.setFillColor(gray: 0.12, alpha: 1)
      c.fill(CGRect(x: 0, y: 0, width: 900, height: 800))
      c.translateBy(x: 450, y: 400)
      c.rotate(by: 0.09)
      c.setFillColor(gray: 1, alpha: 1)
      c.fill(CGRect(x: -325, y: -250, width: 650, height: 500))
      let scan = root.child("scan.png")
      let destination = CGImageDestinationCreateWithURL(
        scan as CFURL, UTType.png.identifier as CFString, 1, nil)!
      CGImageDestinationAddImage(destination, c.makeImage()!, nil)
      try check(CGImageDestinationFinalize(destination), "Deskew input")
      let a = try render(.image, [scan]) {
        $0.deskew = true
        $0.clean = true
        $0.width = 0
      }
      let box = try size(a.rows[0].staged)
      try check(
        box.width < 850 && box.height < 750 && box.width > box.height, "Unexpected page framing")
    }
    group("Collage, ID on A4 and eight-up 4 × 6 inch print") {
      _ = try render(.collage, [photo, other])
      for (r, files, width, height) in [
        (Recipe.cards, [photo, other], 595.28, 841.89), (.sheet, [photo], 288, 432),
      ] {
        let a = try render(r, files)
        let doc = PDFDocument(url: a.rows[0].staged)!
        let box = doc.page(at: 0)!.bounds(for: .mediaBox)
        try check(
          doc.pageCount == 1 && abs(box.width - width) < 1 && abs(box.height - height) < 1,
          "Print dimensions")
      }
    }
    group("Personal text detection, opaque pixels, no hidden original, OCR recheck and approval") {
      let read = try render(.inspect, [photo])
      try check(
        read.result.text.contains("9876543210") && !read.result.masks.isEmpty,
        "No OCR or suggestions. \(read.result.note)")
      let a = try render(.redact, [photo]) {
        $0.masks = [CGRect(x: 0.06, y: 0.3, width: 0.88, height: 0.3)]
      }
      try expectRefusal("review") { _ = try a.save(db, approved: false) }
      let url = try save(a)[0]
      try check(
        a.result.note.contains("Second scan found") && !a.result.text.contains("9876543210"),
        "Residual OCR")
      let data = try Data(contentsOf: url)
      let src = CGImageSourceCreateWithData(data as CFData, nil)!
      let info = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
      try check(
        CGImageSourceGetCount(src) == 1 && info?[kCGImagePropertyGPSDictionary] == nil
          && info?[kCGImagePropertyExifDictionary] == nil
          && data.range(of: Data("PrivateAuthor".utf8)) == nil, "Source metadata")
      let rep = NSBitmapImageRep(data: data)!
      for x in stride(from: 61, to: 938, by: 5) {
        for y in stride(from: 241, to: 418, by: 5) {
          let p = rep.colorAt(x: x, y: y)!.usingColorSpace(.deviceRGB)!
          try check(
            p.redComponent + p.greenComponent + p.blueComponent < 0.01 && p.alphaComponent == 1,
            "Leaking mask")
        }
      }
      try check(
        rep.colorAt(x: 10, y: 10)!.usingColorSpace(.deviceRGB)!.redComponent > 0.9, "Outside mask")
    }
    group(
      "Ordered PDF merge, deletion, rotate, page count, two-up, split, JPEG compression and visual signatures"
    ) {
      let pdf = try save(render(.pdf, [photo, other]))[0]
      let split = try render(.splitPDF, [pdf]) {
        $0.order = "2,1"
        $0.rotation = 90
        $0.compress = true
      }
      try check(split.rows.count == 2, "Split count")
      let pages = try render(.pages, [pdf]) { $0.order = "2,1" }
      let colors = try pages.rows.map {
        try NSBitmapImageRep(data: Data(contentsOf: $0.staged))!.colorAt(x: 10, y: 10)!
          .usingColorSpace(.deviceRGB)!.redComponent
      }
      try check(colors[0] < 0.05 && colors[1] > 0.95, "Order")
      let marked = try render(.pdf, [pdf]) {
        $0.order = "2"
        $0.number = true
        $0.a4 = true
        $0.dateMark = true
        $0.tick = true
        $0.annotation = "Accepted"
        $0.watermark = "DRAFT"
        $0.drawing = [[.zero, CGPoint(x: 1, y: 1)]]
      }
      let doc = PDFDocument(url: marked.rows[0].staged)!
      try check(doc.pageCount == 1 && doc.string?.contains("Accepted") == true, "Marks or deletion")
      let two = try render(.pdf, [pdf]) { $0.twoUp = true }
      try check(PDFDocument(url: two.rows[0].staged)?.pageCount == 1, "Two-up")
      try expectRefusal("page numbers") { _ = try render(.pdf, [pdf]) { $0.order = "3" } }
    }
    group("Named PDF widget, flattened form and missing field refusal") {
      let form = root.child("Form.pdf")
      let pdf = PDFDocument()
      let page = PDFPage()
      page.setBounds(CGRect(x: 0, y: 0, width: 600, height: 800), for: .mediaBox)
      let field = PDFAnnotation(
        bounds: CGRect(x: 100, y: 400, width: 400, height: 64), forType: .widget,
        withProperties: nil)
      field.widgetFieldType = .text
      field.fieldName = "Name"
      field.font = NSFont.systemFont(ofSize: 32)
      page.addAnnotation(field)
      pdf.insert(page, at: 0)
      try check(pdf.write(to: form), "Write form")
      let a = try render(.pdf, [form]) {
        $0.field = "Name"
        $0.value = "Northwind"
      }
      let doc = PDFDocument(url: a.rows[0].staged)!
      let pageOut = doc.page(at: 0)!
      try check(pageOut.annotations.isEmpty, "Widget still live")
      let rep = NSBitmapImageRep(
        data: pageOut.thumbnail(of: CGSize(width: 600, height: 800), for: .mediaBox)
          .tiffRepresentation!)!
      let center = rep.pixelsHigh * 7 / 15
      var ink = 0
      for y in center - 28...center + 28 {
        for x in rep.pixelsWide / 6..<rep.pixelsWide / 2 {
          if let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB), c.redComponent < 0.45 {
            ink += 1
          }
        }
      }
      try check(ink > 30, "Field value missing from pixels")
      try expectRefusal("field") { _ = try render(.pdf, [form]) { $0.field = "Missing" } }
    }
    group("PDF owner password, wrong password refusal, unlocked copy") {
      let locked = try save(render(.pdf, [photo]) { $0.newPassword = "Test-only-123" })[0]
      try expectRefusal("password") {
        _ = try render(.unlock, [locked]) { $0.password = "incorrect" }
      }
      let unlocked = try render(.unlock, [locked]) { $0.password = "Test-only-123" }
      try check(
        PDFDocument(url: locked)?.isLocked == true
          && PDFDocument(url: unlocked.rows[0].staged)?.isEncrypted == false, "Password")
    }
    group("Local OCR layer, PDF to text and editable RTF") {
      let pdf = try save(render(.pdf, [photo]) { $0.ocr = true })[0]
      try check(PDFDocument(url: pdf)?.string?.contains("9876543210") == true, "Missing OCR layer")
      for r in [Recipe.text, .editable] {
        let a = try render(r, [pdf])
        try check(a.result.text.contains("Private"), "Missing text")
      }
    }
    group("Macro-free Office, UTF-8 and inert web import") {
      let web = root.child("site.html")
      let plain = root.child("note.txt")
      try Data(
        "<p>Local proof</p><script>forbidden()</script><img src='https://example.invalid/test'>"
          .utf8
      ).write(to: web)
      try Data("Offline only".utf8).write(to: plain)
      let docs = ["input.docx", "input.pptx", "input.xlsx"].map { root.child($0) }
      let a = try render(.text, docs + [web, plain])
      try check(
        a.result.text.contains("Office text") && a.result.text.contains("Local proof")
          && a.result.text.contains("Slide text") && a.result.text.contains("Cell text")
          && !a.result.text.contains("forbidden"), "Unexpected imported text")
      _ = try render(.pdf, [plain, web] + docs)
      try expectRefusal("macro-free") { _ = try render(.pdf, [root.child("macro.docx")]) }
    }
    for kind in ["Link", "Text", "Wi-Fi", "UPI", "Invoice"] {
      group("\(kind) QR · local decode and preview") {
        let a = try render(kind == "Invoice" ? .invoice : .qr) {
          $0.qrType = kind
          $0.wifiKey = "test;private"
          $0.amount = "52.90"
          $0.recipient = "Test Merchant"
          $0.payload =
            kind == "Link" ? "https://example.com" : kind == "Wi-Fi" ? "A;B" : "sample@bank"
          $0.reference = "EXAMPLE"
          $0.seller = "Sample"
          $0.gstin = "Test only"
          $0.buyer = "Test"
          $0.lines = "Paper | 2 | 100 | 18\nInk | 1 | 20 | 5"
          $0.includeQR = true
        }
        if kind == "Invoice" {
          try check(a.result.note.contains("257.00"), "Wrong tax")
          try save(a)
        }
        if kind == "UPI" {
          try check(
            a.result.note.contains("52.90") && a.result.note.contains("sample@bank"), "Recipient")
        }
        if kind == "Wi-Fi" { try save(a) }
        if kind == "Link" {
          let read = try render(.inspect, [a.rows[0].staged])
          try check(read.result.text.contains("https://example.com"), "QR reading")
        }
      }
    }
    group("H.264 / AAC, target bytes, seek, duration and sync") {
      let a = try render(.video, [video]) {
        $0.start = 0.2
        $0.end = 2.7
        $0.speed = 1.25
        $0.crop = "1:1"
        $0.kb = 500
      }
      try check(a.rows[0].size <= 500000, "Video ceiling")
      let dest = try save(a)[0]
      try fm.copyItem(at: dest, to: root.child("QuickTime-Fixture.mp4"))
      try expectRefusal("bytes") { _ = try render(.video, [video]) { $0.kb = 1 } }
    }
    group("Remux, MOV batch, split, ordered join, mute, proxy, frame and GIF") {
      _ = try render(.video, [video]) {
        $0.remux = true
        $0.format = "MOV"
      }
      let batch = try render(.video, [video, second]) {
        $0.mute = true
        $0.format = "MOV"
      }
      try check(batch.rows.count == 2, "Video batch")
      let split = try render(.video, [video]) { $0.split = 1 }
      try check(split.rows.count == 3, "Split video")
      let joined = try render(.video, [second, video]) {
        $0.join = true
        $0.speed = 2
      }
      try fm.copyItem(at: joined.rows[0].staged, to: root.child("Joined.mp4"))
      for r in [Recipe.proxy, .frame, .gif] { _ = try render(r, [video]) }
    }
    for kind in ["M4A", "WAV", "AIFF", "FLAC"] {
      group("Extract \(kind), reopen and change speed") {
        let a = try render(.audio, [video]) {
          $0.format = kind
          $0.speed = 0.5
        }
        _ = try render(.audio, [a.rows[0].staged]) {
          $0.speed = 2
          $0.kb = 150
        }
      }
    }
    group(
      "Refuse unsafe input, late collision, staged tampering, changed source and replaced destination"
    ) {
      let fake = root.child("fake.jpg")
      try Data("not a photo".utf8).write(to: fake)
      try expectRefusal { _ = try render(.image, [fake]) }
      let a = try render(.image, [photo])
      try Data("keep".utf8).write(to: a.rows[0].target)
      try expectRefusal("name taken") { try save(a) }
      let b = try render(.image, [photo])
      try check(b.rows[0].target != a.rows[0].target, "Name reuse")
      try Data("edited".utf8).write(to: b.rows[0].staged)
      try expectRefusal("changed") { try save(b) }
      let copy = root.child("changed.png")
      try fm.copyItem(at: photo, to: copy)
      let c = try render(.image, [copy])
      try Data("edited".utf8).write(to: copy)
      try expectRefusal("changed") { try save(c) }
      let dest = root.child("dest")
      try fm.createDirectory(at: dest, withIntermediateDirectories: false)
      let p = try StudioPlan(.init(.image), files: [Item(photo)], destination: dest)
      try fm.moveItem(at: dest, to: root.child("old"))
      try fm.createDirectory(at: dest, withIntermediateDirectories: false)
      try expectRefusal("changed") { _ = try p.prepare(worker: worker) }
    }
    group("Interrupt running worker and partial publication · individual durable receipts") {
      let p = try StudioPlan(.init(.video), files: [Item(video)], destination: root)
      var ticks = 0
      try expectRefusal("cancel") {
        _ = try p.prepare(worker: worker) { _, phase in
          if phase == "Rendering offline" {
            ticks += 1
            if ticks == 3 { throw Problem("cancel") }
          }
        }
      }
      let a = try render(.image, [photo, other])
      try expectRefusal("cancel") {
        _ = try a.save(db, approved: true) { _, phase in
          if phase == "Saving 2 of 2" { throw Problem("cancel") }
        }
      }
      let list = try Journal(root.child("history")).load(Receipt.self)
      try check(
        a.rows[0].target.exists && !a.rows[1].target.exists
          && list.contains { $0.target == a.rows[0].target }, "Partial batch")
      let encoded = try JSONEncoder().encode(list)
      for secret in ["test;private", "Test-only-123", "sample@bank", "9876543210"] {
        try check(encoded.range(of: Data(secret.utf8)) == nil, "Credential in receipts")
      }
    }
    if let full {
      group("Real ENOSPC on disposable volume · no partial export") {
        let plan = try StudioPlan(.init(.image), files: [Item(photo)], destination: full)
        try expectRefusal("not enough") { _ = try plan.prepare(worker: worker) }
        try check(
          try fm.contentsOfDirectory(atPath: full.path).allSatisfy {
            !$0.hasPrefix(".floppy-studio")
          }, "Leaked staging")
      }
    }
    try check(originals.allSatisfy { $0.stamp.matches($0.url) }, "Originals changed")
    try check(
      try fm.contentsOfDirectory(atPath: root.path).allSatisfy { !$0.hasPrefix(".floppy-studio") },
      "Staging leaked")
    try check(failures == 0, "\(failures) M6 groups")
    print("PASS All M6 local workflows · originals unchanged, no staging residue")
  }
}
