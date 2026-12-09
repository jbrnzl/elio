import AppKit
import Foundation
import Testing
@testable import Elio

@MainActor
struct SpaceSwipeTests {
    let store: Store
    let a = Space(name: "A"), b = Space(name: "B")

    init() {
        store = Store(folder: FileManager.default.temporaryDirectory.appending(path: "ElioTests-missing-\(UUID().uuidString)"), live: false)
        store.spaces = [a, b]
        store.activeSpaceID = a.id
        store.sidebarPinned = true
    }

    private func scroll(_ phase: Int, dx: Int32, dy: Int32 = 0, x: CGFloat = 60) -> NSEvent {
        let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0)!
        cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase))
        cg.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: Int64(dy))
        cg.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: Int64(dx))
        cg.location = CGPoint(x: x, y: 400)
        return NSEvent(cgEvent: cg)!
    }

    private func gesture(_ deltas: [(Int32, Int32)], x: CGFloat = 60) -> [Bool] {
        var consumed = [store.swipeSpaces(with: scroll(1, dx: 0, x: x))]
        for (dx, dy) in deltas { consumed.append(store.swipeSpaces(with: scroll(2, dx: dx, dy: dy, x: x))) }
        consumed.append(store.swipeSpaces(with: scroll(4, dx: 0, x: x)))
        return consumed
    }

    @Test func aSwipeOverTheSidebarFlipsOneSpace() {
        _ = gesture([(-15, 0), (-15, 0), (-15, 0), (-15, 0)])
        #expect(store.activeSpaceID == b.id)
        _ = gesture([(15, 0), (15, 0), (15, 0), (15, 0)])
        #expect(store.activeSpaceID == a.id)
    }

    @Test func aSecondSwipeFlipsAgain() {
        _ = gesture([(-30, 0), (-30, 0)])
        _ = gesture([(-30, 0), (-30, 0)])
        #expect(store.activeSpaceID == a.id)
    }

    @Test func scrollingTheListStaysAScroll() {
        let consumed = gesture([(0, -20), (-3, -20), (-25, -5), (0, -20)])
        #expect(store.activeSpaceID == a.id)
        #expect(!consumed.contains(true))
    }
}
