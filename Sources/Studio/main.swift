import Core
import Foundation

// Launched with a private working directory by StudioPlan. Never inspect the user's profile.
struct Job {
  let o: StudioOptions, sources: [URL], root: URL
  var result = StudioResult()
  init(_ request: StudioRequest) throws {
    root = URL(
      fileURLWithPath: ProcessInfo.processInfo.environment["TMPDIR"] ?? fm.currentDirectoryPath,
      isDirectory: true)
    o = request.options
    let base = root
    sources = try request.inputs.enumerated().map { index, name in
      try check(name.hasPrefix("source\(index).") && !name.contains("/"), "Invalid input.")
      return base.child(name)
    }
    try check(
      (0...1_000_000).contains(o.kb) && (0...8192).contains(o.width)
        && (0...8192).contains(o.height)
        && [0, 90, 180, 270].contains(o.rotation) && (30...100).contains(o.quality)
        && (72...600).contains(o.dpi), "Check dimensions, rotation, quality or resolution.")
  }
  func next(_ ext: String) -> URL { root.child("output\(result.outputs.count).\(ext)") }
  mutating func record(_ url: URL, _ detail: String, input: Int = 0) throws {
    let s = try Stamp(url)
    try check(
      result.outputs.count < 96 && s.size > 0 && (o.limit == 0 || s.size <= o.limit),
      "The export exceeds the limit. Reduce dimensions or duration, or raise the limit.")
    result.outputs.append(.init(url.name, detail, input: input))
  }
  mutating func run() throws {
    if o.recipe.media {
      try media()
    } else if o.recipe.document {
      try documents()
    } else if o.recipe.generates {
      try generate()
    } else {
      try images()
    }
  }
}

@discardableResult
func tool(_ name: String, _ args: [String], maxBytes: Int = 2_000_000) throws -> Data {
  let task = Process()
  let pipe = Pipe()
  guard
    let binary = name == "unzip" ? URL(string: "file:///usr/bin/unzip") : StudioPlan.installed(name)
  else { throw Problem("Install \(name) locally in Homebrew’s bin folder, then try again.") }
  task.executableURL = binary
  task.arguments = args
  task.qualityOfService = .background
  task.standardInput = FileHandle.nullDevice
  task.standardError = FileHandle.nullDevice
  task.standardOutput = pipe
  try task.run()
  var result = Data()
  while let data = try pipe.fileHandleForReading.read(upToCount: 65536), !data.isEmpty {
    if result.count + data.count > maxBytes {
      task.terminate()
      try? pipe.fileHandleForReading.close()
      throw Problem("Expanded document or media description too large.")
    }
    result.append(data)
  }
  task.waitUntilExit()
  try check(
    task.terminationStatus == 0,
    "\(name) could not process this format or selection. Check codec support and disk space.")
  return result
}

_ = setpgid(0, 0)
_ = umask(0o077)
var limit = rlimit(rlim_cur: 1_024_000_000, rlim_max: 1_024_000_000)
_ = setrlimit(RLIMIT_FSIZE, &limit)
var response = StudioResult()
do {
  var job = try Job(
    JSONDecoder().decode(StudioRequest.self, from: FileHandle.standardInput.readDataToEndOfFile()))
  try job.run()
  response = job.result
} catch {
  response.failure =
    (error as? Problem)?.localizedDescription
    ?? "Could not read or write the local file. Check access, format and free space."
}
FileHandle.standardOutput.write(try JSONEncoder().encode(response))
