import Foundation
import Testing
import WebKit
@testable import Elio

@MainActor
struct TabSwitcherTests {
    let store: Store
    let space = Space(name: "Perso", emoji: "🪐")
    let a: Fil, b: Fil, c: Fil, asleep: Fil, elsewhere: Fil

    init() {
        store = Store(folder: FileManager.default.temporaryDirectory.appending(path: "ElioTests-missing-\(UUID().uuidString)"), live: false)
        let other = Space(name: "Travail", emoji: "💼")
        a = Fil(title: "A", currentURL: URL(string: "about:blank"), spaceID: space.id)
        b = Fil(title: "B", currentURL: URL(string: "about:blank"), spaceID: space.id)
        c = Fil(title: "C", currentURL: URL(string: "about:blank"), spaceID: space.id)
        asleep = Fil(title: "Endormi", currentURL: URL(string: "about:blank"), spaceID: space.id)
        elsewhere = Fil(title: "Ailleurs", currentURL: URL(string: "about:blank"), spaceID: other.id)
        store.spaces = [space, other]
        store.fils = [a, b, c, asleep, elsewhere]
        store.activeSpaceID = space.id
        // Ready-made pages, so nothing reaches the keychain the real configuration uses.
        for fil in [a, b, c, elsewhere] {
            store.sessions[fil.id] = FilSession(filID: fil.id, configuration: WKWebViewConfiguration())
            store.awake.insert(fil.id)
        }
        store.library.register(store)
        store.activate(c.id)
        store.activate(b.id)
        store.activate(a.id)
    }

    @Test func loadedFilsOfEverySpaceMostRecentFirst() {
        store.cycleFils(backwards: false, holding: true)
        #expect(store.switcher?.order == [a.id, b.id, c.id, elsewhere.id])
    }

    @Test func aFilOfAnotherSpaceTakesYouThere() {
        store.cycleFils(backwards: true, holding: true)
        store.endCycle()
        #expect(store.activeID == elsewhere.id)
        #expect(store.activeSpaceID == elsewhere.spaceID)
    }

    @Test func steppingMovesTheHighlightWithoutSwitching() {
        store.cycleFils(backwards: false, holding: true)
        #expect(store.switcher?.highlighted == b.id)
        store.stepSwitcher(1)
        store.stepSwitcher(1)
        store.stepSwitcher(1)
        #expect(store.switcher?.highlighted == a.id)
        store.stepSwitcher(-1)
        #expect(store.switcher?.highlighted == elsewhere.id)
        #expect(store.activeID == a.id)
    }

    @Test func releasingGoesToTheHighlightedFil() {
        store.cycleFils(backwards: false, holding: true)
        store.stepSwitcher(1)
        store.endCycle()
        #expect(store.activeID == c.id)
        #expect(store.switcher == nil)
        #expect(store.recentFils.first == c.id)
    }

    @Test func escapeStaysOnTheCurrentFil() {
        store.cycleFils(backwards: true, holding: true)
        store.cancelCycle()
        #expect(store.activeID == a.id)
        #expect(store.switcher == nil)
    }

    @Test func aQuickPressSwitchesStraightAway() {
        store.cycleFils(backwards: false, holding: false)
        #expect(store.activeID == b.id)
        #expect(store.switcher == nil)
        store.cycleFils(backwards: false, holding: false)
        #expect(store.activeID == a.id)
    }

    @Test func aClickedCardIsTheOneSwitchedTo() {
        store.cycleFils(backwards: false, holding: true)
        store.highlight(c.id)
        store.endCycle()
        #expect(store.activeID == c.id)
    }

    @Test func switchingElsewhereDropsThePreview() {
        store.cycleFils(backwards: false, holding: true)
        store.activate(c.id)
        #expect(store.switcher == nil)
    }
}
