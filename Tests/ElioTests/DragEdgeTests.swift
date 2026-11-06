import Foundation
import Testing
@testable import Elio

@MainActor
struct DragEdgeTests {
    @Test func theLeftEdgeGoesBack() {
        #expect(SidebarDrag.edgeStep(at: 0, width: 264) == -1)
        #expect(SidebarDrag.edgeStep(at: 23, width: 264) == -1)
        #expect(SidebarDrag.edgeStep(at: -10, width: 264) == -1)
    }

    @Test func theRightEdgeGoesOn() {
        #expect(SidebarDrag.edgeStep(at: 241, width: 264) == 1)
        #expect(SidebarDrag.edgeStep(at: 264, width: 264) == 1)
    }

    @Test func theMiddleAndThePageDoNothing() {
        #expect(SidebarDrag.edgeStep(at: 24, width: 264) == nil)
        #expect(SidebarDrag.edgeStep(at: 132, width: 264) == nil)
        #expect(SidebarDrag.edgeStep(at: 240, width: 264) == nil)
        #expect(SidebarDrag.edgeStep(at: 300, width: 264) == nil)
    }
}

@MainActor
struct DropSpotTests {
    let a = UUID(), b = UUID()
    let list = CGRect(x: 0, y: 100, width: 264, height: 400)
    var rows: [SidebarDrag.Item: CGRect] {
        [.fil(a): CGRect(x: 8, y: 120, width: 248, height: 30), .fil(b): CGRect(x: 8, y: 156, width: 248, height: 30)]
    }

    @Test func aRowTakesWhatIsOnIt() {
        #expect(SidebarDrag.spot(at: CGPoint(x: 100, y: 130), rows: rows, list: list) == .item(.fil(a)))
    }

    @Test func aGapGoesToTheNearestRow() {
        #expect(SidebarDrag.spot(at: CGPoint(x: 100, y: 151), rows: rows, list: list) == .item(.fil(a)))
        #expect(SidebarDrag.spot(at: CGPoint(x: 100, y: 155), rows: rows, list: list) == .item(.fil(b)))
        // Beside the rows, at the sidebar's edge, still counts.
        #expect(SidebarDrag.spot(at: CGPoint(x: 2, y: 165), rows: rows, list: list) == .item(.fil(b)))
    }

    @Test func theHeaderIsTheTopAndBelowIsTheEnd() {
        #expect(SidebarDrag.spot(at: CGPoint(x: 100, y: 60), rows: rows, list: list) == .top)
        #expect(SidebarDrag.spot(at: CGPoint(x: 100, y: 300), rows: rows, list: list) == .end)
        #expect(SidebarDrag.spot(at: CGPoint(x: 100, y: 560), rows: rows, list: list) == .end)
    }

    @Test func anEmptySpaceTakesItAtTheEnd() {
        #expect(SidebarDrag.spot(at: CGPoint(x: 100, y: 200), rows: [:], list: list) == .end)
    }

    @Test func rowsScrolledAwayAreNotTargets() {
        let hidden: [SidebarDrag.Item: CGRect] = [.fil(a): CGRect(x: 8, y: 40, width: 248, height: 30), .fil(b): CGRect(x: 8, y: 120, width: 248, height: 30)]
        #expect(SidebarDrag.spot(at: CGPoint(x: 100, y: 105), rows: hidden, list: list) == .item(.fil(b)))
    }
}
