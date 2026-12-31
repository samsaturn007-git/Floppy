import AppKit
import Core
import PDFKit
import Vision

private func cents(_ value: String) throws -> Int64 {
  guard value.range(of: #"^[0-9]{1,7}(\.[0-9]{1,2})?$"#, options: .regularExpression) != nil else {
    throw Problem("Use a positive amount with up to two decimal places.")
  }
  let pieces = value.components(separatedBy: ".")
  let fraction = pieces.count == 2 ? String((pieces[1] + "00").prefix(2)) : "00"
  guard let amount = Int64(pieces[0] + fraction), amount > 0 else {
    throw Problem("Check the amount.")
  }
  return amount
}
private func money(_ n: Int64) -> String { "\(n/100)." + String(format: "%02d", Int(n % 100)) }

private func verifyCode(_ image: CGImage, _ payload: String) throws {
  let req = VNDetectBarcodesRequest()
  req.symbologies = [.qr]
  try VNImageRequestHandler(cgImage: image).perform([req])
  try check(
    req.results?.contains { $0.payloadStringValue == payload } == true,
    "Could not verify the QR locally. Try shorter text or check local Vision support.")
}
private func code(_ payload: String) throws -> CGImage {
  try check(!payload.isEmpty && payload.utf8.count <= 512, "Enter 1–512 bytes.")
  guard
    let filter = CIFilter(
      name: "CIQRCodeGenerator",
      parameters: [
        "inputMessage": Data(payload.utf8),
        "inputCorrectionLevel": "M",
      ]), let ci = filter.outputImage
  else { throw invalidImage }
  let qr = try pixels(ci)
  let scale = 12
  let size = (qr.width + 8) * scale
  let c = try canvas(size, size)
  c.interpolationQuality = .none
  c.draw(
    qr, in: CGRect(x: 4 * scale, y: 4 * scale, width: qr.width * scale, height: qr.height * scale))
  guard let image = c.makeImage() else { throw invalidImage }
  return image
}

