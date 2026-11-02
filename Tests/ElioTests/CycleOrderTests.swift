import Foundation
import Testing
@testable import Elio

@MainActor
struct CycleOrderTests {
    private let a = UUID(), b = UUID(), c = UUID(), d = UUID()

    @Test func mostRecentFirstThenSidebarOrder() {
        #expect(Store.cycleOrder([a, b, c, d], recent: [c, a]) == [c, a, b, d])
    }

    @Test func ignoresRecentFilsNoLongerOpen() {
        #expect(Store.cycleOrder([a, b], recent: [d, b, c]) == [b, a])
    }
}
