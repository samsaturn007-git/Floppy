import Core
import SwiftUI

struct StudioOptionsView: View {
  @Binding var o: StudioOptions
  var count: Int
  private var r: Recipe { o.recipe }
  func number(_ title: String, _ value: Binding<Int>) -> some View {
    HStack {
      Text(title)
      Spacer()
      TextField(title, value: value, format: .number.grouping(.never)).labelsHidden()
        .multilineTextAlignment(.trailing).frame(width: 82)
    }
  }
  func seconds(_ title: String, _ value: Binding<Double>) -> some View {
    HStack {
      Text(title)
      Spacer()
      TextField(title, value: value, format: .number.grouping(.never)).labelsHidden()
        .multilineTextAlignment(.trailing).frame(width: 82)
    }
  }
  func menu(_ label: String, _ options: [String], _ binding: Binding<String>) -> some View {
    Picker(label, selection: binding) { ForEach(options, id: \.self) { Text($0) } }
  }
  private var rotation: some View {
    Picker("Rotate clockwise", selection: $o.rotation) {
      ForEach([0, 90, 180, 270], id: \.self) { Text("\($0)°") }
    }
  }
  private var ceiling: some View { number("Limit in KB · 0 for none", $o.kb) }

  @ViewBuilder var image: some View {
    if r == .image || r == .collage {
      menu("Format", ["JPEG", "PNG", "HEIC", "WebP"], $o.format)
      if o.format == "WebP" { Text("WebP requires local cwebp.").font(.caption) }
    }
    if r == .passport || r == .sheet {
      number("Width in mm", $o.width)
      number("Height in mm", $o.height)
      number("Resolution in dpi", $o.dpi)
      if r == .sheet { Text("8 photos on 4 × 6 inches, rotated to fit.").font(.caption) }
    } else if r == .image || r.example {
      number("Width in pixels", $o.width)
      number("Height in pixels", $o.height)
      Text("Set one edge to 0 to keep the aspect ratio. Two edges crop from the center.").font(
        .caption
      ).foregroundStyle(.secondary)
      if r == .image {
        menu("Crop", ["Original", "1:1", "4:3", "3:2", "16:9", "9:16"], $o.crop).disabled(
          o.width > 0 && o.height > 0)
      }
    }
    if r != .cards && r != .sheet {
      ceiling
      if o.format != "PNG" {
        Stepper("Quality up to \(o.quality)%", value: $o.quality, in: 30...100, step: 5)
      }
    }
    rotation
    Toggle("Deskew document edges", isOn: $o.deskew)
    Toggle("Reduce paper shadows", isOn: $o.clean)
    menu(
      "Background", ["Keep", "Remove", "White", "Blue", "Key white", "Key to blue"], $o.background)
    if o.background.hasPrefix("Key") {
      Text("Replaces all near-white pixels, including white details.").font(.caption)
    }
    if r == .image || r.example {
      Toggle("Drop shadow", isOn: $o.shadow)
      TextField("Caption", text: $o.annotation)
      TextField("Watermark", text: $o.watermark)
    }
    if r == .cards { Text("First file on top, second below · 85.6 × 54 mm slots.").font(.caption) }
  }
  @ViewBuilder var documents: some View {
    SecureField("Original owner password, if protected", text: $o.password)
    if r != .unlock {
      TextField("Page order, e.g. 3, 1, 2", text: $o.order)
      Text("Count across inputs. Leave blank for all pages or omit numbers to remove pages.").font(
        .caption
      ).foregroundStyle(.secondary)
      rotation
      if r != .pages { Toggle("Recognize text with Vision", isOn: $o.ocr) }
    }
    if r == .pdf || r == .splitPDF {
      Toggle("Compress page images", isOn: $o.compress)
      Toggle("Normalize to A4", isOn: $o.a4)
      if r == .pdf { Toggle("Two pages per A4 sheet", isOn: $o.twoUp) }
      Toggle("Number pages", isOn: $o.number)
      TextField("Watermark", text: $o.watermark)
      SecureField("New PDF password · optional", text: $o.newPassword)
      Divider()
      Text("Fill & sign").font(.headline)
      TextField("PDF text field name", text: $o.field)
      TextField("Field value", text: $o.value)
      TextField("Place text on page", text: $o.annotation)
      HStack {
        Toggle("Today’s date", isOn: $o.dateMark)
        Toggle("Check mark", isOn: $o.tick)
      }
      number("Page after ordering", $o.markPage)
      number("From left (%)", $o.markX)
      number("From top (%)", $o.markY)
      SignaturePad(strokes: $o.drawing)
    }
  }
  @ViewBuilder var media: some View {
    if r == .video { menu("Container", ["MP4", "MOV"], $o.format) }
    if r == .audio { menu("Format", ["M4A", "WAV", "AIFF", "FLAC"], $o.format) }
    if r == .video || r == .audio {
      Toggle("Remux without re-encoding", isOn: $o.remux)
        .onChange(of: o.remux) {
          if o.remux {
            o.start = 0
            o.end = 0
            o.speed = 1
            o.join = false
            o.split = 0
            o.crop = "Original"
            o.kb = 0
          }
        }
    }
    if !o.remux {
      seconds(r == .frame ? "Frame at (s)" : "Start (s)", $o.start)
      if r != .frame {
        seconds("End (s) · 0 for full", $o.end)
        if count > 1 {
          Toggle("Join in this order", isOn: $o.join).onChange(of: o.join) { o.split = 0 }
        }
        if !o.join { seconds("Split every (s) · 0 for off", $o.split) }
        HStack {
          Slider(value: $o.speed, in: 0.5...2, step: 0.05) { Text("Speed") }
          Text(String(format: "%.2f×", o.speed)).monospacedDigit()
        }
      }
      if r != .audio { menu("Center crop", ["Original", "1:1", "4:3", "16:9", "9:16"], $o.crop) }
      ceiling
    }
    if r == .video || r == .proxy { Toggle("Mute video", isOn: $o.mute) }
    if r == .gif { Text("Silent · up to 30 seconds at 10 fps.") }
    if r == .proxy { Text("H.264 working copy up to 960 px wide.") }
    if o.join && r != .audio { Text("Joined clips fit a 16∶9 frame.") }
    if r == .audio {
      Text("Use M4A to target a file size. Other formats require enough space for the full track.")
    }
  }
  @ViewBuilder var payments: some View {
    TextField("UPI ID", text: $o.payload)
    TextField("Recipient name", text: $o.recipient)
    if r == .qr { TextField("Amount in INR", text: $o.amount) }
    Text("Confirm the recipient and total on the next screen.").font(.caption)
  }
  @ViewBuilder var generators: some View {
    if r == .qr {
      menu("Contents", ["Link", "Text", "Wi-Fi", "UPI"], $o.qrType)
        .onChange(of: o.qrType) {
          o.payload = ""
          o.wifiKey = ""
          o.recipient = ""
          o.amount = ""
        }
      if o.qrType == "Wi-Fi" {
        TextField("Network name", text: $o.payload)
        SecureField("WPA password", text: $o.wifiKey)
        Text("The exported QR contains the password. No password is added to Activity.")
      } else if o.qrType == "UPI" {
        payments
      } else {
        TextField(o.qrType == "Link" ? "https://…" : "QR text", text: $o.payload, axis: .vertical)
          .lineLimit(2...6)
      }
    } else {
      TextField("Invoice number", text: $o.reference)
      TextField("Date", text: $o.invoiceDate)
      TextField("Seller and address", text: $o.seller)
      TextField("Seller GSTIN", text: $o.gstin)
      TextField("Buyer and address", text: $o.buyer)
      Text("Item | Quantity | INR each | GST %").font(.callout.weight(.medium))
      TextField("Design | 2 | 500 | 18", text: $o.lines, axis: .vertical).lineLimit(3...12)
      Toggle("Interstate · IGST", isOn: $o.interstate)
      Toggle("Include UPI QR", isOn: $o.includeQR)
      if o.includeQR { payments }
    }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      if r.media {
        media
      } else if r.document {
        documents
      } else if r.generates {
        generators
      } else if r != .redact && r != .inspect {
        image
      }
    }.textFieldStyle(.roundedBorder).toggleStyle(.checkbox)
  }
}

private struct SignaturePad: View {
  @Binding var strokes: [[CGPoint]]
  @Local private var drawing = false
  var body: some View {
    VStack {
      HStack {
        Text("Draw signature")
        Spacer()
        Button("Clear") { strokes = [] }
      }
      GeometryReader { g in
        Canvas { context, size in
          for stroke in strokes {
            var path = Path()
            path.addLines(stroke.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) })
            context.stroke(path, with: .color(.primary), lineWidth: 2)
          }
        }.background(.quaternary, in: RoundedRectangle(cornerRadius: 8)).contentShape(Rectangle())
          .gesture(
            DragGesture(minimumDistance: 0).onChanged { e in
              if !drawing {
                strokes.append([])
                drawing = true
              }
              let p = CGPoint(
                x: min(1, max(0, e.location.x / g.size.width)),
                y: min(1, max(0, e.location.y / g.size.height)))
              if !strokes.isEmpty && strokes[strokes.count - 1].count < 2000 {
                strokes[strokes.count - 1].append(p)
              }
            }.onEnded { _ in drawing = false })
      }.frame(height: 92)
    }
  }
}
