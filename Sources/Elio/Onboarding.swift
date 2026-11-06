import AppKit
import SwiftUI

enum OnboardingEvent {
    case filCreated, dockRevealed, sidebarRevealed, coucheOpened, coucheClosed, filsOpened, filsClosed, friseOpened, friseClosed, answerShown
}

enum OnboardingStep: Int, CaseIterable {
    case welcome, newFil, dock, sidebar, couche, closeCouche, fils, backFromFils, frise, closeFrise, ask, done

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
        case .newFil: .filCreated
        case .dock: .dockRevealed
        case .sidebar: .sidebarRevealed
        case .couche: .coucheOpened
        case .closeCouche: .coucheClosed
        case .fils: .filsOpened
        case .backFromFils: .filsClosed
        case .frise: .friseOpened
        case .closeFrise: .friseClosed
        case .ask: .answerShown
        }
    }

    var title: String {
        switch self {
        case .welcome, .done: ""
        case .newFil: "Ouvre un fil"
        case .dock: "Monte la souris tout en haut"
        case .sidebar: "Pousse la souris contre le bord gauche"
        case .couche: "Change de page avec ⌘L"
        case .closeCouche: "Referme ⌘L"
        case .fils: "Affiche tous tes fils"
        case .backFromFils: "Referme la vue des fils"
        case .frise: "Ouvre la frise"
        case .closeFrise: "Referme la frise"
        case .ask: "Fais résumer la page"
        }
    }

    var detail: String {
        switch self {
        case .welcome, .done: ""
        case .newFil: "Tape un sujet ou une adresse, puis Entrée. Les pages que tu visiteras sur ce sujet resteront dans ce fil."
        case .dock: "La barre du haut apparaît : retour, nom de la page, vue des fils et frise. Elle se cache dès que tu redescends."
        case .sidebar: "La barre latérale glisse : tes espaces, tes épingles et tes fils. ⌘S la garde ouverte, ⌃1…⌃9 change d’espace."
        case .couche: "Tape une adresse, une recherche ou le nom d’une page déjà vue : elle s’ouvre dans ce fil."
        case .closeCouche: "Refais le même raccourci : la barre se ferme et tu retrouves ta page."
        case .fils: "Tes sujets en cours, côte à côte, avec un aperçu de chacun."
        case .backFromFils: "Refais ⇧⌘F pour revenir à ta page, ou clique un fil pour l’ouvrir."
        case .frise: "Toutes les pages vues aujourd’hui, empilées. Fais défiler pour remonter dans la journée."
        case .closeFrise: "Refais ⌘Y pour revenir au présent, ou clique la page du dessus pour la rouvrir."
        case .ask: "Dans ⌘L, choisis « Résumer cette page ». Le résumé est fait sur ton Mac, rien n’est envoyé en ligne."
        }
    }

    var keys: [String] {
        switch self {
        case .welcome, .done, .dock: []
        case .newFil: ["⌘", "T"]
        case .sidebar: ["⌘", "S"]
        case .couche, .closeCouche, .ask: ["⌘", "L"]
        case .fils, .backFromFils: ["⇧", "⌘", "F"]
        case .frise, .closeFrise: ["⌘", "Y"]
        }
    }

    // Once ⌘T or ⌘L is open, the step says what to do in it.
    func liveTitle(layerOpen: Bool) -> String {
        guard layerOpen else { return title }
        switch self {
        case .newFil: return "Tape un sujet, puis Entrée"
        case .ask: return "Choisis « Résumer cette page »"
        default: return title
        }
    }

    func liveDetail(layerOpen: Bool) -> String {
        guard layerOpen else { return detail }
        switch self {
        case .newFil: return "Par exemple « recette de crêpes » ou « lemonde.fr ». Ton fil s’ouvre sur cette recherche."
        case .ask: return "C’est la première ligne : clique dessus ou appuie sur Entrée."
        default: return detail
        }
    }

    func liveKeys(layerOpen: Bool) -> [String] {
        layerOpen && (self == .newFil || self == .ask) ? ["↩"] : keys
    }

    // Steps done with the pointer show where it goes instead of keys.
    var pointerSymbol: String? {
        switch self {
        case .dock: "rectangle.topthird.inset.filled"
        case .sidebar: "sidebar.left"
        default: nil
        }
    }

    var gesture: String? {
        switch self {
        case .dock: "souris en haut"
        case .sidebar: "ou bord gauche"
        case .fils: "ou pince à deux doigts"
        case .backFromFils: "ou écarte deux doigts"
        case .frise: "ou bouton horloge en haut"
        default: nil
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
        let tasks = OnboardingStep.tasks(aiAvailable: LocalAI.canOffer)
        let position = tasks.firstIndex(of: step) ?? 0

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
                    Text(step.liveTitle(layerOpen: store.coucheVisible))
                        .font(.system(size: 14, weight: .semibold))
                    Text(step.liveDetail(layerOpen: store.coucheVisible))
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 6)
                VStack(alignment: .trailing, spacing: 4) {
                    HStack(spacing: 4) {
                        if let symbol = step.pointerSymbol {
                            Image(systemName: symbol)
                                .font(.system(size: 15))
                                .frame(width: 34, height: 28)
                                .background(Color.raised, in: .rect(cornerRadius: 7, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(.primary.opacity(0.1), lineWidth: 0.5))
                        }
                        ForEach(step.liveKeys(layerOpen: store.coucheVisible), id: \.self) { KeyCap(key: $0) }
                    }
                    if let gesture = step.gesture {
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
            subtitle: "Voici l’essentiel à garder en tête. Pour refaire cette visite, tape « aide » dans ⌘L.",
            page: nil,
            primary: ("Commencer à naviguer", { store.finishOnboarding() })
        ) {
            VStack(alignment: .leading, spacing: 14) {
                Grid(horizontalSpacing: 10, verticalSpacing: 10) {
                    GridRow {
                        GestureTile(keys: ["⌘", "L"], title: "Aller quelque part", detail: "Dans ce fil, ou ⌘T dans un nouveau")
                        GestureTile(symbol: "sidebar.left", keys: ["⌘", "S"], title: "Barre latérale", detail: "Souris contre le bord gauche")
                    }
                    GridRow {
                        GestureTile(symbol: "rectangle.topthird.inset.filled", title: "Barre du haut", detail: "Souris tout en haut de la page")
                        GestureTile(symbol: "arrow.uturn.backward", title: "Refermer", detail: "Même raccourci qu’à l’ouverture")
                    }
                    GridRow {
                        GestureTile(keys: ["⌃", "1…9"], title: "Changer d’espace", detail: "Ou ⌥⌘← → pour passer au suivant")
                        GestureTile(keys: ["⌘", "N"], title: "Nouvelle fenêtre", detail: "⇧⌘N pour une fenêtre privée")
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
