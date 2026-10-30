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

// Plays the opening on the bare desktop, then reveals the main window.
@MainActor
enum OpeningIntro {
    private static var overlay: NSWindow?
    private static weak var mainWindow: NSWindow?

    static func begin(main: NSWindow, store: Store) {
        mainWindow = main
        guard overlay == nil else { return }
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let screen = main.screen ?? NSScreen.main else {
            store.introRevealed = true
            return
        }
        main.alphaValue = 0
        play(on: screen, main: main, store: store)
    }

    // The guided tour asked again: the window fades away and the opening plays once more.
    static func replay(store: Store) {
        guard overlay == nil, let main = mainWindow else { return }
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            store.introRevealed = true
            return
        }
        store.introRevealed = false
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.45
            main.animator().alphaValue = 0
        } completionHandler: {
            MainActor.assumeIsolated {
                if let screen = main.screen ?? NSScreen.main { play(on: screen, main: main, store: store) }
            }
        }
    }

    private static func play(on screen: NSScreen, main: NSWindow, store: Store) {
        let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = .floating
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: IntroScene { reveal(main: main, store: store) })
        window.orderFrontRegardless()
        overlay = window
        Chime.playOpening()
    }

    static func remember(_ window: NSWindow) {
        mainWindow = window
    }

    private static func reveal(main: NSWindow, store: Store) {
        let final = main.frame
        main.setFrame(final.insetBy(dx: final.width * 0.035, dy: final.height * 0.035), display: false)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.9
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1)
            main.animator().alphaValue = 1
            main.animator().setFrame(final, display: true)
            overlay?.animator().alphaValue = 0
        } completionHandler: {
            MainActor.assumeIsolated {
                overlay?.orderOut(nil)
                overlay = nil
            }
        }
        Task {
            try? await Task.sleep(for: .milliseconds(250))
            store.introRevealed = true
        }
    }
}

// Hides the main window before it first draws when the opening is due.
struct OpeningTrigger: NSViewRepresentable {
    let store: Store

    final class Probe: NSView {
        var onWindow: ((NSWindow) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { onWindow?(window) }
        }
    }

    func makeNSView(context: Context) -> Probe {
        let probe = Probe()
        probe.onWindow = { window in
            if store.onboardingStep == .welcome && !store.introRevealed {
                OpeningIntro.begin(main: window, store: store)
            } else {
                OpeningIntro.remember(window)
                store.introRevealed = true
            }
        }
        return probe
    }

    func updateNSView(_ nsView: Probe, context: Context) {}
}

private struct Particle {
    let angle: Double
    let speed: Double
    let distance: Double
    let delay: Double
    let size: Double
    let warm: Bool
}

private struct IntroScene: View {
    let onReveal: () -> Void

    @State private var start = Date()
    @State private var glow = 0.0
    @State private var ring: CGFloat = 0
    @State private var planet = false
    @State private var flash: CGFloat = 0
    @State private var moon = false
    @State private var iconShown = false
    @State private var drawingFaded = false
    @State private var sheen: CGFloat = -1
    @State private var leaving = false

    private let particles: [Particle] = {
        var generator = SystemRandomNumberGenerator()
        return (0..<70).map { _ in
            Particle(angle: .random(in: 0..<(2 * .pi), using: &generator),
                     speed: .random(in: 1.2...2.4, using: &generator),
                     distance: .random(in: 260...520, using: &generator),
                     delay: .random(in: 0...0.5, using: &generator),
                     size: .random(in: 1.4...3.4, using: &generator),
                     warm: Bool.random(using: &generator))
        }
    }()

    private var icon: NSImage {
        AppIconSwitcher.image(for: .current) ?? NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
    }

