import Foundation
import Testing
@testable import Elio

@MainActor
struct ScrollFoldTests {
    private func scroll(_ deltas: [CGFloat], away: Bool = false) -> Bool {
        var state = (travel: CGFloat(0), away: away)
        for delta in deltas {
            let next = Store.scrollFold(travel: state.travel, delta: delta, away: state.away)
            state = (next.away == state.away ? next.travel : 0, next.away)
        }
        return state.away
    }

    @Test func theBarFoldsOnceThePageHasLeftItsTop() {
        #expect(!scroll([-10, -10, -10]))
        #expect(scroll([-10, -10, -10, -10]))
        #expect(!scroll([-3, 1, -30, -9]))
        #expect(scroll([-3, 1, -30, -9, -1]))
    }

    @Test func aTremorDoesNotBringItBack() {
        #expect(scroll([2, -1, 3, -2, 4], away: true))
        #expect(!scroll([5, 4, 3], away: true))
    }

    @Test func aWheelNotchCountsAsLines() {
        #expect(scroll([-16, -16, -16]))
        #expect(!scroll([16], away: true))
    }
}
