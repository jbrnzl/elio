import AppKit
import ApplicationServices

// The floating window is PIPAgent's: two fingers over it reach Elio only through a global monitor,
// and only the Accessibility API can move another app's window. It follows the fingers on a rubber band, then snaps to a corner.
@MainActor
final class PiPMover {
    static let shared = PiPMover()
    static let promptedKey = "pipMovePrompted"
    nonisolated static let defaultMargin: CGFloat = 16
    nonisolated static let cornerSlack: CGFloat = 64
    nonisolated static let stretch: CGFloat = 90
    nonisolated static let flickSpeed: CGFloat = 600

    struct Access {
        var trusted: () -> Bool
        var window: (CGPoint) -> AnyObject?
        var frame: (AnyObject) -> CGRect?
        var setOrigin: (AnyObject, CGPoint) -> Void
        var bounds: (CGRect) -> CGRect?
    }

    private struct Gesture {
        let window: AnyObject
        let start: CGRect
        let bounds: CGRect
        var travel = CGVector.zero
        var samples: [(time: TimeInterval, travel: CGVector)] = []
        var shown: CGPoint
    }

    var access = Access.system
    // macOS shows its own prompt above every app: while a video floats, Elio is usually out of sight.
    var prompt: () -> Void = { PiPMover.askForPermission() }
    var nextFrame: (@escaping @MainActor () -> Void) -> Void = { step in
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 60) { MainActor.assumeIsolated(step) }
    }
    var defaults = UserDefaults.standard
    private var gesture: Gesture?
    private var queue: [CGPoint] = []
    private var queueWindow: AnyObject?
    private var ticking = false
    private var monitor: Any?

    // Only while a video floats: Elio has no business with your scrolls otherwise.
    func watch(_ on: Bool) {
        if !on, let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
            gesture = nil
        }
        guard on, monitor == nil else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard event.hasPreciseScrollingDeltas else { return }
            let point = NSEvent.mouseLocation
            let phase = event.phase, momentum = event.momentumPhase, time = event.timestamp
            let delta = CGVector(dx: event.scrollingDeltaX, dy: event.scrollingDeltaY)
            let inverted = event.isDirectionInvertedFromDevice
            MainActor.assumeIsolated {
                self?.scroll(phase: phase, momentum: momentum, delta: delta, inverted: inverted, at: Self.topLeft(point), time: time,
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

    // About half the finger distance at first, never more than `limit`.
    nonisolated static func rubber(_ distance: CGFloat, limit: CGFloat = stretch) -> CGFloat {
        let pulled = limit * (1 - 1 / (abs(distance) * 0.55 / limit + 1))
        return distance < 0 ? -pulled : pulled
    }

    nonisolated static func clamp(_ origin: CGPoint, size: CGSize, in bounds: CGRect) -> CGPoint {
        CGPoint(x: max(bounds.minX, min(origin.x, bounds.maxX - size.width)),
                y: max(bounds.minY, min(origin.y, bounds.maxY - size.height)))
    }

    nonisolated static func followed(_ start: CGRect, travel: CGVector, in bounds: CGRect) -> CGPoint {
        clamp(CGPoint(x: start.minX + rubber(travel.dx), y: start.minY + rubber(travel.dy)), size: start.size, in: bounds)
    }

    // A flick along an axis throws the window to that side; otherwise it lands on the side the fingers took it to,
    // so a small slow drag falls back. A window that was in a corner keeps its distance to the edges.
    nonisolated static func corner(start: CGRect, in bounds: CGRect, travel: CGVector, velocity: CGVector) -> CGPoint {
        let vx = abs(velocity.dx), vy = abs(velocity.dy)
        let left = vx >= flickSpeed && vx * 2 >= vy ? velocity.dx < 0 : start.midX + travel.dx < bounds.midX
        let top = vy >= flickSpeed && vy * 2 >= vx ? velocity.dy < 0 : start.midY + travel.dy < bounds.midY
        let insetX = start.midX < bounds.midX ? start.minX - bounds.minX : bounds.maxX - start.maxX
        let insetY = start.midY < bounds.midY ? start.minY - bounds.minY : bounds.maxY - start.maxY
        let inCorner = (0...cornerSlack).contains(insetX) && (0...cornerSlack).contains(insetY)
        let marginX = inCorner ? insetX : defaultMargin, marginY = inCorner ? insetY : defaultMargin
        let x = left ? bounds.minX + marginX : bounds.maxX - start.width - marginX
        let y = top ? bounds.minY + marginY : bounds.maxY - start.height - marginY
        return clamp(CGPoint(x: x, y: y), size: start.size, in: bounds)
    }

    // The finger speed over the last tenth of a second, in points per second.
    nonisolated static func velocity(_ samples: [(time: TimeInterval, travel: CGVector)], at end: TimeInterval) -> CGVector {
        let recent = samples.filter { end - $0.time <= 0.1 }
        guard let first = recent.first, let last = recent.last, last.time - first.time > 0.008 else { return .zero }
        let dt = end - first.time
        return CGVector(dx: (last.travel.dx - first.travel.dx) / dt, dy: (last.travel.dy - first.travel.dy) / dt)
    }

    // A snap: fast out, a short overshoot kept on screen, then the corner. One point per display frame.
    nonisolated static func snap(from: CGPoint, to: CGPoint, size: CGSize, in bounds: CGRect, frames: Int = 16) -> [CGPoint] {
        (1...frames).map { i in
            guard i < frames else { return to }
            let t = Double(i) / Double(frames) - 1, e = 1 + 2.2 * t * t * t + 1.2 * t * t
            let point = CGPoint(x: (from.x + (to.x - from.x) * e).rounded(), y: (from.y + (to.y - from.y) * e).rounded())
            return clamp(point, size: size, in: bounds)
        }
    }

    func scroll(phase: NSEvent.Phase, momentum: NSEvent.Phase, delta: CGVector, inverted: Bool, at point: CGPoint,
                time: TimeInterval, overPiP isOver: () -> Bool) {
        guard momentum.isEmpty, !phase.isEmpty else { return }
        if phase.contains(.began) {
            gesture = nil
            guard isOver() else { return }
            guard access.trusted() else { return promptOnce() }
            queue = []
            guard let window = access.window(point), let frame = access.frame(window), let bounds = access.bounds(frame) else { return }
            gesture = Gesture(window: window, start: frame, bounds: bounds, samples: [(time, .zero)], shown: frame.origin)
            return
        }
        guard var gesture else { return }
        if phase.contains(.changed) {
            let move = Self.fingerMove(delta, inverted: inverted)
            gesture.travel.dx += move.dx
            gesture.travel.dy += move.dy
            gesture.samples = gesture.samples.filter { time - $0.time <= 0.2 } + [(time, gesture.travel)]
            gesture.shown = Self.followed(gesture.start, travel: gesture.travel, in: gesture.bounds)
            self.gesture = gesture
            play([gesture.shown], on: gesture.window)
            return
        }
        self.gesture = nil
        let target = phase.contains(.ended)
            ? Self.corner(start: gesture.start, in: gesture.bounds, travel: gesture.travel, velocity: Self.velocity(gesture.samples, at: time))
            : gesture.start.origin
        play(Self.snap(from: gesture.shown, to: target, size: gesture.start.size, in: gesture.bounds), on: gesture.window)
    }

    // Moves wait for the next display frame, and only the latest wish counts: a new gesture drops the rest of a snap.
    private func play(_ points: [CGPoint], on window: AnyObject) {
        queue = points
        queueWindow = window
        guard !ticking else { return }
        ticking = true
        nextFrame { [weak self] in self?.tick() }
    }

    private func tick() {
        guard !queue.isEmpty, let window = queueWindow else { ticking = false; return }
        access.setOrigin(window, queue.removeFirst())
        nextFrame { [weak self] in self?.tick() }
    }

    private func promptOnce() {
        guard !defaults.bool(forKey: Self.promptedKey) else { return }
        defaults.set(true, forKey: Self.promptedKey)
        prompt()
    }

    static func askForPermission() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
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