    var body: some View {
        ZStack {
            Circle()
                .fill(RadialGradient(colors: [Color(red: 0.72, green: 0.62, blue: 1).opacity(0.55), Color(red: 1, green: 0.75, blue: 0.9).opacity(0.18), .clear],
                                     center: .center, startRadius: 0, endRadius: 380))
                .frame(width: 760, height: 760)
                .blur(radius: 30)
                .opacity(glow)

            TimelineView(.animation) { context in
                Canvas { canvas, size in
                    let elapsed = context.date.timeIntervalSince(start)
                    let center = CGPoint(x: size.width / 2, y: size.height / 2)
                    canvas.addFilter(.blur(radius: 0.6))
                    for p in particles {
                        let local = elapsed - p.delay
                        guard local > 0 else { continue }
                        // Spiral in toward the ring, then fade as the ring takes over.
                        let pull = min(local / 1.7, 1)
                        let eased = 1 - pow(1 - pull, 3)
                        let radius = p.distance + (150 - p.distance) * eased
                        let angle = p.angle + local * p.speed
                        let x = radius * cos(angle), y = radius * 0.244 * sin(angle)
                        let tilt = -0.36
                        let point = CGPoint(x: center.x + x * cos(tilt) - y * sin(tilt), y: center.y + x * sin(tilt) + y * cos(tilt))
                        let alpha = min(local / 0.4, 1) * max(0, 1 - max(0, local - 1.5) / 0.5)
                        let color = p.warm ? Color(red: 1, green: 0.85, blue: 0.95) : Color(red: 0.82, green: 0.76, blue: 1)
                        let rect = CGRect(x: point.x - p.size / 2, y: point.y - p.size / 2, width: p.size, height: p.size)
                        canvas.fill(Path(ellipseIn: rect.insetBy(dx: -p.size, dy: -p.size)), with: .color(color.opacity(alpha * 0.25)))
                        canvas.fill(Path(ellipseIn: rect), with: .color(.white.opacity(alpha)))
                    }
                }
            }

            ZStack {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 176, height: 176)
                    .overlay {
                        LinearGradient(colors: [.clear, .white.opacity(0.7), .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: 70)
                            .rotationEffect(.degrees(18))
                            .offset(x: sheen * 200)
                            .blendMode(.plusLighter)
                            .mask(Image(nsImage: icon).resizable())
                    }
                    .shadow(color: .black.opacity(iconShown ? 0.3 : 0), radius: 30, y: 20)
                    .scaleEffect(iconShown ? 1 : 1.1)
                    .blur(radius: iconShown ? 0 : 16)
                    .opacity(iconShown ? 1 : 0)
                Circle()
                    .fill(RadialGradient(colors: [.white, .white.opacity(0.5), .clear], center: .center, startRadius: 0, endRadius: 60))
                    .frame(width: 120, height: 120)
                    .scaleEffect(0.3 + flash * 3.4)
                    .opacity(flash > 0 && flash < 1 ? Double(1 - flash) : 0)
                    .blendMode(.plusLighter)
                OrbitDrawing(size: 176, ring: ring, planet: planet, moon: moon)
                    .environment(\.colorScheme, .dark)
                    .scaleEffect(iconShown ? 1 : 2.4)
                    .opacity(drawingFaded ? 0 : 1)
            }
            .scaleEffect(leaving ? 0.9 : 1.4)
            .opacity(leaving ? 0 : 1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task { await play() }
    }

    private func play() async {
        start = .now
        withAnimation(.easeInOut(duration: 1.6)) { glow = 1 }
        try? await Task.sleep(for: .milliseconds(350))
        withAnimation(.timingCurve(0.45, 0, 0.2, 1, duration: 1.5)) { ring = 1 }
        try? await Task.sleep(for: .milliseconds(1150))
        withAnimation(.spring(duration: 1.1, bounce: 0.25)) { planet = true }
        withAnimation(.easeOut(duration: 1.1)) { flash = 1 }
        try? await Task.sleep(for: .milliseconds(450))
        withAnimation(.spring(duration: 0.7, bounce: 0.45)) { moon = true }
        try? await Task.sleep(for: .milliseconds(450))
        withAnimation(.spring(duration: 1.1, bounce: 0.15)) { iconShown = true }
        try? await Task.sleep(for: .milliseconds(350))
        withAnimation(.easeOut(duration: 0.6)) { drawingFaded = true }
        withAnimation(.easeInOut(duration: 1.0)) { sheen = 1 }
        try? await Task.sleep(for: .milliseconds(900))
        withAnimation(.easeIn(duration: 0.7)) { leaving = true; glow = 0 }
        onReveal()
    }
}

struct WelcomePage: View {
    @Environment(Store.self) private var store
    let next: () -> Void

    @State private var titleShown = false
    @State private var shown = false
    @State private var float = false

    private let words = ["Bienvenue", "dans", "Trame"]

    private var icon: NSImage {
        AppIconSwitcher.image(for: .current) ?? NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
    }

    var body: some View {
        ZStack {
            Aurora(intensity: titleShown ? 0.45 : 0)
                .animation(.easeInOut(duration: 1.6), value: titleShown)
            VStack(spacing: 0) {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 176, height: 176)
                    .shadow(color: .black.opacity(0.18), radius: 26, y: 18)
                    .scaleEffect(titleShown ? 1 : 0.94)
                    .opacity(titleShown ? 1 : 0)
                    .animation(.spring(duration: 1.0, bounce: 0.2), value: titleShown)
                    .offset(y: float ? -5 : 5)

                HStack(spacing: 11) {
                    ForEach(words.indices, id: \.self) { i in
                        Text(words[i])
                            .opacity(titleShown ? 1 : 0)
                            .blur(radius: titleShown ? 0 : 10)
                            .offset(y: titleShown ? 0 : 14)
                            .animation(.spring(duration: 1.0, bounce: 0.15).delay(0.15 + Double(i) * 0.1), value: titleShown)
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
        .task(id: store.introRevealed) {
            guard store.introRevealed, !titleShown else { return }
            titleShown = true
            try? await Task.sleep(for: .milliseconds(650))
            withAnimation(.spring(duration: 0.9, bounce: 0.15)) { shown = true }
            try? await Task.sleep(for: .milliseconds(900))
            withAnimation(.easeInOut(duration: 3.4).repeatForever(autoreverses: true)) { float = true }
        }
    }
}
