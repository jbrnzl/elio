import AppKit
import SwiftUI

// A slow holographic aurora in the Orbite colors, faded out toward the window edges.
struct Aurora: View {
    let intensity: Double
    @Environment(\.colorScheme) private var scheme

    private var colors: [Color] {
        let base = Color(nsColor: .windowBackgroundColor)
        if scheme == .dark {
            return [base, Color(red: 0.16, green: 0.12, blue: 0.30), base,
                    Color(red: 0.25, green: 0.12, blue: 0.24), Color(red: 0.30, green: 0.22, blue: 0.55), Color(red: 0.12, green: 0.18, blue: 0.38),
                    base, Color(red: 0.20, green: 0.14, blue: 0.36), base]
        }
        return [base, Color(red: 0.91, green: 0.88, blue: 1.0), base,
                Color(red: 1.0, green: 0.89, blue: 0.95), Color(red: 0.80, green: 0.73, blue: 1.0), Color(red: 0.86, green: 0.91, blue: 1.0),
                base, Color(red: 0.93, green: 0.89, blue: 1.0), base]
    }

    var body: some View {
        TimelineView(.animation) { context in
            let t = Float(context.date.timeIntervalSinceReferenceDate)
            MeshGradient(width: 3, height: 3, points: [
                [0, 0], [0.5 + 0.06 * sin(t * 0.31), 0], [1, 0],
                [0, 0.5 + 0.05 * cos(t * 0.27)], [0.5 + 0.10 * sin(t * 0.23), 0.48 + 0.08 * cos(t * 0.19)], [1, 0.5 + 0.05 * sin(t * 0.29)],
                [0, 1], [0.5 + 0.06 * cos(t * 0.21), 1], [1, 1],
            ], colors: colors)
        }
        .mask(RadialGradient(colors: [.white, .white.opacity(0.6), .clear], center: .init(x: 0.5, y: 0.42), startRadius: 40, endRadius: 620))
        .opacity(intensity)
        .ignoresSafeArea()
    }
}

struct WelcomePage: View {
    @Environment(Store.self) private var store
    let next: () -> Void

    @State private var aurora = 0.0
    @State private var ring: CGFloat = 0
    @State private var planet = false
    @State private var flash: CGFloat = 0
    @State private var moon = false
    @State private var iconShown = false
    @State private var drawingFaded = false
    @State private var sheen: CGFloat = -1
    @State private var titleShown = false
    @State private var shown = false
    @State private var float = false

    private let words = ["Bienvenue", "dans", "Trame"]

    private var icon: NSImage {
        AppIconSwitcher.image(for: .current) ?? NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
    }

    var body: some View {
        ZStack {
            Aurora(intensity: aurora)
            VStack(spacing: 0) {
                ZStack {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 176, height: 176)
                        .overlay {
                            LinearGradient(colors: [.clear, .white.opacity(0.65), .clear], startPoint: .leading, endPoint: .trailing)
                                .frame(width: 70)
                                .rotationEffect(.degrees(18))
                                .offset(x: sheen * 200)
                                .blendMode(.plusLighter)
                                .mask(Image(nsImage: icon).resizable())
                        }
                        .shadow(color: .black.opacity(iconShown ? 0.18 : 0), radius: 26, y: 18)
                        .scaleEffect(iconShown ? 1 : 1.08)
                        .blur(radius: iconShown ? 0 : 14)
                        .opacity(iconShown ? 1 : 0)
                    Circle()
                        .fill(RadialGradient(colors: [.white, .white.opacity(0.6), .clear], center: .center, startRadius: 0, endRadius: 60))
                        .frame(width: 120, height: 120)
                        .scaleEffect(0.3 + flash * 3)
                        .opacity(flash > 0 && flash < 1 ? Double(1 - flash) : 0)
                        .blendMode(.plusLighter)
                    OrbitDrawing(size: 176, ring: ring, planet: planet, moon: moon)
                        .scaleEffect(iconShown ? 1 : 2.4)
                        .opacity(drawingFaded ? 0 : 1)
                }
                .offset(y: float ? -5 : 5)

                HStack(spacing: 11) {
                    ForEach(words.indices, id: \.self) { i in
                        Text(words[i])
                            .opacity(titleShown ? 1 : 0)
                            .blur(radius: titleShown ? 0 : 10)
                            .offset(y: titleShown ? 0 : 14)
                            .animation(.spring(duration: 0.9, bounce: 0.15).delay(Double(i) * 0.09), value: titleShown)
                    }
                }
                .font(.system(size: 46, weight: .bold))
                .tracking(-1.3)
                .padding(.top, 30)

                Group {
                    Text("La page prend toute la place.\nLe reste vient quand tu l’appelles.")
                        .font(.system(size: 15))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(3)
                        .padding(.top, 14)
                    Button(action: next) {
                        HStack(spacing: 8) {
                            Text("Commencer")
                            Text("↩").font(.system(size: 11, weight: .medium)).opacity(0.55)
                        }
                    }
                    .buttonStyle(PrimaryPill())
                    .keyboardShortcut(.defaultAction)
                    .padding(.top, 32)
                    Button("Passer la visite") { store.finishOnboarding() }
                        .buttonStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                        .padding(.top, 14)
                }
                .opacity(shown ? 1 : 0)
                .blur(radius: shown ? 0 : 6)
                .offset(y: shown ? 0 : 10)
            }
        }
        .task { await play() }
    }

    // Aurora blooms, the orbit draws itself, light bursts with the planet, the icon materializes and the words follow.
    private func play() async {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            ring = 1; planet = true; moon = true; iconShown = true; drawingFaded = true; aurora = 0.5
            withAnimation(.easeOut(duration: 0.4)) { titleShown = true; shown = true }
            return
        }
        try? await Task.sleep(for: .milliseconds(200))
        Chime.playOpening()
        withAnimation(.easeOut(duration: 1.8)) { aurora = 1 }
        try? await Task.sleep(for: .milliseconds(250))
        withAnimation(.timingCurve(0.45, 0, 0.2, 1, duration: 1.35)) { ring = 1 }
        try? await Task.sleep(for: .milliseconds(650))
        withAnimation(.spring(duration: 0.9, bounce: 0.3)) { planet = true }
        withAnimation(.easeOut(duration: 0.9)) { flash = 1 }
        try? await Task.sleep(for: .milliseconds(500))
        withAnimation(.spring(duration: 0.6, bounce: 0.5)) { moon = true }
        try? await Task.sleep(for: .milliseconds(400))
        withAnimation(.spring(duration: 1.0, bounce: 0.18)) { iconShown = true }
        try? await Task.sleep(for: .milliseconds(300))
        withAnimation(.easeOut(duration: 0.5)) { drawingFaded = true }
        try? await Task.sleep(for: .milliseconds(150))
        withAnimation(.easeInOut(duration: 0.9)) { sheen = 1 }
        titleShown = true
        withAnimation(.easeInOut(duration: 1.6)) { aurora = 0.45 }
        try? await Task.sleep(for: .milliseconds(450))
        withAnimation(.spring(duration: 0.9, bounce: 0.15)) { shown = true }
        try? await Task.sleep(for: .milliseconds(900))
        withAnimation(.easeInOut(duration: 3.4).repeatForever(autoreverses: true)) { float = true }
    }
}
