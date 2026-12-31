import Core
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

// The preview is the encoded file. Saving it never re-encodes at a different quality.
struct FittedJPEG {
  let data: Data
  let width, height: Int
  static let limits = [100, 500, 1000, 2000]
  static let edges = [1024, 1600, 2400]

  static func supports(_ file: Item) -> Bool {
    file.readyToOrganize && file.size > 0 && file.size <= 32 * 1024 * 1024
      && ["jpg", "jpeg", "png", "heic", "webp", "tif", "tiff"].contains(file.url.pathExtension.lowercased())
  }

  static func render(_ file: Item, kb: Int, edge: Int) throws -> Self {
    try check(supports(file) && limits.contains(kb) && edges.contains(edge)
              && file.stamp.matches(file.url) && !file.url.inVault,
              "Select a current local image up to 32 MB.")
    try Task.checkCancellation()
    let resource = try file.url.resourceValues(forKeys: [.volumeIsLocalKey, .isAliasFileKey])
    var status = stat()
    try check(resource.volumeIsLocal == true && resource.isAliasFile != true
              && lstat(file.url.path, &status) == 0 && status.st_flags & UInt32(SF_DATALESS) == 0,
              "Download the original to a local folder first.")
    let input = try readHandle(file.url)
    defer { try? input.close() }
    let invalid = Problem("Choose a single, readable photo up to 48 megapixels.")
    guard let contents = try input.read(upToCount: Int(file.size) + 1),
          contents.count == file.size, file.stamp.matches(file.url),
          let source = CGImageSourceCreateWithData(contents as CFData, nil),
          CGImageSourceGetCount(source) == 1, CGImageSourceGetStatus(source) == .statusComplete,
          let type = CGImageSourceGetType(source) as String?,
          [UTType.jpeg, .png, .heic, .webP, .tiff].contains(where: { $0.identifier == type }),
          let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let w = info[kCGImagePropertyPixelWidth] as? Int, let h = info[kCGImagePropertyPixelHeight] as? Int,
          w > 0, h > 0, w <= 48_000_000 / h else { throw invalid }

    // Apply EXIF orientation to pixels. Drawing onto a new canvas omits the original metadata.
    let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                  kCGImageSourceCreateThumbnailWithTransform: true,
                                  kCGImageSourceThumbnailMaxPixelSize: min(edge, max(w, h))]
    guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary),
          image.width <= edge, image.height <= edge,
          let space = CGColorSpace(name: CGColorSpace.sRGB),
          let canvas = CGContext(data: nil, width: image.width, height: image.height,
                                 bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                 bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw invalid }
    let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
    canvas.setFillColor(gray: 1, alpha: 1)
    canvas.fill(rect)
    canvas.draw(image, in: rect)
    guard let pixels = canvas.makeImage() else { throw invalid }
    var lo = 30, hi = 95
    var best: Data?
    while lo <= hi {
      try Task.checkCancellation()
      let quality = (lo + hi) / 2
      let encoded = NSMutableData()
      guard let dest = CGImageDestinationCreateWithData(encoded, UTType.jpeg.identifier as CFString, 1, nil)
      else { throw invalid }
      let options = [kCGImageDestinationLossyCompressionQuality: Double(quality) / 100]
      CGImageDestinationAddImage(dest, pixels, options as CFDictionary)
      guard CGImageDestinationFinalize(dest) else { throw invalid }
      if encoded.length <= kb * 1000 {
        best = encoded as Data
        lo = quality + 1
      } else { hi = quality - 1 }
    }
    guard let best else { throw Problem("Choose a shorter edge or a larger file limit.") }
    guard let output = CGImageSourceCreateWithData(best as CFData, nil),
          let decoded = CGImageSourceCreateImageAtIndex(output, 0, nil),
          decoded.width == pixels.width, decoded.height == pixels.height else { throw invalid }
    return Self(data: best, width: pixels.width, height: pixels.height)
  }

  func save(beside file: Item, managed: [URL]) throws -> URL {
    let dir = file.url.parent
    try check(Self.supports(file) && !dir.inVault && !managed.contains { file.url.within($0) }
              && file.stamp.matches(file.url), "The file or location changed. Scan again.")
    try Task.checkCancellation()
    let parent = try Stamp(dir, directory: true).key
    try check(dir.free >= Int64(data.count), "Check available disk space before saving this copy.")
    let stem = String(decoding: file.url.deletingPathExtension().name.utf8.prefix(160), as: UTF8.self)
    let output = dir.child(stem + " - Fitted.jpg").vacant()
    let temporary = dir.child(".floppy-" + UUID().uuidString + ".part")
    let handle = try createHandle(temporary)
    defer { try? fm.removeItem(at: temporary) }
    try handle.write(contentsOf: data)
    try handle.synchronize()
    try handle.close()
    let checkData = try Data(contentsOf: temporary)
    try check(checkData == data && file.stamp.matches(file.url), "Could not verify this copy. Scan again.")
    try Task.checkCancellation()
    try check(try Stamp(dir, directory: true).key == parent && !dir.inVault,
              "The destination changed. Choose the image again.")
    try publish(temporary, output)
    return output
  }
}

