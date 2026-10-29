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
            .font(.system(size: key.count > 1 ? 12 : 16, weight: .medium, design: .rounded))
            .frame(minWidth: 34, minHeight: 34)
            .padding(.horizontal, key.count > 1 ? 8 : 0)
            .background {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color(nsColor: .controlBackgroundColor))
                    .shadow(color: .black.opacity(0.22), radius: 0, y: 2)
            }
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))
    }
}

struct OnboardingCard: View {
    @Environment(Store.self) private var store
    let step: OnboardingStep

    var body: some View {
        let tasks = OnboardingStep.tasks(aiAvailable: LocalAI.isAvailable)
        let position = tasks.firstIndex(of: step) ?? 0

        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 5) {
                ForEach(tasks.indices, id: \.self) { i in
                    Capsule()
                        .fill(i < position || (i == position && store.onboardingCompleted) ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary))
                        .frame(width: i == position ? 18 : 6, height: 6)
                }
                Spacer()
                Button("Passer la visite") { store.finishOnboarding() }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }

            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(step.title)
                        .font(.system(size: 19, weight: .semibold))
                    Text(step.detail)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                ZStack {
                    if store.onboardingCompleted {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 34))
                            .foregroundStyle(.green)
                            .transition(.scale(scale: 0.3).combined(with: .opacity))
                    } else {
                        VStack(spacing: 6) {
                            HStack(spacing: 5) {
                                ForEach(step.keys, id: \.self) { KeyCap(key: $0) }
                            }
                            if let gesture = step.gesture {
                                Text(gesture)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .transition(.opacity)
                    }
                }
                .frame(minWidth: 90)
            }
        }
        .padding(18)
        .frame(width: 500)
        .glassEffect(.regular, in: .rect(cornerRadius: 22))
        .id(step)
        .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .opacity))
    }
}

struct WeaveAnimation: View {
    @State private var start = Date.now

    var body: some View {
        TimelineView(.animation) { context in
            let t = min(1, context.date.timeIntervalSince(start) / 2.2)
            Canvas { g, size in
                let count = 6
                let strand: CGFloat = 20
                let spacing = min(size.width, size.height) / CGFloat(count + 1)
                let origin = CGPoint(x: (size.width - spacing * CGFloat(count - 1)) / 2, y: (size.height - spacing * CGFloat(count - 1)) / 2)
                let span = spacing * CGFloat(count - 1) + spacing
                let weft = Color(red: 0.58, green: 0.65, blue: 1.0)
                let warp = Color(red: 0.21, green: 0.28, blue: 0.80)

                func grow(_ index: Int) -> CGFloat {
                    let local = max(0, min(1, t * 1.6 - Double(index) * 0.1))
                    return CGFloat(1 - pow(1 - local, 3))
                }
                let x0 = origin.x - spacing / 2
                let y0 = origin.y - spacing / 2

                for i in 0..<count {
                    let y = origin.y + CGFloat(i) * spacing
                    let rect = CGRect(x: x0, y: y - strand / 2, width: span * grow(i), height: strand)
                    g.fill(Path(roundedRect: rect, cornerRadius: strand / 2), with: .color(weft))
                }
                for j in 0..<count {
                    let x = origin.x + CGFloat(j) * spacing
                    let rect = CGRect(x: x - strand / 2, y: y0, width: strand, height: span * grow(j))
                    g.fill(Path(roundedRect: rect, cornerRadius: strand / 2), with: .color(warp))
                }
                for i in 0..<count {
                    let y = origin.y + CGFloat(i) * spacing
                    for j in 0..<count where (i + j) % 2 == 0 {
                        let x = origin.x + CGFloat(j) * spacing
                        guard x0 + span * grow(i) > x + strand, y0 + span * grow(j) > y + strand else { continue }
                        g.fill(Path(CGRect(x: x - strand / 2 - 3, y: y - strand / 2, width: strand + 6, height: strand)), with: .color(weft))
                    }
                }
            }
        }
        .onAppear { start = .now }
    }
}

struct WelcomeView: View {
    @Environment(Store.self) private var store

    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
            VStack(spacing: 28) {
                WeaveAnimation()
                    .frame(width: 260, height: 260)
                VStack(spacing: 10) {
                    Text("Trame")
                        .font(.system(size: 60, weight: .semibold, design: .serif))
                    Text("Un navigateur sans barre ni onglets.\nLa page prend toute la place, le reste vient quand tu l’appelles.")
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                }
                VStack(spacing: 10) {
                    Button { store.beginOnboardingTasks() } label: {
                        Text("Commencer la visite")
                            .font(.system(size: 14, weight: .semibold))
                            .padding(.horizontal, 22)
                            .padding(.vertical, 10)
                    }
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
                    Text("Deux minutes, en faisant chaque geste pour de vrai")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                    Button("Passer") { store.finishOnboarding() }
                        .buttonStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .padding(.top, 6)
                }
            }
        }
    }
}

struct OnboardingDoneView: View {
    @Environment(Store.self) private var store

    private let shortcuts: [([String], String)] = [
        (["⌘", "K"], "La couche : aller, chercher, retrouver, demander"),
        (["⌘", "N"], "Nouveau fil"),
        (["⇧", "⌘", "F"], "Vue des fils (ou pincer)"),
        (["⌘", "Y"], "Frise du temps"),
        (["⌘", "clic"], "Ouvrir un lien dans un nouveau fil"),
        (["⌘", "["], "Page précédente (ou deux doigts vers la droite)"),
        (["échap"], "Fermer ce qui flotte au-dessus de la page"),
    ]

    var body: some View {
        ZStack {
            Color.black.opacity(0.25)
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Tu as fait le tour")
                        .font(.system(size: 26, weight: .semibold))
                    Text("Le dock en bas se cache pendant que tu lis : approche la souris pour le retrouver.")
                        .foregroundStyle(.secondary)
                }
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                    ForEach(shortcuts, id: \.1) { keys, label in
                        GridRow {
                            HStack(spacing: 4) {
                                ForEach(keys, id: \.self) { KeyCap(key: $0) }
                            }
                            .gridColumnAlignment(.trailing)
                            Text(label)
                        }
                    }
                }
                HStack {
                    if store.isDefaultBrowser {
                        Text("Revoir la visite : tape « aide » dans la couche")
                            .font(.system(size: 12))
                            .foregroundStyle(.tertiary)
                    } else {
                        Button("Faire de Trame mon navigateur par défaut") { store.makeDefaultBrowser() }
                            .buttonStyle(.plain)
                            .font(.system(size: 12.5))
                            .foregroundStyle(.tint)
                    }
                    Spacer()
                    Button { store.finishOnboarding() } label: {
                        Text("C’est parti")
                            .font(.system(size: 14, weight: .semibold))
                            .padding(.horizontal, 18)
                            .padding(.vertical, 8)
                    }
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(28)
            .frame(width: 560)
            .glassEffect(.regular, in: .rect(cornerRadius: 26))
        }
    }
}
