import AppKit
import SwiftUI
import WebKit

struct WebContainer: NSViewRepresentable {
    let webView: WKWebView
    var cornerRadius: CGFloat = 0
    var leadingCornersOnly = false
    var topInset: CGFloat = 0

    func makeNSView(context: Context) -> PageHost { PageHost(webView) }

    func updateNSView(_ host: PageHost, context: Context) {
        host.cornerRadius = cornerRadius
        host.leadingCornersOnly = leadingCornersOnly
        host.topInset = topInset
        host.adopt()
    }

    static func dismantleNSView(_ host: PageHost, coordinator: ()) {
        host.release()
    }
}

// While WebKit holds the page in its fullscreen window, a host made meanwhile must not take it back: it waits for the exit.
// SwiftUI may still update an older host on its way out: the newest live host holds the page, one in a window first,
// so the page goes back to an older host when a newer one leaves.
final class PageHost: NSView {
    let webView: WKWebView
    var cornerRadius: CGFloat = 0
    var leadingCornersOnly = false
    var topInset: CGFloat = 0
    private var fullscreen: NSKeyValueObservation?
    private let order: Int
    private static var made = 0
    private static let hosts = NSMapTable<WKWebView, NSHashTable<PageHost>>.weakToStrongObjects()

    init(_ webView: WKWebView) {
        self.webView = webView
        Self.made += 1
        order = Self.made
        super.init(frame: .zero)
        if Self.hosts.object(forKey: webView) == nil { Self.hosts.setObject(.weakObjects(), forKey: webView) }
        Self.hosts.object(forKey: webView)?.add(self)
        fullscreen = webView.observe(\.fullscreenState) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.adopt() }
        }
        adopt()
    }

    required init?(coder: NSCoder) { fatalError() }

    private var siblings: [PageHost] { Self.hosts.object(forKey: webView)?.allObjects ?? [] }

    var holdsPage: Bool {
        let live = siblings.filter { $0.fullscreen != nil }
        let shown = live.filter { $0.window != nil }
        return (shown.isEmpty ? live : shown).max { $0.order < $1.order } === self
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        siblings.forEach { $0.adopt() }
    }

    func adopt() {
        guard fullscreen != nil, holdsPage else { return }
        // In WebKit's fullscreen window there is no bar or card: the inset would leave a band over the video.
        let inCard = webView.fullscreenState == .notInFullscreen
        let radius = inCard ? cornerRadius : 0, inset = inCard ? topInset : 0
        webView.wantsLayer = true
        webView.layer?.cornerRadius = radius
        webView.layer?.cornerCurve = .continuous
        webView.layer?.masksToBounds = radius > 0
        webView.layer?.maskedCorners = leadingCornersOnly ? [.layerMinXMinYCorner, .layerMinXMaxYCorner]
            : [.layerMinXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMinYCorner, .layerMaxXMaxYCorner]
        if webView.obscuredContentInsets.top != inset {
            webView.obscuredContentInsets = NSEdgeInsets(top: inset, left: 0, bottom: 0, right: 0)
        }
        guard webView.fullscreenState == .notInFullscreen, webView.superview !== self else { return }
        webView.removeFromSuperview()
        webView.frame = bounds
        webView.autoresizingMask = [.width, .height]
        addSubview(webView)
    }

    func release() {
        fullscreen = nil
        siblings.forEach { $0.adopt() }
    }
}

struct SidebarMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        view.appearance = NSAppearance(named: .darkAqua)
        // Smoked glass: the desktop shows through, always dark enough for white text.
        let smoke = NSView(frame: view.bounds)
        smoke.wantsLayer = true
        smoke.layer?.backgroundColor = NSColor(white: 0, alpha: 0.58).cgColor
        smoke.autoresizingMask = [.width, .height]
        view.addSubview(smoke)
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

// Watches the window without ever taking a click from what is drawn around it.
class ClickThroughView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

// The close, minimize and zoom buttons fade out with the sidebar, so they never sit on top of a page.
struct WindowControls: NSViewRepresentable {
    let visible: Bool

    func makeNSView(context: Context) -> NSView { ClickThroughView() }

    func updateNSView(_ nsView: NSView, context: Context) {
        let visible = visible
        DispatchQueue.main.async {
            guard let window = nsView.window else { return }
            for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                guard let button = window.standardWindowButton(kind), visible == button.isHidden || button.alphaValue != (visible ? 1 : 0) else { continue }
                if visible { button.isHidden = false }
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.2
                    button.animator().alphaValue = visible ? 1 : 0
                } completionHandler: {
                    MainActor.assumeIsolated { if !visible { button.isHidden = true } }
                }
            }
        }
    }
}

