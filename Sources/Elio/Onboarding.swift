import AppKit
import SwiftUI

enum OnboardingEvent {
    case filCreated, pageOpened, dockRevealed, sidebarRevealed, coucheOpened, coucheClosed, filsOpened, filsClosed, friseOpened, friseClosed, answerShown
}

// What the card shows depends on what is on screen: the layer the user opened, and the sidebar kept open or not.
struct OnboardingScene {
    var layer: CoucheMode?
    var sidebarPinned = false
}

enum OnboardingStep: Int, CaseIterable {
    case welcome, newTab, changePage, sidebar, tabs, closeTabs, history, closeHistory, ask, done

    // The summary step only when Apple's model can answer now: otherwise it would end on an error.
    static var aiReady: Bool { LocalAI.canOffer && LocalAI.shortStatus == nil }

    static func tasks(aiAvailable: Bool) -> [OnboardingStep] {
        allCases.filter { $0 != .welcome && $0 != .done && (aiAvailable || $0 != .ask) }
    }

    func next(aiAvailable: Bool) -> OnboardingStep {
        let following = Self.allCases.drop { $0 != self }.dropFirst()
        return following.first { aiAvailable || $0 != .ask } ?? .done
    }

    var expects: OnboardingEvent? {
        switch self {
        case .welcome, .done: nil
        case .newTab: .filCreated
        case .changePage: .pageOpened
        case .sidebar: .sidebarRevealed
        case .tabs: .filsOpened
        case .closeTabs: .filsClosed
        case .history: .friseOpened
        case .closeHistory: .friseClosed
        case .ask: .answerShown
        }
    }

    // The layer in which the step goes on: ⌘T for a new tab, ⌘L for the page, either for the rest.
    private func goesOn(in layer: CoucheMode?) -> Bool {
        switch self {
        case .newTab: layer == .newFil
        case .changePage: layer == .normal
        case .history, .ask: layer != nil
        default: false
        }
    }

    func title(_ scene: OnboardingScene) -> String {
        if goesOn(in: scene.layer) {
            switch self {
            case .newTab, .changePage: return "Tape une adresse ou une recherche, puis Entrée"
            case .history: return "Tape « historique », puis Entrée"
            case .ask: return "Choisis « Résumer cette page »"
            default: break
            }
        }
        switch self {
        case .welcome, .done: return ""
        case .newTab: return "Ouvre un nouvel onglet"
        case .changePage: return "Change de page avec ⌘L"
        case .sidebar: return scene.sidebarPinned ? "Ta barre latérale est ouverte" : "Pousse la souris contre le bord gauche"
        case .tabs: return "Affiche tous tes onglets"
        case .closeTabs: return "Reviens à ta page"
        case .history: return "Cherche dans ⌘K"
        case .closeHistory: return "Referme l’historique"
        case .ask: return "Fais résumer la page"
        }
    }

    func detail(_ scene: OnboardingScene) -> String {
        if goesOn(in: scene.layer) {
            switch self {
            case .newTab: return "Par exemple « lemonde.fr » ou « recette de crêpes ». La page s’ouvre dans un nouvel onglet."
            case .changePage: return "Ce que tu tapes remplace l’adresse de la page : elle change dans cet onglet, sans en ouvrir un autre."
            case .history: return "La première ligne ouvre l’historique. Ici, ⌘K trouve aussi tes onglets ouverts, les pages déjà vues et les commandes d’Elio."
            case .ask: return "Clique cette ligne, ou descends dessus avec ↓ puis Entrée. Le résumé est fait sur ton Mac, rien n’est envoyé en ligne."
            default: break
            }
        }
        switch self {
        case .welcome, .done: return ""
        case .newTab: return "Tape une adresse ou une recherche, puis Entrée. Tes onglets se rangent dans la barre latérale."
        case .changePage: return "L’adresse de la page s’affiche, prête à être remplacée. Un clic sur l’adresse fait pareil."
        case .sidebar:
            return scene.sidebarPinned
                ? "Tes onglets, tes épingles et tes espaces. ⌘S la laisse se cacher : elle revient quand tu pousses la souris contre le bord gauche."
                : "La barre latérale glisse : tes onglets, tes épingles et tes espaces. ⌘S la garde ouverte, ⌃1…⌃9 change d’espace."
        case .tabs: return "Tous les onglets de l’espace, côte à côte, avec un aperçu de chacun."
        case .closeTabs: return "Appuie sur Échap, ou clique un onglet pour l’ouvrir."
        case .history: return "Ouvre ⌘K et tape « historique ». ⌘Y y mène aussi directement."
        case .closeHistory: return "Les pages vues, de la plus récente à la plus ancienne. Fais défiler pour remonter, puis Échap pour revenir."
        case .ask: return "Ouvre ⌘K : « Résumer cette page » fait un résumé sur ton Mac, sans rien envoyer en ligne."
        }
    }

