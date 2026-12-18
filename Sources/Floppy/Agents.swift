import Combine
import Core
import SwiftUI

struct AgentAccess: View {
  @EnvironmentObject var m: Model
  @Local var adding = false
  @Local var grants = [AgentGrant]()
  @Local var requests = [AgentProposal]()
  @Local var error = ""
  @Local var timer = Timer.publish(every: 5, on: .main, in: .common).autoconnect()
  func reload() {
    do {
      grants = try m.journal?.load(AgentGrant.self) ?? []
      requests = try m.journal?.load(AgentProposal.self) ?? []
    } catch { self.error = error.localizedDescription }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      PanelHeading(
        title: "Local agent access",
        detail:
          "Access requires a client grant. A client can list metadata in one folder and submit requests. Each change requires your approval within 15 minutes.",
        icon: "point.3.connected.trianglepath.dotted", color: FloppyStyle.violet
      ).padding(18).card()
      HStack {
        Button("New Client…") { adding = true }.buttonStyle(.borderedProminent)
        Spacer()
        Button("Refresh") { reload() }
      }
      if !error.isEmpty { Text(error).foregroundStyle(.orange) }
      List {
        ForEach(grants) { g in
          VStack(alignment: .leading, spacing: 8) {
            HStack {
              Text(g.name).bold()
              Spacer()
              Button("Revoke") {
                do {
                  guard let db = m.journal else { return }
                  try db.transaction {
                    try g.revoke(db)
                  }
                  reload()
                } catch { self.error = error.localizedDescription }
              }
            }
            Text(g.root.url.path).textSelection(.enabled)
            Text(g.names ? "Includes names" : "Opaque IDs and sizes only").foregroundStyle(
              .secondary)
          }.padding(8)
        }
        Section("Requests and local history") {
          if requests.isEmpty { Text("No requests yet").foregroundStyle(.secondary) }
          ForEach(
            requests.filter {
              m.query.isEmpty || $0.source.name.localizedCaseInsensitiveContains(m.query)
            }
          ) { p in
            VStack(alignment: .leading, spacing: 6) {
              Text((grants.first { $0.id == p.client }?.name ?? "Revoked") + " · " + p.action)
                .bold()
              Text(p.source.path + " → " + p.target.path).textSelection(.enabled)
              Text(bytes(p.stamp.size) + " · " + p.stamp.date.formatted() + " · " + p.status)
                .foregroundStyle(.secondary)
              if p.status == "Pending" {
                HStack {
                  Button("Decline") {
                    do {
                      if let db = m.journal {
                        try p.reject(db)
                        reload()
                      }
                    } catch { self.error = error.localizedDescription }
                  }
                  Button(p.action == "propose_offload" ? "Approve Copy" : "Approve Move") {
                    guard
                      confirm(
                        "Approve one change?", "\(p.source.path) → \(p.target.path)", "Approve")
                    else { return }
                    m.run("Applying proposal") { c, db in
                      try p.approve(db, progress: c.tick)
                      return "Agent request completed"
                    } done: {
                      reload()
                    }
                  }.disabled(Date().timeIntervalSince(p.created) > 900)
                }
              }
            }.padding(8)
          }
        }
      }.disabled(m.busy != nil)
    }.padding(22).onAppear { reload() }.onReceive(timer) { _ in if m.busy == nil { reload() } }
      .sheet(isPresented: $adding, onDismiss: { reload() }) { AgentSetup() }
  }
}
struct AgentSetup: View {
  @EnvironmentObject var m: Model
  @Environment(\.dismiss) var dismiss
  @Local var client = ""
  @Local var root: URL?
  @Local var names = false
  @Local var target: UUID?
  @Local var configuration = ""
  @Local var error = ""
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      SheetBody {
        Text("Connect a local MCP client").font(.title2.bold())
        if configuration.isEmpty {
          TextField("Client label", text: $client)
          HStack {
            Button(root == nil ? "Choose Folder…" : "Change Folder…") {
              if let chosen = choose("Allow metadata").first { root = chosen }
            }.fixedSize()
            if let root { Text(root.path).lineLimit(1).truncationMode(.middle).help(root.path) }
          }
          Picker("Copy destination", selection: $target) {
            Text("Disallow copies").tag(nil as UUID?)
            ForEach(m.drives.filter { !$0.vault && !$0.sync && $0.connected }) { d in
              Text(d.title).tag(Optional(d.id))
            }
          }
          Toggle("Allow filenames", isOn: $names)
          Text(
            "The client may send metadata to its provider. File contents, absolute paths and secrets are excluded from the protocol. Grant one client at a time."
          ).foregroundStyle(.secondary)
          Button("Create Grant") {
            guard let root, let db = m.journal else { return }
            do {
              let token = AgentGrant.token()
              let grant = try AgentGrant(
                name: client, root: root, destination: m.drives.first { $0.id == target },
                token: token, names: names)
              let tool = Bundle.main.executableURL!.parent.child("floppy-agent")
              try check(tool.exists, "Use the packaged build to configure a client.")
              let config =
                ["mcpServers": ["floppy": ["command": tool.path, "env": ["FLOPPY_GRANT": token]]]]
                as [String: Any]
              let json = try JSONSerialization.data(
                withJSONObject: config, options: [.prettyPrinted, .withoutEscapingSlashes])
              try db.save(grant)
              configuration = String(decoding: json, as: UTF8.self)
            } catch { self.error = error.localizedDescription }
          }.disabled(root == nil || client.isEmpty)
        } else {
          Text(
            "Store this one-time configuration privately in your chosen client. Anyone with the token inherits its access. Use tools/list to test the connection."
          )
          Text(configuration).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
        }
        if !error.isEmpty { Text(error).foregroundStyle(.orange) }
      }
      Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
    }.padding(24).frame(width: 500)
  }
}
