import AVKit
import Core
import PDFKit
import SwiftUI

struct StudioPanel: View {
  @EnvironmentObject private var m: Model
  @Environment(\.dismiss) private var dismiss
  @Local private var files: [Item]
  @Local private var options: StudioOptions
  @Local private var destination: URL?
  @Local private var reading: StudioReview?
  @Local private var review: StudioReview?
  @Local private var saved = [Receipt]()
  @Local private var notice = ""
  @Local private var approved = false
  @Local private var zoom = false
  @Local private var index = 0
  @Local private var work: Task<Void, Never>?
  @Local private var cancelled = false
  @Local private var sharing = false
  private let choices: [Recipe]

  init(files: [Item], command: ToolCommand) {
    _files = Local(initialValue: files)
    _destination = Local(initialValue: files.first?.url.parent)
    let list = Recipe.available(files)
    choices = list
    let initial = command == .docs ? Recipe.pdf : command == .redact ? .redact : list.first ?? .qr
    _options = Local(initialValue: StudioOptions(initial))
  }
  private var recipe: Recipe { options.recipe }
  private var busy: Bool { work != nil }
  private var row: StudioReview.Row? {
    guard let review, review.rows.indices.contains(index) else { return nil }
    return review.rows[index]
  }
  private var path: URL? { saved.indices.contains(index) ? saved[index].target : row?.staged }
  private var missing: String? {
    let names = recipe.media ? ["ffmpeg", "ffprobe"] : options.format == "WebP" ? ["cwebp"] : []
    guard let name = names.first(where: { StudioPlan.installed($0) == nil }) else { return nil }
    return "Install \(name) locally in Homebrew’s bin folder to continue."
  }
  private func reset() {
    review = nil
    approved = false
    index = 0
    zoom = false
    notice = ""
  }
  private func run<T>(_ operation: @escaping () throws -> T, done: @escaping (T) -> Void) {
    let scope = m.storageExclusions
    cancelled = false
    notice = ""
    work = Task { @MainActor in
      let job = Task.detached(priority: .background) { try operation() }
      defer {
        work = nil
        cancelled = false
      }
      do {
        let value = try await withTaskCancellationHandler(
          operation: { try await job.value }, onCancel: { job.cancel() })
        try Task.checkCancellation()
        guard m.storageExclusions == scope else { throw Problem("Scope changed. Review again.") }
        done(value)
      } catch {
        notice =
          Task.isCancelled || error is CancellationError
          ? "Stopped. Check Activity for completed files." : error.localizedDescription
      }
      try? m.reload()
    }
  }
  private func prepare(read: Bool = false) {
    guard let destination else { return }
    let selection = files
    let excluded = m.storageExclusions
    let settings = read ? StudioOptions(.inspect) : options
    reset()
    run({
      try StudioPlan(settings, files: selection, destination: destination, excluded: excluded)
        .prepare { _, _ in try Task.checkCancellation() }
    }) { rendered in
      if read {
        reading = rendered
        options.masks = rendered.result.masks
      } else {
        review = rendered
      }
    }
  }
  private func save() {
    guard let journal = m.journal, let review, review.plan.options == options,
      review.plan.excluded == m.storageExclusions
    else {
      notice = "Check Activity storage and review again."
      return
    }
    let yes = approved
    run({
      try review.save(journal, approved: yes) { _, _ in try Task.checkCancellation() }
    }) { receipts in
      saved = receipts
      notice = "Saved \(receipts.count) · Undo to Trash in Activity"
      reading = nil
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        UtilityTitle(title: saved.isEmpty ? review == nil ? "Studio" : "Review copies" : "Saved copies",
                     icon: saved.isEmpty ? "wand.and.stars" : "checkmark.circle")
        Spacer()
        Picker(
          "Tool",
          selection: Binding(
            get: { recipe },
            set: { next in
              options = StudioOptions(next)
              reading = nil
              reset()
            })
        ) { ForEach(choices, id: \.self) { Text($0.rawValue) } }
        .frame(width: 236).disabled(review != nil || busy)
      }
      Divider()
      Group {
        if let review {
          results(review)
        } else if recipe == .inspect || recipe == .redact {
          privacy
        } else {
          editor
        }
      }.frame(maxWidth: .infinity, maxHeight: .infinity).disabled(busy)
      Divider()
      footer.glassAction()
    }
    .padding(18).frame(width: 724, height: 510)
    .interactiveDismissDisabled(busy)
    .onDisappear {
      work?.cancel()
      reading = nil
      review = nil
    }
    .onChange(of: m.storageExclusions) {
      work?.cancel()
      dismiss()
    }
  }
  private var inputs: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(files.count == 1 ? "Source file" : "Input order").font(.headline)
      ForEach(Array(files.enumerated()), id: \.element.id) { i, f in
        HStack {
          if files.count > 1 {
            Text("\(i+1)").monospacedDigit().foregroundStyle(.secondary)
          } else {
            Tile(icon: "doc", color: FloppyStyle.jade, size: 26)
          }
          Text(f.name).lineLimit(1).truncationMode(.middle).help(f.url.path)
          Spacer()
          if files.count > 1 {
            Button("Earlier", systemImage: "chevron.up") { files.swapAt(i, i - 1) }.disabled(i == 0)
            Button("Later", systemImage: "chevron.down") { files.swapAt(i, i + 1) }.disabled(
              i == files.count - 1)
          }
        }.labelStyle(.iconOnly).controlSize(.small)
      }
    }
  }
  private var location: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Text("Save copies in").font(.headline)
        Spacer()
        Button("Choose…") {
          if let folder = choose("Save copies in").first {
            destination = folder
            reading = nil
            options.masks = []
            notice = ""
          }
        }.glassAction()
      }
      HStack(alignment: .center, spacing: 9) {
        Tile(icon: "folder", color: FloppyStyle.jade, size: 26)
        Text(destination?.path ?? "Choose a local folder").lineLimit(2).truncationMode(.middle)
          .textSelection(.enabled).font(.callout).help(destination?.path ?? "Choose a local folder")
      }
      if let destination,
        let plan = try? StudioPlan(
          options, files: files, destination: destination, excluded: m.storageExclusions)
      {
        Text("Allow \(bytes(plan.scratch)) for private staging. Originals stay in place.")
          .foregroundStyle(.secondary).font(.callout)
      }
    }
  }
  private var editor: some View {
    HStack(alignment: .top, spacing: 18) {
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          if !files.isEmpty {
            inputs.padding(12).card(12)
          }
          location.padding(12).card(12)
          Label("Processed on this Mac", systemImage: "lock.shield").font(.headline).foregroundStyle(
            FloppyStyle.link)
          Text(recipe.warning).font(.callout).foregroundStyle(FloppyStyle.muted)
            .fixedSize(horizontal: false, vertical: true)
          if let missing { Text(missing).foregroundStyle(.red) }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(5)
      }.scrollWhenNeeded().frame(width: 304)
      Divider()
      ScrollView {
        StudioOptionsView(o: $options, count: files.count).padding(6)
      }.scrollWhenNeeded().id(recipe)
    }
  }
  private var privacy: some View {
    HStack(spacing: 16) {
      if let sample = reading?.rows.first, let im = NSImage(contentsOf: sample.staged) {
        MaskEditor(image: im, rects: $options.masks, editable: recipe == .redact)
      } else {
        VStack(spacing: 14) {
          Image(systemName: "viewfinder").font(.largeTitle).foregroundStyle(FloppyStyle.link)
          Text(files.first?.name ?? "").lineLimit(2)
          Text("Scan text, faces and QR codes on this Mac.").foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, maxHeight: .infinity).card(12)
      }
      Divider()
      ScrollView {
        VStack(alignment: .leading, spacing: 10) {
          if let result = reading?.result {
            Text(result.note).font(.headline)
            if recipe == .redact {
              Text("Drag to cover an area. Click a mask to remove it.")
              HStack {
                Button("Undo last") { _ = options.masks.popLast() }.disabled(options.masks.isEmpty)
                Button("Reset") { options.masks = result.masks }
                Text("\(options.masks.count) masks").monospacedDigit()
              }
              Button("Add center mask") {
                options.masks.append(CGRect(x: 0.3, y: 0.42, width: 0.4, height: 0.16))
              }
              if !options.masks.isEmpty {
                MaskPosition(
                  rect: Binding(
                    get: { options.masks.last ?? .zero },
                    set: { r in
                      guard !options.masks.isEmpty else { return }
                      options.masks[options.masks.count - 1] = r
                    })
                ).id(options.masks.count)
              }
            } else {
              Button("Copy recognized text") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(result.text, forType: .string)
              }.disabled(result.text.isEmpty)
              Text(result.text).textSelection(.enabled)
            }
          }
          Text(recipe.warning).font(.callout).foregroundStyle(.secondary)
          if recipe == .redact || reading == nil { location }
        }.padding(5)
      }.scrollWhenNeeded().frame(width: 252)
    }
  }

  private func results(_ value: StudioReview) -> some View {
    HStack(spacing: 14) {
      if let path {
        StudioPreview(url: path, password: options.newPassword, text: value.result.text, zoom: zoom)
          .id(path).frame(maxWidth: .infinity, maxHeight: .infinity).card(10)
      }
      Divider()
      ScrollView {
        VStack(alignment: .leading, spacing: 10) {
          if !value.result.note.isEmpty {
            Text(value.result.note).fontWeight(.medium).fixedSize(horizontal: false, vertical: true)
          }
          if recipe == .redact {
            Toggle("Actual pixels", isOn: $zoom)
            if !value.result.text.isEmpty {
              Text("Still readable").font(.headline)
              Text(value.result.text).textSelection(.enabled)
            }
          }
          Text("\(value.rows.count) output(s)").font(.headline)
          ForEach(Array(value.rows.enumerated()), id: \.offset) { i, record in
            Button {
              index = i
            } label: {
              VStack(alignment: .leading, spacing: 4) {
                Text(record.target.name).lineLimit(2).truncationMode(.middle)
                Text(record.detail).font(.caption)
                Text("\(record.size) bytes").monospacedDigit().font(.callout)
              }.padding(7).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(RowButton(selected: index == i)).help(record.target.path)
          }
          Text(value.plan.destination.path).textSelection(.enabled).font(.caption)
          if recipe == .redact && !saved.isEmpty, let receipt = saved.first {
            Button("Share redacted copy…", systemImage: "square.and.arrow.up") {
              guard receipt.after.matches(receipt.target),
                (try? LocalSelection.checkURL(receipt.target, excluded: m.storageExclusions)) != nil
              else {
                notice = "The saved copy changed."
                return
              }
              sharing = true
            }.background(ShareAnchor(show: $sharing, url: receipt.target))
            Button("Open original") {
              if receipt.before.matches(receipt.source) {
                NSWorkspace.shared.open(receipt.source)
              } else {
                notice = "The original changed or moved."
              }
            }
          }
        }.padding(4).frame(maxWidth: .infinity, alignment: .leading)
      }.scrollWhenNeeded().frame(width: 244)
    }
  }

  private var footer: some View {
    HStack {
      if busy {
        ScanIndicator()
        Text(
          cancelled
            ? "Stopping…" : review == nil ? "Checking local outputs…" : "Saving verified files…")
        Spacer()
        Button("Stop") {
          cancelled = true
          work?.cancel()
        }.disabled(cancelled).keyboardShortcut(.cancelAction)
      } else {
        if !notice.isEmpty {
          Text(notice).lineLimit(3).font(.callout).help(notice)
        } else if review != nil && saved.isEmpty {
          Toggle(
            recipe == .redact
              ? "I checked the exported pixels for private details"
              : "I reviewed the outputs and destination", isOn: $approved
          )
          .toggleStyle(.checkbox)
        } else {
          Text("Local only · Originals kept").foregroundStyle(.secondary)
        }
        Spacer()
        if !saved.isEmpty {
          Button("Show in Finder") {
            NSWorkspace.shared.activateFileViewerSelecting(saved.map(\.target))
          }
          Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
        } else if review != nil {
          Button("Back") { reset() }.keyboardShortcut(.cancelAction)
          Button("Save copies") { save() }.glassAction(primary: true).disabled(!approved || !notice.isEmpty)
        } else {
          Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
          if (recipe == .redact || recipe == .inspect) && reading == nil {
            Button("Scan locally") { prepare(read: true) }.keyboardShortcut(.defaultAction).glassAction(primary: true)
          } else if recipe != .inspect {
            Button("Preview") { prepare() }.disabled(
              destination == nil || missing != nil || (recipe == .redact && options.masks.isEmpty)
            )
            .keyboardShortcut(.defaultAction).glassAction(primary: true)
          }
        }
      }
    }.frame(minHeight: 32)
  }
}

