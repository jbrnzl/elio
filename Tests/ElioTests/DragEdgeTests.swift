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
