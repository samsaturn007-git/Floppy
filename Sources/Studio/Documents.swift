import AppKit
import Core
import PDFKit

let a4 = CGSize(width: 595.276, height: 841.89)

func pdfFile(
  _ url: URL, pageSizes: [CGSize], password: String = "",
  draw: (CGContext, Int, CGRect) throws -> Void
) throws {
  let data = NSMutableData()
  guard !pageSizes.isEmpty, pageSizes.count <= 96, let consumer = CGDataConsumer(data: data),
    let c = CGContext(consumer: consumer, mediaBox: nil, nil)
  else { throw Problem("Cannot create PDF.") }
  for (i, size) in pageSizes.enumerated() {
    var rect = CGRect(origin: .zero, size: size)
    let box = Data(bytes: &rect, count: MemoryLayout<CGRect>.size)
    c.beginPDFPage([kCGPDFContextMediaBox: box] as CFDictionary)
    try autoreleasepool { try draw(c, i, rect) }
    c.endPDFPage()
    try check(data.length <= 256_000_000, "PDF too large. Select fewer pages or compress.")
  }
  c.closePDF()
  if password.isEmpty {
    try (data as Data).write(to: url, options: .withoutOverwriting)
  } else {
    guard password.utf8.count >= 8, password.utf8.count <= 32,
      let doc = PDFDocument(data: data as Data),
      doc.write(
        to: url, withOptions: [.userPasswordOption: password, .ownerPasswordOption: password])
    else { throw Problem("Use a new PDF password of 8–32 bytes.") }
  }
  guard let doc = PDFDocument(url: url),
    password.isEmpty
      ? !doc.isEncrypted : doc.isEncrypted && doc.isLocked && doc.unlock(withPassword: password),
    doc.pageCount == pageSizes.count
  else { throw Problem("Could not verify PDF pages or password.") }
  for (i, size) in pageSizes.enumerated() {
    guard let page = doc.page(at: i) else { throw Problem("Missing PDF page.") }
    let actual = page.bounds(for: .mediaBox)
    try check(
      abs(actual.width - size.width) < 1 && abs(actual.height - size.height) < 1,
      "Unexpected PDF paper size.")
  }
}

private struct Paper {
  let size: CGSize, text: String, input: Int
  let render: (CGFloat) throws -> CGImage
}
private func pagesFromText(_ text: String, input: Int) throws -> [Paper] {
  var lines = [String]()
  for line in text.components(separatedBy: .newlines) {
    var rest = line[...]
    repeat {
      lines.append(String(rest.prefix(82)))
      rest = rest.dropFirst(82)
      try check(lines.count <= 48 * 96, "Text exceeds 96 pages.")
    } while !rest.isEmpty
  }
  return stride(from: 0, to: lines.count, by: 48).map { i in
    let part = Array(lines[i..<min(lines.count, i + 48)])
    return Paper(size: a4, text: part.joined(separator: "\n"), input: input) { scale in
      let c = try canvas(Int(a4.width * scale), Int(a4.height * scale))
      c.scaleBy(x: scale, y: scale)
      for (j, line) in part.enumerated() {
        label(c, line, 35, 795 - CGFloat(j) * 15.6, 12, maxWidth: 525)
      }
      guard let im = c.makeImage() else { throw invalidImage }
      return im
    }
  }
}