    func keys(_ scene: OnboardingScene) -> [String] {
        if goesOn(in: scene.layer) { return self == .ask ? [] : ["↩"] }
        switch self {
        case .welcome, .done: return []
        case .newTab: return ["⌘", "T"]
        case .changePage: return ["⌘", "L"]
        case .sidebar: return scene.sidebarPinned ? ["⌘", "S"] : []
        case .tabs: return ["⇧", "⌘", "F"]
        case .closeTabs, .closeHistory: return ["échap"]
        case .history, .ask: return ["⌘", "K"]
        }
    }

    // Steps done with the pointer show where it goes instead of keys.
    func pointerSymbol(_ scene: OnboardingScene) -> String? {
        switch self {
        case .sidebar where !scene.sidebarPinned: "sidebar.left"
        case .ask where goesOn(in: scene.layer): "cursorarrow.click"
        default: nil
        }
    }

    func gesture(_ scene: OnboardingScene) -> String? {
        if goesOn(in: scene.layer) { return nil }
        switch self {
        case .changePage: return "ou clic sur l’adresse"
        case .sidebar: return scene.sidebarPinned ? "pour la laisser se cacher" : "ou ⌘S"
        case .closeTabs: return "ou ⇧⌘F"
        case .history: return "ou ⌘Y"
        case .closeHistory: return "ou ⌘Y"
        default: return nil
        }
    }
}

struct KeyCap: View {
    let key: String

    var body: some View {
        Text(key)
            .font(.system(size: key.count > 1 ? 11.5 : 13, weight: .medium))
            .frame(minWidth: 28, minHeight: 28)
            .padding(.horizontal, key.count > 1 ? 7 : 0)
            .background {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.raised)
                    .shadow(color: .black.opacity(0.14), radius: 0, y: 1.5)
            }
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(.primary.opacity(0.1), lineWidth: 0.5))
    }
}

struct OnboardingCard: View {
    @Environment(Store.self) private var store
    let step: OnboardingStep