// Where macOS puts the close, minimize and zoom buttons, so Elio's own buttons can line up with them.
struct WindowButtonsFrame: NSViewRepresentable {
    let onChange: (_ centerFromTop: CGFloat, _ trailing: CGFloat) -> Void

    final class Watcher: ClickThroughView {
        var onChange: ((CGFloat, CGFloat) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // An empty toolbar makes the title bar taller, so macOS sets its buttons lower.
            if let window, window.toolbar == nil {
                window.toolbar = NSToolbar()
                window.toolbarStyle = .unified
                window.titlebarSeparatorStyle = .none
            }
            DispatchQueue.main.async { self.report() }
        }

        func report() {
            guard let window, let content = window.contentView,
                  let close = window.standardWindowButton(.closeButton), let zoom = window.standardWindowButton(.zoomButton),
                  let closeFrame = close.superview?.convert(close.frame, to: content),
                  let zoomFrame = zoom.superview?.convert(zoom.frame, to: content) else { return }
            onChange?(content.isFlipped ? closeFrame.midY : content.bounds.height - closeFrame.midY, zoomFrame.maxX)
        }
    }

    func makeNSView(context: Context) -> Watcher { Watcher() }

    func updateNSView(_ nsView: Watcher, context: Context) {
        nsView.onChange = onChange
        DispatchQueue.main.async { nsView.report() }
    }
}

struct WindowDragArea: NSViewRepresentable {
    final class DragView: NSView {
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                // Same choice as a real title bar: System Settings › Desktop & Dock › double-click a title bar.
                switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
                case "Minimize": window?.performMiniaturize(nil)
                case "None", "Do Nothing": break
                default: window?.performZoom(nil)
                }
            } else {
                window?.performDrag(with: event)
            }
        }
    }

    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

// The title bar's drag band covers the top of the page: what floats there must not move the window when dragged.
struct StaysPut<Content: View>: NSViewRepresentable {
    @ViewBuilder let content: Content

    final class Host: NSHostingView<Content> {
        override var mouseDownCanMoveWindow: Bool { false }
    }

    func makeNSView(context: Context) -> Host {
        let host = Host(rootView: content)
        host.sizingOptions = []
        host.safeAreaRegions = []
        return host
    }

    func updateNSView(_ nsView: Host, context: Context) {
        nsView.rootView = content
        context.coordinator.rootView = content
    }

    func makeCoordinator() -> NSHostingController<Content> { NSHostingController(rootView: content) }

    // Exactly the content's size: the host takes every click inside its bounds.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Host, context: Context) -> CGSize? {
        context.coordinator.sizeThatFits(in: proposal.replacingUnspecifiedDimensions(by: CGSize(width: 10_000, height: 10_000)))
    }
}

// Reports the window a view lands in.
struct WindowReader: NSViewRepresentable {
    let onWindow: (NSWindow?) -> Void

    final class Reader: ClickThroughView {
        var onWindow: ((NSWindow?) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onWindow?(window)
        }
    }

    func makeNSView(context: Context) -> Reader {
        let view = Reader()
        view.onWindow = onWindow
        return view
    }

    func updateNSView(_ nsView: Reader, context: Context) { nsView.onWindow = onWindow }
}

// A new window steps down and right from the ones already there, as macOS does.
@MainActor
enum WindowCascade {
    static let step: CGFloat = 24

    static func topLeft(for frame: CGRect, avoiding others: [CGRect]) -> CGPoint {
        var point = CGPoint(x: frame.minX, y: frame.maxY)
        while others.contains(where: { abs($0.minX - point.x) < 2 && abs($0.maxY - point.y) < 2 }) {
            point.x += step
            point.y -= step
        }
        return point
    }

    static func place(_ window: NSWindow) {
        let others = NSApp.windows
            .filter { $0 !== window && $0.styleMask.contains(.titled) && !$0.isMiniaturized && ($0.isVisible || NSApp.isHidden) }
            .map(\.frame)
        let point = topLeft(for: window.frame, avoiding: others)
        if point != CGPoint(x: window.frame.minX, y: window.frame.maxY) { window.setFrameTopLeftPoint(point) }
    }
}

@MainActor
final class EventMonitor {
    private var tokens: [Any] = []

    // Each window's monitors act on events from that window, its sheets and popovers; others belong to another window.
    static func handles(_ eventWindow: NSWindow?, own: NSWindow?) -> Bool {
        guard let own else { return true }
        guard let eventWindow else { return own.isKeyWindow }
        var window: NSWindow? = eventWindow
        while let current = window {
            if current === own { return true }
            window = current.parent ?? current.sheetParent
        }
        return false
    }

