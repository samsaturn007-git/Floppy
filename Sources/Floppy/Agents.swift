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
  private func approve(_ group: [AgentProposal]) {
    let paths = group.map { request in
      request.source.path + " · " + bytes(request.stamp.size) + (request.keeper.map { "\nKeeping " + $0.path } ?? "")
    }.joined(separator: "\n\n")
    guard confirm("Move \(group.count) files to Trash?",
      "No backup will be made. Restore before emptying Trash.\n\n" + paths,
      "Move to Trash", destructive: true) else { return }
    m.run("Applying reviewed Trash requests") { control, db in
      for request in group {
        try control.checkpoint()
        try request.approve(db, progress: control.tick)
      }
      return "\(group.count) moved to Trash · restore in Recently Deleted"
    } done: { reload() }
  }
  func reload() {
    do {
      grants = try m.journal?.load(AgentGrant.self) ?? []
      let now = Date()
      requests = (try m.journal?.load(AgentProposal.self) ?? []).sorted {
        let first = $0.awaitingApproval(at: now)
        return first == $1.awaitingApproval(at: now) ? $0.created > $1.created : first
      }
      error = ""
    } catch { self.error = error.localizedDescription }
  }
  var body: some View {
    Group {
      if grants.isEmpty && requests.isEmpty && error.isEmpty {
        StartPanel(
          title: "Agent access is off",
          detail:
            "Connect a local MCP client or a desktop plugin to one folder. Review each proposal before Floppy copies, organizes or trashes a file.",
          identity: .page(.agents)
        ) {
          Button("New Client…", systemImage: "plus") { adding = true }.buttonStyle(
            WorkspaceAction())
        }
      } else {
        clients
      }
    }
    .padding(22)
    .searchScope("Search requests", available: !requests.isEmpty)
    .onAppear { reload() }
    .onReceive(timer) { _ in if m.busy == nil { reload() } }
    .sheet(isPresented: $adding, onDismiss: { reload() }) { AgentSetup().sheetStyle() }
  }

  private var clients: some View {
    VStack(alignment: .leading, spacing: 14) {
      WorkspaceBanner(
        identity: .page(.agents),
        title: "\(grants.count) trusted \(grants.count == 1 ? "client" : "clients")",
        detail: "Requests expire after 15 minutes.")
      HStack {
        Button("New Client…", systemImage: "plus") { adding = true }.buttonStyle(WorkspaceAction())
        Spacer()
        Button("Refresh", systemImage: "arrow.clockwise") { reload() }
      }
      if !error.isEmpty { Text(error).foregroundStyle(.orange) }
      List {
        ForEach(grants) { g in
          VStack(alignment: .leading, spacing: 8) {
            HStack {
              Tile(icon: "checkmark.shield.fill", color: Page.agents.scenery.palette.accent, size: 30)
              Text(g.name).font(.headline).lineLimit(1).truncationMode(.middle)
              Spacer()
              Button("Revoke Access", systemImage: "hand.raised") {
                do {
                  guard let db = m.journal else { return }
                  try db.transaction {
                    try g.revoke(db)
                  }
                  reload()
                } catch { self.error = error.localizedDescription }
              }
            }
            WorkspacePath(title: "Folder", path: g.root.url.path)
            Label((g.names ? "Includes filenames" : "File IDs and sizes") + (g.cleanupDetails == true ? " · Cleanup details" : ""), systemImage: "eye")
              .font(.callout).foregroundStyle(FloppyStyle.muted)
            if let expires = g.expires {
              Text(g.active ? "Expires " + expires.formatted() : "Expired · revoke to replace").font(.caption)
            }
            if g.desktopPlugin == true && g.active { DesktopPluginExport() }
          }.padding(8)
        }
        Section("Requests and local history") {
          if requests.isEmpty { Text("No requests yet").foregroundStyle(.secondary) }
          let matches = requests.filter {
            m.query.isEmpty || $0.source.name.localizedCaseInsensitiveContains(m.query)
              || $0.target.name.localizedCaseInsensitiveContains(m.query)
          }
          if matches.isEmpty && !m.query.isEmpty { NoMatches(items: "requests", query: $m.query) }
          ForEach(matches) { p in
            let trash = p.action == "propose_trash"
            let undo = p.action == "request_undo" || p.action == "undo_trash"
            VStack(alignment: .leading, spacing: 6) {
              Text(
                (grants.first { $0.id == p.client }?.name ?? "Revoked") + " · "
                  + (p.action == "propose_offload"
                    ? "Copy file" : undo ? "Undo move" : trash ? "Move to Trash" : "Move file")
              )
              .bold()
              WorkspacePath(title: "From", path: p.source.path, query: m.query)
              WorkspacePath(title: "To", path: p.target.path, query: m.query)
              if let keeper = p.keeper { WorkspacePath(title: "Keep", path: keeper.path) }
              let expired = p.status == "Pending" && (!p.awaitingApproval() || !grants.contains { $0.id == p.client && $0.active })
              Text(
                bytes(p.stamp.size) + " · " + p.stamp.date.formatted() + " · "
                  + (expired ? "Expired" : p.status)
              )
              .foregroundStyle(.secondary)
              if p.status == "Pending" && !expired {
                HStack {
                  if let batch = p.batch, m.query.isEmpty {
                    let group = requests.filter { $0.batch == batch && $0.client == p.client
                      && $0.action == "propose_trash" && $0.awaitingApproval() }
                    if group.first?.id == p.id && (2...20).contains(group.count) {
                      Button("Review All (\(group.count))…") { approve(group) }
                    }
                  }
                  Button("Decline", systemImage: "xmark") {
                    do {
                      if let db = m.journal {
                        try p.reject(db)
                        reload()
                      }
                    } catch { self.error = error.localizedDescription }
                  }
                  Button(
                    p.action == "propose_offload"
                      ? "Approve Copy"
                      : undo ? "Approve Undo" : trash ? "Review Trash…" : "Approve Move",
                    systemImage: "checkmark"
                  ) {
                    guard
                      confirm(
                        trash ? "Move this file to Trash?" : "Approve one change?",
                        trash
                          ? "\(p.source.path)\nNo backup will be made. Restore before emptying Trash."
                          : "\(p.source.path) → \(p.target.path)",
                        trash ? "Move to Trash" : "Approve", destructive: trash, cancelDefault: true)
                    else { return }
                    m.run("Applying proposal") { c, db in
                      try p.approve(db, progress: c.tick)
                      return "Agent request completed"
                    } done: {
                      reload()
                    }
                  }
                }
              }
            }.padding(8)
          }
        }
      }.listSurface().disabled(m.busy != nil)
    }
  }
}

