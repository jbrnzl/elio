import AppKit
import SwiftUI

struct HistoryControls: View {
    @Environment(Store.self) private var store
    @FocusState private var focused: Bool

    var body: some View {
        @Bindable var store = store
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Chercher dans l’historique", text: $store.historyQuery)
                    .textFieldStyle(.plain)
                    .focused($focused)
                if !store.historyQuery.isEmpty {
                    Button { store.historyQuery = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .font(.system(size: 13))
            .padding(.horizontal, 12)
            .frame(width: 260, height: 34)
            .glassEffect(.regular, in: .capsule)
            HStack(spacing: 2) {
                mode("square.stack.3d.down.right", help: "En profondeur", list: false)
                mode("list.bullet", help: "En liste", list: true)
            }
            .padding(3)
            .glassEffect(.regular, in: .capsule)
        }
        .onAppear(perform: requestFocus)
    }

    private func mode(_ symbol: String, help: String, list: Bool) -> some View {
        let selected = store.historyAsList == list
        return Button {
            withAnimation(.snappy(duration: 0.25)) { store.historyAsList = list }
            requestFocus()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(selected ? .primary : .secondary)
                .frame(width: 34, height: 28)
                .background {
                    if selected { Capsule().fill(Color.raised).shadow(color: .black.opacity(0.1), radius: 1.5, y: 1) }
                }
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .help(help)
    }

    // The web view keeps first responder while the history fades in, so one request can be dropped.
    private func requestFocus() {
        Task {
            for _ in 0..<12 {
                focused = true
                try? await Task.sleep(for: .milliseconds(40))
                if focused, NSApp.keyWindow?.firstResponder is NSTextView { return }
            }
        }
    }
}

struct HistoryListView: View {
    @Environment(Store.self) private var store
    let entries: [HistoryEntry]

    private static let time: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateFormat = "H 'h' mm"
        return f
    }()

    var body: some View {
        let positions = Dictionary(entries.enumerated().map { ($1.id, $0) }) { first, _ in first }
        let selected = entries.indices.contains(store.friseIndex) ? entries[store.friseIndex].id : nil
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1, pinnedViews: [.sectionHeaders]) {
                    ForEach(HistorySearch.days(entries)) { day in
                        Section {
                            ForEach(day.entries) { entry in
                                row(entry, selected: entry.id == selected)
                                    .id(entry.id)
                                    .onTapGesture { store.openHistory(entry) }
                                    .onHover { if $0, let index = positions[entry.id] { store.friseIndex = index } }
                            }
                        } header: {
                            Text(day.label)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 12)
                                .padding(.top, 12)
                                .padding(.bottom, 6)
                                .background(.bar)
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
            }
            .onAppear { if let selected { proxy.scrollTo(selected, anchor: .center) } }
            .onChange(of: selected) { _, id in if let id { proxy.scrollTo(id) } }
        }
        .clipShape(.rect(cornerRadius: 18))
        .glassEffect(.regular, in: .rect(cornerRadius: 18))
    }

    private func row(_ entry: HistoryEntry, selected: Bool) -> some View {
        HStack(spacing: 10) {
            FaviconView(url: entry.url, title: entry.title, size: 16)
            Text(entry.title.isEmpty ? entry.url.absoluteString : entry.title)
                .font(.system(size: 13))
                .lineLimit(1)
            Text(entry.url.host() ?? "")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .layoutPriority(-1)
            Spacer(minLength: 8)
            Text(Self.time.string(from: entry.date))
                .font(.system(size: 12))
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .frame(height: 32)
        .raised(selected, radius: 8)
        .contentShape(.rect)
    }
}
