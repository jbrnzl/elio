import AppKit
import ApplicationServices

// The floating window is PIPAgent's: two fingers over it reach Elio only through a global monitor,
// and only the Accessibility API can move another app's window. A swipe sends it to a corner of its screen.
@MainActor
final class PiPMover {
    static let shared = PiPMover()
    static let promptedKey = "pipMovePrompted"
    nonisolated static let threshold: CGFloat = 40
    nonisolated static let defaultMargin: CGFloat = 16
    nonisolated static let cornerSlack: CGFloat = 64

    struct Access {
        var trusted: () -> Bool
        var window: (CGPoint) -> AnyObject?
        var frame: (AnyObject) -> CGRect?
        var setOrigin: (AnyObject, CGPoint) -> Void
        var bounds: (CGRect) -> CGRect?
    }

    var access = Access.system
    // macOS shows its own prompt above every app: while a video floats, Elio is usually out of sight.
    var prompt: () -> Void = { PiPMover.askForPermission() }
    var run: ([CGPoint], @escaping (CGPoint) -> Void) -> Task<Void, Never>? = { PiPMover.animate($0, $1) }
    var defaults = UserDefaults.standard
    private var start: CGPoint?
    private var total = CGVector.zero
    private var animation: Task<Void, Never>?
    private var monitor: Any?

    // Only while a video floats: Elio has no business with your scrolls otherwise.
    func watch(_ on: Bool) {
        if !on, let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
            start = nil
        }
        guard on, monitor == nil else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard event.hasPreciseScrollingDeltas else { return }
            let point = NSEvent.mouseLocation
            let phase = event.phase, momentum = event.momentumPhase
            let delta = CGVector(dx: event.scrollingDeltaX, dy: event.scrollingDeltaY)
            let inverted = event.isDirectionInvertedFromDevice
            MainActor.assumeIsolated {
                self?.scroll(phase: phase, momentum: momentum, delta: delta, inverted: inverted, at: Self.topLeft(point),
                             overPiP: { PictureInPicture.owner(under: point) == PictureInPicture.agent })
            }
        }
    }

    // Points in the Accessibility API's space: from the top left of the main display, y going down.
    static func topLeft(_ point: NSPoint, mainHeight: CGFloat = NSScreen.screens.first?.frame.height ?? 0) -> CGPoint {
        CGPoint(x: point.x, y: mainHeight - point.y)
    }

    static func topLeft(_ rect: NSRect, mainHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: mainHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    // With natural scrolling the deltas already go the way the fingers do; otherwise they go against them.
    nonisolated static func fingerMove(_ delta: CGVector, inverted: Bool) -> CGVector {
        inverted ? delta : CGVector(dx: -delta.dx, dy: -delta.dy)
    }

    // The corner a swipe sends the window to: each axis the swipe clearly goes along picks its side, the other keeps the current one.
    // A window already in a corner keeps its distance to the edges; elsewhere it takes the default margin.
    nonisolated static func corner(of frame: CGRect, in bounds: CGRect, swipe: CGVector) -> CGPoint? {
        let ax = abs(swipe.dx), ay = abs(swipe.dy)
        let horizontal = ax >= threshold && ax * 2 >= ay
        let vertical = ay >= threshold && ay * 2 >= ax
        guard horizontal || vertical else { return nil }
        let left = horizontal ? swipe.dx < 0 : frame.midX < bounds.midX
        let top = vertical ? swipe.dy < 0 : frame.midY < bounds.midY
        let insetX = frame.midX < bounds.midX ? frame.minX - bounds.minX : bounds.maxX - frame.maxX
        let insetY = frame.midY < bounds.midY ? frame.minY - bounds.minY : bounds.maxY - frame.maxY
        let inCorner = (0...cornerSlack).contains(insetX) && (0...cornerSlack).contains(insetY)
        let marginX = inCorner ? insetX : defaultMargin, marginY = inCorner ? insetY : defaultMargin
        let x = left ? bounds.minX + marginX : bounds.maxX - frame.width - marginX
        let y = top ? bounds.minY + marginY : bounds.maxY - frame.height - marginY
        let target = CGPoint(x: max(bounds.minX, x), y: max(bounds.minY, y))
        return target == frame.origin ? nil : target
    }

    // Eases out, like the window settling into its corner.
    nonisolated static func path(from: CGPoint, to: CGPoint, steps: Int = 12) -> [CGPoint] {
        (1...steps).map { i in
            guard i < steps else { return to }
            let t = Double(i) / Double(steps), e = 1 - pow(1 - t, 3)
            return CGPoint(x: (from.x + (to.x - from.x) * e).rounded(), y: (from.y + (to.y - from.y) * e).rounded())
        }
    }

    func scroll(phase: NSEvent.Phase, momentum: NSEvent.Phase, delta: CGVector, inverted: Bool, at point: CGPoint, overPiP isOver: () -> Bool) {
        guard momentum.isEmpty, !phase.isEmpty else { return }
        if phase.contains(.began) {
            start = nil
            total = .zero
            guard isOver() else { return }
            guard access.trusted() else { return promptOnce() }
            start = point
            return
        }
        guard let start else { return }
        if phase.contains(.changed) {
            let move = Self.fingerMove(delta, inverted: inverted)
            total.dx += move.dx
            total.dy += move.dy
            return
        }
        self.start = nil
        guard phase.contains(.ended), let window = access.window(start), let frame = access.frame(window),
              let bounds = access.bounds(frame), let target = Self.corner(of: frame, in: bounds, swipe: total) else { return }
        animation?.cancel()
        let setOrigin = access.setOrigin
        animation = run(Self.path(from: frame.origin, to: target)) { setOrigin(window, $0) }
    }

    private func promptOnce() {
        guard !defaults.bool(forKey: Self.promptedKey) else { return }
        defaults.set(true, forKey: Self.promptedKey)
        prompt()
    }

    static func askForPermission() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    static func animate(_ points: [CGPoint], _ step: @escaping (CGPoint) -> Void) -> Task<Void, Never>? {
        Task { @MainActor in
            for point in points {
                guard !Task.isCancelled else { return }
                step(point)
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }
}

extension PiPMover.Access {
    @MainActor static var system: PiPMover.Access { PiPMover.Access(
        trusted: { AXIsProcessTrusted() },
        window: { point in
            guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: PictureInPicture.agent).first?.processIdentifier else { return nil }
            var windows: CFTypeRef?
            guard AXUIElementCopyAttributeValue(AXUIElementCreateApplication(pid), kAXWindowsAttribute as CFString, &windows) == .success,
                  let list = windows as? [AXUIElement] else { return nil }
            return list.first { axFrame($0)?.contains(point) == true }
        },
        frame: { axFrame($0 as! AXUIElement) },
        setOrigin: { window, origin in
            var point = origin
            guard let value = AXValueCreate(.cgPoint, &point) else { return }
            AXUIElementSetAttributeValue(window as! AXUIElement, kAXPositionAttribute as CFString, value)
        },
        bounds: { frame in
            let mainHeight = NSScreen.screens.first?.frame.height ?? 0
            let center = CGPoint(x: frame.midX, y: frame.midY)
            return NSScreen.screens.map { PiPMover.topLeft($0.visibleFrame, mainHeight: mainHeight) }.first { $0.contains(center) }
        }) }

    private static func axFrame(_ element: AXUIElement) -> CGRect? {
        var position: CFTypeRef?, size: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &position) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &size) == .success else { return nil }
        var origin = CGPoint.zero, extent = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &origin), AXValueGetValue(size as! AXValue, .cgSize, &extent) else { return nil }
        return CGRect(origin: origin, size: extent)
    }
}
