import AVFoundation
import Core
import Darwin
import Foundation
import SwiftUI
import UniformTypeIdentifiers

typealias Local<T> = SwiftUI.State<T>

@main struct FlowCheck {
  @MainActor static func main() async throws {
    var cloud = CloudForm(
      provider: .s3, address: "https://example.invalid/bucket/", username: "demo",
      password: "generated", token: "temporary")
    cloud.selected = "file.floppyshare"
    try check(try cloud.store().address.path == "/bucket/file.floppyshare", "Selected cloud file")
    cloud.forgetCredentials()
    try check(cloud.password.isEmpty && cloud.token.isEmpty, "Cloud credentials remained in form")
    for receiving in [false, true] {
      for resumable in [false, true] {
        let view = NSHostingView(
          rootView: SharePanel(cloud: true, resumable: resumable, receiving: receiving))
        let size = view.fittingSize
        try check(
          size.width == 525 && size.height > 260 && size.height < 690,
          "Unexpected cloud panel size \(size)")
        print("PASS cloud panel layout \(size), file selection and credential reset")
      }
    }
    let root = fm.temporaryDirectory.child("Floppy-Flow-\(UUID())")
    let source = root.child("From")
    let dest = root.child("To")
    let nested = source.child("nested")
    try fm.createDirectory(at: nested, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    try fm.createDirectory(at: dest, withIntermediateDirectories: false)
    let cancelRoot = root.child("Cancel")
    try fm.createDirectory(at: cancelRoot, withIntermediateDirectories: false)
    for i in 0..<300 { try Data().write(to: cancelRoot.child("row-\(i)")) }
    let cancellation = Task.detached { () throws -> Double in
      var began = Date()
      do {
        _ = try Scan.run([cancelRoot]) { _ in
          began = Date()
          withUnsafeCurrentTask { $0?.cancel() }
        }
        throw Problem("Scan ignored cancellation")
      } catch is CancellationError { return Date().timeIntervalSince(began) }
    }
    let latency = try await cancellation.value
    try check(latency < 1, "Cancellation too slow")
    print("PASS scan engine cancellation after first batch in \(latency*1000) ms")
    let contents = Data("A complete workflow".utf8)
    try contents.write(to: nested.child("Test.txt"))
    try contents.write(to: source.child("Duplicate.txt"))
    let model = Model(state: root.child("State"))
    func finish() async throws {
      await model.work?.value
      if let error = model.alert { throw Problem(error) }
    }
    model.startScan(source)
    try await finish()
    try check(model.scan.files.count == 2, "Scan failed")
    model.findDuplicates()
    try await finish()
    try check(model.duplicates.count == 2, "Duplicates failed")
    model.review(model.scan.files)
    try check(model.panel == .connect, "Missing destination flow")
    let d = try Location(dest)
    try model.add(d)
    try check(model.panel == .review, "Plan not preserved")
    model.transfer(d)
    try await finish()
    try check(model.pending.isEmpty && model.receipts.count == 2, "Receipt count")
    try check(try Data(contentsOf: dest.child("nested/Test.txt")) == contents, "Copy result")
    let next = Model(state: root.child("State"))
    try check(next.drives.count == 1 && next.receipts.count == 2, "Persistent state")
    let job = try FolderJob(root: source, pin: true)
    model.schedule(job)
    try await finish()
    try check(model.receipts.filter { $0.kind == "Offline" }.isEmpty, "Copied unstable file")
    model.pollJobs()
    try await finish()
    let pinned = model.receipts.filter { $0.kind == "Offline" }
    try check(pinned.count == 2, "Nested pin")
    let changed = pinned[0]
    try Data("edited offline".utf8).write(to: changed.target)
    try Data("source changed".utf8).write(to: changed.source)
    try contents.write(to: source.child("future.txt"))
    model.pollJobs()
    try await finish()
    model.pollJobs()
    try await finish()
    try check(
      try Data(contentsOf: changed.target) == Data("edited offline".utf8), "Local edit overwritten")
    try check(
      model.receipts.filter { $0.kind == "Offline" }.count == 3, "Future children not pinned")
    model.updateJob(job, remove: true)
    let rule = try FolderJob(
      root: source, pin: false, ext: "txt", keyword: "future", folder: "Approved", automatic: true)
    model.schedule(rule)
    try await finish()
    try check(source.child("future.txt").exists, "Rule fired early")
    model.pollJobs()
    try await finish()
    try check(source.child("Approved/future.txt").exists, "Stable rule did not fire")
    try contents.write(to: changed.source)
    model.startScan(source)
    try await finish()
    model.scan.files.removeAll { $0.name == "future.txt" }
    let receiptCount = model.receipts.count
    print("PASS pin stability, future child, preserved offline edit and scheduled move")
    let vaultLocation = root.child("Private")
    let kit = Kit()
    let vault = try Vault.create(vaultLocation, kit: kit)
    let privateDrive = try Location(vaultLocation, vault: true)
    model.session = vault
    model.unlocked = privateDrive.id
    try model.add(privateDrive)
    model.review(model.scan.files)
    model.transfer(privateDrive)
    try await finish()
    try check(model.entries.count == 2 && model.receipts.count == receiptCount, "Private import")
    let stream = try FinderStream(vault, model.entries[0])
    model.stream = stream
    _ = try await Task.detached { try stream.start(mount: false) }.value
    model.lock()
    try check(model.stream == nil && !model.mounted, "Lock did not clear the Finder session")
    try check(model.entries.isEmpty && model.session == nil, "Lock")
    let reopened = try Vault(vaultLocation, kit: kit)
    let export = root.child("Export")
    try fm.createDirectory(at: export, withIntermediateDirectories: false)
    _ = try reopened.exportBatch(reopened.entries, to: export)
    try check(try Data(contentsOf: export.child("nested/Test.txt")) == contents, "Export result")
    let wav = root.child("sample.wav")
    let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
    do {
      let file = try AVAudioFile(forWriting: wav, settings: format.settings)
      let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44100)!
      buffer.frameLength = 44100
      for i in 0..<44100 { buffer.floatChannelData![0][i] = Float(i % 50) / 100 }
      for _ in 0..<18 { try file.write(from: buffer) }
    }
    let audio = try reopened.store(wav, path: wav.name, stamp: Stamp(wav))
    let loader = MediaReader(reopened, audio, .wav)
    let asset = loader.asset()
    alarm(35)
    let duration = try await asset.load(.duration)
    try check(abs(duration.seconds - 18) < 0.1, "Unexpected authenticated media duration")
    let tracks = try await asset.loadTracks(withMediaType: .audio)
    try check(!tracks.isEmpty, "No encrypted media tracks")
    alarm(0)
    loader.invalidate()
    print("PASS AVFoundation reading encrypted 18-second WAV metadata")
    print(
      "PASS app model scan → compare → connect → review → verify → relaunch → vault → lock → recover"
    )
  }
}
