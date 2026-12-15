import SwiftUI

struct FriseView: View {
    @Environment(Store.self) private var store
    @State private var appeared = false

    private static let time: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateFormat = "H 'h' mm"
        return f
    }()

    var body: some View {
        let entries = store.historyShown
        GeometryReader { geo in
            let width = min(geo.size.width * 0.6, 920)
            let height = width * geo.size.height / max(geo.size.width, 1)
            ZStack {
                Color(nsColor: .underPageBackgroundColor)
                    .contentShape(.rect)
                    .onTapGesture { store.closeFrise() }
                if entries.isEmpty {
                    VStack(spacing: 6) {
                        Text(store.history.isEmpty ? "Ton historique est vide" : "Aucune page ne correspond")
                            .font(.system(size: 20, weight: .semibold))
                        Text(store.history.isEmpty ? "Les pages que tu visites apparaîtront ici, dans l’ordre."
                             : "Cherche dans les titres, les adresses et le texte des pages lues.")
                            .foregroundStyle(.secondary)
                    }
                } else if store.historyAsList {
                    HistoryListView(entries: entries)
                        .frame(width: min(geo.size.width - 80, 720))
                        .padding(.top, 64)
                        .padding(.bottom, 24)
                        .transition(.opacity)
                } else {
                    let index = min(store.friseIndex, entries.count - 1)
                    stack(entries, index: index, width: width, height: height)
                        .offset(y: 34)
                        .scaleEffect(appeared ? 1 : 1.55)
                        .opacity(appeared ? 1 : 0)
                    header(entries[index])
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .padding(.leading, 40)
                        .padding(.top, 52)
                    scrubber(entries, index: index, width: min(geo.size.width - 80, 720))
                        .frame(maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, 24)
                }
                HistoryControls()
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(.top, 12)
                    .padding(.trailing, 20)
            }
        }
        .onAppear {
            withAnimation(.spring(duration: 0.55, bounce: 0.15)) { appeared = true }
        }
        .onChange(of: store.history.count) { store.refreshHistory() }
    }

    private func stack(_ entries: [HistoryEntry], index: Int, width: CGFloat, height: CGFloat) -> some View {
        let low = max(0, index - 6)
        let high = min(entries.count - 1, index + 1)
        return ZStack {
            ForEach(Array(entries.enumerated())[low...high], id: \.element.id) { i, entry in
                let depth = index - i
                FriseCard(entry: entry, image: store.historyImage(entry.id))
                    .frame(width: width, height: height)
                    .scaleEffect(depth < 0 ? 1.12 : 1 - CGFloat(depth) * 0.06)
                    .offset(y: depth < 0 ? 90 : -CGFloat(depth) * 34)
                    .opacity(depth < 0 ? 0 : max(0, 1 - Double(depth) * 0.15))
                    .zIndex(Double(-depth))
                    .allowsHitTesting(depth == 0)
                    .onTapGesture { store.openHistory(entry) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.spring(duration: 0.45, bounce: 0.18), value: index)
    }

    private func header(_ entry: HistoryEntry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(HistorySearch.dayLabel(entry.date))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(Self.time.string(from: entry.date))
                .font(.system(size: 34, weight: .semibold))
                .monospacedDigit()
                .contentTransition(.numericText())
            Text(entry.title)
                .font(.system(size: 14, weight: .medium))
                .lineLimit(2)
            Text([entry.url.host(), store.filTitle(entry.filID).map { "onglet « \($0) »" }].compactMap { $0 }.joined(separator: " · "))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: 300, alignment: .leading)
        .animation(.snappy, value: entry.id)
    }

    private func scrubber(_ entries: [HistoryEntry], index: Int, width: CGFloat) -> some View {
        VStack(spacing: 8) {
            if entries.count > 1 {
                Slider(
                    value: Binding(get: { Double(index) }, set: { store.friseIndex = Int($0.rounded()) }),
                    in: 0...Double(entries.count - 1),
                    step: 1
                )
                .tint(.secondary)
            }
            HStack {
                Text(Self.time.string(from: entries[0].date))
                Spacer()
                Text("Défile ou ↑↓ pour remonter le temps · ↩ rouvrir · clic à côté ou échap pour revenir")
                    .foregroundStyle(.tertiary)
                Spacer()
                Text(Self.time.string(from: entries[entries.count - 1].date))
            }
            .font(.system(size: 11.5))
            .monospacedDigit()
            .foregroundStyle(.secondary)
        }
        .frame(width: width)
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .glassEffect(.regular, in: .rect(cornerRadius: 18))
    }
}

private struct FriseCard: View {
    let entry: HistoryEntry
    let image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    Color(nsColor: .controlBackgroundColor)
                    VStack(spacing: 8) {
                        Image(systemName: "globe")
                            .font(.system(size: 28))
                            .foregroundStyle(.tertiary)
                        Text(entry.title)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .padding(.horizontal, 40)
                        Text(entry.url.host() ?? "")
                            .font(.system(size: 12))
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(.rect(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.separator))
        .shadow(color: .black.opacity(0.22), radius: 24, y: 14)
        .contentShape(.rect)
    }
}
