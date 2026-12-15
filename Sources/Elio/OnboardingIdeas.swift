import SwiftUI

private enum Idea: CaseIterable {
    case tabs, couche, frise

    var name: String {
        switch self {
        case .tabs: "Les onglets"
        case .couche: "Aller n’importe où"
        case .frise: "L’historique"
        }
    }

    var title: String {
        switch self {
        case .tabs: "Tes onglets, rangés sur le côté"
        case .couche: "⌘L pour la page, ⌘K pour tout le reste"
        case .frise: "Ta journée, en images"
        }
    }

    var detail: String {
        switch self {
        case .tabs: "Pousse la souris contre le bord gauche : tes onglets, tes épingles et tes espaces apparaissent. ⌘S garde la barre latérale ouverte."
        case .couche: "⌘L change l’adresse de la page, ⌘T ouvre un nouvel onglet. ⌘K retrouve un onglet ouvert, une page déjà vue ou une commande d’Elio."
        case .frise: "L’historique empile les pages vues, de la plus récente à la plus ancienne. Fais défiler pour remonter, clique pour rouvrir."
        }
    }

    var shortcut: String {
        switch self {
        case .tabs: "⌘S"
        case .couche: "⌘K"
        case .frise: "⌘Y"
        }
    }
}

struct IdeasPage: View {
    let position: (index: Int, count: Int)
    let next: () -> Void
    @State private var idea = Idea.tabs

    var body: some View {
        IntroScaffold(
            title: idea.title,
            subtitle: idea.detail,
            page: position,
            primary: (idea == .frise ? "Essayer" : "Suivant", advance)
        ) {
            HStack(alignment: .top, spacing: 36) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Idea.allCases, id: \.self) { item in
                        Button { idea = item } label: {
                            HStack {
                                Text(item.name)
                                    .font(.system(size: 13, weight: idea == item ? .medium : .regular))
                                    .foregroundStyle(idea == item ? .primary : .secondary)
                                Spacer()
                                Text(item.shortcut)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 12)
                            .frame(height: 34)
                            .raised(idea == item, radius: 9)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(width: 230)

                Group {
                    switch idea {
                    case .tabs: TabsScene()
                    case .couche: CoucheScene()
                    case .frise: FriseScene()
                    }
                }
                .id(idea)
                .transition(.opacity.combined(with: .scale(scale: 0.98)))
                .frame(maxWidth: 520, maxHeight: 300)
                .background(.primary.opacity(0.04), in: .rect(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.primary.opacity(0.06), lineWidth: 0.5))
                .clipShape(.rect(cornerRadius: 14, style: .continuous))
            }
            // Only the scene animates: swapped titles would cross-fade into an unreadable overlap.
            .animation(.snappy, value: idea)
        }
    }

    private func advance() {
        guard let i = Idea.allCases.firstIndex(of: idea), i + 1 < Idea.allCases.count else {
            next()
            return
        }
        idea = Idea.allCases[i + 1]
    }
}

// A beat that ticks every `period` seconds while the scene is on screen.
private struct Beat<Content: View>: View {
    let period: Double
    @ViewBuilder let content: (Int) -> Content
    @State private var tick = 0

    var body: some View {
        content(tick)
            .task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(period))
                    withAnimation(.spring(duration: 0.55, bounce: 0.2)) { tick += 1 }
                }
            }
    }
}

private struct MiniPage: View {
    let tint: Color
    var lines = 3

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            RoundedRectangle(cornerRadius: 3).fill(tint).frame(height: 30)
            ForEach(0..<lines, id: \.self) { i in
                Capsule().fill(.primary.opacity(0.08)).frame(height: 5).padding(.trailing, CGFloat(i * 14))
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color.raised, in: .rect(cornerRadius: 8, style: .continuous))
        .shadow(color: .black.opacity(0.1), radius: 2, y: 1)
    }
}

private let sceneTabs: [(String, String, Color)] = [
    ("Canapé 3 places", "maisonsdumonde.com", Color(red: 0.94, green: 0.89, blue: 0.83)),
    ("Vélo électrique — comparatif", "lesnumeriques.com", Color(red: 0.86, green: 0.91, blue: 0.87)),
    ("Jardin potager en mai", "rustica.fr", Color(red: 0.91, green: 0.88, blue: 0.80)),
    ("Week-end à Lisbonne", "routard.com", Color(red: 0.85, green: 0.89, blue: 0.94)),
]

