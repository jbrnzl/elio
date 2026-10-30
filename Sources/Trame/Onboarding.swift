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
        case .dock: "Descends la souris tout en bas"
        case .sidebar: "Pousse la souris contre le bord gauche"
        case .couche: "Ouvre ⌘K"
        case .closeCouche: "Ferme-la avec Échap"
        case .fils: "Affiche tous tes fils"
        case .backFromFils: "Reviens à ta page"
        case .frise: "Ouvre la frise"
        case .closeFrise: "Rouvre une page"
        case .ask: "Fais résumer la page"
        }
    }

    var detail: String {
        switch self {
        case .welcome, .done: ""
        case .newFil: "Tape un sujet ou une adresse, puis Entrée. Les pages que tu visiteras sur ce sujet resteront dans ce fil."
        case .dock: "La barre du bas apparaît : retour, nom de la page, vue des fils et frise. Elle se cache dès que tu remontes."
        case .sidebar: "La barre latérale glisse : tes espaces, tes épingles et tes fils. ⌘S la garde ouverte."
        case .couche: "C’est là que tu tapes une adresse, une recherche ou le nom d’une page déjà vue."
        case .closeCouche: "Échap ferme tout ce qui s’affiche par-dessus la page : ⌘K, la recherche dans la page, les réponses."
        case .fils: "Tes sujets en cours, côte à côte, avec un aperçu de chacun."
        case .backFromFils: "Clique un fil pour l’ouvrir, ou appuie sur Échap pour revenir là où tu étais."
        case .frise: "Toutes les pages vues aujourd’hui, empilées. Fais défiler pour remonter dans la journée."
        case .closeFrise: "Clique la page du dessus pour y retourner, ou appuie sur Échap pour quitter la frise."
        case .ask: "Dans ⌘K, choisis « Résumer cette page ». Le résumé est fait sur ton Mac, rien n’est envoyé en ligne."
        }
    }

    var keys: [String] {
        switch self {
        case .welcome, .done, .dock: []
        case .newFil: ["⌘", "N"]
        case .sidebar: ["⌘", "S"]
        case .couche, .ask: ["⌘", "K"]
        case .closeCouche, .backFromFils, .closeFrise: ["échap"]
        case .fils: ["⇧", "⌘", "F"]
        case .frise: ["⌘", "Y"]
        }
    }

    // Steps done with the pointer show where it goes instead of keys.
    var pointerSymbol: String? {
        switch self {
        case .dock: "rectangle.bottomthird.inset.filled"
        case .sidebar: "sidebar.left"
        default: nil
        }
    }

    var gesture: String? {
        switch self {
        case .dock: "souris en bas"
        case .sidebar: "ou bord gauche"
        case .fils: "ou pince à deux doigts"
        case .backFromFils: "ou écarte deux doigts"
        case .frise: "ou bouton horloge en bas"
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
        let tasks = OnboardingStep.tasks(aiAvailable: LocalAI.isAvailable)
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
                    Text(step.title)
                        .font(.system(size: 14, weight: .semibold))
                    Text(step.detail)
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
                        ForEach(step.keys, id: \.self) { KeyCap(key: $0) }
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
            subtitle: "Voici l’essentiel à garder en tête. Pour refaire cette visite, tape « aide » dans ⌘K.",
            page: nil,
            primary: ("Commencer à naviguer", { store.finishOnboarding() })
        ) {
            VStack(alignment: .leading, spacing: 14) {
                Grid(horizontalSpacing: 10, verticalSpacing: 10) {
                    GridRow {
                        GestureTile(keys: ["⌘", "K"], title: "Aller quelque part", detail: "Adresse, recherche ou page déjà vue")
                        GestureTile(symbol: "sidebar.left", keys: ["⌘", "S"], title: "Barre latérale", detail: "Souris contre le bord gauche")
                    }
                    GridRow {
                        GestureTile(symbol: "rectangle.bottomthird.inset.filled", title: "Barre du bas", detail: "Souris tout en bas de la fenêtre")
                        GestureTile(keys: ["échap"], title: "Fermer", detail: "Ce qui s’affiche par-dessus la page")
                    }
                }
                if !store.isDefaultBrowser {
                    HStack(spacing: 12) {
                        if let icon = AppIconSwitcher.image(for: .current) {
                            Image(nsImage: icon).resizable().frame(width: 32, height: 32)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Faire de Trame ton navigateur par défaut")
                                .font(.system(size: 13, weight: .semibold))
                            Text("Les liens ouverts depuis Mail, Slack ou tes autres apps arriveront dans Trame.")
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
