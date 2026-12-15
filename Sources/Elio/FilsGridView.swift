import SwiftUI

struct FilsGridView: View {
    @Environment(Store.self) private var store
    let ns: Namespace.ID

    var body: some View {
        GeometryReader { geo in
            let ratio = geo.size.width / max(geo.size.height, 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Tes onglets")
                            .font(.system(size: 26, weight: .semibold))
                        Text("Clique un onglet pour l’ouvrir.")
                            .foregroundStyle(.secondary)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: 28)], alignment: .leading, spacing: 32) {
                        ForEach(store.threads) { fil in
                            FilCard(fil: fil, ratio: ratio, ns: ns)
                        }
                        NewFilCard(ratio: ratio)
                    }
                }
                .padding(.horizontal, 44)
                .padding(.top, 56)
                .padding(.bottom, 100)
            }
        }
        .background(Color(nsColor: .underPageBackgroundColor))
    }
}

private struct FilCard: View {
    @Environment(Store.self) private var store
    let fil: Fil
    let ratio: CGFloat
    let ns: Namespace.ID
    @State private var hover = false

    var body: some View {
        Button { store.closeFils(to: fil.id) } label: {
            VStack(alignment: .leading, spacing: 6) {
                ZStack {
                    sheet(angle: hover ? 4.5 : 2.4, x: hover ? 16 : 10, y: hover ? -13 : -9, opacity: 0.45)
                    sheet(angle: hover ? 2.2 : 1.2, x: hover ? 8 : 5, y: hover ? -6 : -4, opacity: 0.75)
                    thumbnail
                }
                .aspectRatio(ratio, contentMode: .fit)
                .padding(.top, 10)
                .padding(.trailing, 14)
                Text(fil.title)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                    .padding(.top, 4)
                Text("\(Store.count(fil.visits.count, "page")) · \(store.relativeDate(fil.updatedAt))")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { h in
            withAnimation(.spring(duration: 0.35, bounce: 0.35)) { hover = h }
            store.pointer(h, onFil: fil.id)
        }
        .onDisappear { store.pointer(false, onFil: fil.id) }
        .contextMenu {
            Button("Copier l’adresse") { store.copyURL(fil.id) }
            Button("Dupliquer") { store.duplicate(fil.id) }
            Divider()
            Button("Supprimer l’onglet", role: .destructive) { store.delete(fil.id) }
        }
    }

    private func sheet(angle: Double, x: CGFloat, y: CGFloat, opacity: Double) -> some View {
        RoundedRectangle(cornerRadius: 12)
            .fill(Color(nsColor: .controlBackgroundColor))
            .shadow(color: .black.opacity(0.12), radius: 8, y: 6)
            .rotationEffect(.degrees(angle))
            .offset(x: x, y: y)
            .opacity(opacity)
    }

    private var thumbnail: some View {
        Group {
            if let image = store.snapshots[fil.id] {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    Color(nsColor: .controlBackgroundColor)
                    Image(systemName: "square.stack")
                        .font(.system(size: 26))
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(.rect(cornerRadius: 12))
        .overlay {
            if fil.id == store.activeID {
                RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.75), lineWidth: 2)
            }
        }
        .shadow(color: .black.opacity(0.2), radius: 14, y: 10)
        .matchedGeometryEffect(id: fil.id, in: ns)
    }
}

private struct NewFilCard: View {
    @Environment(Store.self) private var store
    let ratio: CGFloat

    var body: some View {
        Button { store.toggleCouche(.newFil) } label: {
            VStack(alignment: .leading, spacing: 6) {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(.tertiary, style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                    .overlay {
                        Label("Nouvel onglet", systemImage: "plus")
                            .foregroundStyle(.secondary)
                    }
                    .aspectRatio(ratio, contentMode: .fit)
                    .padding(.top, 10)
                    .padding(.trailing, 14)
                Badge(text: "⌘T")
                    .padding(.top, 4)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}
