import AppKit
import SwiftUI

struct PrimaryPill: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13.5, weight: .semibold))
            .foregroundStyle(Color(nsColor: .windowBackgroundColor))
            .padding(.horizontal, 18)
            .frame(height: 34)
            .background(.primary, in: .capsule)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
    }
}

struct SecondaryPill: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .medium))
            .padding(.horizontal, 12)
            .frame(height: 28)
            .overlay(Capsule().strokeBorder(.primary.opacity(0.2), lineWidth: 0.5))
            .contentShape(.capsule)
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

struct IntroScaffold<Content: View>: View {
    let title: String
    let subtitle: String
    let page: (index: Int, count: Int)?
    var secondary: (String, () -> Void)?
    let primary: (String, () -> Void)
    @ViewBuilder let content: Content

    var body: some View {
        ZStack(alignment: .bottom) {
            Color(nsColor: .windowBackgroundColor)
            VStack(alignment: .leading, spacing: 28) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(title)
                        .font(.system(size: 34, weight: .bold))
                        .tracking(-0.6)
                    Text(subtitle)
                        .font(.system(size: 15))
                        .foregroundStyle(.secondary)
                        .lineSpacing(2)
                        .frame(maxWidth: 480, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                content
            }
            .frame(maxWidth: 800, alignment: .leading)
            .padding(.horizontal, 64)
            .padding(.bottom, 40)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            HStack(spacing: 16) {
                if let page {
                    HStack(spacing: 6) {
                        ForEach(0..<page.count, id: \.self) { i in
                            Capsule()
                                .fill(i == page.index ? AnyShapeStyle(.primary) : AnyShapeStyle(.primary.opacity(0.15)))
                                .frame(width: i == page.index ? 18 : 6, height: 6)
                        }
                    }
                    .animation(.snappy, value: page.index)
                }
                Spacer()
                if let secondary {
                    Button(secondary.0, action: secondary.1)
                        .buttonStyle(.plain)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                Button(action: primary.1) {
                    HStack(spacing: 8) {
                        Text(primary.0)
                        Text("↩").font(.system(size: 11, weight: .medium)).opacity(0.55)
                    }
                }
                .buttonStyle(PrimaryPill())
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 32)
            .frame(height: 76)
        }
    }
}

private enum IntroPage: Hashable {
    case welcome, arc, personalize, ideas
}

struct WelcomeView: View {
    @Environment(Store.self) private var store
    @State private var page = IntroPage.welcome
    @State private var arc = try? ArcImport.read()

    private var pages: [IntroPage] {
        [.welcome] + (arc?.spaces.isEmpty == false ? [.arc] : []) + [.personalize, .ideas]
    }

    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
            Group {
                switch page {
                case .welcome: WelcomePage(next: advance)
                case .arc: arc.map { ArcPage(arc: $0, position: position, next: advance) }
                case .personalize: PersonalizePage(position: position, next: advance)
                case .ideas: IdeasPage(position: position, next: advance)
                }
            }
            .id(page)
            .transition(.blurReplace)
        }
        .clipped()
    }

    private var position: (index: Int, count: Int) {
        (pages.firstIndex(of: page).map { $0 - 1 } ?? 0, pages.count - 1)
    }

    private func advance() {
        guard let i = pages.firstIndex(of: page), i + 1 < pages.count else {
            store.beginOnboardingTasks()
            return
        }
        withAnimation(.smooth(duration: 0.45)) { page = pages[i + 1] }
    }
}

private struct WelcomePage: View {
    @Environment(Store.self) private var store
    let next: () -> Void
    @State private var ring: CGFloat = 0
    @State private var planet = false
    @State private var moon = false
    @State private var iconShown = false
    @State private var drawingFaded = false
    @State private var shown = false
    @State private var float = false

    private var icon: NSImage {
        AppIconSwitcher.image(for: .current) ?? NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
    }

    var body: some View {
        ZStack {
            RadialGradient(colors: [Color.primary.opacity(0.0), Color.primary.opacity(0.05)],
                           center: .init(x: 0.5, y: 0.38), startRadius: 80, endRadius: 700)
            VStack(spacing: 0) {
                ZStack {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 176, height: 176)
                        .shadow(color: .black.opacity(iconShown ? 0.18 : 0), radius: 24, y: 16)
                        .scaleEffect(iconShown ? 1 : 0.92)
                        .opacity(iconShown ? 1 : 0)
                    OrbitDrawing(size: 176, ring: ring, planet: planet, moon: moon)
                        .scaleEffect(iconShown ? 1 : 2.2)
                        .opacity(drawingFaded ? 0 : 1)
                }
                .offset(y: float ? -5 : 5)
                Text("Bienvenue dans Trame")
                    .font(.system(size: 44, weight: .bold))
                    .tracking(-1.2)
                    .padding(.top, 26)
                    .opacity(shown ? 1 : 0)
                    .offset(y: shown ? 0 : 12)
                Text("La page prend toute la place.\nLe reste vient quand tu l’appelles.")
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(2)
                    .padding(.top, 12)
                    .opacity(shown ? 1 : 0)
                    .offset(y: shown ? 0 : 12)
                Button(action: next) {
                    HStack(spacing: 8) {
                        Text("Commencer")
                        Text("↩").font(.system(size: 11, weight: .medium)).opacity(0.55)
                    }
                }
                .buttonStyle(PrimaryPill())
                .keyboardShortcut(.defaultAction)
                .padding(.top, 30)
                .opacity(shown ? 1 : 0)
                Button("Passer la visite") { store.finishOnboarding() }
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
                    .padding(.top, 14)
                    .opacity(shown ? 1 : 0)
            }
        }
        .task { await playOpening() }
    }
}

