import Foundation

/// This catalog stays on the user's Mac. It contains the installed helper's
/// absolute path, never a folder grant or bearer token.
public enum DesktopCatalog {
  public static func export(to folder: URL, agent: URL) throws {
    try check(fm.isExecutableFile(atPath: agent.path), "Open the packaged Floppy app first.")
    try check(
      !folder.exists && !folder.parent.inVault && !folder.parent.isSync,
      "Choose a new folder outside synced storage or a vault.")
    let temp = folder.parent.child(".floppy-" + UUID().uuidString)
    try fm.createDirectory(
      at: temp, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? fm.removeItem(at: temp) }
    func write(_ relative: String, _ json: [String: Any]) throws {
      let target = try temp.safeChild(relative, makeParents: true)
      try JSONSerialization.data(
        withJSONObject: json, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
      )
      .write(to: target, options: .withoutOverwriting)
    }
    try write(
      ".agents/plugins/marketplace.json",
      [
        "name": "floppy-local",
        "plugins": [
          [
            "name": "floppy", "source": ["source": "local", "path": "./plugins/floppy"],
            "policy": ["installation": "AVAILABLE", "authentication": "ON_INSTALL"],
            "category": "Productivity",
          ] as [String: Any]
        ],
      ])
    try write(
      "plugins/floppy/.codex-plugin/plugin.json",
      [
        "name": "floppy", "version": "0.8.2", "mcpServers": "./.mcp.json",
        "description": "Find large files and propose changes. Approve every change in Floppy.",
      ])
    try write(
      "plugins/floppy/.mcp.json",
      [
        "mcpServers": [
          "floppy": ["command": agent.path, "args": ["--desktop-plugin"]] as [String: Any]
        ]
      ])
    let guide = """
      Floppy for Mac

      Keep this folder on this Mac. It points to the helper in your current copy of Floppy.
      If you move the app, export the plugin again. No access key is stored here.

      In a host that supports local plugin marketplaces, add this folder as a marketplace
      and install Floppy. For Codex CLI, open Terminal in this folder and run

      codex plugin marketplace add .
      codex plugin add floppy@floppy-local

      Start a local chat and ask Floppy for large files. Approve the session on your Mac
      only if you requested it. In Floppy, open Agents to review changes or revoke access.
      """
    try guide.write(to: temp.child("Setup.txt"), atomically: false, encoding: .utf8)
    try publish(temp, folder)
  }
}