    func install(_ store: Store) {
        guard tokens.isEmpty else { return }
        if let keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak store] event in
            let code = event.keyCode
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.numericPad, .function, .capsLock])
            let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
            // Physical top-row keys, so ⌘1…⌘9 also work on AZERTY where the unshifted key is « & é " ' ( … ».
            let digitKeyCodes: [UInt16: Int] = [18: 1, 19: 2, 20: 3, 21: 4, 23: 5, 22: 6, 26: 7, 28: 8, 25: 9]
            let digit = digitKeyCodes[code]
            let consumed = MainActor.assumeIsolated { () -> Bool in
                guard let store, Self.handles(event.window, own: store.window) else { return false }
                if store.switcher != nil {
                    switch code {
                    case 48 where flags.contains(.control): store.stepSwitcher(flags.contains(.shift) ? -1 : 1)
                    case 123: store.stepSwitcher(-1)
                    case 124: store.stepSwitcher(1)
                    case 36, 76: store.endCycle()
                    case 53: store.cancelCycle()
                    default: return false
                    }
                    return true
                }
                if store.sidebarMenuOpen && code == 53 {
                    store.sidebarMenuOpen = false
                    return true
                }
                if store.peek != nil && !store.coucheVisible {
                    if code == 53 || (flags == .command && key == "w") {
                        store.closePeek()
                        return true
                    }
                    if flags == .command && (code == 36 || code == 76) {
                        store.promotePeek()
                        return true
                    }
                }
                if flags == .command && key == "w" {
                    if store.coucheVisible { store.closeCouche() } else if store.findShown { store.toggleFind() } else { store.closeActive() }
                    return true
                }
                if key == "z" && (flags == .command || flags == [.command, .shift]) && !store.coucheVisible {
                    let redo = flags.contains(.shift)
                    guard redo ? store.sidebarUndo.canRedo : store.canUndoSidebar else { return false }
                    let responder = event.window?.firstResponder
                    if responder is NSTextView { return false }
                    if let webView = store.activeSession?.webView, let view = responder as? NSView,
                       view === webView || view.isDescendant(of: webView) {
                        store.reopenUnlessTyping(in: webView, redo: redo)
                    } else if redo {
                        store.redoSidebar()
                    } else {
                        store.undoSidebar()
                    }
                    return true
                }
                if !store.coucheVisible && store.onboardingStep != .welcome {
                    if flags == .command, let digit {
                        store.selectItem(at: digit - 1)
                        return true
                    }
                    if flags == .control, let digit {
                        store.spaceShortcutUsed()
                        store.selectSpace(at: digit - 1)
                        return true
                    }
                    if code == 48 && (flags == .control || flags == [.control, .shift]) {
                        store.cycleFils(backwards: flags.contains(.shift))
                        return true
                    }
                    if flags == [.command, .option] && (code == 123 || code == 124) {
                        store.spaceShortcutUsed()
                        store.stepSpace(code == 123 ? -1 : 1)
                        return true
                    }
                    if flags == .command && key == "f" {
                        store.toggleFind()
                        return true
                    }
                    if store.findShown && key == "g" && (flags == .command || flags == [.command, .shift]) {
                        store.find(backwards: flags.contains(.shift))
                        return true
                    }
                }
                if store.findShown && code == 53 && !store.coucheVisible {
                    store.toggleFind()
                    return true
                }
                if store.coucheVisible && code == 36 && flags == .option {
                    store.runSelectedBeside()
                    return true
                }
                if store.coucheVisible {
                    switch code {
                    case 126: store.moveSelection(-1)
                    case 125: store.moveSelection(1)
                    case 53: store.closeCouche()
                    case 48:
                        if store.coucheBang == nil, let bang = Bang.matching(store.coucheTyped) {
                            store.activateBang(bang)
                        } else if store.coucheCompletion != nil, let editor = event.window?.firstResponder as? NSTextView {
                            store.acceptCompletion()
                            editor.moveToEndOfDocument(nil)
                        }
                    case 51 where store.coucheBang != nil && store.coucheQuery.isEmpty:
                        withAnimation(.snappy(duration: 0.2)) { store.coucheBang = nil }
                    default: return false
                    }
                    return true
                }
                if store.answer != nil && code == 53 {
                    store.closeAnswer()
                    return true
                }
                if store.showFrise {
                    switch code {
                    case 123, 126: store.stepFrise(-1)
                    case 124, 125: store.stepFrise(1)
                    case 36: store.openFriseSelection()
                    case 53: store.closeFrise()
                    default: return false
                    }
                    return true
                }
                if store.showFils && code == 53 {
                    store.closeFils(to: store.activeID)
                    return true
                }
                if code == 53, store.activeSession?.reader != nil {
                    store.toggleReader()
                    return true
                }
                return false
            }
            return consumed ? nil : event
        }) {
            tokens.append(keys)
        }
        if let modifiers = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged, handler: { [weak store] event in
            MainActor.assumeIsolated {
                guard let store, Self.handles(event.window, own: store.window), !event.modifierFlags.contains(.control) else { return }
                store.endCycle()
            }
            return event
        }) {
            tokens.append(modifiers)
        }
        if let scroll = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel, handler: { [weak store] event in
            let delta = event.scrollingDeltaY
            let step: CGFloat = event.hasPreciseScrollingDeltas ? 36 : 1
            let consumed = MainActor.assumeIsolated { () -> Bool in
                guard let store, Self.handles(event.window, own: store.window) else { return false }
                if !store.showFrise {
                    store.noteScroll(event)
                    return store.swipeSpaces(with: event)
                }
                guard !store.coucheVisible else { return false }
                store.scrollAccumulator += delta
                while abs(store.scrollAccumulator) >= step {
                    store.stepFrise(store.scrollAccumulator > 0 ? -1 : 1)
                    store.scrollAccumulator -= store.scrollAccumulator > 0 ? step : -step
                }
                return true
            }
            return consumed ? nil : event
        }) {
            tokens.append(scroll)
        }
        if let pointer = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: { [weak store] event in
            let location = event.locationInWindow
            MainActor.assumeIsolated {
                guard let store, Self.handles(event.window, own: store.window) else { return }
                // The bar belongs to the page: high over the sidebar does not count. Once shown, it stays while the pointer is on it.
                let overSidebar = store.sidebarVisible && location.x < store.sidebarWidth
                let fromTop = (event.window?.contentView?.bounds.height ?? 0) - location.y
                let near = fromTop < (store.pointerNearBottom ? 64 : 28) && !overSidebar
                if store.pointerNearBottom != near {
                    store.pointerNearBottom = near
                    if near { store.onboard(.dockRevealed) }
                }
                let height = event.window?.contentView?.bounds.height ?? 0
                let nearControls = location.x < 80 && location.y > height - 24
                if store.pointerNearWindowControls != nearControls { store.pointerNearWindowControls = nearControls }
                if location.x < 6 && !store.pointerAtLeftEdge {
                    store.pointerAtLeftEdge = true
                    store.onboard(.sidebarRevealed)
                } else if location.x > store.sidebarWidth + 36 && store.pointerAtLeftEdge {
                    store.pointerAtLeftEdge = false
                }
            }
            return event
        }) {
            tokens.append(pointer)
        }
        // The side buttons of a mouse: 3 goes back, 4 goes forward, like in every browser.
        // The wheel button (2) closes the fil under the pointer, or unpins a closed pin; over a page it stays the page's own.
        if let sideButtons = NSEvent.addLocalMonitorForEvents(matching: .otherMouseDown, handler: { [weak store] event in
            let button = event.buttonNumber
            if button == 2 {
                let closed = MainActor.assumeIsolated {
                    guard let store, Self.handles(event.window, own: store.window), let id = store.hoveredFilID else { return false }
                    store.hoveredFilID = nil
                    store.middleClick(id)
                    return true
                }
                return closed ? nil : event
            }
            guard button == 3 || button == 4 else { return event }
            let handled = MainActor.assumeIsolated {
                guard let store, Self.handles(event.window, own: store.window), let webView = store.navigatedSession?.webView else { return false }
                if button == 3 { webView.goBack() } else { webView.goForward() }
                return true
            }
            return handled ? nil : event
        }) {
            tokens.append(sideButtons)
        }
        if let pinch = NSEvent.addLocalMonitorForEvents(matching: .magnify, handler: { [weak store] event in
            let phase = event.phase
            let delta = event.magnification
            MainActor.assumeIsolated {
                guard let store, Self.handles(event.window, own: store.window) else { return }
                if phase == .began {
                    store.pinch = 0
                    store.pinchHandled = false
                }
                store.pinch += delta
                guard !store.pinchHandled else { return }
                if store.peek != nil {
                    if store.pinch < -0.25 {
                        store.pinchHandled = true
                        store.closePeek()
                    }
                } else if store.pinch < -0.25 && !store.showFils {
                    store.pinchHandled = true
                    store.openFils()
                } else if store.pinch > 0.25 && store.showFils {
                    store.pinchHandled = true
                    store.closeFils(to: store.activeID)
                }
            }
            return event
        }) {
            tokens.append(pinch)
        }
    }
}