private struct DesktopPluginExport: View {
  @Local private var problem: String?
  var body: some View {
    VStack(alignment: .leading, spacing: 7) {
      Button("Save Local Plugin…", systemImage: "folder.badge.plus") {
        guard let parent = choose("Save Plugin Here").first,
          let app = Bundle.main.executableURL else { return }
        do {
          let target = parent.child("Floppy Plugin").vacant()
          try DesktopCatalog.export(to: target, agent: app.parent.child("floppy-agent"))
          problem = nil
          reveal(target.child("Setup.txt"))
        } catch { problem = error.localizedDescription }
      }.buttonStyle(WorkspaceAction())
      HStack {
        Button("Save Portable ZIP…", systemImage: "square.and.arrow.down") {
          save("Floppy-Desktop", ext: "zip")
        }
        Button("Save for Claude Desktop…", systemImage: "shippingbox") {
          save("Floppy", ext: "mcpb")
        }
      }
      if let problem { Text(problem).foregroundStyle(FloppyStyle.amber) }
    }
  }

  private func save(_ name: String, ext: String) {
    let panel = NSSavePanel()
    panel.nameFieldStringValue = name + "." + ext
    guard panel.runModal() == .OK, let url = panel.url else { return }
    do {
      guard let source = Bundle.main.url(forResource: name, withExtension: ext)
      else { throw Problem("Open the packaged Floppy app to export the plugin.") }
      try fm.copyItem(at: source, to: url)
      problem = nil
      reveal(url)
    } catch { problem = error.localizedDescription }
  }
}

