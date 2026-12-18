import AVKit
import Core
import SwiftUI
import UniformTypeIdentifiers

enum CloudVideo {
  @MainActor
  static func prepare(_ url: URL) async throws -> (item: AVPlayerItem, duration: Double) {
    // Let AVFoundation request the ranges it needs to start playback.
    let asset = AVURLAsset(url: url)
    let seconds = try await asset.load(.duration).seconds
    try Task.checkCancellation()
    try check(seconds.isFinite && seconds > 0, "Cannot determine movie duration.")
    let item = AVPlayerItem(asset: asset)
    item.preferredForwardBufferDuration = 3
    return (item, seconds)
  }

  @MainActor
  static func release(_ player: AVPlayer?) {
    player?.pause()
    player?.currentItem?.cancelPendingSeeks()
    player?.currentItem?.asset.cancelLoading()
    player?.replaceCurrentItem(with: nil)
  }

  static func timeLabel(_ value: Double) -> String {
    let ms = Int((max(0, value) * 1000).rounded())
    return String(
      format: "%d:%02d:%02d.%03d", ms / 3_600_000, ms / 60000 % 60, ms / 1000 % 60, ms % 1000)
  }

  static func trim(_ url: URL, start: Double, end: Double) async throws -> URL {
    let asset = AVURLAsset(url: url)
    let duration = try await asset.load(.duration).seconds
    try check(
      start >= 0 && end > start && end <= duration && duration.isFinite,
      "Choose a time range within this movie.")
    guard
      let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough),
      exporter.supportedFileTypes.contains(.mov)
    else { throw Problem("Open this format in a compatible editor.") }
    exporter.timeRange = CMTimeRange(
      start: CMTime(seconds: start, preferredTimescale: 600),
      end: CMTime(seconds: end, preferredTimescale: 600))
    let stem = String(url.deletingPathExtension().name.prefix(40))
    let target = url.parent.child("\(stem) – Clip \(UUID().uuidString.prefix(8)).mov")
    try check(!target.exists, "The clip name is taken. Retry to choose a new name.")
    try await exporter.export(to: target, as: .mov)
    try check(try Stamp(target).size > 0, "No clip data was saved.")
    return target
  }
}

struct ClipSource: Identifiable {
  let id: URL
  var autoplay = false
}

struct ClipEditor: View {
  let url: URL
  var autoplay = false
  @Environment(\.dismiss) private var dismiss
  @Local private var player: AVPlayer?
  @Local private var start = 0.0
  @Local private var end = 0.0
  @Local private var duration = 0.0
  @Local private var saving = false
  @Local private var problem: String?
  @Local private var saved: URL?
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text(url.name).font(.title2.bold()).lineLimit(1).truncationMode(.middle)
      if let player, duration > 0 {
        VideoPlayer(player: player).frame(height: 255)
        position("Start", value: $start)
        position("End", value: $end)
        Text(
          end > start
            ? "Clip length " + CloudVideo.timeLabel(end - start)
              + " · Saved as a new movie beside the original. Cuts may snap to keyframes."
            : "Choose an end time after the start of the clip."
        )
        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      } else if problem == nil {
        ProgressView("Opening movie…").frame(maxWidth: .infinity, minHeight: 170)
      }
      if let problem {
        Text(problem).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
      }
      if let saved {
        Button("Show saved clip in Finder") { reveal(saved) }
        Text("Keep Floppy connected while the clip uploads.").foregroundStyle(.secondary)
      }
      HStack {
        Button("Open in Editor…") {
          let panel = NSOpenPanel()
          panel.allowedContentTypes = [.applicationBundle]
          panel.directoryURL = URL(fileURLWithPath: "/Applications")
          panel.prompt = "Open"
          guard panel.runModal() == .OK, let app = panel.url else { return }
          player?.pause()
          NSWorkspace.shared.open([url], withApplicationAt: app, configuration: .init()) {
            _, error in
            if let error { Task { @MainActor in problem = error.localizedDescription } }
          }
        }
        Spacer()
        if saving { ProgressView().controlSize(.small) }
        Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
        Button("Save Clip") {
          saving = true
          problem = nil
          saved = nil
          player?.pause()
          Task {
            do { saved = try await CloudVideo.trim(url, start: start, end: end) } catch {
              problem = error.localizedDescription
            }
            saving = false
          }
        }.disabled(end <= start).keyboardShortcut(.defaultAction)
      }.disabled(saving)
    }.padding(20).frame(width: 585).interactiveDismissDisabled(saving)
      .task {
        do {
          let (item, seconds) = try await CloudVideo.prepare(url)
          try Task.checkCancellation()
          duration = seconds
          end = seconds
          player = AVPlayer(playerItem: item)
          if autoplay { player?.play() }
        } catch is CancellationError {
        } catch { problem = error.localizedDescription }
      }.onDisappear {
        CloudVideo.release(player)
        player = nil
      }
  }
  private func position(_ title: String, value: Binding<Double>) -> some View {
    HStack {
      Text(title).frame(width: 45, alignment: .leading)
      Slider(value: value, in: 0...duration).accessibilityLabel(title)
        .onChange(of: value.wrappedValue) {
          player?.pause()
          player?.seek(to: CMTime(seconds: value.wrappedValue, preferredTimescale: 600))
        }
      Text(CloudVideo.timeLabel(value.wrappedValue)).monospacedDigit().frame(minWidth: 96)
      Button("Set \(title)", systemImage: "timeline.selection") {
        guard let seconds = player?.currentTime().seconds, seconds.isFinite else { return }
        player?.pause()
        value.wrappedValue = min(duration, max(0, seconds))
      }.help("Use the playhead as the clip’s " + title.lowercased() + " time")
    }.disabled(saving)
  }
}
