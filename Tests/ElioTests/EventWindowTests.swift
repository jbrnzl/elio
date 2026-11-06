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
