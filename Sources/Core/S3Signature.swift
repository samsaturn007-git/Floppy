import CryptoKit
import Foundation

// Canonicalize each path component separately. A separator in an object key stays a slash.
enum S3Signature {
  static let plain = CharacterSet(
    charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
  static func encode(_ s: String) -> String {
    s.addingPercentEncoding(withAllowedCharacters: plain)!
  }

  static func apply(
    _ request: inout URLRequest, id: String, secret: String, region: String,
    token: String, payloadHash: String? = nil, now: Date = Date()
  ) throws {
    guard let url = request.url, let host = url.host, let method = request.httpMethod else {
      throw Problem("Missing S3 request details.")
    }
    let clock = DateFormatter()
    clock.locale = Locale(identifier: "en_US_POSIX")
    clock.timeZone = TimeZone(secondsFromGMT: 0)
    clock.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
    let timestamp = clock.string(from: now)
    let day = String(timestamp.prefix(8))
    let scope = "\(day)/\(region)/s3/aws4_request"
    let digest = payloadHash ?? hex(SHA256.hash(data: request.httpBody ?? Data()))
    let authority = host.lowercased() + (url.port.map { $0 == 443 ? "" : ":\($0)" } ?? "")
    var headers = ["host": authority, "x-amz-date": timestamp, "x-amz-content-sha256": digest]
    if !token.isEmpty { headers["x-amz-security-token"] = token }
    if let condition = request.value(forHTTPHeaderField: "If-None-Match") {
      headers["if-none-match"] = condition
    }
    for (name, value) in headers where name != "host" {
      request.setValue(value, forHTTPHeaderField: name)
    }
    let names = headers.keys.sorted()
    let signed = names.joined(separator: ";")
    let canonicalHeaders = names.map { "\($0):\(headers[$0]!)\n" }.joined()
    // Listing queries are generated in encoded name order. User queries are rejected at input.
    let path = url.path(percentEncoded: false).components(separatedBy: "/").map(encode).joined(
      separator: "/")
    let canonical = [
      method, path.isEmpty ? "/" : path, url.query(percentEncoded: true) ?? "",
      canonicalHeaders, signed, digest,
    ].joined(separator: "\n")
    let signing = [
      "AWS4-HMAC-SHA256", timestamp, scope, hex(SHA256.hash(data: Data(canonical.utf8))),
    ].joined(separator: "\n")
    func hmac(_ key: Data, _ message: String) -> Data {
      Data(HMAC<SHA256>.authenticationCode(for: Data(message.utf8), using: SymmetricKey(data: key)))
    }
    let key = [day, region, "s3", "aws4_request"].reduce(Data(("AWS4" + secret).utf8), hmac)
    let auth =
      "AWS4-HMAC-SHA256 Credential=\(id)/\(scope), SignedHeaders=\(signed), Signature=\(hex(hmac(key, signing)))"
    request.setValue(auth, forHTTPHeaderField: "Authorization")
  }
}
