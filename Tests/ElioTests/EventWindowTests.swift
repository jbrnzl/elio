import AppKit
import Testing
@testable import Elio

@MainActor
struct EventWindowTests {
    private func window() -> NSWindow {
        NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 200), styleMask: [.titled], backing: .buffered, defer: true)
    }

    @Test func eventsStayInTheirWindow() {
        let own = window(), other = window()
        #expect(EventMonitor.handles(own, own: own))
        #expect(!EventMonitor.handles(other, own: own))
    }

    @Test func aWindowNotYetKnownTakesEverything() {
        #expect(EventMonitor.handles(window(), own: nil))
    }
}

@MainActor
struct WindowCascadeTests {
    @Test func aNewWindowStepsAwayFromTheOthers() {
        let frame = CGRect(x: 100, y: 100, width: 800, height: 600)
        #expect(WindowCascade.topLeft(for: frame, avoiding: []) == CGPoint(x: 100, y: 700))
        let second = WindowCascade.topLeft(for: frame, avoiding: [frame])
        #expect(second == CGPoint(x: 124, y: 676))
        let shifted = CGRect(x: 124, y: 76, width: 800, height: 600)
        #expect(WindowCascade.topLeft(for: frame, avoiding: [frame, shifted]) == CGPoint(x: 148, y: 652))
    }
}
