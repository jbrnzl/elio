import CoreGraphics
import Testing
@testable import Elio

@MainActor
struct SplitDropTests {
    private let page = CGRect(x: 240, y: 0, width: 1000, height: 800)

    @Test func leftHalfOpensOnTheLeft() {
        #expect(SidebarDrag.side(at: 241, in: page) == .left)
        #expect(SidebarDrag.side(at: 739, in: page) == .left)
    }

    @Test func rightHalfOpensOnTheRight() {
        #expect(SidebarDrag.side(at: 740, in: page) == .right)
        #expect(SidebarDrag.side(at: 1239, in: page) == .right)
    }
}

@MainActor
struct SplitDropOrderTests {
    @Test func undoesMovesOfTheCarriedFilOnly() {
        let a = Fil(title: "A", currentURL: nil), b = Fil(title: "B", currentURL: nil), c = Fil(title: "C", currentURL: nil)
        var renamed = b
        renamed.title = "B, loaded"
        let after = [c, a, renamed]
        let restored = SidebarDrag.undoMoves(of: c.id, in: after, before: [a, b, c])
        #expect(restored.map(\.title) == ["A", "B, loaded", "C"])
    }

    @Test func keepsFilsCreatedDuringTheDragAtTheEnd() {
        let a = Fil(title: "A", currentURL: nil), b = Fil(title: "B", currentURL: nil), new = Fil(title: "New", currentURL: nil)
        let restored = SidebarDrag.undoMoves(of: a.id, in: [new, b, a], before: [a, b])
        #expect(restored.map(\.title) == ["A", "B", "New"])
    }
}
