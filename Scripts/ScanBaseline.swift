import Core
import Foundation

// Synthetic files only. Time enumeration separately from fixture creation,
// window rendering, duplicate comparison and any network work.
@main enum ScanBaseline {
  static func main() throws {
    let root = fm.temporaryDirectory.child("Floppy-Baseline-\(UUID())")
    try fm.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: root) }
    let firstResult = CommandLine.arguments.contains("--r1")
    let count = firstResult || CommandLine.arguments.contains("--large") ? 100_000 : 2_000
    for index in 0..<(count / 100) {
      let dir = root.child("Album-\(index)")
      try fm.createDirectory(at: dir, withIntermediateDirectories: false)
      for number in 0..<100 {
        try Data().write(to: dir.child("Sample-\(number).txt"), options: .withoutOverwriting)
      }
    }
    let excluded = root.child("Excluded")
    let denied = root.child("Restricted")
    for folder in [excluded, denied] {
      try fm.createDirectory(at: folder, withIntermediateDirectories: false)
      try Data().write(to: folder.child("Private.txt"))
    }
    try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: denied.path)
    defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: denied.path) }
    try fm.createSymbolicLink(at: root.child("Link"), withDestinationURL: excluded)
    var first = [Double](), full = [Double]()
    for trial in 0..<20 {
      let start = ProcessInfo.processInfo.systemUptime
      func elapsed() -> Double { (ProcessInfo.processInfo.systemUptime - start) * 1000 }
      var files = 0
      var ticks = [ScanMeter.Reading]()
      let meter = ScanMeter { ticks.append($0) }
      let scan: Scan
      do {
        scan = try Scan.run([root], inside: true, localOnly: true,
                            excludedFolders: [excluded.path], meter: meter) { batch in
          if files == 0 && !batch.isEmpty { first.append(elapsed()) }
          try check(!batch.contains(where: { $0.name == "Private.txt" }), "Protected file in batch")
          files += batch.count
          if firstResult && trial > 0 && files > 0 { throw CancellationError() }
        }
      } catch is CancellationError where firstResult && trial > 0 && files > 0 {
        continue
      }
      full.append(elapsed())
      try check(ticks.first?.fraction == 0 && ticks.last?.fraction == 1 && ticks.last?.files == count
                && ticks.last?.skipped == scan.skipped && zip(ticks, ticks.dropFirst()).allSatisfy {
                  $0.files <= $1.files && ($0.fraction ?? 0) <= ($1.fraction ?? 0)
                }, "Incorrect scan progress")
      try check(scan.files.count == count && files == count && scan.skipped >= 3
                && !scan.files.contains { $0.name == "Private.txt" }, "Unexpected scan coverage")
    }
    try check(first.count == 20, "Missing first batch")
    if firstResult {
      try check(full.count == 1, "Missing full enumeration or failed cancellation")
      print("R1 \(count) entries · 20 first batches, 19 cancellations, one full scan in \(Int(full[0])) ms")
      print("First batch p95 \(Int(first.sorted()[18])) ms")
      try check(first.sorted()[18] < 2000, "Missed two-second first-result gate")
      print("PASS R1 local results, cancellation, denied folder, exclusion and link")
      return
    }
    let single = root.child("Wrapper")
    let nested = single.child("Contents")
    try fm.createDirectory(at: nested, withIntermediateDirectories: true)
    for i in 0..<256 { try Data().write(to: nested.child("File-\(i).txt")) }
    var readings = [ScanMeter.Reading]()
    _ = try Scan.run([single], meter: ScanMeter { readings.append($0) }) { _ in
      // Ensure the next batch crosses the UI reporting interval.
      if readings.count == 1 { Thread.sleep(forTimeInterval: 0.22) }
    }
    try check(readings.contains { $0.files > 0 && ($0.fraction ?? 0) > 0 && ($0.fraction ?? 1) < 1 },
              "Missing intermediate progress for a single nested folder")
    print("PASS nested folder progress, \(count) local files × 20 scans, denied folder, exclusion and link skipped")
    print("First batch p95 \(Int(first.sorted()[18])) ms · full scan p95 \(Int(full.sorted()[18])) ms")
  }
}