extension WelcomePage {
    // Orbit draws itself, the icon settles on top of it, then the words arrive.
    fileprivate func playOpening() async {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            ring = 1; planet = true; moon = true; iconShown = true; drawingFaded = true
            withAnimation(.easeOut(duration: 0.4)) { shown = true }
            return
        }
        try? await Task.sleep(for: .milliseconds(250))
        Chime.playOpening()
        withAnimation(.easeInOut(duration: 1.1)) { ring = 1 }
        try? await Task.sleep(for: .milliseconds(450))
        withAnimation(.spring(duration: 0.7, bounce: 0.35)) { planet = true }
        try? await Task.sleep(for: .milliseconds(500))
        withAnimation(.spring(duration: 0.5, bounce: 0.55)) { moon = true }
        try? await Task.sleep(for: .milliseconds(450))
        withAnimation(.spring(duration: 0.7, bounce: 0.2)) { iconShown = true }
        try? await Task.sleep(for: .milliseconds(250))
        withAnimation(.easeOut(duration: 0.4)) { drawingFaded = true }
        withAnimation(.spring(duration: 0.9, bounce: 0.2)) { shown = true }
        try? await Task.sleep(for: .milliseconds(900))
        withAnimation(.easeInOut(duration: 3.2).repeatForever(autoreverses: true)) { float = true }
    }
}

private struct ArcPage: View {
    @Environment(Store.self) private var store
    let arc: ArcImport
    let position: (index: Int, count: Int)
    let next: () -> Void

    private var pins: [ArcImport.Tab] {
        arc.favorites + arc.spaces.flatMap { space in
            space.entries.flatMap { entry -> [ArcImport.Tab] in
                switch entry {
                case .tab(let tab): [tab]
                case .folder(_, let tabs): tabs
                }
            }
        }
    }

    private var folders: [String] {
        arc.spaces.flatMap { space in
            space.entries.compactMap { entry in
                if case .folder(let name, _) = entry { name } else { nil }
            }
        }
    }

    var body: some View {
        IntroScaffold(
            title: "Ramène tes espaces depuis Arc",
            subtitle: "Tes espaces, dossiers et épingles arrivent tels quels. Rien n’est modifié dans Arc.",
            page: position,
            secondary: ("Partir de zéro", next),
            primary: ("Importer depuis Arc", {
                store.importFromArc()
                next()
            })
        ) {
            HStack(spacing: 10) {
                CountTile(count: arc.spaces.count, label: "espaces") {
                    Text(arc.spaces.prefix(6).map { $0.emoji ?? String($0.name.prefix(1)) }.joined(separator: " "))
                        .font(.system(size: 15))
                        .lineLimit(1)
                }
                CountTile(count: pins.count, label: "épingles") {
                    HStack(spacing: 5) {
                        ForEach(Array(pins.prefix(6).enumerated()), id: \.offset) { _, tab in
                            FaviconView(url: tab.url, title: tab.title, size: 16)
                        }
                    }
                }
                CountTile(count: folders.count, label: "dossiers") {
                    Text(folders.prefix(2).joined(separator: ", ") + (folders.count > 2 ? "…" : ""))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: 560)
        }
    }
}

private struct CountTile<Preview: View>: View {
    let count: Int
    let label: String
    @ViewBuilder let preview: Preview

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(count)")
                .font(.system(size: 28, weight: .bold))
                .monospacedDigit()
            Text(label)
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
            preview
                .frame(height: 20)
                .padding(.top, 8)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .raised(true, radius: 12)
    }
}

private struct PersonalizePage: View {
    let position: (index: Int, count: Int)
    let next: () -> Void
    @AppStorage(SearchEngine.defaultsKey) private var engineID = "duckduckgo"

    var body: some View {
        IntroScaffold(
            title: "Choisis ton Trame",
            subtitle: "L’icône change dans le Dock dès que tu cliques. Auto suit le thème de ton Mac.",
            page: position,
            primary: ("Continuer", next)
        ) {
            VStack(alignment: .leading, spacing: 0) {
                AppIconPicker(size: 64)
                Text("Recherche")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.top, 28)
                HStack(spacing: 4) {
                    ForEach(SearchEngine.all.prefix(6)) { engine in
                        Button { engineID = engine.id } label: {
                            Text(engine.name)
                                .font(.system(size: 13, weight: engineID == engine.id ? .medium : .regular))
                                .foregroundStyle(engineID == engine.id ? .primary : .secondary)
                                .padding(.horizontal, 13)
                                .frame(height: 30)
                                .raised(engineID == engine.id, radius: 9)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, 10)
                .animation(.snappy(duration: 0.2), value: engineID)
            }
        }
    }
}
