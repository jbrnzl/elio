import AppKit
import SwiftUI

struct FindBar: View {
    @Environment(Store.self) private var store
    @FocusState private var focused: Bool

    var body: some View {
        @Bindable var store = store
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Rechercher dans la page", text: $store.findQuery)
                .textFieldStyle(.plain)
                .frame(width: 200)
                .focused($focused)
                .onSubmit { store.find() }
            if store.findNoMatch {
                Text("Aucun résultat")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
            Button { store.find(backwards: true) } label: { Image(systemName: "chevron.up") }
                .help("Précédent (⇧⌘G)")
            Button { store.find() } label: { Image(systemName: "chevron.down") }
                .help("Suivant (⌘G)")
            Button { store.toggleFind() } label: { Image(systemName: "xmark") }
                .help("Fermer (échap)")
        }
        .buttonStyle(.plain)
        .font(.system(size: 13))
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .glassEffect(.regular, in: .capsule)
        .onChange(of: store.findQuery) { store.find(fromCurrent: true) }
        .task {
            for _ in 0..<12 {
                if let window = NSApp.keyWindow, !(window.firstResponder is NSTextView) { window.makeFirstResponder(nil) }
                focused = true
                try? await Task.sleep(for: .milliseconds(40))
                if focused, NSApp.keyWindow?.firstResponder is NSTextView { return }
            }
        }
    }
}