struct ImageExport: View {
  let file: Item
  @Environment(\.dismiss) private var dismiss
  @EnvironmentObject private var model: Model
  @Local private var kb = 500
  @Local private var edge = 1600
  @Local private var result: FittedJPEG?
  @Local private var renderedOptions = [Int]()
  @Local private var error: String?
  @Local private var saved: URL?
  @Local private var saving = false

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Label("Fit image", systemImage: "photo").font(.title2.weight(.semibold))
      Text(file.name + " · " + bytes(file.size)).lineLimit(1).truncationMode(.middle)
      HStack {
        Picker("Limit", selection: $kb) {
          ForEach(FittedJPEG.limits, id: \.self) { Text("\($0) KB") }
        }
        Picker("Longest edge", selection: $edge) {
          ForEach(FittedJPEG.edges, id: \.self) { Text("\($0) px") }
        }
      }.disabled(saving || saved != nil)
      ZStack {
        if let result, renderedOptions == [kb, edge], let image = NSImage(data: result.data) {
          Image(nsImage: image).resizable().scaledToFit().accessibilityLabel("JPEG preview")
        } else if error == nil { ProgressView("Preparing preview…") }
      }.frame(maxWidth: .infinity).frame(height: 178).padding(8).card(12)
      if let error { Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
      if let result, renderedOptions == [kb, edge] {
        Text("JPEG · \(result.width) × \(result.height) px · \(result.data.count) bytes")
          .font(.headline).monospacedDigit()
      }
      Text("Saves a separate JPEG beside the original. Transparency becomes white, colors convert to sRGB and source metadata is omitted.")
        .font(.callout).foregroundStyle(FloppyStyle.muted).fixedSize(horizontal: false, vertical: true)
      HStack {
        if let saved {
          Text(saved.name).lineLimit(1).truncationMode(.middle).help(saved.path)
          Spacer()
          Button("Show in Finder") { reveal(saved) }
          Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
        } else {
          Spacer()
          Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).disabled(saving)
          Button("Save a copy") { save() }.keyboardShortcut(.defaultAction).disabled(result == nil || renderedOptions != [kb, edge] || saving)
        }
      }
    }.padding(22).frame(width: 510).interactiveDismissDisabled(saving)
      .task(id: [kb, edge]) {
        error = nil
        result = nil
        let task = Task.detached(priority: .userInitiated) { [file, kb, edge] in
          try FittedJPEG.render(file, kb: kb, edge: edge)
        }
        await withTaskCancellationHandler {
          do {
            let image = try await task.value
            if !Task.isCancelled { renderedOptions = [kb, edge]; result = image }
          } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        } onCancel: { task.cancel() }
      }
  }

  private func save() {
    guard let result, renderedOptions == [kb, edge], !saving else { return }
    saving = true
    error = nil
    let managed = model.managedRoots
    Task {
      defer { saving = false }
      do {
        saved = try await Task.detached { [file] in try result.save(beside: file, managed: managed) }.value
      } catch { self.error = error.localizedDescription }
    }
  }
}
