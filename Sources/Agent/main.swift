import Core
import Foundation

// Newline-delimited JSON-RPC on stdio only. No client-provided paths or content reads.
let secret = ProcessInfo.processInfo.environment["FLOPPY_GRANT"] ?? ""
let state =
  CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--fixture"
  ? URL(fileURLWithPath: CommandLine.arguments[2])
  : fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].child("Floppy")
guard !secret.isEmpty, let db = try? Journal(state),
  let grant = try? AgentGrant.find(secret, db: db)
else { exit(1) }
var candidates = [String: Item]()
let methods = [
  "scan", "list_candidates", "propose_organization", "propose_offload", "request_undo",
]
func list() -> [[String: Any]] {
  candidates.map { key, item in
    var row: [String: Any] = ["id": key, "bytes": item.size]
    if grant.names { row["name"] = item.name }
    return row
  }
}
func invoke(_ name: String, args: [String: Any]) throws -> Any {
  try check(methods.contains(name) && args.keys.allSatisfy { $0 == "id" }, "Invalid arguments")
  if name == "scan" || name == "list_candidates" {
    try check(args.isEmpty, "Unexpected arguments")
    if name == "scan" {
      candidates = [:]
      let found = try Scan.run([grant.root.url], inside: true).files.sorted { $0.size > $1.size }
      for item in found.prefix(500) where !item.linked && !item.url.isSync {
        try grant.allows(item)
        candidates[UUID().uuidString] = item
      }
    }
    return list()
  }
  guard let id = args["id"] as? String else { throw Problem("Missing id") }
  let request: AgentProposal
  if name == "request_undo" {
    guard
      let first = try db.load(AgentProposal.self).first(where: {
        $0.client == grant.id && $0.id.uuidString == id && $0.status == "Completed"
      }),
      let receipt = try db.load(Receipt.self).first(where: { $0.id == first.receipt })
    else { throw Problem("Not found") }
    request = try AgentProposal(undo: first, receipt: receipt)
  } else {
    guard let f = candidates.removeValue(forKey: id) else { throw Problem("Unknown id") }
    request = try AgentProposal(grant: grant, item: f, action: name)
  }
  try db.transaction {
    _ = try AgentGrant.find(secret, db: db)
    try check(
      try db.load(AgentProposal.self).filter { $0.status == "Pending" && $0.client == grant.id }
        .count < 50, "Pending limit")
    try db.save(request)
  }
  return ["proposal": request.id.uuidString, "status": "Awaiting approval in Floppy"]
}
while let line = readLine() {
  guard line.utf8.count <= 65536,
    let rpc = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
    let id = rpc["id"]
  else { continue }
  var response: [String: Any] = ["id": id, "jsonrpc": "2.0"]
  do {
    _ = try AgentGrant.find(secret, db: db)
    switch rpc["method"] as? String {
    case "initialize":
      response["result"] =
        [
          "protocolVersion": "2025-06-18", "capabilities": ["tools": [String: String]()],
          "serverInfo": ["name": "Floppy", "version": "0.7.1"],
        ] as [String: Any]
    case "ping": response["result"] = [String: String]()
    case "tools/list":
      response["result"] = [
        "tools": methods.map { name -> [String: Any] in
          let takesID = name != "scan" && name != "list_candidates"
          let schema: [String: Any] = [
            "type": "object", "additionalProperties": false,
            "properties": takesID ? ["id": ["type": "string"]] : [:],
            "required": takesID ? ["id"] : [],
          ]
          return [
            "name": name,
            "description": name == "request_undo"
              ? "Request undo by completed organization proposal ID. Requires review."
              : takesID
                ? "Submit a scanned file ID for approval in Floppy. No immediate changes."
                : "List up to 500 file IDs and byte counts in the granted folder.",
            "inputSchema": schema,
          ]
        }
      ]
    case "tools/call":
      guard let params = rpc["params"] as? [String: Any], let name = params["name"] as? String
      else { throw Problem("Missing method") }
      let value = try invoke(name, args: params["arguments"] as? [String: Any] ?? [:])
      let data = try JSONSerialization.data(withJSONObject: value)
      response["result"] = [
        "content": [["type": "text", "text": String(decoding: data, as: UTF8.self)]]
      ]
    default: throw Problem("Method unavailable")
    }
  } catch {
    response["error"] =
      [
        "code": -32602,
        "message": "Invalid, expired or unavailable request. Check access in Floppy.",
      ] as [String: Any]
  }
  if let data = try? JSONSerialization.data(withJSONObject: response) {
    FileHandle.standardOutput.write(data + Data([10]))
  }
}
