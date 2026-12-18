import Core
import Foundation

func streamChecks(_ vault: Vault, _ entry: Entry, _ data: Data) throws {
  vault.setPreviewCache(bytes: 2 * (block + 28))
  let start = try vault.read(entry, offset: 0, count: 8)
  try check(vault.cachedBytes == block + 28 && start == data.prefix(8), "Missing encrypted block")
  let range = try vault.read(entry, offset: Int64(block - 2), count: 5)
  try check(
    range == data[(block - 2)..<(block + 3)] && vault.cachedBytes == 2 * (block + 28),
    "Cached and uncached range misaligned")
  _ = try vault.read(entry, offset: Int64(block * 2), count: 1)
  try check(vault.cachedBytes == 2 * (block + 28), "Preview cache exceeded limit")
  vault.setPreviewCache(bytes: 0)
  try check(vault.cachedBytes == 0, "Disabled cache retained data")
  print("PASS bounded vault cache, mixed range read, eviction and clear")
  vault.setPreviewCache(bytes: 4 * block)
  let stream = try FinderStream(vault, entry)
  defer { stream.stop() }
  let url = try stream.start(mount: false)
  let session = URLSession(configuration: .ephemeral)
  defer { session.invalidateAndCancel() }
  func request(_ method: String, _ target: URL, range: String? = nil, expected: Int) throws -> Data
  {
    var r = URLRequest(url: target, timeoutInterval: 5)
    r.httpMethod = method
    r.setValue(range, forHTTPHeaderField: "Range")
    let done = DispatchSemaphore(value: 0)
    final class Result: @unchecked Sendable { var data: Data?, status: Int? }
    let result = Result()
    session.dataTask(with: r) { body, response, _ in
      result.data = body
      result.status = (response as? HTTPURLResponse)?.statusCode
      done.signal()
    }.resume()
    try check(done.wait(timeout: .now() + 8) == .success, "Timeout")
    try check(result.status == expected, "Unexpected \(method) status \(result.status ?? 0)")
    return result.data ?? Data()
  }
  let file = url.child(stream.file.name)
  _ = try request("GET", url.deletingLastPathComponent(), expected: 404)
  _ = try request("PUT", file, expected: 405)
  _ = try request("GET", file, range: "bytes=99999999-", expected: 416)
  let payload = try request("GET", file, range: "bytes=\(block-2)-\(block+4)", expected: 206)
  try check(payload == data[(block - 2)...(block + 4)], "Wrong range")
  try check(
    try request("GET", file, range: "bytes=-20", expected: 206) == data.suffix(20), "Suffix")
  print("PASS loopback WebDAV range, suffix, unknown path and write rejection")
  if CommandLine.arguments.contains("--finder") {
    let mount = try FinderStream(vault, entry)
    defer { mount.stop() }
    _ = try mount.start()
    let list = try fm.contentsOfDirectory(atPath: mount.folder.path)
    try check(list.contains(mount.file.name), "Missing Finder entry \(list)")
    let handle = try readHandle(mount.file)
    try handle.seek(toOffset: UInt64(block - 2))
    try check(try handle.read(upToCount: 7) == payload, "Finder seek")
    try handle.close()
    try check(try Data(contentsOf: mount.file) == data, "Finder read")
    try mustFail { try Data().write(to: mount.folder.child("No writes")) }
    mount.stop()
    try check(!mount.folder.exists, "Finder unmount")
    print("PASS macOS WebDAV mount, Unicode listing, seek, full read, read-only and unmount")
  }
}
