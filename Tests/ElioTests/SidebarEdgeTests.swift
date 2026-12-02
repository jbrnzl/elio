import CoreGraphics
import Testing
@testable import Elio

struct SidebarEdgeTests {
    private let left = CGRect(x: 0, y: 0, width: 1920, height: 1080)
    private let right = CGRect(x: 1920, y: 0, width: 2560, height: 1440)
    private let width: CGFloat = 240

    private func action(_ x: CGFloat, _ y: CGFloat = 500, window: CGRect, screens: [CGRect], revealed: Bool = false) -> SidebarEdge.Action {
        SidebarEdge.action(pointer: CGPoint(x: x, y: y), window: window, screens: screens, sidebarWidth: width, revealed: revealed)
    }

    @Test func aWindowFlushWithItsOnlyScreenRevealsAtOnce() {
        let window = CGRect(x: 0, y: 0, width: 1200, height: 800)
        #expect(action(0, window: window, screens: [left]) == .reveal)
        #expect(action(5, window: window, screens: [left]) == .reveal)
        #expect(action(6, window: window, screens: [left]) == .keep)
    }

    @Test func anEdgeTouchingAnotherScreenWaitsForThePointerToStay() {
        let window = CGRect(x: 1920, y: 100, width: 1600, height: 1000)
        #expect(action(1921, window: window, screens: [left, right]) == .revealAfterDwell)
    }

    @Test func aScreenThatEndsLowerLeavesTheEdgeFlushAboveIt() {
        let window = CGRect(x: 1920, y: 100, width: 1600, height: 1300)
        #expect(action(1920, 1200, window: window, screens: [left, right]) == .reveal)
    }

    @Test func leavingTheWindowForTheOtherScreenHides() {
        let window = CGRect(x: 1920, y: 100, width: 1600, height: 1000)
        #expect(action(1900, window: window, screens: [left, right], revealed: true) == .hide)
        #expect(action(400, window: window, screens: [left, right], revealed: true) == .hide)
    }

    @Test func leavingTheWindowAnyOtherWayHides() {
        let window = CGRect(x: 300, y: 100, width: 1200, height: 800)
        #expect(action(310, 950, window: window, screens: [left], revealed: true) == .hide)
        #expect(action(310, 50, window: window, screens: [left], revealed: true) == .hide)
        #expect(action(290, window: window, screens: [left], revealed: true) == .hide)
    }

    @Test func theRevealedSidebarStaysUntilThePointerMovesWellPastIt() {
        let window = CGRect(x: 0, y: 0, width: 1200, height: 800)
        #expect(action(2, window: window, screens: [left], revealed: true) == .keep)
        #expect(action(width + 36, window: window, screens: [left], revealed: true) == .keep)
        #expect(action(width + 37, window: window, screens: [left], revealed: true) == .hide)
    }

    @Test func aWindowAwayFromTheScreenEdgeAlsoWaits() {
        let window = CGRect(x: 300, y: 100, width: 1200, height: 800)
        #expect(action(302, window: window, screens: [left]) == .revealAfterDwell)
    }
}