extension Job {
  private func papers() throws -> [Paper] {
    var pages = [Paper]()
    var fieldFound = false
    for (i, url) in sources.enumerated() {
      let ext = url.pathExtension
      if ext == "pdf" {
        guard let doc = PDFDocument(url: url) else { throw Problem("Unreadable PDF.") }
        if doc.isEncrypted {
          try check(
            !o.password.isEmpty && doc.unlock(withPassword: o.password) && !doc.isLocked
              && doc.permissionsStatus == .owner,
            "A valid owner password with full permissions is required.")
        } else {
          try check(o.recipe != .unlock, "Choose an encrypted PDF.")
        }
        try check(
          doc.pageCount > 0 && doc.pageCount + pages.count <= 96, "Select up to 96 readable pages.")
        for n in 0..<doc.pageCount {
          guard let p = doc.page(at: n) else { throw Problem("Missing page.") }
          if !o.field.isEmpty {
            for a in p.annotations
            where a.fieldName == o.field && a.widgetFieldType == .text && !a.isReadOnly {
              a.widgetStringValue = o.value
              fieldFound = true
            }
          }
          var size = p.bounds(for: .cropBox).size
          if abs(p.rotation) % 180 == 90 { size = CGSize(width: size.height, height: size.width) }
          try check(
            (1...2000).contains(size.width) && (1...2000).contains(size.height),
            "Unsupported page dimensions.")
          pages.append(
            Paper(size: size, text: p.string ?? "", input: i) { scale in
              _ = doc.pageCount  // retain the document for the lifetime of each page
              let c = try canvas(Int(size.width * scale), Int(size.height * scale))
              c.scaleBy(x: scale, y: scale)
              p.draw(with: .cropBox, to: c)
              guard let im = c.makeImage() else { throw invalidImage }
              return im
            })
        }
      } else if Recipe.images.contains(ext) {
        let im = try readImage(url, edge: 3000)
        let size = fit(im.size, CGRect(origin: .zero, size: a4)).size
        pages.append(Paper(size: size, text: "", input: i) { _ in try readImage(url, edge: 3000) })
      } else {
        pages += try pagesFromText(plainText(url), input: i)
      }
      try check(pages.count <= 96, "Choose up to 96 pages.")
    }
    try check(o.field.isEmpty || fieldFound, "No editable text field with this name.")
    if !o.order.isEmpty {
      let parts = o.order.split(separator: ",", omittingEmptySubsequences: false)
      try check((1...96).contains(parts.count), "Choose up to 96 ordered page numbers.")
      pages = try parts.map {
        guard let n = Int($0.trimmingCharacters(in: .whitespaces)), (1...pages.count).contains(n)
        else {
          throw Problem(
            "Use page numbers from 1 through \(pages.count), separated by commas. Omit pages to delete."
          )
        }
        return pages[n - 1]
      }
    }
    return pages
  }
  func mark(_ c: CGContext, _ box: CGRect, _ index: Int) {
    if o.number { label(c, "\(index+1)", box.midX, box.minY + 12, 10, bold: true) }
    if !o.watermark.isEmpty {
      c.saveGState()
      c.setAlpha(0.32)
      label(
        c, o.watermark, box.minX + box.width * 0.1, box.midY, min(box.width / 10, 44),
        maxWidth: box.width * 0.8, bold: true)
      c.restoreGState()
    }
    if index + 1 == o.markPage {
      let x = box.minX + box.width * CGFloat(o.markX) / 100
      let y = box.maxY - box.height * CGFloat(o.markY) / 100
      let value = [
        o.tick ? "✓" : "", o.dateMark ? Date().formatted(date: .numeric, time: .omitted) : "",
        o.annotation,
      ]
      .filter { !$0.isEmpty }.joined(separator: "  ")
      label(c, value, x, y, 13, maxWidth: box.maxX - x)
      c.setStrokeColor(red: 0.05, green: 0.14, blue: 0.29, alpha: 1)
      c.setLineWidth(1.6)
      c.setLineCap(.round)
      let w = min(box.maxX - x, box.width * 0.32)
      for stroke in o.drawing {
        c.addLines(between: stroke.map { CGPoint(x: x + $0.x * w, y: y + 6 + (1 - $0.y) * w / 3) })
        c.strokePath()
      }
    }
  }

  mutating func documents() throws {
    let papers = try papers()
    try check(!papers.isEmpty, "No pages to export.")
    if !o.drawing.isEmpty || o.tick || o.dateMark || !o.annotation.isEmpty {
      try check(
        (1...papers.count).contains(o.markPage) && (0...95).contains(o.markX)
          && (12...96).contains(o.markY),
        "Check mark page and position. Use X 0–95% and Y 12–96%.")
    }
    let scale: CGFloat = o.compress ? 1 : 2
    func raster(_ p: Paper) throws -> CGImage {
      let im = try p.render(scale)
      if o.rotation == 0 { return im }
      return try pixels(
        CIImage(cgImage: im).oriented(o.rotation == 90 ? .right : o.rotation == 180 ? .down : .left)
      )
    }
    if [.text, .editable].contains(o.recipe) {
      var text = ""
      for p in papers {
        let content = try autoreleasepool {
          try p.text.isEmpty || o.ocr ? recognize(raster(p)).text : p.text
        }
        text += content + "\n\n"
        try check(text.utf8.count <= 4_000_000, "Extract less text at once.")
      }
      try check(
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "No readable text. Try OCR.")
      let url = next(o.recipe == .text ? "txt" : "rtf")
      if o.recipe == .text {
        try Data(text.utf8).write(to: url)
        try check(try String(contentsOf: url, encoding: .utf8) == text, "Text verification failed.")
      } else {
        let s = NSAttributedString(string: text)
        try s.data(
          from: NSRange(location: 0, length: s.length),
          documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
        ).write(to: url)
        let r = try NSAttributedString(
          data: Data(contentsOf: url),
          options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil)
        try check(r.length > 0, "Could not reopen editable text.")
      }
      try record(url, "\(papers.count) pages · \(text.count) characters")
      result.text = String(text.prefix(32000))
      return
    }
    if o.recipe == .pages {
      for p in papers {
        try autoreleasepool { try saveImage(raster(p), format: "PNG", input: p.input) }
      }
      return
    }
    let step = o.twoUp ? 2 : 1
    let indices = Array(stride(from: 0, to: papers.count, by: step))
    let groups = o.recipe == .splitPDF ? indices.map { [$0] } : [indices]
    for group in groups {
      let sizes = group.map { n -> CGSize in
        if o.twoUp { return CGSize(width: a4.height, height: a4.width) }
        if o.a4 { return a4 }
        let s = papers[n].size
        return o.rotation % 180 == 0 ? s : CGSize(width: s.height, height: s.width)
      }
      let url = next("pdf")
      try pdfFile(url, pageSizes: sizes, password: o.newPassword) { c, n, box in
        for offset in 0..<step {
          let index = group[n] + offset
          guard index < papers.count else { break }
          let p = papers[index]
          let im = try raster(p)
          let width = box.width / CGFloat(step)
          let cell = CGRect(x: CGFloat(offset) * width, y: 0, width: width, height: box.height)
          let rect = fit(im.size, cell)
          if o.ocr {
            // Put selectable lines below the fully opaque scan at their measured positions.
            for (s, r) in try recognize(im).lines {
              label(
                c, s, rect.minX + r.minX * rect.width, rect.minY + r.minY * rect.height,
                max(1, r.height * rect.height), maxWidth: r.width * rect.width)
            }
          }
          if o.compress {
            let data = try encode(im, .jpeg, 56)
            guard let provider = CGDataProvider(data: data as CFData),
              let jpeg = CGImage(
                jpegDataProviderSource: provider, decode: nil, shouldInterpolate: true,
                intent: .defaultIntent)
            else { throw invalidImage }
            c.draw(jpeg, in: rect)
          } else {
            c.draw(im, in: rect)
          }
          mark(c, cell, index)
        }
      }
      try record(url, "\(group.count) page(s) · PDF", input: papers[group[0]].input)
    }
  }
}

