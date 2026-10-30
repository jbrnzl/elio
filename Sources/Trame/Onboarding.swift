import AppKit
import SwiftUI

enum OnboardingEvent {
    case filCreated, coucheOpened, coucheClosed, filsOpened, filsClosed, friseOpened, friseClosed, answerShown
}

enum OnboardingStep: Int, CaseIterable {
    case welcome, newFil, couche, closeCouche, fils, backFromFils, frise, closeFrise, ask, done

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
        case .newFil: "Commence un fil"
        case .couche: "Appelle la couche"
        case .closeCouche: "Referme-la"
        case .fils: "Prends du recul"
        case .backFromFils: "Reviens dans ton fil"
        case .frise: "Remonte le temps"
        case .closeFrise: "Reviens au présent"
        case .ask: "Demande à Trame"
        }
    }

    var detail: String {
        switch self {
        case .welcome, .done: ""
        case .newFil: "Un fil remplace les onglets : un sujet, toutes ses pages. Tape un sujet, puis Entrée."
        case .couche: "Une seule barre pour tout : aller sur un site, chercher, retrouver une page déjà vue."
        case .closeCouche: "Échap ferme tout ce qui flotte au-dessus de la page."
        case .fils: "Tous tes fils d’un coup d’œil. Avec le trackpad : pince avec deux doigts."
        case .backFromFils: "Clique la carte de ton fil, écarte deux doigts, ou appuie sur Échap."
        case .frise: "Chaque page vue, empilée dans l’ordre. Fais défiler pour reculer dans la journée."
        case .closeFrise: "Clique la page de devant pour la rouvrir, ou appuie sur Échap."
        case .ask: "Ouvre la couche et choisis « Résumer cette page ». Le modèle tourne sur ton Mac, sans connexion."
        }
    }

    var keys: [String] {
        switch self {
        case .welcome, .done: []
        case .newFil: ["⌘", "N"]
        case .couche, .ask: ["⌘", "K"]
        case .closeCouche, .backFromFils, .closeFrise: ["échap"]
        case .fils: ["⇧", "⌘", "F"]
        case .frise: ["⌘", "Y"]
        }
    }

    var gesture: String? {
        switch self {
        case .fils: "ou pince"
        case .backFromFils: "ou écarte"
        case .frise: "ou bouton horloge"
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
                Button("Passer") { store.finishOnboarding() }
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
            title: "Tu es prêt",
            subtitle: "Trois gestes suffisent. Le reste, tu le découvriras en route. Tape « aide » dans la couche pour tout revoir.",
            page: nil,
            primary: ("Ouvrir Trame", { store.finishOnboarding() })
        ) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    GestureTile(keys: ["⌘", "K"], title: "La couche", detail: "aller, chercher, demander")
                    GestureTile(keys: ["⌘", "S"], title: "La barre", detail: "espaces et épingles")
                    GestureTile(keys: ["échap"], title: "Revenir", detail: "ferme ce qui flotte")
                }
                if !store.isDefaultBrowser {
                    HStack(spacing: 12) {
                        if let icon = AppIconSwitcher.image(for: .current) {
                            Image(nsImage: icon).resizable().frame(width: 32, height: 32)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Faire de Trame ton navigateur par défaut")
                                .font(.system(size: 13, weight: .semibold))
                            Text("Les liens des autres apps s’ouvriront dans un nouveau fil.")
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
    let keys: [String]
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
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
