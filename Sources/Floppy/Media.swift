import AVFoundation
import AVKit
import Core
import PDFKit
import QuickLookUI
import SwiftUI
import UniformTypeIdentifiers

final class MediaReader: NSObject, AVAssetResourceLoaderDelegate {
  private let queue = DispatchQueue(label: "local.floppy.media", qos: .userInitiated)
  private let lock = NSLock()
  private var stopped = false
  private var pending = Set<ObjectIdentifier>()
  let vault: Vault
  let entry: Entry
  let type: UTType
  init(_ vault: Vault, _ entry: Entry, _ type: UTType) {
    self.vault = vault
    self.entry = entry
    self.type = type
  }
  func asset() -> AVURLAsset {
    let asset = AVURLAsset(
      url: URL(
        string: "floppy-private://local/media." + (type.preferredFilenameExtension ?? "mov"))!)
    asset.resourceLoader.setDelegate(self, queue: queue)
    return asset
  }
  func invalidate() {
    lock.withLock {
      stopped = true
      pending.removeAll()
    }
  }
  func resourceLoader(
    _ resourceLoader: AVAssetResourceLoader, didCancel request: AVAssetResourceLoadingRequest
  ) {
    _ = lock.withLock { pending.remove(ObjectIdentifier(request)) }
  }
  func resourceLoader(
    _ resourceLoader: AVAssetResourceLoader,
    shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest
  ) -> Bool {
    guard !lock.withLock({ stopped }) else { return false }
    if let info = request.contentInformationRequest {
      info.contentType = type.identifier
      info.contentLength = entry.size
      info.isByteRangeAccessSupported = true
    }
    _ = lock.withLock { pending.insert(ObjectIdentifier(request)) }
    respond(request)
    return true
  }
  private func respond(_ request: AVAssetResourceLoadingRequest) {
    let id = ObjectIdentifier(request)
    guard lock.withLock({ pending.contains(id) && !stopped }), !request.isCancelled else { return }
    do {
      if let read = request.dataRequest {
        let base = read.requestedOffset
        let offset = max(read.currentOffset, base)
        try check(base >= 0 && offset <= entry.size, "Invalid media range.")
        let end =
          read.requestsAllDataToEndOfResource
          ? entry.size : base + min(entry.size - base, Int64(read.requestedLength))
        if offset < end {
          let amount = min(Int64(block) - (offset % Int64(block)), end - offset)
          let data = try vault.read(entry, offset: offset, count: Int(amount))
          guard !lock.withLock({ stopped }) && !request.isCancelled else { return }
          read.respond(with: data)
          if offset + amount < end {
            queue.async { [weak self] in self?.respond(request) }
            return
          }
        }
      }
      request.finishLoading()
    } catch { request.finishLoading(with: error) }
    _ = lock.withLock { pending.remove(id) }
  }
}

struct VaultPreview: View {
  let entry: Entry
  @EnvironmentObject var m: Model
  @Environment(\.dismiss) var dismiss
  @Local var reader: MediaReader?
  @Local var player: AVPlayer?
  @Local var data: Data?
  @Local var error = ""
  var type: UTType { UTType(filenameExtension: (entry.path as NSString).pathExtension) ?? .data }
  static func supported(_ e: Entry) -> Bool {
    guard let t = UTType(filenameExtension: (e.path as NSString).pathExtension) else {
      return false
    }
    return t.conforms(to: .movie) || t.conforms(to: .audio)
      || (e.size <= 8 * block
        && (t.conforms(to: .image) || t.conforms(to: .plainText) || t.conforms(to: .pdf)))
  }
  func close() {
    player?.pause()
    player?.replaceCurrentItem(with: nil)
    reader?.invalidate()
    reader = nil
    player = nil
    data = nil
  }
  var body: some View {
    VStack(alignment: .leading) {
      if m.unlocked != nil {
        HStack {
          Tile(icon: "lock.doc", color: FloppyStyle.jade, size: 32)
          Text(entry.path).font(.headline).lineLimit(1).truncationMode(.middle).help(entry.path)
          Spacer()
          Button("Done") { dismiss() }.buttonStyle(.bordered).keyboardShortcut(.cancelAction)
        }
        if !error.isEmpty {
          Text(error)
        } else if let player {
          VideoPlayer(player: player)
        } else if let data {
          if type.conforms(to: .image), let image = NSImage(data: data) {
            Image(nsImage: image).resizable().scaledToFit()
          } else if type.conforms(to: .pdf), let page = PDFDocument(data: data)?.page(at: 0) {
            Image(nsImage: page.thumbnail(of: NSSize(width: 950, height: 1300), for: .mediaBox))
              .resizable().scaledToFit()
          } else if type.conforms(to: .plainText) {
            ScrollView {
              Text(String(decoding: data.prefix(65536), as: UTF8.self)).textSelection(.enabled)
                .lineSpacing(3).frame(maxWidth: .infinity, alignment: .leading).padding(16)
            }.scrollWhenNeeded().card(12)
          } else {
            Text("Cannot preview this format. Export to open it in another app.")
          }
        } else {
          ProgressView()
        }
        Spacer()
        Text(
          "Authenticated blocks · PDF first page · text up to 64 KiB. Export to play unsupported formats."
        ).font(.caption).foregroundStyle(.secondary)
      }
    }.padding().frame(width: 640, height: 440)
      .task {
        guard let v = m.session else {
          dismiss()
          return
        }
        if type.conforms(to: .movie) || type.conforms(to: .audio) {
          let loader = MediaReader(v, entry, type)
          reader = loader
          player = AVPlayer(playerItem: AVPlayerItem(asset: loader.asset()))
        } else {
          let item = entry
          let result = await Task.detached {
            Result { try v.read(item, offset: 0, count: Int(item.size)) }
          }.value
          guard !Task.isCancelled && m.session === v else { return }
          do { data = try result.get() } catch { self.error = error.localizedDescription }
        }
      }.onChange(of: m.unlocked) {
        close()
        dismiss()
      }.onDisappear { close() }
  }
}
