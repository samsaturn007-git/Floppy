import Core
import PDFKit
import SwiftUI
import Vision

enum Excerpts {
  static func read(_ file: URL) throws -> String {
    let text: String
    switch file.pathExtension.lowercased() {
    case "pdf":
      text = PDFDocument(url: file)?.page(at: 0)?.string ?? ""
    case "txt", "md", "csv", "rtf":
      let h = try readHandle(file)
      defer { try? h.close() }
      text = String(decoding: (try h.read(upToCount: 2048)) ?? Data(), as: UTF8.self)
    default:
      let request = VNRecognizeTextRequest()
      request.recognitionLevel = .accurate
      try VNImageRequestHandler(url: file, options: [:]).perform([request])
      text = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.prefix(12)
        .joined(separator: "\n")
    }
    return String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(600))
  }
}
struct NameEditor: View {
  @EnvironmentObject var m: Model
  @Environment(\.dismiss) var dismiss
  let f: Item
  let excerpt: String
  @Local var name = ""
  var suggestions: [String] {
    let source = f.url.deletingPathExtension().name
    let stamp = f.stamp.date.formatted(.iso8601.year().month().day())
    var choices = [stamp + " " + source, f.category + " " + stamp + " " + source]
    if let first = excerpt.split(separator: "\n").first, first.count > 3 {
      let words = first.split { !$0.isLetter && !$0.isNumber }.prefix(8)
      if !words.isEmpty { choices.insert(String(words.joined(separator: " ").prefix(65)), at: 0) }
    }
    return choices
  }
  var dest: URL {
    f.url.parent.child(name + (f.url.pathExtension.isEmpty ? "" : "." + f.url.pathExtension))
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      SheetBody {
        Text("Suggest a name").font(.title2.bold())
        Text(f.url.path).foregroundStyle(.secondary)
        Text("Local suggestions use the modified date, file kind and any excerpt you requested.")
          .fixedSize(horizontal: false, vertical: true)
        ForEach(suggestions, id: \.self) { s in Button(s) { name = s }.buttonStyle(.link).lineLimit(2)
        }
        HStack {
          TextField("New filename", text: $name)
          Text(f.url.pathExtension)
        }
        Text("Occupied names receive a number. Undo is available in Activity.").font(.callout)
          .foregroundStyle(.secondary)
      }
      HStack {
        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
        Spacer()
        Button("Rename") {
          let target = dest
          dismiss()
          m.run("Renaming") { c, db in
            let r = try MoveIntent.move(f, to: target, db: db, progress: c.tick)
            try db.save(r)
            return "Renamed to " + r.target.name
          } done: {
            m.scan.files.removeAll { $0.id == f.id }
            m.route = .page(.activity)
          }
        }.disabled(
          name.trimmingCharacters(in: .whitespaces).isEmpty || name.hasPrefix(".")
            || name.contains("/") || name.contains(":") || dest.name == f.name
            || dest.name.utf8.count > 255)
      }
    }.padding(22).frame(width: 460)
  }
}