extension Job {
  func upi(_ amount: Int64) throws -> String {
    try check(
      o.payload.range(
        of: #"^[a-zA-Z0-9._-]{2,64}@[a-zA-Z0-9.-]{2,64}$"#, options: .regularExpression) != nil
        && !o.recipient.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        && o.recipient.count <= 60
        && o.recipient.rangeOfCharacter(from: .controlCharacters) == nil,
      "Enter the recipient’s UPI ID and name.")
    let name = o.recipient.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
    return "upi://pay?pa=\(o.payload)&pn=\(name)&am=\(money(amount))&cu=INR"
  }
  mutating func generate() throws {
    if o.recipe == .invoice {
      try invoice()
      return
    }
    let payload: String
    switch o.qrType {
    case "Wi-Fi":
      func escape(_ value: String) -> String {
        value.map { "\\;,:\"".contains($0) ? "\\" + String($0) : String($0) }.joined()
      }
      try check(
        (1...32).contains(o.payload.utf8.count) && (8...63).contains(o.wifiKey.utf8.count)
          && (o.payload + o.wifiKey).rangeOfCharacter(from: .controlCharacters) == nil,
        "Enter a network name up to 32 bytes and a WPA passphrase of 8–63 bytes.")
      payload = "WIFI:T:WPA;S:\(escape(o.payload));P:\(escape(o.wifiKey));;"
      result.note = "Anyone with this image can read the Wi-Fi password."
    case "UPI":
      let amount = try cents(o.amount)
      payload = try upi(amount)
      result.note = "\(o.recipient) · \(o.payload) · INR \(money(amount))"
    case "Link":
      guard let link = URLComponents(string: o.payload),
        ["http", "https"].contains(link.scheme?.lowercased() ?? ""),
        link.host?.isEmpty == false, link.user == nil, link.password == nil
      else { throw Problem("Enter an HTTP or HTTPS link without credentials.") }
      payload = o.payload
    default: payload = o.payload
    }
    let im = try code(payload)
    try saveImage(im, format: "PNG")
    try verifyCode(readImage(root.child("output0.png")), payload)
    result.note += "  QR decoded locally."
  }
  mutating func invoice() throws {
    try check(
      [o.reference, o.seller, o.buyer, o.invoiceDate, o.gstin].allSatisfy {
        !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.count <= 90
          && $0.rangeOfCharacter(from: .controlCharacters) == nil
      }, "Enter seller, GSTIN, buyer, invoice number and date.")
    var entries = [(String, Int64, Int64, Int64, Int64)]()
    var subtotal: Int64 = 0
    var tax: Int64 = 0
    for line in o.lines.split(separator: "\n") {
      let fields = line.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
      guard fields.count == 4, !fields[0].isEmpty, fields[0].count <= 64,
        let qty = Int64(fields[1]), (1...999).contains(qty),
        let rate = Int64(fields[3]), (0...100).contains(rate), entries.count < 12
      else {
        throw Problem("Use up to 12 lines. Each needs item | quantity | unit price | GST percent.")
      }
      let unit = try cents(fields[2])
      let net = qty * unit
      let gst = (net * rate + 50) / 100
      entries.append((fields[0], qty, unit, rate, gst))
      subtotal += net
      tax += gst
    }
    try check(!entries.isEmpty, "Enter at least one invoice line.")
    let total = subtotal + tax
    let payload = try o.includeQR ? upi(total) : ""
    let qr = try payload.isEmpty ? nil : code(payload)
    let url = next("pdf")
    try pdfFile(url, pageSizes: [a4]) { c, _, box in
      label(c, "Tax invoice", 36, 777, 28, bold: true)
      label(c, o.reference, 346, 789, 14, maxWidth: 210, bold: true)
      label(c, o.invoiceDate, 346, 767, 12, maxWidth: 210)
      label(c, "From   " + o.seller, 36, 724, 14, maxWidth: 520, bold: true)
      label(c, "GSTIN   " + o.gstin, 36, 702, 11, maxWidth: 520)
      label(c, "Bill to   " + o.buyer, 36, 669, 14, maxWidth: 520)
      c.setFillColor(red: 0.05, green: 0.28, blue: 0.26, alpha: 1)
      c.fill(CGRect(x: 36, y: 602, width: 522, height: 32))
      let columns: [CGFloat] = [44, 226, 268, 350, 396, 477, 555]
      func row(_ fields: [String], _ y: CGFloat, header: Bool = false) {
        for (i, v) in fields.enumerated() {
          label(c, v, columns[i], y, 11, maxWidth: columns[i + 1] - columns[i] - 6, white: header, bold: header)
        }
      }
      row(["Item", "Qty", "Unit INR", "GST", "Tax", "Net"], 614, header: true)
      for (i, e) in entries.enumerated() {
        row(
          [e.0, String(e.1), money(e.2), "\(e.3)%", money(e.4), money(e.1 * e.2)],
          578 - CGFloat(i) * 23)
      }
      label(c, "Subtotal   " + money(subtotal), 304, 268, 13, maxWidth: 248)
      if o.interstate {
        label(c, "IGST   " + money(tax), 304, 242, 13)
      } else {
        label(c, "CGST   " + money(tax / 2), 304, 242, 13)
        label(c, "SGST   " + money(tax - tax / 2), 304, 220, 13)
      }
      label(c, "Total INR   " + money(total), 304, 176, 19, maxWidth: 248, bold: true)
      if let qr {
        c.interpolationQuality = .none
        c.draw(qr, in: CGRect(x: 36, y: 105, width: 169, height: 169))
        label(c, o.recipient + " · " + o.payload, 36, 82, 11, maxWidth: 510)
      }
      label(
        c, "Example template · Verify regional tax and invoicing requirements before use.", 36, 38,
        10)
    }
    if !payload.isEmpty {
      guard let page = PDFDocument(url: url)?.page(at: 0) else { throw invalidImage }
      let c = try canvas(1191, 1684)
      c.scaleBy(x: 2, y: 2)
      page.draw(with: .mediaBox, to: c)
      guard let image = c.makeImage() else { throw invalidImage }
      try verifyCode(image, payload)
    }
    result.note =
      (o.includeQR ? "\(o.recipient) · \(o.payload) · QR checked · " : "")
      + "Total INR \(money(total))"
    try record(url, "GST \(money(tax)) · \(o.interstate ? "IGST":"CGST + SGST")")
  }
}