private struct ShareAnchor: NSViewRepresentable {
  @Binding var show: Bool
  let url: URL
  func makeNSView(context: Context) -> NSView { NSView() }
  func updateNSView(_ view: NSView, context: Context) {
    if show {
      DispatchQueue.main.async {
        show = false
        NSSharingServicePicker(items: [url]).show(
          relativeTo: view.bounds, of: view, preferredEdge: .minY)
      }
    }
  }
}

private struct MaskPosition: View {
  @Binding var rect: CGRect
  var body: some View {
    VStack(alignment: .leading) {
      Text("Last mask").font(.caption)
      Slider(value: $rect.size.width, in: 0.001...1) { Text("Width") }
        .onChange(of: rect.width) { rect.origin.x = min(rect.origin.x, 1 - rect.width) }
      Slider(value: $rect.size.height, in: 0.001...1) { Text("Height") }
        .onChange(of: rect.height) { rect.origin.y = min(rect.origin.y, 1 - rect.height) }
      Slider(value: $rect.origin.x, in: 0...max(0.00001, 1 - rect.width)) { Text("Left") }
      Slider(value: $rect.origin.y, in: 0...max(0.00001, 1 - rect.height)) { Text("Bottom") }
    }
  }
}

private struct MaskEditor: View {
  let image: NSImage
  @Binding var rects: [CGRect]
  let editable: Bool
  @Local private var current: CGRect?
  var body: some View {
    GeometryReader { g in
      let factor = min(g.size.width / image.size.width, g.size.height / image.size.height)
      let w = image.size.width * factor
      let h = image.size.height * factor
      ZStack(alignment: .topLeading) {
        Image(nsImage: image).resizable().frame(width: w, height: h)
        if editable {
          ForEach(Array((rects + (current.map { [$0] } ?? [])).enumerated()), id: \.offset) {
            i, r in
            Rectangle().fill(.black).overlay(Rectangle().stroke(FloppyStyle.jade, lineWidth: 1))
              .frame(width: w * r.width, height: h * r.height).offset(
                x: r.minX * w, y: (1 - r.maxY) * h
              )
              .accessibilityLabel("Mask \(i+1)")
          }
        }
      }.frame(width: w, height: h).contentShape(Rectangle())
        .gesture(
          DragGesture(minimumDistance: 0).onChanged { e in
            guard editable else { return }
            let a = e.startLocation
            let b = e.location
            let raw = CGRect(
              x: min(a.x, b.x) / w, y: 1 - max(a.y, b.y) / h, width: abs(a.x - b.x) / w,
              height: abs(a.y - b.y) / h)
            current = raw.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
          }.onEnded { e in
            defer { current = nil }
            guard editable else { return }
            if let r = current, r.width * w > 3 && r.height * h > 3 {
              rects.append(r)
            } else if let i = rects.lastIndex(where: {
              $0.contains(CGPoint(x: e.location.x / w, y: 1 - e.location.y / h))
            }) {
              rects.remove(at: i)
            }
          }
        ).position(x: g.size.width / 2, y: g.size.height / 2)
    }
  }
}

