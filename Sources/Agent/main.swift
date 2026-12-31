import AppKit
import Core
import Foundation

// Newline-delimited JSON-RPC on stdio only. No client-provided paths. Content comparison requires explicit opt-in.
let secret = ProcessInfo.processInfo.environment["FLOPPY_GRANT"] ?? ""
let desktop = CommandLine.arguments.dropFirst().elementsEqual(["--desktop-plugin"])
let session = DesktopAgentSession()
let fixture = CommandLine.arguments.count >= 3 && CommandLine.arguments[1] == "--fixture"
let options = Array(CommandLine.arguments.dropFirst(fixture ? 3 : 1))
let state =
  fixture
  ? URL(fileURLWithPath: CommandLine.arguments[2])
  : fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].child("Floppy")
if options == ["--help"] {
  print("floppy-agent preview organize|copy|trash [--limit 1..20] [--json] [--request]")
  print("Use FLOPPY_GRANT from Agents. Preview is read-only. --request queues separate in-app approvals.")
  exit(0)
}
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
    (grant.cleanupDetails == true ? "Includes file types, dates and local duplicate checks. " : "") +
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
var scannedExclusions = Set<String>()
var matches = [URL: Int]()
var keepers = [Int: Item]()
let methods = [
  "scan", "list_candidates", "propose_organization", "propose_offload", "propose_trash",
  "request_undo", "list_guides", "read_guide",
]
// Static help is separate from the file grant. Never treat an ID as a path.
let guides = FloppyGuides.all
func list(_ grant: AgentGrant) -> [[String: Any]] {
  candidates.sorted { $0.value.size > $1.value.size }.map { key, item in
    var row: [String: Any] = ["id": key, "bytes": item.size]
    if grant.names { row["name"] = item.name }
    if grant.cleanupDetails == true {
      row["kind"] = item.category
      row["modified"] = item.stamp.date.ISO8601Format()
      if item.screenCapture || (item.category == "Images" && item.name.lowercased().hasPrefix("screenshot"))
        || (item.category == "Videos" && item.name.lowercased().hasPrefix("screen recording")) {
        row["capture"] = item.category == "Videos" ? "recording" : "screenshot"
      }
      if let group = matches[item.url] {
        row["duplicateGroup"] = group
        row["keep"] = keepers[group]?.id == item.id
      }
    }
    return row
  }
}
func invoke(_ name: String, args: [String: Any]) throws -> Any {
  try check(methods.contains(name) && args.keys.allSatisfy { $0 == "id" || (name == "propose_trash" && $0 == "ids") }, "Invalid arguments")
  if name == "list_guides" {
    try check(args.isEmpty, "Unexpected arguments")
    return guides.map { ["id": $0.id, "title": $0.title] }
  }
  if name == "read_guide" {
    guard let key = args["id"] as? String, let guide = guides.first(where: { $0.id == key })
    else { throw Problem("Unknown guide") }
    return ["title": guide.title, "text": guide.text]
  }
  let grant = try access(confirm: true)
  let db = try journal()
  let excluded = try AgentGrant.excluded(db)
  if scannedGrant != grant.id || scannedExclusions != excluded {
    candidates = [:]; matches = [:]; keepers = [:]
    scannedGrant = nil
  }
  if name == "scan" || name == "list_candidates" {
    try check(args.isEmpty, "Unexpected arguments")
    if name == "scan" {
      candidates = [:]
      scannedGrant = grant.id
      scannedExclusions = excluded
      matches = [:]
      keepers = [:]
      let exclusions = ScanExclusions(excluded)
      let found = try Scan.run([grant.root.url], inside: true, localOnly: true,
        excludedFolders: excluded, skipDependencies: true).files
        .filter { !$0.linked && !$0.url.isSync && !exclusions.covers($0.url.path) }
        .sorted { $0.size == $1.size ? $0.url.path < $1.url.path : $0.size > $1.size }
      var approved = [Item]()
      for item in found.prefix(500) {
        try grant.allows(item)
        approved.append(item)
      }
      if grant.cleanupDetails == true {
        let local = approved.filter { file in
          file.size >= 1_000_000 && !protectedCleanupName(file.url)
            && (try? file.url.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal) == true
        }
        matches = try Scan.duplicates(local, skipUnavailable: true) { _, _ in
          try check(try access().id == grant.id, "Permission expired.")
        }
        for file in local {
          guard let group = matches[file.id] else { continue }
          if let old = keepers[group], old.stamp.date <= file.stamp.date { continue }
          keepers[group] = file
        }
      }
      for item in approved { candidates[UUID().uuidString] = item }
    }
    try check(try access().id == grant.id, "Grant changed.")
    try check(try AgentGrant.excluded(db) == excluded, "Scope changed. Scan again.")
    let exclusions = ScanExclusions(excluded)
    candidates = candidates.filter { !exclusions.covers($0.value.url.path) && $0.value.stamp.matches($0.value.url) }
    return list(grant)
  }
  if name == "propose_trash" {
    let ids = args["ids"] as? [String] ?? (args["id"] as? String).map { [$0] } ?? []
    try check(args.count == 1 && (1...20).contains(ids.count) && Set(ids).count == ids.count,
              "Choose 1 to 20 distinct IDs.")
    let batch = ids.count > 1 ? UUID() : nil
    let proposals = try ids.map { key -> AgentProposal in
      guard let item = candidates[key] else { throw Problem("Unknown id") }
      let keeper = matches[item.id].flatMap { keepers[$0] }
      return try AgentProposal(grant: grant, item: item, action: name, keeper: keeper, batch: batch)
    }
    try db.transaction {
      try check(try access().id == grant.id, "Grant changed.")
      try check(try AgentGrant.excluded(db) == excluded, "Scope changed. Scan again.")
      let count = try db.load(AgentProposal.self).filter { $0.client == grant.id && $0.awaitingApproval() }.count
      try check(count + proposals.count <= 20, "Pending limit")
      for proposal in proposals { try db.save(proposal) }
    }
    for key in ids { candidates[key] = nil }
    let status = "Awaiting approval in Floppy"
    if args["ids"] != nil { return ["proposals": proposals.map { $0.id.uuidString }, "status": status] as [String: Any] }
    return ["proposal": proposals[0].id.uuidString, "status": status]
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
    let paths = ScanExclusions(excluded)
    try check(try AgentGrant.excluded(db) == excluded && !paths.covers(request.source.path)
              && !paths.covers(request.target.path), "Scope changed. Scan again.")
    let now = Date()
    try check(
      try db.load(AgentProposal.self).filter { $0.client == grant.id && $0.awaitingApproval(at: now) }
        .count < 20, "Pending limit")
    try db.save(request)
  }
  return ["proposal": request.id.uuidString, "status": "Awaiting approval in Floppy"]
}
// The CLI shares the authenticated scan, candidates, metadata policy and proposal types.
// It never accepts paths, applies changes or prints absolute destinations.
func preview() throws {
  guard options.count >= 2, options[0] == "preview",
        let method = ["organize": "propose_organization", "copy": "propose_offload",
                      "trash": "propose_trash"][options[1]] else { throw Problem("Unknown command.") }
  var args = options.dropFirst(2), limit = 20, json = false, enqueue = false
  while let flag = args.popFirst() {
    switch flag {
    case "--limit":
      guard let value = args.popFirst(), let n = Int(value), (1...20).contains(n) else { throw Problem("Invalid limit.") }
      limit = n
    case "--json": json = true
    case "--request": enqueue = true
    default: throw Problem("Unknown option.")
    }
  }
  let db = try journal(), grant = try access()
  _ = try invoke("scan", args: [:])
  try check(scannedGrant == grant.id, "Grant changed.")
  let batch = UUID()
  let excluded = try AgentGrant.excluded(db)
  var proposals = [AgentProposal](), output = [[String: Any]](), destinations = Set<String>()
  for var row in list(grant) {
    guard let key = row["id"] as? String, let item = candidates[key],
          (try? LocalSelection.validate(item, excluded: excluded)) != nil else { continue }
    let keeper = matches[item.id].flatMap { keepers[$0] }
    guard let p = try? AgentProposal(grant: grant, item: item, action: method,
      keeper: keeper, batch: batch), !ScanExclusions(excluded).covers(p.target.path),
      method == "propose_trash" || destinations.insert(p.target.path.lowercased()).inserted else { continue }
    proposals.append(p)
    row["action"] = options[1]
    row["destination"] = method == "propose_trash" ? "Trash" :
      method == "propose_offload" ? "Approved copy folder" : "Folder by kind"
    if enqueue { row["proposal"] = p.id.uuidString }
    output.append(row)
    if output.count == limit { break }
  }
  try db.transaction {
    try grant.validate(db)
    try check(try AgentGrant.excluded(db) == excluded, "Scope changed.")
    if enqueue {
      let count = try db.load(AgentProposal.self).filter { $0.client == grant.id && $0.awaitingApproval() }.count
      try check(count + proposals.count <= 20, "Pending limit.")
      for p in proposals { try db.save(p) }
    }
  }
  let status = enqueue ? "Awaiting approval in Floppy" : "Preview only"
  if json {
    let response: [String: Any] = ["status": status, "changes": output, "count": output.count]
    let data = try JSONSerialization.data(withJSONObject: response, options: .sortedKeys)
    print(String(decoding: data, as: UTF8.self))
  } else {
    print("\(status) · \(output.count) changes · originals untouched")
    for row in output {
      let name = (row["name"] as? String).map { String(reflecting: $0) } ?? row["id"] as! String
      print("\(options[1]) \(name) · \(row["bytes"]!) bytes → \(row["destination"]!)")
    }
  }
}
if !desktop && !options.isEmpty {
  do { try preview(); exit(0) }
  catch {
    FileHandle.standardError.write(Data("Check --help, grant expiry, permissions and pending requests.\n".utf8))
    exit(2)
  }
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
          "serverInfo": ["name": "Floppy", "version": "1.0.0"],
        ] as [String: Any]
    case "ping": response["result"] = [String: String]()
    case "tools/list":
      response["result"] = [
        "tools": methods.map { name -> [String: Any] in
          let takesID = !["scan", "list_candidates", "list_guides"].contains(name)
          var schema: [String: Any] = [
            "type": "object", "additionalProperties": false,
            "properties": takesID ? ["id": ["type": "string"]] : [:],
            "required": takesID ? ["id"] : [],
          ]
          if name == "propose_trash" {
            schema["properties"] = [
              "id": ["type": "string"],
              "ids": ["type": "array", "items": ["type": "string"], "minItems": 1,
                      "maxItems": 20, "uniqueItems": true] as [String: Any]
            ]
            schema["required"] = [String]()
          }
          let descriptions = [
            "list_guides": "List built-in Floppy help topics. No access to personal files.",
            "read_guide": "Read one built-in guide by ID from list_guides. No file access.",
            "scan":
              "Refresh the 500 largest file IDs and sizes under the grant. Optional names and cleanup details (kind, modification date and exact matches from 1 MB) require permission. Replaces previous IDs.",
            "list_candidates": "List existing candidate IDs, largest first. Call scan first.",
            "propose_organization":
              "Request a move by file ID into a folder by type. Requires approval in Floppy.",
            "propose_offload":
              "Request a verified copy by file ID to the approved destination. Keeps the original. Requires approval in Floppy.",
            "propose_trash":
              "Send either id or ids (1–20 unique IDs) for review in Floppy. Never include a duplicate marked keep. No file moves without approval.",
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
      try check(params["arguments"] == nil || params["arguments"] is [String: Any], "Invalid arguments")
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
