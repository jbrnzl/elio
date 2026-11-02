import CoreGraphics
import Foundation
import Testing
@testable import Elio

@MainActor
struct TopDockTests {
    @Test func singlePageCentersClearOfTheWindowButtons() {
        let lane = TopDock.lane(pageWidth: 1000, split: nil, sideMargin: 81)
        #expect(lane.midX == 500)
        #expect(lane.midX - lane.maxWidth / 2 == 81)
    }

    @Test func splitFollowsTheFocusedLeftSide() {
        let split = Split(otherID: UUID(), otherOnLeft: false, fraction: 0.5)
        let lane = TopDock.lane(pageWidth: 1008, split: split, sideMargin: 81)
        #expect(lane.midX == 250)
        #expect(lane.midX + lane.maxWidth / 2 <= 500 - 38)
        #expect(lane.midX - lane.maxWidth / 2 >= 81)
    }

    @Test func splitFollowsTheFocusedRightSide() {
        let split = Split(otherID: UUID(), otherOnLeft: true, fraction: 0.3)
        let pane = split.focusedPane(in: 1008)
        #expect(pane.minX == 308 && pane.width == 700)
        let lane = TopDock.lane(pageWidth: 1008, split: split, sideMargin: 81)
        #expect(lane.midX == 658)
        #expect(lane.midX + lane.maxWidth / 2 <= 1008 - 38)
        #expect(lane.midX - lane.maxWidth / 2 >= 308)
    }
}
