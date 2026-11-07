import Testing
@testable import Elio

@MainActor
struct SpaceIconTests {
    @Test func inactiveSpacesStayVisible() {
        #expect(SpaceButton.iconOpacity(active: true, highlighted: false) == 1)
        #expect(SpaceButton.iconOpacity(active: false, highlighted: true) == 0.9)
        #expect(SpaceButton.iconOpacity(active: false, highlighted: false) == 0.75)
    }
}
