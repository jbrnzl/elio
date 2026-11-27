import AppKit
import ApplicationServices
import QuartzCore

// The floating window is PIPAgent's: two fingers over it reach Elio only through a global monitor,
// and only the Accessibility API can move another app's window. It follows the fingers on a rubber band, then snaps to a corner.
@MainActor
final class PiPMover {
    static let shared = PiPMover()
    static let promptedKey = "pipMovePrompted"
    static let insetsKey = "pipCornerInsets"
    // The PiP window's frame has a transparent border: macOS puts it 4 points past the side edges.
    nonisolated static let border: CGFloat = 12
    // What macOS used on Johann's Mac before Elio measures it here (inset from the screen's visible frame).
    nonisolated static let macOSInsets: [String: CGSize] = [
        "topLeft": CGSize(width: -4, height: 17), "topRight": CGSize(width: -4, height: 17),
        "bottomLeft": CGSize(width: -4, height: 16), "bottomRight": CGSize(width: -4, height: 16),
    ]
    nonisolated static let cornerSlack: CGFloat = 64
    nonisolated static let stretch: CGFloat = 90
    nonisolated static let flickSpeed: CGFloat = 600
    nonisolated static let snapDuration: TimeInterval = 0.32

    struct Access {
        var trusted: () -> Bool
        var window: (CGPoint) -> AnyObject?
        var pipWindow: () -> AnyObject?
        var frame: (AnyObject) -> CGRect?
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

    private struct Snap {
        let window: AnyObject
        let from: CGPoint
        let to: CGPoint
        let size: CGSize
        let bounds: CGRect
        let start: TimeInterval
    }

    var access = Access.system
    // macOS shows its own prompt above every app: while a video floats, Elio is usually out of sight.
    var prompt: () -> Void = { PiPMover.askForPermission() }
    // Off the main thread, and only the latest position: a slow Accessibility call never holds the next one back.
    var send: (AnyObject, CGPoint) -> Void = { PiPMover.positions.send($0, $1) }
    var nextFrame: (@escaping @MainActor () -> Void) -> Void = { FrameClock.shared.next($0) }
    var now: () -> TimeInterval = { CACurrentMediaTime() }
    var buttonDown: () -> Bool = { NSEvent.pressedMouseButtons & 1 != 0 }
    var later: (TimeInterval, @escaping @MainActor () -> Void) -> Void = { delay, work in
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated(work) }
    }
    var defaults = UserDefaults.standard
    private var gesture: Gesture?
    private var snap: Snap?
    private var waiting = false
    private var monitors: [Any] = []
    private var settling = 0

    nonisolated static let positions = LatestPosition(perform: PiPMover.setPosition)

    // Only while a video floats: Elio has no business with your scrolls and clicks otherwise.
    func watch(_ on: Bool) {
        if !on {
            monitors.forEach(NSEvent.removeMonitor)
            monitors = []
            gesture = nil
            snap = nil
            return
        }
        guard monitors.isEmpty else { return }
        // macOS has just put the new floating window in a corner of its own choosing.
        later(1) { [weak self] in self?.measure("of a new PiP") }
        let scrolls = NSEvent.addGlobalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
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
        // A mouse drag ends with macOS snapping the window to a corner: that is where a swipe should land too.
        let clicks = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
            let point = NSEvent.mouseLocation
            MainActor.assumeIsolated {
                guard let self, PictureInPicture.owner(under: point) == PictureInPicture.agent else { return }
                self.pressed()
            }
        }
        // macOS resizes its floating window with a pinch: Elio keeps its hands off it meanwhile.
        let pinches = NSEvent.addGlobalMonitorForEvents(matching: .magnify) { [weak self] event in
            guard event.phase.contains(.began) else { return }
            let point = NSEvent.mouseLocation
            MainActor.assumeIsolated {
                guard let self, PictureInPicture.owner(under: point) == PictureInPicture.agent else { return }
                self.letGo("pinch on the PiP")
            }
        }
        monitors = [scrolls, clicks, pinches].compactMap { $0 }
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

    nonisolated static func reach(_ bounds: CGRect) -> CGRect { bounds.insetBy(dx: -border, dy: -border) }

    nonisolated static func clamp(_ origin: CGPoint, size: CGSize, in bounds: CGRect) -> CGPoint {
        let bounds = reach(bounds)
        return CGPoint(x: max(bounds.minX, min(origin.x, bounds.maxX - size.width)),
                       y: max(bounds.minY, min(origin.y, bounds.maxY - size.height)))
    }

