import Core
import Foundation

@main enum SimilarityChecks {
  static func main() async throws {
    let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    for (kind, ext) in [(Similarity.Kind.images, "jpg"), (.movies, "mp4"), (.audio, "wav")] {
      try Data("not a media file".utf8).write(to: root.child("bad." + ext))
      let scan = try Scan.run([root], inside: true)
      let files = scan.files.filter { $0.category == kind.rawValue }
      try check(files.count == 4, "Expected four \(kind.rawValue) fixtures")
      let result = try await Similarity.compare(files, kind: kind, root: root, excluded: [], exact: [:])
      try check(result.skipped == 1 && result.compared == 3 && result.pairs.count == 1,
                "\(kind.rawValue) compared \(result.compared), skipped \(result.skipped), pairs \(result.pairs.count)")
      let pair = result.pairs[0]
      try check(Set([pair.first, pair.second].map { $0.url.deletingPathExtension().name }) == ["one", "two"],
                "Wrong candidates")
      let filtered = try await Similarity.compare(files, kind: kind, root: root,
        excluded: [pair.first.url.path], exact: [:])
      let exact = try await Similarity.compare(files, kind: kind, root: root,
        excluded: [], exact: [pair.first.id: 1, pair.second.id: 1])
      try check(filtered.pairs.isEmpty && exact.pairs.isEmpty && files.allSatisfy { $0.stamp.matches($0.url) },
                "Excluded file, known match, or changed input")
      try Data("changed".utf8).write(to: pair.first.url)
      let stale = try await Similarity.compare(files, kind: kind, root: root, excluded: [], exact: [:])
      try check(stale.pairs.isEmpty && stale.skipped == 2, "Compared stale media")
      let work = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        return try await Similarity.compare(files, kind: kind, root: root, excluded: [], exact: [:])
      }
      do { _ = try await work.value; throw Problem("Ignored cancellation") } catch is CancellationError {}
      print("PASS \(kind.rawValue) · near match, unrelated, malformed, excluded, exact, changed and cancelled")
    }
  }
}