    var body: some View {
        let tasks = OnboardingStep.tasks(aiAvailable: OnboardingStep.aiReady)
        let position = tasks.firstIndex(of: step) ?? 0
        let scene = OnboardingScene(layer: store.coucheVisible ? store.coucheMode : nil, sidebarPinned: store.sidebarPinned)

        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                ZStack {
                    Circle().fill(store.onboardingCompleted ? Color.green : Color.primary)
                    if store.onboardingCompleted {
                        Image(systemName: "checkmark")
                            .font(.system(size: 13, weight: .bold))
                            .transition(.scale(scale: 0.4).combined(with: .opacity))
                    } else {
                        Text("\(position + 1)")
                            .font(.system(size: 13, weight: .semibold))
                    }
                }
                .foregroundStyle(Color(nsColor: .windowBackgroundColor))
                .frame(width: 32, height: 32)

                VStack(alignment: .leading, spacing: 2) {
                    Text(step.title(scene))
                        .font(.system(size: 14, weight: .semibold))
                    Text(step.detail(scene))
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 6)
                VStack(alignment: .trailing, spacing: 4) {
                    HStack(spacing: 4) {
                        if let symbol = step.pointerSymbol(scene) {
                            Image(systemName: symbol)
                                .font(.system(size: 15))
                                .frame(width: 34, height: 28)
                                .background(Color.raised, in: .rect(cornerRadius: 7, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(.primary.opacity(0.1), lineWidth: 0.5))
                        }
                        ForEach(step.keys(scene), id: \.self) { KeyCap(key: $0) }
                    }
                    if let gesture = step.gesture(scene) {
                        Text(gesture)
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                    }
                }
                .opacity(store.onboardingCompleted ? 0.3 : 1)
            }
            .id(step)
            .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .opacity))

            HStack(spacing: 4) {
                ForEach(tasks.indices, id: \.self) { i in
                    Capsule()
                        .fill(i < position || (i == position && store.onboardingCompleted) ? AnyShapeStyle(.primary) : AnyShapeStyle(.primary.opacity(0.12)))
                        .frame(height: 3)
                }
                Button("Passer la visite") { store.finishOnboarding() }
                    .buttonStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .fixedSize()
                    .padding(.leading, 10)
            }
            .padding(.leading, 46)
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 10)
        .frame(width: 480)
        .clipped()
        .background(.regularMaterial, in: .rect(cornerRadius: 18, style: .continuous))
        .shadow(color: .black.opacity(0.16), radius: 20, y: 10)
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.primary.opacity(0.08), lineWidth: 0.5))
    }
}

struct OnboardingDoneView: View {
    @Environment(Store.self) private var store

    var body: some View {
        IntroScaffold(
            title: "C’est prêt",
            subtitle: "Voici l’essentiel à garder en tête. Pour refaire cette visite, tape « aide » dans ⌘K, ou passe par le menu Aide.",
            page: nil,
            primary: ("Commencer à naviguer", { store.finishOnboarding() })
        ) {
            VStack(alignment: .leading, spacing: 14) {
                Grid(horizontalSpacing: 10, verticalSpacing: 10) {
                    GridRow {
                        GestureTile(keys: ["⌘", "T"], title: "Nouvel onglet", detail: "Une adresse ou une recherche")
                        GestureTile(keys: ["⌘", "L"], title: "Changer de page", detail: "Dans l’onglet ouvert, ou clic sur l’adresse")
                    }
                    GridRow {
                        GestureTile(keys: ["⌘", "K"], title: "Tout retrouver", detail: "Onglets, pages déjà vues, commandes")
                        GestureTile(symbol: "sidebar.left", keys: ["⌘", "S"], title: "Barre latérale", detail: "Souris contre le bord gauche")
                    }
                    GridRow {
                        GestureTile(keys: ["⇧", "⌘", "F"], title: "Tous les onglets", detail: "⌘Y pour l’historique, Échap pour revenir")
                        GestureTile(keys: ["⌃", "1…9"], title: "Changer d’espace", detail: "Ou ⌥⌘← → pour passer au suivant")
                    }
                }
                if !store.isDefaultBrowser {
                    HStack(spacing: 12) {
                        if let icon = AppIconSwitcher.image(for: .current) {
                            Image(nsImage: icon).resizable().frame(width: 32, height: 32)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Faire d’Elio ton navigateur par défaut")
                                .font(.system(size: 13, weight: .semibold))
                            Text("Les liens ouverts depuis Mail, Slack ou tes autres apps arriveront dans Elio.")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Définir") { store.makeDefaultBrowser() }
                            .buttonStyle(SecondaryPill())
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .raised(true, radius: 12)
                }
            }
            .frame(maxWidth: 580, alignment: .leading)
        }
    }
}

private struct GestureTile: View {
    var symbol: String?
    var keys: [String] = []
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 15))
                        .frame(width: 34, height: 28)
                        .background(Color.raised, in: .rect(cornerRadius: 7, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(.primary.opacity(0.1), lineWidth: 0.5))
                }
                ForEach(keys, id: \.self) { KeyCap(key: $0) }
            }
            .padding(.bottom, 10)
            Text(title)
                .font(.system(size: 13.5, weight: .semibold))
            Text(detail)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .raised(true, radius: 12)
    }
}