    nonisolated static func followed(_ start: CGRect, travel: CGVector, in bounds: CGRect) -> CGPoint {
        clamp(CGPoint(x: start.minX + rubber(travel.dx), y: start.minY + rubber(travel.dy)), size: start.size, in: bounds)
    }

    // The corner a window sits in, and its distance to the two edges there.
    nonisolated static func cornerInsets(_ frame: CGRect, in bounds: CGRect) -> (corner: String, inset: CGSize)? {
        let left = frame.midX < bounds.midX, top = frame.midY < bounds.midY
        let x = left ? frame.minX - bounds.minX : bounds.maxX - frame.maxX
        let y = top ? frame.minY - bounds.minY : bounds.maxY - frame.maxY
        guard (-border...cornerSlack).contains(x), (-border...cornerSlack).contains(y) else { return nil }
        return (corner(left: left, top: top), CGSize(width: x, height: y))
    }

    nonisolated static func corner(left: Bool, top: Bool) -> String { (top ? "top" : "bottom") + (left ? "Left" : "Right") }

    // A flick along an axis throws the window to that side; otherwise it lands on the side the fingers took it to,
    // so a small slow drag falls back. It lands where macOS itself puts the window in that corner.
    nonisolated static func corner(start: CGRect, in bounds: CGRect, travel: CGVector, velocity: CGVector, insets: [String: CGSize]) -> CGPoint {
        let vx = abs(velocity.dx), vy = abs(velocity.dy)
        let left = vx >= flickSpeed && vx * 2 >= vy ? velocity.dx < 0 : start.midX + travel.dx < bounds.midX
        let top = vy >= flickSpeed && vy * 2 >= vx ? velocity.dy < 0 : start.midY + travel.dy < bounds.midY
        let key = corner(left: left, top: top)
        let inset = insets[key] ?? macOSInsets[key] ?? .zero
        let x = left ? bounds.minX + inset.width : bounds.maxX - start.width - inset.width
        let y = top ? bounds.minY + inset.height : bounds.maxY - start.height - inset.height
        return clamp(CGPoint(x: x, y: y), size: start.size, in: bounds)
    }

    // The finger speed over the last tenth of a second, in points per second.
    nonisolated static func velocity(_ samples: [(time: TimeInterval, travel: CGVector)], at end: TimeInterval) -> CGVector {
        let recent = samples.filter { end - $0.time <= 0.1 }
        guard let first = recent.first, let last = recent.last, last.time - first.time > 0.008 else { return .zero }
        let dt = end - first.time
        return CGVector(dx: (last.travel.dx - first.travel.dx) / dt, dy: (last.travel.dy - first.travel.dy) / dt)
    }

    // Fast out, a short overshoot, then rest: by elapsed time, so a late frame catches up instead of stretching the move.
    nonisolated static func snapPoint(from: CGPoint, to: CGPoint, progress: Double, size: CGSize, in bounds: CGRect) -> CGPoint {
        guard progress < 1 else { return to }
        let t = max(0, progress) - 1, e = 1 + 2.2 * t * t * t + 1.2 * t * t
        let reach = reach(bounds)
        let x = settle(from.x, to.x, e, low: reach.minX, high: reach.maxX - size.width)
        let y = settle(from.y, to.y, e, low: reach.minY, high: reach.maxY - size.height)
        return clamp(CGPoint(x: x.rounded(), y: y.rounded()), size: size, in: bounds)
    }

    // Past the target the overshoot is scaled down to fit half the room left before the edge: it keeps its shape and never parks there.
    nonisolated static func settle(_ from: CGFloat, _ to: CGFloat, _ e: Double, low: CGFloat, high: CGFloat) -> CGFloat {
        let value = from + (to - from) * e
        let direction: CGFloat = to < from ? -1 : 1
        let past = (value - to) * direction
        guard past > 0 else { return value }
        let room = max(0, direction < 0 ? to - low : high - to) / 2
        // A few points of bounce would only show as the window hesitating.
        guard room >= 6 else { return to }
        let peak = abs(to - from) * 0.053
        return to + direction * past * min(1, room / max(peak, 1))
    }

    var insets: [String: CGSize] {
        (defaults.dictionary(forKey: Self.insetsKey) as? [String: [Double]] ?? [:]).compactMapValues { $0.count == 2 ? CGSize(width: $0[0], height: $0[1]) : nil }
    }

