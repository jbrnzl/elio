import SwiftUI

struct TabSwitcherView: View {
    @Environment(Store.self) private var store
    let switcher: Store.Switcher
    // The pointer only picks a card once it moves, not because the panel opened under it.
    @State private var pointerAtOpen = NSEvent.mouseLocation

    static let cardWidth: CGFloat = 210
    static let spacing: CGFloat = 10
    static let maxVisible = 7

    private var fils: [Fil] {
        switcher.order.compactMap { id in store.fils.first { $0.id == id } }
    }

    var body: some View {
        let visible = CGFloat(min(fils.count, Self.maxVisible))
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Self.spacing) {
                    ForEach(fils) { fil in
                        SwitcherCard(fil: fil, highlighted: fil.id == switcher.highlighted, current: fil.id == store.activeID)
                            .id(fil.id)
                            .onContinuousHover { phase in
                                if case .active = phase, NSEvent.mouseLocation != pointerAtOpen { store.highlight(fil.id) }
                            }
                            .onTapGesture {
                                store.highlight(fil.id)
                                store.endCycle()
                            }
                    }
                }
                .padding(14)
            }
            .frame(maxWidth: visible * Self.cardWidth + (visible - 1) * Self.spacing + 28)
            .onChange(of: switcher.highlighted, initial: true) { _, id in
                withAnimation(.snappy(duration: 0.2)) { proxy.scrollTo(id) }
            }
        }
        .background(.regularMaterial, in: .rect(cornerRadius: 18, style: .continuous))
        .shadow(color: .black.opacity(0.25), radius: 30, y: 12)
        .padding(.horizontal, 40)
    }
}

private struct SwitcherCard: View {
    let fil: Fil
    let highlighted: Bool
    let current: Bool
    @Environment(Store.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            thumbnail
                .frame(width: TabSwitcherView.cardWidth - 12, height: (TabSwitcherView.cardWidth - 12) * 0.62)
                .clipShape(.rect(cornerRadius: 9, style: .continuous))
                .overlay(alignment: .topLeading) {
                    if current {
                        Text("Actuel")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.thinMaterial, in: .capsule)
                            .padding(6)
                    }
                }
            HStack(spacing: 6) {
                FaviconView(url: fil.currentURL ?? fil.homeURL, title: fil.title, size: 14)
                Text(fil.title)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
            }
            Text(fil.currentURL?.host() ?? " ")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(6)
        .frame(width: TabSwitcherView.cardWidth, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(highlighted ? Color.accentColor.opacity(0.18) : .clear)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(highlighted ? Color.accentColor : .clear, lineWidth: 2.5)
        }
        .opacity(current && !highlighted ? 0.6 : 1)
        .contentShape(.rect)
    }

    private var thumbnail: some View {
        Group {
            if let image = store.snapshots[fil.id] {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .clipped()
            } else {
                ZStack {
                    Color(nsColor: .controlBackgroundColor)
                    FaviconView(url: fil.currentURL ?? fil.homeURL, title: fil.title, size: 36)
                }
            }
        }
    }
}
