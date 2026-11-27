import Foundation
import Testing
import WebKit
@testable import Elio

@MainActor
@Suite(.serialized)
struct DuplicateTests {
    private let pages = WakeStateTests.Pages()

    private func store() -> Store {
        let store = Store(library: Library(private: ()), live: false)
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.setURLSchemeHandler(pages, forURLScheme: "elio-test")
        store.library.configurations[nil] = configuration
        return store
    }

    private func until(_ condition: () -> Bool) async {
        for _ in 0..<100 where !condition() { try? await Task.sleep(for: .milliseconds(50)) }
    }

    // Pages load only once the content blocker is ready, which tests never reach: the history part is WakeStateTests'.
    @Test func aThreadsCopyOpensUnderItInItsOwnPage() throws {
        let store = store()
        let space = store.activeSpaceID
        let first = Fil(title: "Un", currentURL: URL(string: "elio-test://site/two"), spaceID: space)
        let other = Fil(title: "Autre", currentURL: nil, spaceID: space)
        store.fils = [first, other]
        store.activate(first.id)

        let id = try #require(store.duplicate(first.id))
        #expect(store.fils.map(\.id) == [first.id, id, other.id])
        #expect(store.activeID == id)
        let copy = try #require(store.fils.first { $0.id == id })
        #expect(copy.kind == .thread && copy.spaceID == space && copy.currentURL?.path == "/two" && copy.title == "Un")
        #expect(store.sessions[id] != nil && store.sessions[id]?.webView !== store.sessions[first.id]?.webView)
    }

    @Test func aSleepingFilsCopyWakesWithItsHistory() throws {
        let store = store()
        let first = Fil(title: "Un", currentURL: URL(string: "elio-test://site/two"), spaceID: store.activeSpaceID)
        store.fils = [first]
        let state = Data("history".utf8)
        store.wakeStates[first.id] = state
        let id = try #require(store.duplicateFil(first.id))
        #expect(store.wakeStates[id] as? Data == state)
        #expect(store.wakeStates[first.id] as? Data == state)
    }

    @Test func aPinsCopyIsTheFirstThreadAtItsCurrentPage() throws {
        let store = store()
        let space = store.activeSpaceID
        let thread = Fil(title: "Fil", currentURL: nil, spaceID: space)
        let pin = Fil(title: "Mail", currentURL: URL(string: "elio-test://mail/message"), kind: .pin, spaceID: space,
                      homeURL: URL(string: "elio-test://mail/inbox"))
        store.fils = [thread, pin]
        let id = try #require(store.duplicate(pin.id))
        let copy = try #require(store.fils.first { $0.id == id })
        #expect(copy.kind == .thread && copy.homeURL == nil && copy.currentURL?.path == "/message")
        #expect(store.threads.first?.id == id)
        #expect(store.fils.first { $0.id == pin.id }?.kind == .pin)
    }

    @Test func theCoucheOffersItWhenAsked() {
        let store = store()
        store.fils = [Fil(title: "Un", currentURL: URL(string: "elio-test://site/one"), spaceID: store.activeSpaceID)]
        store.activeID = store.fils[0].id
        #expect(store.duplicateRows("dupli").map(\.id) == ["duplicate"])
        #expect(store.duplicateRows("").isEmpty)
        #expect(store.duplicateRows("météo").isEmpty)
    }
}
