import CoreGraphics
import Foundation
import Testing
@testable import Elio

@MainActor
struct TopDockTests {
    @Test func barCentersClearOfTheWindowButtons() {
        let lane = TopDock.lane(pageWidth: 1000, sideMargin: 81)
        #expect(lane.midX == 500)
        #expect(lane.midX - lane.maxWidth / 2 == 81)
    }
}
