import AppKit
import SwiftUI

// A borderless window takes no keys unless it says so; the opening listens for ↩, space and Esc.
private final class KeyableWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

// The opening over the whole screen: the desktop dims, the Orbite light is born and grows, the words
// arrive, then the light stretches into the exact shape of the main window, which appears there.
// The dim stays behind the window until the welcome pages are left.
@MainActor
enum OpeningIntro {
    private static var overlay: NSWindow?
    private static var model: IntroModel?
    private static var keys: Any?
    private static var closing: NSObjectProtocol?
    private static weak var mainWindow: NSWindow?

    static func remember(_ window: NSWindow) {
        mainWindow = window
    }

    static func begin(main: NSWindow, store: Store) {
        mainWindow = main
        guard overlay == nil else { return }
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let screen = main.screen ?? NSScreen.main else {
            main.alphaValue = 1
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
            context.duration = 0.4
            main.animator().alphaValue = 0
        } completionHandler: {
            MainActor.assumeIsolated {
                if let screen = main.screen ?? NSScreen.main { play(on: screen, main: main, store: store) }
            }
        }
    }

    // The welcome pages are behind us: the dim goes, the window returns to its normal level.
    static func dismiss() {
        guard let window = overlay else { return }
        overlay = nil
        model = nil
        stopListening()
        if let closing { NotificationCenter.default.removeObserver(closing) }
        closing = nil
        mainWindow?.level = .normal
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.45
            window.animator().alphaValue = 0
        } completionHandler: {
            // Closed rather than hidden, so quitting with the last window still works.
            MainActor.assumeIsolated { window.close() }
        }
    }

    private static func play(on screen: NSScreen, main: NSWindow, store: Store) {
        let frame = main.frame, bounds = screen.frame
        let target = CGRect(x: frame.minX - bounds.minX, y: bounds.maxY - frame.maxY, width: frame.width, height: frame.height)
        let model = IntroModel(target: target)
        let window = KeyableWindow(contentRect: bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: IntroScene(model: model))
        window.setFrame(bounds, display: false)

        model.onRevealed = { [weak window] in
            guard let window else { return }
            // The real window takes the light's place, in front of the dim.
            main.level = NSWindow.Level(rawValue: window.level.rawValue + 1)
            main.alphaValue = 0
            main.makeKeyAndOrderFront(nil)
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.45
                main.animator().alphaValue = 1
            }
            window.ignoresMouseEvents = true
            stopListening()
            store.introRevealed = true
        }

        overlay = window
        self.model = model
        // Closing the main window mid-opening takes the dim with it.
        closing = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: main, queue: .main) { _ in
            MainActor.assumeIsolated { dismiss() }
        }
        NSApp.activate()
        window.orderFrontRegardless()
        window.makeKey()
        listenForSkip(model)
        Chime.playOpening()
        Task { await model.run() }
        // Whatever happens, the window shows up.
        Task {
            try? await Task.sleep(for: .seconds(9))
            model.reveal()
        }
    }

    private static func listenForSkip(_ model: IntroModel) {
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // ↩, space and Esc mean "go on"; anything else is left alone.
            guard [36, 49, 53, 76].contains(event.keyCode) else { return event }
            model.reveal()
            return nil
        }
    }

    private static func stopListening() {
        if let keys { NSEvent.removeMonitor(keys) }
        keys = nil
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
            if AppMover.isPrompting { window.alphaValue = 0 }
            AppMover.whenSettled {
                if store.onboardingStep == .welcome && !store.introRevealed {
                    OpeningIntro.begin(main: window, store: store)
                } else {
                    window.alphaValue = 1
                    OpeningIntro.remember(window)
                    store.introRevealed = true
                }
            }
        }
        return probe
    }

    func updateNSView(_ nsView: Probe, context: Context) {}
}

@MainActor
@Observable
final class IntroModel {
    let target: CGRect
    var dimmed = false
    var born = false
    var titleIn = false
    var subtitleIn = false
    var revealing = false
    var sheetOn = false
    var morphed = false
    var sheetGone = false
    @ObservationIgnored var onRevealed: () -> Void = {}

