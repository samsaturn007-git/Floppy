import AppKit
import Core
import PDFKit

// Only send accessibility actions to our isolated off-screen --tools-window fixture.
func exercise(_ binary: URL) throws {
  try check(AXIsProcessTrusted(), "Accessibility is unavailable for the fixture host.")
  let root = fm.temporaryDirectory.child("Floppy-Tools-\(UUID())")
  try fm.createDirectory(
    at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
  defer { try? fm.removeItem(at: root) }
  let source = root.child("Practice.txt")
  let target = root.child("Practice - Create PDF.pdf")
  try Data("Northwind purchase order".utf8).write(to: source)
  let stamp = try Stamp(source)
  let child = Process()
  child.executableURL = binary
  child.arguments = ["--tools-window", root.path]
  child.qualityOfService = .background
  try child.run()
  defer {
    if child.isRunning { child.terminate() }
    child.waitUntilExit()
  }
  let app = AXUIElementCreateApplication(child.processIdentifier)
  AXUIElementSetMessagingTimeout(app, 1)
  func read<T>(_ node: AXUIElement, _ key: String) -> T? {
    var ref: CFTypeRef?
    guard AXUIElementCopyAttributeValue(node, key as CFString, &ref) == .success else { return nil }
    return ref as? T
  }
  func find(_ label: String, enabled: Bool = true) throws -> AXUIElement {
    let deadline = Date().addingTimeInterval(25)
    var names = [String]()
    func visit(_ node: AXUIElement, _ level: Int) -> AXUIElement? {
      guard level < 24 else { return nil }
      let role: String? = read(node, kAXRoleAttribute)
      if role == kAXButtonRole || role == kAXCheckBoxRole {
        let name: String = read(node, kAXTitleAttribute) ?? ""
        let note: String = read(node, kAXDescriptionAttribute) ?? ""
        names.append(name + note)
        if (name == label || note == label) && read(node, kAXEnabledAttribute) == enabled {
          return node
        }
      }
      // Prefer the front sheet over navigation controls behind it with the same title.
      for sub in ((read(node, kAXChildrenAttribute) as [AXUIElement]?) ?? []).reversed() {
        if let hit = visit(sub, level + 1) { return hit }
      }
      return nil
    }
    var last = [String]()
    repeat {
      names = []
      if let hit = visit(app, 0) { return hit }
      if !names.isEmpty { last = names }
      Thread.sleep(forTimeInterval: 0.15)
    } while child.isRunning && Date() < deadline
    throw Problem("Missing \(label) · " + last.joined(separator: " / "))
  }
  func press(_ label: String) throws {
    let node = try find(label)
    print("Fixture control",label)
    fflush(stdout)
    try check(
      AXUIElementPerformAction(node, kAXPressAction as CFString) == .success,
      "Could not press " + label)
    Thread.sleep(forTimeInterval: 0.25)
  }
  try press("PDF tools")
  try press("Preview")
  _ = try find("Save copies", enabled: false)
  try check(!target.exists, "Preview published a file")
  try press("Back")
  try press("Preview")
  try press("I reviewed the outputs and destination")
  try press("Save copies")
  _ = try find("Show in Finder")
  try check(
    PDFDocument(url: target)?.pageCount == 1 && stamp.matches(source),
    "Missing PDF or changed input")
  let history = try Journal(root.child("Journal")).load(Receipt.self)
  try check(
    history.contains { $0.target == target && $0.createdOutput }, "Missing Activity receipt")
  print(
    "PASS Quick Actions → PDF tools → preview → disabled save → back → approve → one-page PDF and Activity receipt"
  )
}

do { try exercise(URL(fileURLWithPath: CommandLine.arguments[1])) } catch {
  print("FAIL", error.localizedDescription)
  exit(1)
}
