import Foundation
import Network

// A single, read-only vault version. Only the serial queue handles HTTP and reads vault blocks.
public final class FinderStream: @unchecked Sendable {
  private let queue = DispatchQueue(label: "local.floppy.finder")
  private let disk = DispatchQueue(label: "local.floppy.finder.disk")
  private let listener: NWListener
  private var clients: [ObjectIdentifier: NWConnection] = [:]
  private let vault: Vault
  private let entry: Entry
  private let root = "/\(UUID())/"
  private let name: String
  private let encoded: String
  private var host = ""
  private var stopped = false
  public let folder = fm.temporaryDirectory.child("Floppy-\(UUID())")
  public var file: URL { folder.child(name) }
  public var id: UUID { entry.id }
  public init(_ vault: Vault, _ entry: Entry) throws {
    try check(
      entry.deleted == nil && vault.entries.contains(entry), "Select an active vault version.")
    let name = (entry.path as NSString).lastPathComponent
    try check(
      !name.isEmpty && !name.hasPrefix(".") && !name.contains(":")
        && name.rangeOfCharacter(from: .controlCharacters) == nil, "Export this filename instead.")
    self.name = name
    encoded = name.addingPercentEncoding(
      withAllowedCharacters:
        CharacterSet(
          charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~"))!
    self.vault = vault
    self.entry = entry
    let parameters = NWParameters.tcp
    parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
    listener = try NWListener(using: parameters)
  }

  // Start off the main thread. The native WebDAV client may prefetch or cache plaintext.
  public func start(mount: Bool = true) throws -> URL {
    let ready = DispatchSemaphore(value: 0)
    listener.stateUpdateHandler = { [weak self] state in
      switch state {
      case .ready:
        if let port = self?.listener.port { self?.host = "127.0.0.1:\(port)" }
        ready.signal()
      case .failed, .cancelled: ready.signal()
      default: break
      }
    }
    listener.newConnectionHandler = { [weak self] c in
      guard let self, !self.stopped, self.clients.count < 12 else {
        c.cancel()
        return
      }
      let key = ObjectIdentifier(c)
      self.clients[key] = c
      c.stateUpdateHandler = { [weak self] state in
        switch state {
        case .failed, .cancelled:
          self?.pending.remove(key)
          self?.clients.removeValue(forKey: key)?.cancel()
        default: break
        }
      }
      c.start(queue: self.queue)
      self.receive(c, Data(), deadline: .now() + 10)
    }
    try queue.sync {
      try check(!stopped, "Preview cancelled.")
      listener.start(queue: queue)
    }
    guard ready.wait(timeout: .now() + 5) == .success,
      let url = queue.sync(execute: {
        stopped || host.isEmpty ? nil : URL(string: "http://\(host)\(root)")
      })
    else {
      stop()
      throw Problem("Could not start the local Finder connection.")
    }
    guard mount else { return url }
    do {
      try fm.createDirectory(
        at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
      let p = Process()
      p.executableURL = URL(fileURLWithPath: "/sbin/mount_webdav")
      p.arguments = [
        "-S", "-o", "rdonly,noexec,nosuid,nodev,nobrowse", "-v", "Floppy Preview",
        url.absoluteString, folder.path,
      ]
      try p.run()
      p.waitUntilExit()
      try check(
        p.terminationStatus == 0 && !queue.sync { stopped },
        "Finder could not mount the preview (\(p.terminationStatus)).")
      return url
    } catch {
      stop()
      throw error
    }
  }

  public func stop() {
    queue.sync {
      stopped = true
      listener.cancel()
      for c in clients.values { c.cancel() }
      clients.removeAll()
    }
    // Only unmount our private path. Never recursively remove a mount point.
    _ = unmount(folder.path, MNT_FORCE)
    _ = rmdir(folder.path)
  }

  private func receive(_ c: NWConnection, _ data: Data, deadline: DispatchTime) {
    if data.isEmpty {
      queue.asyncAfter(deadline: deadline) { [weak self, weak c] in
        guard let c, self?.pending.contains(ObjectIdentifier(c)) == true else { return }
        c.cancel()
      }
      pending.insert(ObjectIdentifier(c))
    }
    c.receive(minimumIncompleteLength: 1, maximumLength: 16384) {
      [weak self] next, _, closed, error in
      guard let self, !self.stopped, let next, !next.isEmpty, error == nil else {
        c.cancel()
        return
      }
      let request = data + next
      guard request.count <= 32768 else {
        c.cancel()
        return
      }
      if let delimiter = request.range(of: Data("\r\n\r\n".utf8)) {
        let lines = String(decoding: request[..<delimiter.lowerBound], as: UTF8.self).components(
          separatedBy: "\r\n")
        var headers = [String: String]()
        for line in lines.dropFirst() {
          let parts = line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
          guard parts.count == 2,
            headers.updateValue(
              parts[1].trimmingCharacters(in: .whitespaces), forKey: parts[0].lowercased()) == nil
          else {
            c.cancel()
            return
          }
        }
        guard headers["transfer-encoding"] == nil,
          let length = Int(headers["content-length"] ?? "0"), (0...16384).contains(length)
        else {
          c.cancel()
          return
        }
        if request.count == delimiter.upperBound + length {
          self.pending.remove(ObjectIdentifier(c))
          self.respond(c, lines[0], headers)
          return
        }
      }
      if closed { c.cancel() } else { self.receive(c, request, deadline: deadline) }
    }
  }
  private var pending = Set<ObjectIdentifier>()
  private func respond(_ c: NWConnection, _ request: String, _ headers: [String: String]) {
    let fields = request.components(separatedBy: " ")
    func reply(
      _ status: String, _ extra: String = "", _ body: Data = Data(), length: Int64? = nil,
      stream: Range<Int64>? = nil
    ) {
      let head =
        "HTTP/1.1 \(status)\r\nConnection: close\r\nCache-Control: no-store\r\nContent-Length: \(length ?? Int64(body.count))\r\n\(extra)\r\n"
      c.send(
        content: Data(head.utf8) + body,
        completion: .contentProcessed { [weak self] error in
          guard error == nil, let stream, let self else {
            c.cancel()
            return
          }
          self.send(c, stream)
        })
    }
    guard fields.count == 3, headers["host"] == host, headers["origin"] == nil else {
      reply("403 Forbidden")
      return
    }
    let path = fields[1].removingPercentEncoding
    let directory = path == root || path == String(root.dropLast())
    guard directory || path == root + name else {
      reply("404 Not Found")
      return
    }
    let size = entry.size
    let method = fields[0]
    let dav = "DAV: 1\r\nAllow: OPTIONS, PROPFIND, GET, HEAD\r\n"
    switch method {
    case "OPTIONS": reply("200 OK", dav)
    case "PROPFIND":
      let formatter = DateFormatter()
      formatter.locale = Locale(identifier: "en_US_POSIX")
      formatter.timeZone = TimeZone(secondsFromGMT: 0)
      formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
      func properties(_ isFolder: Bool) -> String {
        let type = isFolder ? "<D:collection/>" : ""
        return """
          <D:response><D:href>\(root)\(isFolder ? "" : encoded)</D:href><D:propstat><D:prop>
          <D:resourcetype>\(type)</D:resourcetype><D:getcontentlength>\(isFolder ? 0 : size)</D:getcontentlength>
          <D:getlastmodified>\(formatter.string(from: entry.date))</D:getlastmodified>
          <D:getetag>"\(isFolder ? "root" : entry.id.uuidString)"</D:getetag>
          </D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response>
          """
      }
      let child = directory && headers["depth"] == "1" ? properties(false) : ""
      let xml =
        "<?xml version=\"1.0\" encoding=\"utf-8\"?><D:multistatus xmlns:D=\"DAV:\">"
        + properties(directory) + child + "</D:multistatus>"
      reply(
        "207 Multi-Status", dav + "Content-Type: application/xml; charset=utf-8\r\n", Data(xml.utf8)
      )
    case "GET", "HEAD":
      guard !directory else {
        reply("200 OK", dav)
        return
      }
      var range = Int64(0)..<size
      var extra =
        "Accept-Ranges: bytes\r\nContent-Type: application/octet-stream\r\nETag: \"\(entry.id)\"\r\n"
      let partial = headers["range"] != nil
      if let raw = headers["range"] {
        guard let requested = Self.range(raw, size: size) else {
          reply("416 Range Not Satisfiable", "Content-Range: bytes */\(size)\r\n")
          return
        }
        range = requested
        extra += "Content-Range: bytes \(range.lowerBound)-\(range.upperBound - 1)/\(size)\r\n"
      }
      reply(
        partial ? "206 Partial Content" : "200 OK", extra, length: Int64(range.count),
        stream: method == "HEAD" ? nil : range)
    default: reply("405 Method Not Allowed", dav)
    }
  }
  private static func range(_ value: String, size: Int64) -> Range<Int64>? {
    guard size > 0, value.hasPrefix("bytes=") else { return nil }
    let parts = value.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false)
    guard parts.count == 2 else { return nil }
    if parts[0].isEmpty {
      guard let tail = Int64(parts[1]), tail > 0 else { return nil }
      return max(0, size - tail)..<size
    }
    guard let first = Int64(parts[0]), first >= 0, first < size,
      let last = parts[1].isEmpty ? size - 1 : Int64(parts[1]), last >= first
    else { return nil }
    return first..<(min(last, size - 1) + 1)
  }
  private func send(_ c: NWConnection, _ remaining: Range<Int64>) {
    guard !stopped, !remaining.isEmpty, clients[ObjectIdentifier(c)] != nil else {
      c.cancel()
      return
    }
    let count = min(remaining.count, block - Int(remaining.lowerBound % Int64(block)))
    // Provider reads can stall. Keep the listener responsive to cancellation during a read.
    disk.async { [weak self] in
      guard let self,
        self.queue.sync(execute: { !self.stopped && self.clients[ObjectIdentifier(c)] != nil })
      else { return }
      do {
        let data = try self.vault.read(self.entry, offset: remaining.lowerBound, count: count)
        self.queue.async { [self] in
          guard !self.stopped, self.clients[ObjectIdentifier(c)] != nil else {
            c.cancel()
            return
          }
          c.send(
            content: data,
            completion: .contentProcessed { [weak self] error in
              guard error == nil else {
                c.cancel()
                return
              }
              self?.send(c, remaining.lowerBound + Int64(count)..<remaining.upperBound)
            })
        }
      } catch { c.cancel() }
    }
  }
}