    func measure(_ why: String = "") {
        guard access.trusted() else { return Self.note("measure \(why): skipped, no Accessibility permission") }
        guard let window = access.pipWindow(), let frame = access.frame(window) else { return Self.note("measure \(why): skipped, no PiP window") }
        guard let bounds = access.bounds(frame) else { return Self.note("measure \(why): skipped, no screen for \(frame)") }
        guard let found = Self.cornerInsets(frame, in: bounds) else { return Self.note("measure \(why): skipped, \(frame) is in no corner of \(bounds)") }
        var stored = defaults.dictionary(forKey: Self.insetsKey) as? [String: [Double]] ?? [:]
        stored[found.corner] = [found.inset.width, found.inset.height]
        defaults.set(stored, forKey: Self.insetsKey)
        Self.note("measure \(why): \(found.corner) \(found.inset.width) x \(found.inset.height) from \(frame) in \(bounds)")
    }

    // A window drag is the window server's: Elio sees the mouse go down on the PiP but often not come up.
    // It waits for the button to be up and the window to stay put, then measures where macOS left it.
    // A press on the PiP may start a move or a resize: whatever Elio was doing with the window stops there.
    func pressed() {
        letGo("mouse down on the PiP")
        let size = access.trusted() ? access.pipWindow().flatMap(access.frame)?.size : nil
        measureWhenSettled(from: size)
    }

    func letGo(_ why: String) {
        Self.note("\(why)\(gesture != nil || snap != nil ? ": Elio stops moving the window" : "")")
        gesture = nil
        snap = nil
    }

    // Only a move ends with macOS putting the window in a corner; after a resize it stays where the user left it.
    func measureWhenSettled(from size: CGSize? = nil) {
        settling += 1
        waitForSettle(settling, size: size, checks: 60, last: nil, still: 0)
    }

    private func waitForSettle(_ run: Int, size: CGSize?, checks: Int, last: CGRect?, still: Int) {
        guard checks > 0 else { return Self.note("measure after a mouse drag: gave up waiting for the window to settle") }
        later(0.15) { [weak self] in
            guard let self, run == self.settling else { return }
            if self.buttonDown() { return self.waitForSettle(run, size: size, checks: checks - 1, last: nil, still: 0) }
            let frame = self.access.pipWindow().flatMap(self.access.frame)
            let stillNow = frame != nil && frame == last ? still + 1 : 0
            guard stillNow >= 2, let frame else { return self.waitForSettle(run, size: size, checks: checks - 1, last: frame, still: stillNow) }
            if let size, frame.size != size {
                return Self.note("resized from \(size.width) x \(size.height) to \(frame.size.width) x \(frame.size.height): left where it is, not measured")
            }
            self.measure("after a mouse drag")
        }
    }

    func scroll(phase: NSEvent.Phase, momentum: NSEvent.Phase, delta: CGVector, inverted: Bool, at point: CGPoint,
                time: TimeInterval, overPiP isOver: () -> Bool) {
        guard momentum.isEmpty, !phase.isEmpty else { return }
        if phase.contains(.began) {
            gesture = nil
            guard isOver() else { return }
            guard access.trusted() else { return promptOnce() }
            let caught = snap.map { Self.snapPoint(from: $0.from, to: $0.to, progress: (now() - $0.start) / Self.snapDuration, size: $0.size, in: $0.bounds) }
            snap = nil
            guard let window = access.window(point), var frame = access.frame(window), let bounds = access.bounds(frame) else { return }
            if let caught { frame.origin = caught }
            gesture = Gesture(window: window, start: frame, bounds: bounds, samples: [(time, .zero)], shown: frame.origin)
            return
        }
        guard var gesture else { return }
        if phase.contains(.changed) {
            let move = Self.fingerMove(delta, inverted: inverted)
            gesture.travel.dx += move.dx
            gesture.travel.dy += move.dy
            gesture.samples = gesture.samples.filter { time - $0.time <= 0.2 } + [(time, gesture.travel)]
            let shown = Self.followed(gesture.start, travel: gesture.travel, in: gesture.bounds)
            if shown != gesture.shown { send(gesture.window, shown) }
            gesture.shown = shown
            self.gesture = gesture
            return
        }
        self.gesture = nil
        if let now = access.frame(gesture.window)?.size, now != gesture.start.size {
            return Self.note("resized during the gesture to \(now.width) x \(now.height): left where it is")
        }
        let target = phase.contains(.ended)
            ? Self.corner(start: gesture.start, in: gesture.bounds, travel: gesture.travel,
                          velocity: Self.velocity(gesture.samples, at: time), insets: insets)
            : gesture.start.origin
        snap = Snap(window: gesture.window, from: gesture.shown, to: target, size: gesture.start.size, bounds: gesture.bounds, start: now())
        frame()
    }