    init(target: CGRect) {
        self.target = target
    }

    func run() async {
        await step(30) { withAnimation(.timingCurve(0.22, 1, 0.36, 1, duration: 0.9)) { self.dimmed = true } }
        await step(420) { withAnimation(.timingCurve(0.16, 1, 0.3, 1, duration: 1.6)) { self.born = true } }
        await step(850) { self.titleIn = true }
        await step(900) { self.subtitleIn = true }
        // The title stays a moment, then the light takes its time to become the window.
        await step(2600) { self.reveal() }
    }

    private func step(_ milliseconds: Int, _ action: () -> Void) async {
        try? await Task.sleep(for: .milliseconds(milliseconds))
        guard !revealing else { return }
        action()
    }

    func reveal() {
        guard !revealing else { return }
        revealing = true
        withAnimation(.easeOut(duration: 0.5)) { dimmed = true }
        sheetOn = true
        withAnimation(.timingCurve(0.65, 0, 0.35, 1, duration: 1.15)) { morphed = true }
        Task {
            try? await Task.sleep(for: .milliseconds(1150))
            onRevealed()
            try? await Task.sleep(for: .milliseconds(450))
            withAnimation(.easeOut(duration: 0.5)) { sheetGone = true }
        }
    }
}

private struct IntroScene: View {
    let model: IntroModel

    private let title = ["Bienvenue", "dans", "Elio"]
    private let violet = Color(red: 0.55, green: 0.42, blue: 0.98)

    var body: some View {
        GeometryReader { geo in
            let center = CGPoint(x: geo.size.width / 2, y: geo.size.height * 0.42)
            ZStack(alignment: .topLeading) {
                // The desktop steps back.
                RadialGradient(colors: [Color(white: 0.04).opacity(0.52), Color(white: 0.02).opacity(0.74)],
                               center: UnitPoint(x: 0.5, y: 0.45), startRadius: 0, endRadius: max(geo.size.width, geo.size.height) * 0.7)
                    .opacity(model.dimmed ? 1 : 0)
                    .contentShape(.rect)
                    .onTapGesture { model.reveal() }

                OrbiteLight()
                    .environment(\.colorScheme, .dark)
                    .frame(width: 220, height: 220)
                    .scaleEffect(model.revealing ? 0.6 : model.born ? 1 : 0.01)
                    .opacity(model.revealing ? 0 : model.born ? 1 : 0)
                    .animation(.easeOut(duration: 0.8), value: model.revealing)
                    .position(center)
                    .allowsHitTesting(false)

                VStack(spacing: 10) {
                    words(title, shown: model.titleIn)
                        .font(.system(size: 34, weight: .semibold))
                        .tracking(-0.8)
                        .foregroundStyle(.white)
                    words(["Le", "navigateur", "qui", "laisse", "toute", "la", "place", "à", "la", "page."], shown: model.subtitleIn)
                        .font(.system(size: 17))
                        .foregroundStyle(.white.opacity(0.62))
                }
                .frame(width: geo.size.width)
                .position(x: center.x, y: center.y + 168)
                .opacity(model.revealing ? 0 : 1)
                .offset(y: model.revealing ? 6 : 0)
                .animation(.easeOut(duration: 0.45), value: model.revealing)
                .allowsHitTesting(false)

                sheet(center: center)
                    .allowsHitTesting(false)
            }
        }
        .ignoresSafeArea()
    }

    private func words(_ list: [String], shown: Bool) -> some View {
        HStack(spacing: 0) {
            ForEach(list.indices, id: \.self) { i in
                Text(list[i])
                    .padding(.horizontal, 4)
                    .opacity(shown ? 1 : 0)
                    .blur(radius: shown ? 0 : 10)
                    .offset(y: shown ? 0 : 8)
                    .animation(.timingCurve(0.22, 1, 0.36, 1, duration: 0.7).delay(Double(i) * 0.085), value: shown)
            }
        }
    }