struct AgentSetup: View {
  @EnvironmentObject var m: Model
  @Environment(\.dismiss) var dismiss
  @Local var client = ""
  @Local var lifetime = 900
  @Local var root: URL?
  @Local var names = false
  @Local var details = false
  @Local var target: UUID?
  @Local var configuration = ""
  @Local var error = ""
  @Local var desktop = false
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      SheetBody {
        PanelHeading(
          title: configuration.isEmpty
            ? "Connect a local app"
            : (desktop ? "Install the desktop plugin" : "Save your configuration"),
          detail: configuration.isEmpty
            ? "Choose one folder. Approve each change in Floppy."
            : (desktop
              ? "Keep Floppy in its final location before exporting the local plugin."
              : "Merge this entry into your client’s MCP settings, then restart the client."),
          icon: Page.agents.icon, color: FloppyStyle.slate)
        if configuration.isEmpty {
          Picker("Connection", selection: $desktop) {
            Text("Manual MCP configuration").tag(false)
            Text("Desktop plugin").tag(true)
          }.pickerStyle(.segmented).labelsHidden()
          if desktop {
            Text(
              "Requires a desktop host that allows local MCP plugins. You approve access on this Mac for 15 minutes at a time."
            )
            .font(.callout).foregroundStyle(.secondary)
          } else {
            TextField("Client name", text: $client)
          }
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
          Picker("Grant expires", selection: $lifetime) {
            Text("15 minutes").tag(900)
            Text("1 day").tag(86400)
            Text("7 days").tag(604800)
          }
          Toggle("Allow filenames", isOn: $names)
          Toggle("Share types, dates and exact matches", isOn: $details)
          if details {
            Text("Each scan compares matching local files from 1 MB among the largest 500. Contents stay on this Mac.")
              .font(.callout).foregroundStyle(.secondary)
          }
          Text(
            "The client may send metadata to its provider. File contents, absolute paths and secrets are excluded from the protocol. Grant one client at a time."
          ).foregroundStyle(.secondary)
        } else if desktop {
          DesktopPluginExport()
          Text(
            "For Codex, save the local plugin and open Setup.txt. For Claude Desktop, open Floppy.mcpb. Choose ZIP for compatible hosts. Approve only sessions you requested."
          )
          Text(
            "Availability depends on the host and workspace. Cloud chats cannot start this local helper."
          )
          .foregroundStyle(.secondary)
        } else {
          Text(
            "Keep this one-time configuration private. Anyone with the token has the same access. Use tools/list to test the connection."
          )
          Text(configuration).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
        }
        if !error.isEmpty { Text(error).foregroundStyle(FloppyStyle.amber) }
      }
      HStack {
        if configuration.isEmpty {
          Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
          Spacer()
          Button("Create Grant", systemImage: "key") {
            guard let root, let db = m.journal else { return }
            do {
              let token = AgentGrant.token()
              let grant = try AgentGrant(
                name: desktop ? "Desktop plugin" : client, root: root,
                destination: m.drives.first { $0.id == target },
                token: token, names: names, desktopPlugin: desktop, cleanupDetails: details,
                expires: Date().addingTimeInterval(TimeInterval(lifetime)))
              let tool = Bundle.main.executableURL!.parent.child("floppy-agent")
              try check(tool.exists, "Use the packaged build to configure a client.")
              if desktop {
                try check(
                  Bundle.main.url(forResource: "Floppy-Desktop", withExtension: "zip") != nil,
                  "Open the packaged Floppy app to configure the desktop plugin.")
                try db.transaction {
                  try check(
                    try !db.load(AgentGrant.self).contains { $0.desktopPlugin == true },
                    "Revoke the existing desktop plugin before choosing another folder.")
                  try db.save(grant)
                }
                configuration = "Desktop plugin"
                error = ""
                return
              }
              let config =
                ["mcpServers": ["floppy": ["command": tool.path, "env": ["FLOPPY_GRANT": token]]]]
                as [String: Any]
              let json = try JSONSerialization.data(
                withJSONObject: config, options: [.prettyPrinted, .withoutEscapingSlashes])
              try db.save(grant)
              configuration = String(decoding: json, as: UTF8.self)
            } catch { self.error = error.localizedDescription }
          }.glassAction(primary: true).disabled(
            root == nil
              || (!desktop && client.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
        } else {
          Spacer()
          Button("Done") { dismiss() }.buttonStyle(.bordered)
        }
      }
    }.padding(24).frame(width: 500)
  }
}
