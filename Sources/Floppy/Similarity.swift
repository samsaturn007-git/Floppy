import AVFoundation
import Core
import ImageIO

// Opt-in, in-memory comparison. No result from this engine is a duplicate
// group, a keeper decision or a cleanup proposal.
enum Similarity {
  enum Kind: String, CaseIterable, Identifiable {
    case images = "Images", movies = "Videos", audio = "Audio"
    var id: Self { self }
    var evidence: String {
      switch self {
      case .images: "Oriented thumbnails, aspect ratio and color"
      case .movies: "Duration and three frames at 15%, 50% and 85%"
      case .audio: "Duration and five short samples of the first channel"
      }
    }
    var extensions: Set<String> {
      switch self {
      case .images: ["jpeg", "jpg", "png", "tif", "tiff", "heic", "webp"]
      case .movies: ["mp4", "mov", "m4v"]
      case .audio: ["mp3", "m4a", "wav", "aif", "aiff", "flac", "caf"]
      }
    }
  }

  struct Pair: Identifiable {
    let first, second: Item
    let duration: Double?
    var id: URL { second.id }
  }
  struct Report {
    var compared = 0, skipped = 0, pairs = [Pair]()
    var limited = false
  }

  private struct Sample {
    let file: Item
    let aspect: Double
    let duration: Double?
    let vector: [Float]
    func distance(_ other: Sample, threshold: Float) -> Float? {
      guard abs(aspect - other.aspect) <= 0.035 * max(aspect, other.aspect),
            abs((duration ?? 0) - (other.duration ?? 0)) <= 0.75,
            vector.count == other.vector.count, !vector.isEmpty else { return nil }
      let budget = threshold * Float(vector.count)
      var difference: Float = 0
      for i in vector.indices {
        difference += abs(vector[i] - other.vector[i])
        if difference > budget { return nil }
      }
      return difference.isFinite ? difference / Float(vector.count) : nil
    }
  }

