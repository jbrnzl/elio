import AppKit
import SwiftUI

struct CoucheView: View {
    @Environment(Store.self) private var store
    @FocusState private var focused: Bool

    var body: some View {
        @Bindable var store = store
        let rows = store.coucheRows
        let newFil = store.coucheMode == .newFil

        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: newFil ? "plus.circle" : "sparkle")
                    .font(.system(size: 17))
                    .foregroundStyle(.secondary)
                if let bang = store.coucheBang {
                    HStack(spacing: 6) {
                        FaviconView(url: URL(string: bang.home), title: bang.name, size: 15)
                        Text(bang.name)
                            .font(.system(size: 14, weight: .medium))
                    }
                    .padding(.horizontal, 9)
                    .frame(height: 28)
                    .raised(true, radius: 8)
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
                }
                TextField(store.coucheBang.map { "Chercher sur \($0.name)" } ?? (newFil ? "Adresse ou recherche pour le nouvel onglet" : "Que veux-tu faire ?"),
                          text: $store.coucheQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 19))
                    .focused($focused)
                    .onSubmit { store.runSelected() }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 16)

            if !rows.isEmpty {
                Divider()
                if let section = sectionTitle {
                    Text(section)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 18)
                        .padding(.top, 12)
                        .padding(.bottom, 4)
                }
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 2) {
                            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                                CoucheRowView(row: row, selected: index == store.coucheSelection)
                                    .id(row.id)
                                    .onTapGesture { store.run(row.action) }
                                    .onHover { if $0 { store.coucheSelection = index } }
                            }
                        }
                        .padding(6)
                    }
                    .scrollIndicators(.automatic)
                    .frame(maxHeight: 420)
                    // Lets the list shrink to its rows when there are few of them.
                    .fixedSize(horizontal: false, vertical: true)
                    .onChange(of: store.coucheSelection) { _, index in
                        if rows.indices.contains(index) { proxy.scrollTo(rows[index].id) }
                    }
                }
            }

            Divider()
            HStack(spacing: 16) {
                Text("↑↓ choisir")
                Text("↩ valider")
                Text("échap fermer")
                Spacer()
                if let fil = store.activeFil, !newFil {
                    Text("Onglet « \(fil.title) »").lineLimit(1)
                }
            }
            .font(.system(size: 11.5))
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
        }
        .frame(maxWidth: 620)
        .contentShape(.rect(cornerRadius: 22))
        .onTapGesture { focused = true }
        .glassEffect(.regular, in: .rect(cornerRadius: 22))
        .onAppear { requestFocus() }
        .onChange(of: store.coucheMode) { requestFocus() }
        .onChange(of: store.coucheFocusRequests) { requestFocus(keepingText: true) }
        .onChange(of: store.coucheQuery) { old, _ in
            store.coucheSelection = 0
            complete(after: old)
        }
    }

    // The web view keeps first responder while the layer animates in, so a single request can be dropped.
    private func requestFocus(keepingText: Bool = false) {
        Task {
            if keepingText {
                focused = false
                try? await Task.sleep(for: .milliseconds(10))
            }
            for _ in 0..<12 {
                if let window = NSApp.keyWindow, !(window.firstResponder is NSTextView) {
                    window.makeFirstResponder(nil)
                }
                focused = true
                try? await Task.sleep(for: .milliseconds(40))
                if focused, let editor = NSApp.keyWindow?.firstResponder as? NSTextView {
                    // Taking the keyboard back keeps an edit going; the untouched URL from ⌘L stays all selected.
                    if let c = store.coucheCompletion, store.coucheQuery == c.full {
                        editor.setSelectedRange(NSRange(location: (c.typed as NSString).length, length: (c.suffix as NSString).length))
                    } else if keepingText && store.coucheQuery != store.prefilledQuery { editor.moveToEndOfDocument(nil) } else { editor.selectAll(nil) }
                    return
                }
            }
        }
    }

    // Only a keystroke at the end of the field completes: not a change made in code, nor text still being composed.
    private func complete(after old: String) {
        let editor = store.window?.firstResponder as? NSTextView
        let end = (store.coucheQuery as NSString).length
        let typing = editor.map { $0.string == store.coucheQuery && !$0.hasMarkedText() && $0.selectedRange() == NSRange(location: end, length: 0) } ?? false
        guard let suffix = store.completeCouche(after: old, typing: typing), let editor else { return }
        editor.replaceCharacters(in: NSRange(location: end, length: 0), with: suffix)
        editor.didChangeText()
        editor.setSelectedRange(NSRange(location: end, length: (suffix as NSString).length))
    }

    private var sectionTitle: String? {
        if !store.coucheQuery.trimmingCharacters(in: .whitespaces).isEmpty { return "Résultats" }
        let hasVisits = store.coucheRows.contains { $0.id.hasPrefix("v-") }
        return hasVisits ? store.activeFil.map { "Retrouver dans « \($0.title) »" } : "Suggestions"
    }
}

struct CoucheRowView: View {
    @Environment(Store.self) private var store
    let row: CoucheRow
    let selected: Bool

    var body: some View {
        HStack(spacing: 12) {
            // Cached icons only; an unknown site is fetched once in the background and shows its symbol meanwhile.
            Group {
                if let image = Favicons.shared.image(for: row.site, fetch: !store.isPrivate) {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .clipShape(.rect(cornerRadius: 3))
                        .frame(width: 16, height: 16)
                } else {
                    Image(systemName: row.icon)
                        .foregroundStyle(selected ? .primary : .secondary)
                }
            }
            .frame(width: 20, height: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(row.title)
                    .lineLimit(1)
                if let detail = row.detail {
                    Text(detail)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if let badge = row.badge {
                Badge(text: badge)
            }
        }
        .font(.system(size: 14))
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.primary.opacity(selected ? 0.06 : 0), in: .rect(cornerRadius: 10))
        .contentShape(.rect)
    }
}
