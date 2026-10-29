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

// The app mark, on the same 140-unit grid as scripts/make-icon.swift.
struct OpenFrameShape: Shape {
    func path(in rect: CGRect) -> Path {
        let unit = min(rect.width, rect.height) / 140
        let origin = CGPoint(x: rect.midX - 70 * unit, y: rect.midY - 70 * unit)
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: origin.x + x * unit, y: origin.y + y * unit) }
        var path = Path()
        path.move(to: p(36, 80))
        path.addLine(to: p(36, 54))
        path.addArc(center: p(56, 54), radius: 20 * unit, startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        path.addLine(to: p(82, 34))
        path.move(to: p(104, 60))
        path.addLine(to: p(104, 86))
        path.addArc(center: p(84, 86), radius: 20 * unit, startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        path.addLine(to: p(58, 106))
        return path
    }
}

struct LogoAnimation: View {
    let size: CGFloat
    @State private var drawn = false
    @State private var dot = false

    var body: some View {
        let unit = size / 140
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 0.11, green: 0.13, blue: 0.26), Color(red: 0.03, green: 0.04, blue: 0.09)],
                                     startPoint: .top, endPoint: .bottom))
                .overlay {
                    RadialGradient(colors: [Color(red: 0.23, green: 0.29, blue: 0.69).opacity(0.55), .clear],
                                   center: UnitPoint(x: 0.3, y: 0.25), startRadius: 0, endRadius: size * 0.7)
                        .clipShape(.rect(cornerRadius: size * 0.225, style: .continuous))
                }
                .overlay {
                    RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
                        .strokeBorder(LinearGradient(colors: [.white.opacity(0.3), .white.opacity(0.02)], startPoint: .top, endPoint: .center), lineWidth: 1.5)
                }
                .shadow(color: .black.opacity(0.3), radius: 22, y: 14)
            OpenFrameShape()
                .trim(from: 0, to: drawn ? 1 : 0)
                .stroke(LinearGradient(colors: [Color(red: 0.79, green: 0.84, blue: 1.0), Color(red: 0.29, green: 0.39, blue: 1.0), Color(red: 0.09, green: 0.13, blue: 0.56)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        style: StrokeStyle(lineWidth: 10 * unit, lineCap: .round, lineJoin: .round))
                .shadow(color: .black.opacity(0.5), radius: 8 * unit / 2, y: 3 * unit)
            Circle()
                .fill(RadialGradient(colors: [Color(red: 1.0, green: 0.83, blue: 0.75), Color(red: 0.96, green: 0.52, blue: 0.37), Color(red: 0.66, green: 0.22, blue: 0.10)],
                                     center: UnitPoint(x: 0.32, y: 0.3), startRadius: 0, endRadius: 8 * unit))
                .frame(width: 14 * unit, height: 14 * unit)
                .shadow(color: Color(red: 0.96, green: 0.52, blue: 0.37).opacity(0.7), radius: 6 * unit)
                .scaleEffect(dot ? 1 : 0.01)
        }
        .frame(width: size, height: size)
        .onAppear {
            withAnimation(.easeInOut(duration: 1.1).delay(0.25)) { drawn = true }
            withAnimation(.spring(duration: 0.5, bounce: 0.5).delay(1.25)) { dot = true }
        }
    }
}

struct WelcomeView: View {
    @Environment(Store.self) private var store

    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
            VStack(spacing: 28) {
                LogoAnimation(size: 200)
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
