import AppKit
import SwiftUI

struct FindBar: View {
    @Environment(Store.self) private var store

    var body: some View {
        @Bindable var store = store
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            FindField(text: $store.findQuery, focusRequest: store.findFocusRequest) { store.find(backwards: $0) }
                .frame(width: 200)
            if store.findNoMatch {
                Text("Aucun résultat")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
            Button { store.find(backwards: true) } label: { Image(systemName: "chevron.up") }
                .help("Précédent (⇧⌘G)")
            Button { store.find() } label: { Image(systemName: "chevron.down") }
                .help("Suivant (⌘G)")
            Button { store.closeFind() } label: { Image(systemName: "xmark") }
                .help("Fermer (échap)")
        }
        .buttonStyle(.plain)
        .font(.system(size: 13))
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .glassEffect(.regular, in: .capsule)
        .onChange(of: store.findQuery) { store.find(fromCurrent: true) }
    }
}

// An AppKit field takes the focus the moment it is asked, page or not, and selects what it holds.
struct FindField: NSViewRepresentable {
    @Binding var text: String
    let focusRequest: Int
    let onSubmit: (_ backwards: Bool) -> Void

    final class Field: NSTextField {
        var wantsFocus = true

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            takeFocusIfWanted()
        }

        func takeFocusIfWanted() {
            guard wantsFocus, let window else { return }
            wantsFocus = false
            if currentEditor() == nil { window.makeFirstResponder(self) }
            currentEditor()?.selectAll(nil)
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: FindField
        var focusRequest: Int

        init(_ parent: FindField) {
            self.parent = parent
            focusRequest = parent.focusRequest
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.insertNewline(_:)) else { return false }
            parent.onSubmit(NSApp.currentEvent?.modifierFlags.contains(.shift) == true)
            return true
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> Field {
        let field = Field()
        field.placeholderString = "Rechercher dans la page"
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 13)
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
        field.stringValue = text
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
        if context.coordinator.focusRequest != focusRequest {
            context.coordinator.focusRequest = focusRequest
            field.wantsFocus = true
            field.takeFocusIfWanted()
        }
    }
}
