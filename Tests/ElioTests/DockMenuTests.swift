import AppKit
import Testing
@testable import Elio

@MainActor
struct DockMenuTests {
    @Test func offersBothKindsOfWindow() throws {
        let menu = try #require(AppDelegate().applicationDockMenu(NSApplication.shared))
        #expect(menu.items.map(\.title) == ["Nouvelle fenêtre", "Nouvelle fenêtre privée"])
        #expect(menu.items.map { $0.representedObject as? String } == ["main", "private"])
    }
}