// Read only visible text nodes and cached values. No WebKit, Office, scripting or external relationships.
private final class OfficeReader: NSObject, XMLParserDelegate {
  var text = "", cell = "", tag = "", shared = [String](), table = false
  func parse(_ data: Data) throws {
    try check(
      data.range(of: Data("<!DOCTYPE".utf8)) == nil, "Document type declarations are unsupported.")
    let xml = XMLParser(data: data)
    xml.delegate = self
    xml.shouldResolveExternalEntities = false
    try check(xml.parse() && text.utf8.count <= 1_000_000, "Unreadable or oversized Office XML.")
  }
  func parser(
    _ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
    qualifiedName: String?,
    attributes: [String: String]
  ) {
    tag = String(name.split(separator: ":").last ?? "")
    if tag == "c" { cell = attributes["t"] ?? "" }
  }
  func parser(_ parser: XMLParser, foundCharacters value: String) {
    if tag == "t" || tag == "v" {
      if tag == "v", cell == "s", let i = Int(value), shared.indices.contains(i) {
        text += shared[i]
      } else {
        text += value
      }
      if text.utf8.count > 1_000_000 { parser.abortParsing() }
    }
  }
  func parser(
    _ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?
  ) {
    let part = name.split(separator: ":").last
    if part == "si" && table {
      shared.append(text)
      text = ""
    }
    if part == "p" || part == "row" { text += "\n" }
    if part == "c" { text += "  " }
    tag = ""
  }
}

func plainText(_ url: URL) throws -> String {
  let ext = url.pathExtension
  if ["docx", "pptx", "xlsx"].contains(ext) {
    let names = String(decoding: try tool("unzip", ["-Z1", url.path]), as: UTF8.self).components(
      separatedBy: "\n")
    let pattern =
      ext == "docx"
      ? #"^word/document\.xml$"#
      : ext == "xlsx" ? #"^xl/worksheets/sheet[0-9]+\.xml$"# : #"^ppt/slides/slide[0-9]+\.xml$"#
    let parts = names.filter { $0.range(of: pattern, options: .regularExpression) != nil }
      .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    try check(
      !parts.isEmpty && parts.count <= 96
        && !names.contains { $0.lowercased().contains("vbaproject") },
      "Use a macro-free Office document. Other layouts require installed Office.")
    let reader = OfficeReader()
    if ext == "xlsx" && names.contains("xl/sharedStrings.xml") {
      reader.table = true
      try reader.parse(tool("unzip", ["-p", url.path, "xl/sharedStrings.xml"]))
      reader.table = false
    }
    for part in parts {
      try reader.parse(tool("unzip", ["-p", url.path, part]))
      reader.text += "\n"
    }
    try check(
      !reader.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      "No supported Office text.")
    return reader.text
  }
  guard try Stamp(url).size <= 1_000_000, var s = try? String(contentsOf: url, encoding: .utf8),
    !s.contains("\0")
  else { throw Problem("Choose local UTF-8 text under 1 MB.") }
  if ["html", "htm"].contains(ext) {
    for pattern in [#"(?is)<(script|style|head)\b[^>]*>.*?</\1\s*>"#, #"(?s)<[^>]*>"#] {
      s = s.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
    }
    s = s.replacingOccurrences(of: "&nbsp;", with: " ").replacingOccurrences(of: "&lt;", with: "<")
      .replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&amp;", with: "&")
  }
  return s
}