private struct StudioPreview: View {
  let url: URL, password: String, text: String, zoom: Bool
  var body: some View {
    if url.pathExtension == "pdf" {
      StudioPDF(url: url, password: password)
    } else if ["txt", "rtf"].contains(url.pathExtension) {
      ScrollView { Text(text).textSelection(.enabled).padding() }.scrollWhenNeeded()
    } else if let image = NSImage(contentsOf: url) {
      if zoom, let rep = image.representations.first {
        ScrollView([.vertical, .horizontal]) {
          Image(nsImage: image).resizable().frame(
            width: CGFloat(rep.pixelsWide), height: CGFloat(rep.pixelsHigh))
        }
      } else {
        Image(nsImage: image).resizable().scaledToFit().padding(6)
      }
    } else {
      StudioPlayer(url: url)
    }
  }
}

private struct StudioPDF: NSViewRepresentable {
  let url: URL, password: String
  func makeNSView(context: Context) -> PDFView {
    let view = PDFView()
    let doc = PDFDocument(url: url)
    if !password.isEmpty { _ = doc?.unlock(withPassword: password) }
    view.document = doc
    view.autoScales = true
    view.displayMode = .singlePageContinuous
    return view
  }
  func updateNSView(_ view: PDFView, context: Context) {}
}

private struct StudioPlayer: NSViewRepresentable {
  let url: URL
  func makeNSView(context: Context) -> AVPlayerView {
    let view = AVPlayerView()
    view.player = AVPlayer(url: url)
    view.controlsStyle = .inline
    view.allowsPictureInPicturePlayback = false
    return view
  }
  func updateNSView(_ view: AVPlayerView, context: Context) {}
  static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) {
    view.player?.pause()
    view.player = nil
  }
}
