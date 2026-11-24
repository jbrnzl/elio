import AppKit
import ApplicationServices

// The floating window is PIPAgent's: two fingers over it reach Elio only through a global monitor,
// and only the Accessibility API can move another app's window.
@MainActor
final class PiPMover {
    static let shared = PiPMover()
    static let offeredKey = "pipMoveOffered"
    static let reason = "Pour déplacer la vidéo flottante à deux doigts, Elio a besoin de l’accès Accessibilité dans les Réglages Système."

    struct Access {
        var trusted: () -> Bool
        var window: (CGPoint) -> AnyObject?
        var frame: (AnyObject) -> CGRect?
        var setOrigin: (AnyObject, CGPoint) -> Void
        var bounds: (CGRect) -> CGRect?
    }

    var access = Access.system
    var offer: () -> Void = { PiPMover.offerInFrontWindow() }
    var defaults = UserDefaults.standard
    private var target: (window: AnyObject, frame: CGRect)?
    private var overPiP = false
    private var monitor: Any?

    // Only while a video floats: Elio has no business with your scrolls otherwise.
    func watch(_ on: Bool) {
        if !on, let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
            target = nil
            overPiP = false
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

    nonisolated static func moved(_ frame: CGRect, by move: CGVector, within bounds: CGRect?) -> CGRect {
        var next = frame.offsetBy(dx: move.dx, dy: move.dy)
        guard let bounds else { return next }
        next.origin.x = max(bounds.minX, min(next.minX, bounds.maxX - next.width))
        next.origin.y = max(bounds.minY, min(next.minY, bounds.maxY - next.height))
        return next
    }

    func scroll(phase: NSEvent.Phase, momentum: NSEvent.Phase, delta: CGVector, inverted: Bool, at point: CGPoint, overPiP isOver: () -> Bool) {
        guard momentum.isEmpty, !phase.isEmpty else { return }
        if phase.contains(.began) {
            target = nil
            overPiP = isOver()
            guard overPiP else { return }
            guard access.trusted() else { return offerOnce() }
            if let window = access.window(point), let frame = access.frame(window) { target = (window, frame) }
            return
        }
        if phase.contains(.ended) || phase.contains(.cancelled) {
            target = nil
            overPiP = false
            return
        }
        guard phase.contains(.changed), overPiP, let target else { return }
        let next = Self.moved(target.frame, by: Self.fingerMove(delta, inverted: inverted), within: access.bounds(target.frame))
        guard next.origin != target.frame.origin else { return }
        access.setOrigin(target.window, next.origin)
        self.target = (target.window, next)
    }

    private func offerOnce() {
        guard !defaults.bool(forKey: Self.offeredKey) else { return }
        defaults.set(true, forKey: Self.offeredKey)
        offer()
    }

    static func askForPermission() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    static func offerInFrontWindow() {
        PictureInPicture.shared.libraries.allObjects.first?.frontWindow?
            .showToast(reason, actionTitle: "Autoriser", for: .seconds(10)) { askForPermission() }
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