// The sidebar slides in at the left edge: the tabs in a column, the page of the selected one beside them.
private struct TabsScene: View {
    var body: some View {
        Beat(period: 1.4) { tick in
            let selected = tick % sceneTabs.count
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(sceneTabs.indices, id: \.self) { i in
                        HStack(spacing: 8) {
                            RoundedRectangle(cornerRadius: 3).fill(sceneTabs[i].2).frame(width: 14, height: 14)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(sceneTabs[i].0)
                                    .font(.system(size: 11.5, weight: i == selected ? .semibold : .regular))
                                    .lineLimit(1)
                                Text(sceneTabs[i].1)
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 8)
                        .frame(height: 38)
                        .background(Color.raised.opacity(i == selected ? 1 : 0), in: .rect(cornerRadius: 8, style: .continuous))
                        .shadow(color: .black.opacity(i == selected ? 0.08 : 0), radius: 1.5, y: 1)
                    }
                }
                .frame(width: 190)
                MiniPage(tint: sceneTabs[selected].2, lines: 6)
            }
            .padding(24)
        }
    }
}

private struct CoucheScene: View {
    private let query = "vélo électrique"
    private let results = [("magnifyingglass", "Chercher « vélo électrique »", "Direct"),
                           ("clock.arrow.circlepath", "Vélo à assistance électrique — Wikipédia", "Déjà vu"),
                           ("square.on.square", "Vélo électrique — comparatif", "Onglet")]

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.09)) { context in
            let t = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 5.5)
            let typed = min(query.count, max(0, Int((t - 0.4) / 0.09)))
            let shown = typed == query.count ? min(results.count, Int((t - 0.4 - Double(query.count) * 0.09) / 0.3) + 1) : 0
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "sparkle").foregroundStyle(.secondary)
                    Text(String(query.prefix(typed)))
                        .font(.system(size: 15))
                    Rectangle().fill(.primary).frame(width: 1.5, height: 17)
                        .opacity(Int(t * 2.4) % 2 == 0 ? 1 : 0)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .frame(height: 46)
                Divider().opacity(shown > 0 ? 1 : 0)
                VStack(spacing: 2) {
                    ForEach(results.indices, id: \.self) { i in
                        HStack(spacing: 10) {
                            Image(systemName: results[i].0).frame(width: 16).foregroundStyle(.secondary)
                            Text(results[i].1).font(.system(size: 12.5)).lineLimit(1)
                            Spacer()
                            Badge(text: results[i].2)
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 32)
                        .background(.primary.opacity(i == 0 ? 0.06 : 0), in: .rect(cornerRadius: 8))
                        .opacity(i < shown ? 1 : 0)
                        .offset(y: i < shown ? 0 : 6)
                        .animation(.easeOut(duration: 0.25), value: shown)
                    }
                }
                .padding(6)
            }
            .background(Color.raised, in: .rect(cornerRadius: 14, style: .continuous))
            .shadow(color: .black.opacity(0.14), radius: 16, y: 8)
            .padding(.horizontal, 40)
            .frame(maxHeight: .infinity, alignment: .center)
        }
    }
}

private struct FriseScene: View {
    private let pages: [(String, String, Color)] = [
        ("9 h 12", "Météo à Lyon", Color(red: 0.85, green: 0.89, blue: 0.94)),
        ("10 h 40", "Recette de crêpes", Color(red: 0.94, green: 0.89, blue: 0.83)),
        ("13 h 05", "Vélo électrique — comparatif", Color(red: 0.86, green: 0.91, blue: 0.87)),
        ("16 h 30", "Jardin potager en mai", Color(red: 0.91, green: 0.88, blue: 0.80)),
    ]

    var body: some View {
        Beat(period: 1.3) { tick in
            let index = pages.count - 1 - tick % pages.count
            HStack(alignment: .center, spacing: 22) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Aujourd’hui")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text(pages[index].0)
                        .font(.system(size: 26, weight: .semibold))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Text(pages[index].1)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                .frame(width: 130, alignment: .leading)
                ZStack {
                    ForEach(pages.indices, id: \.self) { i in
                        let depth = index - i
                        MiniPage(tint: pages[i].2, lines: 5)
                            .frame(width: 230, height: 150)
                            .scaleEffect(depth < 0 ? 1.1 : 1 - CGFloat(depth) * 0.07)
                            .offset(y: depth < 0 ? 70 : -CGFloat(depth) * 16)
                            .opacity(depth < 0 ? 0 : max(0, 1 - Double(depth) * 0.25))
                            .zIndex(Double(-depth))
                    }
                }
                .frame(width: 250, height: 210)
            }
            .padding(24)
        }
    }
}
