import AppKit
import SwiftUI

/// A toolbar item lives in a different focus chain from the file table.
/// Make the toolbar's field editor first responder, including when ⌘F has just changed pages.
struct ToolbarSearch: NSViewRepresentable {
  let prompt: String
  @Binding var text: String
  let focus: Focus

  // Focus an existing field synchronously so quick typing is never sent to the table.
  @MainActor final class Focus {
    fileprivate weak var field: NSSearchField?
    fileprivate var pending = false

    func activate() {
      guard let field, let window = field.window else {
        pending = true
        return
      }
      pending = false
      if window.makeFirstResponder(field) { field.selectText(nil) }
    }
  }

  func makeNSView(context: Context) -> NSSearchField {
    let field = NSSearchField()
    field.delegate = context.coordinator
    field.sendsSearchStringImmediately = true
    field.controlSize = .large
    field.setContentHuggingPriority(.defaultLow, for: .horizontal)
    focus.field = field
    if focus.pending { DispatchQueue.main.async { focus.activate() } }
    return field
  }

  func updateNSView(_ field: NSSearchField, context: Context) {
    field.placeholderString = prompt
    field.setAccessibilityLabel(prompt)
    if field.stringValue != text { field.stringValue = text }
  }

  func makeCoordinator() -> Coordinator { Coordinator($text) }

  final class Coordinator: NSObject, NSSearchFieldDelegate {
    let text: Binding<String>
    init(_ text: Binding<String>) { self.text = text }

    func controlTextDidChange(_ notification: Notification) {
      if let field = notification.object as? NSSearchField {
        text.wrappedValue = field.stringValue
      }
    }
  }
}
