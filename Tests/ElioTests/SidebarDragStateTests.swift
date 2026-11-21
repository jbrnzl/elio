import Foundation
import Testing
@testable import Elio

@MainActor
@Suite(.serialized)
struct SidebarDragStateTests {
    let store: Store
    let space = Space(name: "Perso")
    let other = Space(name: "Travail")
    let drag = SidebarDrag()
    let a: Fil, b: Fil, elsewhere: Fil
    let rowA = CGRect(x: 8, y: 100, width: 248, height: 36)
    let rowB = CGRect(x: 8, y: 140, width: 248, height: 36)

    init() {
        store = Store(folder: FileManager.default.temporaryDirectory.appending(path: "ElioTests-dragstate-\(UUID().uuidString)"), live: false)
        a = Fil(title: "A", currentURL: nil, spaceID: space.id)
        b = Fil(title: "B", currentURL: nil, spaceID: space.id)
        elsewhere = Fil(title: "Ailleurs", currentURL: nil, spaceID: other.id)
        store.spaces = [space, other]
        store.activeSpaceID = space.id
        store.fils = [a, b, elsewhere]
        drag.report(.fil(a.id), frame: rowA, from: UUID())
        drag.report(.fil(b.id), frame: rowB, from: UUID())
    }

    private func press(_ rect: CGRect) {
        let point = CGPoint(x: rect.midX, y: rect.midY)
        drag.changed(start: point, location: CGPoint(x: point.x, y: point.y + 5), store: store)
    }

    // A thread turning into a pin is drawn by its old row, fading out, and its new one: the old one leaving kept no frame at all.
    @Test func aRowLeavingDoesNotTakeTheNewRowsFrame() {
        let leaving = UUID(), arriving = UUID()
        let pinRow = CGRect(x: 8, y: 40, width: 248, height: 36)
        drag.report(.fil(elsewhere.id), frame: rowA, from: leaving)
        drag.report(.fil(elsewhere.id), frame: pinRow, from: arriving)
        drag.report(.fil(elsewhere.id), frame: rowA.offsetBy(dx: 0, dy: 2), from: leaving)
        drag.forget(.fil(elsewhere.id), from: leaving)
        #expect(drag.frames[.fil(elsewhere.id)] == pinRow)
        drag.forget(.fil(elsewhere.id), from: arriving)
        #expect(drag.frames[.fil(elsewhere.id)] == nil)
    }

    // Before the fix, a gesture that never ended kept carrying A, whatever was picked next.
    @Test func aGestureThatNeverEndedDoesNotStickToTheNextOne() {
        press(rowA)
        #expect(drag.dragged == .fil(a.id))
        press(rowB)
        #expect(drag.dragged == .fil(b.id))
        drag.ended(store: store)
        #expect(drag.dragged == nil)
        #expect(!store.holdSaves)
    }

    // Before the fix, one press beside the rows that never ended ignored every gesture after it.
    @Test func aMissedPressThatNeverEndedDoesNotBlockTheNextOne() {
        press(CGRect(x: 8, y: 400, width: 10, height: 10))
        #expect(drag.dragged == nil)
        press(rowA)
        #expect(drag.dragged == .fil(a.id))
        drag.ended(store: store)
    }

    @Test func endingTwiceIsHarmless() {
        press(rowA)
        drag.ended(store: store)
        drag.ended(store: store)
        press(rowB)
        #expect(drag.dragged == .fil(b.id))
        drag.ended(store: store)
    }

    @Test func aRowOfAnotherSpaceIsNotPickedUp() {
        let stale = SidebarDrag()
        stale.report(.fil(elsewhere.id), frame: rowA, from: UUID())
        let point = CGPoint(x: rowA.midX, y: rowA.midY)
        stale.changed(start: point, location: point, store: store)
        #expect(stale.dragged == nil)
        stale.ended(store: store)
    }
}
