import Foundation

public struct CloudList: Sendable {
  public let names: [String]
  public let truncated: Bool
  public let page: Int
  public var hasNextPage: Bool { continuation != nil }
  fileprivate let continuation: String?
  fileprivate let folder: URL
  fileprivate let provider: CloudProvider
  fileprivate let prefix: String
}

// Treat listings strictly as names. Never follow URLs from a WebDAV/XML response.
private final class Listing: NSObject, XMLParserDelegate {
  var elements = [String]()
  var text = ""
  var names = [String]()
  var truncated = false
  var continuation: String?
  var root = ""
  func parser(
    _ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
    qualifiedName: String?, attributes: [String: String]
  ) {
    if elements.isEmpty { root = name }
    if elements.count >= 32 {
      parser.abortParsing()
      return
    }
    elements.append(name)
    text = ""
  }
  func parser(_ parser: XMLParser, foundCharacters string: String) { text.append(string) }
  func parser(
    _ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?
  ) {
    switch elements {
    case ["ListBucketResult", "Contents", "Key"], ["multistatus", "response", "href"]:
      if names.count < 101 { names.append(text) } else { truncated = true }
    case ["ListBucketResult", "NextContinuationToken"]: continuation = text
    case ["ListBucketResult", "IsTruncated"]: truncated = truncated || text == "true"
    default: break
    }
    text = ""
    _ = elements.popLast()
  }
}

extension CloudStore {
  // Path style for custom S3 endpoints and Google. Native AWS bucket hosts carry the bucket in DNS.
  public func list(matching start: String = "", after previous: CloudList? = nil) async throws
    -> CloudList
  {
    if let previous {
      try check(
        previous.folder == address && previous.provider == provider && previous.prefix == start
          && previous.hasNextPage, "List the folder again before requesting the next page.")
    }
    let folder =
      address.hasDirectoryPath ? address : address.appendingPathComponent("", isDirectory: true)
    let target: URL
    var prefix = ""
    if provider == .webDAV {
      target = folder
    } else {
      let virtual =
        provider == .s3 && folder.host?.hasSuffix(".amazonaws.com") == true
        && folder.host?.contains(".s3.") == true
      var path = folder.path(percentEncoded: false).split(separator: "/").map(String.init)
      try check(virtual || !path.isEmpty, "Include the bucket in the server address.")
      var parts = URLComponents(url: folder, resolvingAgainstBaseURL: false)!
      parts.path = virtual ? "/" : "/" + path.removeFirst()
      if !path.isEmpty { prefix = path.joined(separator: "/") + "/" }
      var query = ["delimiter=%2F", "max-keys=100", "prefix=" + S3Signature.encode(prefix + start)]
      query.insert("list-type=2", at: 1)
      if let token = previous?.continuation {
        // Keep signature query keys sorted. A server token is only an opaque query value.
        query.insert("continuation-token=" + S3Signature.encode(token), at: 0)
      }
      parts.percentEncodedQuery = query.joined(separator: "&")
      guard let url = parts.url else { throw Problem("Could not build the bucket URL.") }
      target = url
    }
    let xml = try await transfer(target, listing: true)
    guard let content = String(data: xml, encoding: .utf8), !content.contains("<!DOCTYPE"),
      !content.contains("<!ENTITY"), !content.contains("\0")
    else { throw Problem("Unsupported listing format.") }
    let reader = Listing()
    let parser = XMLParser(data: xml)
    parser.shouldProcessNamespaces = true
    parser.shouldResolveExternalEntities = false
    parser.externalEntityResolvingPolicy = .never
    parser.delegate = reader
    guard parser.parse(), reader.root == (provider == .webDAV ? "multistatus" : "ListBucketResult")
    else {
      throw Problem("Invalid folder response. Check the service and folder address.")
    }
    var files = [String]()
    for raw in reader.names {
      let name: String
      if provider == .webDAV {
        guard let url = URL(string: raw, relativeTo: folder)?.absoluteURL,
          url.host == folder.host, url.port == folder.port, url.scheme == folder.scheme,
          url.query == nil, url.fragment == nil, url.user == nil, url.password == nil,
          !url.hasDirectoryPath,
          url.deletingLastPathComponent().standardized.path == folder.standardized.path
        else { continue }
        name = url.lastPathComponent
      } else {
        guard raw.hasPrefix(prefix) else { continue }
        name = String(raw.dropFirst(prefix.count))
      }
      guard !name.isEmpty, !name.contains("/"), !name.contains("\\"), !name.hasPrefix("."),
        name.utf8.count <= 1024, name.rangeOfCharacter(from: .controlCharacters) == nil
      else { continue }
      files.append(name)
    }
    var next: String?
    if provider != .webDAV, reader.truncated, let token = reader.continuation {
      try check(
        !token.isEmpty && token.utf8.count <= 8192 && token != previous?.continuation
          && token.rangeOfCharacter(from: .controlCharacters) == nil,
        "Invalid or repeated folder page token.")
      next = token
    }
    return CloudList(
      names: Array(files.prefix(100)), truncated: reader.truncated || files.count > 100,
      page: (previous?.page ?? 0) + 1, continuation: next, folder: address, provider: provider,
      prefix: start)
  }
}
