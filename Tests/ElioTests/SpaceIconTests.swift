import Testing
@testable import Elio

@MainActor
struct SpaceIconTests {
    @Test func inactiveSpacesStayVisible() {
        #expect(SpaceButton.dotOpacity(active: true, highlighted: false) == 1)
        #expect(SpaceButton.dotOpacity(active: false, highlighted: true) == 0.7)
        #expect(SpaceButton.dotOpacity(active: false, highlighted: false) >= 0.35)
    }
}