  private static func colors(_ image: CGImage) throws -> [Float] {
    let side = 8
    var pixels = [UInt8](repeating: 255, count: side * side * 4)
    try pixels.withUnsafeMutableBytes { buffer in
      guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let ctx = CGContext(data: buffer.baseAddress, width: side, height: side,
              bitsPerComponent: 8, bytesPerRow: side * 4, space: space,
              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
      else { throw Problem("Cannot sample this image.") }
      ctx.interpolationQuality = .high
      ctx.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
    }
    return pixels.indices.compactMap { $0 % 4 == 3 ? nil : Float(pixels[$0]) / 255 }
  }

  private static func photo(_ item: Item) throws -> Sample {
    let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 256]
    guard let source = CGImageSourceCreateWithURL(item.url as CFURL, nil),
          CGImageSourceGetCount(source) == 1,
          let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let width = info[kCGImagePropertyPixelWidth] as? Int, let height = info[kCGImagePropertyPixelHeight] as? Int,
          height > 0, width > 0, width <= 64_000_000 / height,
          let image = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary)
    else { throw Problem("Unsupported image.") }
    return Sample(file: item, aspect: Double(image.width) / Double(image.height),
                  duration: nil, vector: try colors(image))
  }

  private static func movie(_ item: Item) async throws -> Sample {
    let asset = AVURLAsset(url: item.url, options: [
      AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue])
    let seconds = try await asset.load(.duration).seconds
    guard seconds.isFinite && seconds > 0 else { throw Problem("Missing duration.") }
    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    generator.maximumSize = CGSize(width: 192, height: 192)
    let tolerance = CMTime(seconds: min(0.12, seconds / 20), preferredTimescale: 600)
    generator.requestedTimeToleranceBefore = tolerance
    generator.requestedTimeToleranceAfter = tolerance
    var aspect = 0.0, vector = [Float]()
    for fraction in [0.15, 0.5, 0.85] {
      try Task.checkCancellation()
      let time = CMTime(seconds: seconds * fraction, preferredTimescale: 600)
      let (image, _) = try await generator.image(at: time)
      aspect = Double(image.width) / Double(image.height)
      vector += try colors(image)
    }
    return Sample(file: item, aspect: aspect, duration: seconds, vector: vector)
  }

  // Normalized autocorrelation at fixed time lags captures pitch and timbre
  // while tolerating gain changes. Silence alone is never a positive match.
  private static func audio(_ item: Item) throws -> Sample {
    let file = try AVAudioFile(forReading: item.url, commonFormat: .pcmFormatFloat32, interleaved: false)
    let rate = file.processingFormat.sampleRate
    guard (8000...192000).contains(rate), file.length > Int64(rate / 2),
          file.processingFormat.channelCount <= 8,
          let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: UInt32(rate * 0.16))
    else { throw Problem("Unsupported audio.") }
    var vector = [Float](), audible = 0
    for fraction in [0.1, 0.3, 0.5, 0.7, 0.9] {
      try Task.checkCancellation()
      file.framePosition = Int64(Double(file.length - Int64(buffer.frameCapacity)) * fraction)
      try file.read(into: buffer, frameCount: buffer.frameCapacity)
      let count = Int(buffer.frameLength) - Int(rate * 0.01)
      guard let channel = buffer.floatChannelData?[0], count > 0 else { throw Problem("Short audio.") }
      var energy: Float = 0
      for i in 0..<count { energy += channel[i] * channel[i] }
      if energy > Float(count) * 1e-7 { audible += 1 }
      for step in 1...20 {
        let lag = Int((rate * 0.0004 * Double(step)).rounded())
        var dot: Float = 0
        for i in 0..<count { dot += channel[i] * channel[i + lag] }
        vector.append(dot / max(energy, 1e-7))
      }
    }
    guard audible >= 2 else { throw Problem("Insufficient audible samples.") }
    return Sample(file: item, aspect: 1, duration: Double(file.length) / rate, vector: vector)
  }

  static func compare(_ files: [Item], kind: Kind, root: URL, excluded: Set<String>,
                      exact: [URL: Int], progress: (Int, Int) -> Void = { _, _ in }) async throws -> Report {
    try Task.checkCancellation()
    let volume = try root.resourceValues(forKeys: [.volumeIsLocalKey])
    try check(volume.volumeIsLocal == true && !root.isSync && !root.inVault, "Choose a local folder first.")
    let device = try Stamp(root, directory: true).device
    let paths = ScanExclusions(excluded)
    let candidates = files.filter { $0.category == kind.rawValue }
    var report = Report(), seen = Set<String>()
    var buckets = [Int: [Sample]]()
    for (index, item) in candidates.enumerated() {
      try Task.checkCancellation()
      if index.isMultiple(of: 8) { progress(index, candidates.count) }
      var info = stat()
      let url = item.url
      guard item.size > 0, !item.linked, item.stamp.device == device, kind.extensions.contains(url.pathExtension.lowercased()),
            !url.isSync, !paths.covers(url.path), !paths.covers(url.resolvingSymlinksInPath().path),
            url.within(root), !url.inVault, lstat(url.path, &info) == 0,
            info.st_flags & UInt32(SF_DATALESS) == 0, item.stamp.matches(url),
            let resource = try? url.resourceValues(forKeys: [.isAliasFileKey, .isUbiquitousItemKey, .volumeIsLocalKey]),
            resource.volumeIsLocal == true, resource.isUbiquitousItem != true, resource.isAliasFile != true,
            seen.insert(item.stamp.key).inserted else { report.skipped += 1; continue }
      do {
        let sample: Sample
        switch kind {
        case .images: sample = try autoreleasepool { try photo(item) }
        case .movies: sample = try await movie(item)
        case .audio: sample = try autoreleasepool { try audio(item) }
        }
        try Task.checkCancellation()
        guard item.stamp.matches(url) else { report.skipped += 1; continue }
        report.compared += 1
        let bin = Int(min(1e9, sample.duration ?? (log(sample.aspect) * 10)))
        var best: Sample?, distance: Float = kind == .audio ? 0.045 : 0.053
        for key in (bin - 1)...(bin + 1) {
          for other in buckets[key] ?? [] {
            if let match = exact[item.id], match == exact[other.file.id] { continue }
            if let d = sample.distance(other, threshold: distance), d < distance {
              distance = d
              best = other
            }
          }
        }
        if let best, best.file.stamp.matches(best.file.url) {
          report.pairs.append(Pair(first: best.file, second: item, duration: sample.duration))
        }
        // Keep work predictable in a folder with thousands of same-aspect images.
        if buckets[bin, default: []].count == 128 {
          buckets[bin]?.removeFirst()
          report.limited = true
        }
        buckets[bin, default: []].append(sample)
      } catch is CancellationError { throw CancellationError() }
        catch { report.skipped += 1 }
    }
    try Task.checkCancellation()
    return report
  }
}
