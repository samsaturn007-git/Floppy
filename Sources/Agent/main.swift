import AppKit
import Core
import Foundation

// Newline-delimited JSON-RPC on stdio only. No client-provided paths or content reads.
let secret = ProcessInfo.processInfo.environment["FLOPPY_GRANT"] ?? ""
let desktop = CommandLine.arguments.dropFirst().elementsEqual(["--desktop-plugin"])
let session = DesktopAgentSession()
let state =
  CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--fixture"
  ? URL(fileURLWithPath: CommandLine.arguments[2])
  : fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].child("Floppy")
guard desktop || !secret.isEmpty else { exit(1) }
// Plugin discovery (initialize and tools/list) needs no file or journal access.
var storage: Journal?
func journal() throws -> Journal {
  if let storage { return storage }
  let db = try Journal(state)
  storage = db
  return db
}
func authorize(_ grant: AgentGrant) -> Bool {
  let app = NSApplication.shared
  app.setActivationPolicy(.accessory)
  app.activate(ignoringOtherApps: true)
  let alert = NSAlert()
  alert.messageText = "Share file details for 15 minutes?"
  alert.informativeText =
    "A local plugin requested \(grant.names ? "filenames and sizes" : "file IDs and sizes") in \(grant.root.url.path).\n\nFloppy cannot verify which app started this session. Allow only if you just asked your assistant to use Floppy. Approve each change separately in Floppy."
  alert.addButton(withTitle: "Cancel")
  alert.addButton(withTitle: "Allow Session")
  return alert.runModal() == .alertSecondButtonReturn
}
func access(confirm: Bool = false) throws -> AgentGrant {
  let db = try journal()
  if desktop { return try session.access(db, confirm: confirm ? authorize : nil) }
  return try AgentGrant.find(secret, db: db)
}
var candidates = [String: Item]()
var scannedGrant: UUID?
let methods = [
  "scan", "list_candidates", "propose_organization", "propose_offload", "propose_trash",
  "request_undo",
]
func list(_ grant: AgentGrant) -> [[String: Any]] {
  candidates.sorted { $0.value.size > $1.value.size }.map { key, item in
    var row: [String: Any] = ["id": key, "bytes": item.size]
    if grant.names { row["name"] = item.name }
    return row
  }
}
func invoke(_ name: String, args: [String: Any]) throws -> Any {
  try check(methods.contains(name) && args.keys.allSatisfy { $0 == "id" }, "Invalid arguments")
  let grant = try access(confirm: true)
  let db = try journal()
  if scannedGrant != grant.id { candidates = [:] }
  if name == "scan" || name == "list_candidates" {
    try check(args.isEmpty, "Unexpected arguments")
    if name == "scan" {
      candidates = [:]
      scannedGrant = grant.id
      let found = try Scan.run([grant.root.url], inside: true).files.sorted { $0.size > $1.size }
      for item in found.prefix(500) where !item.linked && !item.url.isSync {
        try grant.allows(item)
        candidates[UUID().uuidString] = item
      }
    }
    try check(try access().id == grant.id, "Grant changed.")
    return list(grant)
  }
  guard let id = args["id"] as? String else { throw Problem("Missing id") }
  let request: AgentProposal
  if name == "request_undo" {
    guard
      let first = try db.load(AgentProposal.self).first(where: {
        $0.client == grant.id && $0.id.uuidString == id && $0.status == "Completed"
      })
    else { throw Problem("Not found") }
    if let receipt = try db.load(Receipt.self).first(where: { $0.id == first.receipt }) {
      request = try AgentProposal(undo: first, receipt: receipt)
    } else if let removed = try db.load(TrashRecord.self).first(where: { $0.id == first.receipt }) {
      request = try AgentProposal(undo: first, removed: removed)
    } else {
      throw Problem("Not found")
    }
  } else {
    guard let f = candidates.removeValue(forKey: id) else { throw Problem("Unknown id") }
    request = try AgentProposal(grant: grant, item: f, action: name)
  }
  try db.transaction {
    try check(try access().id == grant.id, "Grant changed.")
    let now = Date()
    try check(
      try db.load(AgentProposal.self).filter { $0.client == grant.id && $0.awaitingApproval(at: now) }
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
    if !desktop { _ = try access() }
    switch rpc["method"] as? String {
    case "initialize":
      response["result"] =
        [
          "protocolVersion": "2025-06-18", "capabilities": ["tools": [String: String]()],
          "serverInfo": ["name": "Floppy", "version": "0.8.2"],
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
          let descriptions = [
            "scan":
              "Refresh the 500 largest file IDs and sizes under the grant. Filenames only when permitted. Replaces previous IDs.",
            "list_candidates": "List existing candidate IDs, largest first. Call scan first.",
            "propose_organization":
              "Request a move by file ID into a folder by type. Requires approval in Floppy.",
            "propose_offload":
              "Request a verified copy by file ID to the approved destination. Keeps the original. Requires approval in Floppy.",
            "propose_trash":
              "Request moving one file ID to Trash without backup. Requires approval in Floppy.",
            "request_undo":
              "Request undo by completed organization or Trash proposal ID. Requires approval in Floppy.",
          ]
          return [
            "name": name,
            "description": descriptions[name]!,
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
        "message": desktop
          ? "Check the request, set up the desktop plugin in Floppy → Agents and approve the session on this Mac."
          : "Invalid, expired or unavailable request. Check access in Floppy.",
      ] as [String: Any]
  }
  if let data = try? JSONSerialization.data(withJSONObject: response) {
    FileHandle.standardOutput.write(data + Data([10]))
  }
}
