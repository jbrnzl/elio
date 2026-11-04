import Testing
@testable import Elio

@MainActor
struct SpaceShortcutHintTests {
    @Test func hintsTheFirstThreeMouseSwitches() {
        #expect((0..<5).map { Store.hintsSpaceShortcuts(shown: $0, used: false) } == [true, true, true, false, false])
    }

    @Test func stopsOnceAShortcutWasUsed() {
        #expect(!Store.hintsSpaceShortcuts(shown: 0, used: true))
    }
}