    private func frame() {
        guard !waiting, snap != nil else { return }
        waiting = true
        nextFrame { [weak self] in
            guard let self else { return }
            self.waiting = false
            guard let snap = self.snap else { return }
            let progress = (self.now() - snap.start) / Self.snapDuration
            self.send(snap.window, Self.snapPoint(from: snap.from, to: snap.to, progress: progress, size: snap.size, in: snap.bounds))
            if progress >= 1 { self.snap = nil } else { self.frame() }
        }
    }

    private func promptOnce() {
        guard !defaults.bool(forKey: Self.promptedKey) else { return }
        defaults.set(true, forKey: Self.promptedKey)
        prompt()
    }

    static func askForPermission() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    // Started with ELIO_PIP_TRACE=1, Elio writes how long each move takes and how far apart they are to pip-move.log.
    nonisolated static let trace = ProcessInfo.processInfo.environment["ELIO_PIP_TRACE"] == "1"
        ? URL.libraryDirectory.appending(path: "Logs/\(AppFolder.url.lastPathComponent)/pip-move.log") : nil

    nonisolated static func setPosition(_ window: AnyObject, _ origin: CGPoint) {
        var point = origin
        guard let value = AXValueCreate(.cgPoint, &point) else { return }
        let start = CACurrentMediaTime()
        let result = AXUIElementSetAttributeValue(window as! AXUIElement, kAXPositionAttribute as CFString, value)
        guard trace != nil else { return }
        positions.log(start: start, end: CACurrentMediaTime(), origin: origin, result: result.rawValue)
    }

    nonisolated static let traceQueue = DispatchQueue(label: "elio.pip-trace")

    nonisolated static func note(_ text: String) {
        guard let trace else { return }
        let line = String(format: "%.3f ", CACurrentMediaTime()) + text + "\n"
        traceQueue.async {
            try? FileManager.default.createDirectory(at: trace.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let handle = try? FileHandle(forWritingTo: trace) {
                handle.seekToEndOfFile()
                handle.write(Data(line.utf8))
                try? handle.close()
            } else {
                try? Data(line.utf8).write(to: trace)
            }
        }
    }
}

// Keeps the latest position for a serial queue: positions asked while one is being set replace each other.
final class LatestPosition: @unchecked Sendable {
    private let lock = NSLock()
    private var pending: (window: AnyObject, origin: CGPoint)?
    private var busy = false
    private var lastStart: CFTimeInterval = 0
    private let queue: DispatchQueue
    private let perform: @Sendable (AnyObject, CGPoint) -> Void

    init(queue: DispatchQueue = DispatchQueue(label: "elio.pip-move", qos: .userInteractive), perform: @escaping @Sendable (AnyObject, CGPoint) -> Void) {
        self.queue = queue
        self.perform = perform
    }

    func send(_ window: AnyObject, _ origin: CGPoint) {
        lock.lock()
        pending = (window, origin)
        let start = !busy
        busy = true
        lock.unlock()
        if start { queue.async { self.drain() } }
    }

    private func drain() {
        while true {
            lock.lock()
            guard let job = pending else { busy = false; lock.unlock(); return }
            pending = nil
            lock.unlock()
            perform(job.window, job.origin)
        }
    }

    func log(start: CFTimeInterval, end: CFTimeInterval, origin: CGPoint, result: Int32) {
        let gap = lastStart > 0 ? (start - lastStart) * 1000 : 0
        lastStart = start
        PiPMover.note(String(format: "set %.1f ms, %.1f ms since the previous one, to %.0f,%.0f%@",
                             (end - start) * 1000, gap, origin.x, origin.y, result == 0 ? "" : " error \(result)"))
    }
}

// One callback per refresh of the main display, paused when nothing waits.
@MainActor
final class FrameClock: NSObject {
    static let shared = FrameClock()
    private var waiting: [@MainActor () -> Void] = []
    private var link: CADisplayLink?

    func next(_ work: @escaping @MainActor () -> Void) {
        waiting.append(work)
        if link == nil, let screen = NSScreen.main ?? NSScreen.screens.first {
            link = screen.displayLink(target: self, selector: #selector(step))
            link?.add(to: .main, forMode: .common)
        }
        guard let link else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 60) { MainActor.assumeIsolated { self.step() } }
            return
        }
        link.isPaused = false
    }

    @objc private func step() {
        let work = waiting
        waiting = []
        if waiting.isEmpty { link?.isPaused = true }
        work.forEach { $0() }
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
        pipWindow: {
            guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: PictureInPicture.agent).first?.processIdentifier else { return nil }
            var windows: CFTypeRef?
            guard AXUIElementCopyAttributeValue(AXUIElementCreateApplication(pid), kAXWindowsAttribute as CFString, &windows) == .success else { return nil }
            return (windows as? [AXUIElement])?.first
        },
        frame: { axFrame($0 as! AXUIElement) },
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