    // The light becomes the window.
    private func sheet(center: CGPoint) -> some View {
        let from = CGRect(x: center.x - 50, y: center.y - 50, width: 100, height: 100)
        let rect = model.morphed ? model.target : from
        return RoundedRectangle(cornerRadius: model.morphed ? 14 : 50, style: .continuous)
            .fill(model.morphed ? Color(nsColor: .windowBackgroundColor) : Color(red: 0.95, green: 0.93, blue: 1))
            .shadow(color: model.morphed ? .black.opacity(0.45) : violet.opacity(0.6), radius: model.morphed ? 45 : 60, y: model.morphed ? 15 : 0)
            .frame(width: rect.width, height: rect.height)
            .position(x: rect.midX, y: rect.midY)
            .opacity(model.sheetGone ? 0 : model.sheetOn ? 1 : 0)
    }
}

// The Orbite light: a breathing glass planet, a tilted ring of colour turning slowly, a moon on its way round.
struct OrbiteLight: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.controlActiveState) private var activity
    private let violet = Color(red: 0.55, green: 0.42, blue: 0.98)
    private let lavender = Color(red: 0.86, green: 0.81, blue: 1)
    private let deep = Color(red: 0.38, green: 0.25, blue: 0.86)

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: activity == .inactive)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let breath = 1 + 0.035 * sin(t * 2 * .pi / 3.2)
            let spin = Angle.degrees(t * 360 / 7)
            let moonAngle = t * 2 * .pi / 5.5
            // 1 in front of the planet, 0 behind it; the moon dims and shrinks smoothly on the far side.
            let depth = (sin(moonAngle) + 1) / 2
            ZStack {
                Circle()
                    .fill(RadialGradient(colors: [violet.opacity(0.45), lavender.opacity(0.12), .clear], center: .center, startRadius: 0, endRadius: 240))
                    .frame(width: 480, height: 480)
                    .scaleEffect(breath)
                Ellipse()
                    .stroke(AngularGradient(colors: [lavender, Color(red: 1, green: 0.62, blue: 0.82), Color(red: 0.56, green: 0.72, blue: 1),
                                                     Color(red: 0.48, green: 0.88, blue: 0.77), lavender], center: .center, angle: spin),
                            lineWidth: scheme == .dark ? 10 : 7)
                    .frame(width: 236, height: 64)
                    .blur(radius: scheme == .dark ? 7 : 3)
                    .opacity(scheme == .dark ? 0.85 : 1)
                    .rotationEffect(.degrees(-20))
                if depth < 0.5 { moon(moonAngle, depth: depth) }
                Circle()
                    .fill(RadialGradient(colors: scheme == .dark ? [.white, Color(red: 0.93, green: 0.90, blue: 1), lavender, violet] : [.white, lavender, violet, deep],
                                         center: UnitPoint(x: 0.44, y: 0.38), startRadius: 0, endRadius: 70))
                    .frame(width: 112, height: 112)
                    .shadow(color: violet.opacity(0.7), radius: 30)
                    .scaleEffect(breath)
                // The near half of the ring catches the light, fading to nothing at both ends.
                Ellipse()
                    .trim(from: 0, to: 0.5)
                    .stroke(LinearGradient(stops: [.init(color: highlight.opacity(0), location: 0),
                                                    .init(color: highlight.opacity(0.85), location: 0.5),
                                                    .init(color: highlight.opacity(0), location: 1)],
                                           startPoint: .leading, endPoint: .trailing),
                            style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                    .frame(width: 236, height: 64)
                    .rotationEffect(.degrees(-20))
                if depth >= 0.5 { moon(moonAngle, depth: depth) }
            }
        }
    }

    private var highlight: Color { scheme == .dark ? .white : deep }

    private func moon(_ angle: Double, depth: Double) -> some View {
        Circle()
            .fill(highlight)
            .frame(width: 11, height: 11)
            .shadow(color: lavender, radius: 8)
            .scaleEffect(0.75 + 0.25 * depth)
            .opacity(0.45 + 0.55 * depth)
            .offset(x: 118 * cos(angle), y: 32 * sin(angle))
            .rotationEffect(.degrees(-20))
    }
}
