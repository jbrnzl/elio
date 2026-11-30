import Foundation
import Testing
import WebKit
@testable import Elio

@MainActor
struct FindShortcutTests {
    private let store: Store

    init() {
        store = Store(folder: FileManager.default.temporaryDirectory.appending(path: "ElioTests-missing-\(UUID().uuidString)"), live: false)
        let space = Space(name: "Perso")
        let fil = Fil(title: "Swift", currentURL: URL(string: "https://swift.org"), spaceID: space.id)
        store.spaces = [space]
        store.activeSpaceID = space.id
        store.fils = [fil]
        store.activeID = fil.id
    }

    private func addSession() {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        store.sessions[store.activeID!] = FilSession(filID: store.activeID!, configuration: configuration)
    }

    @Test func pressingAgainKeepsTheBarOpenAndAsksForTheField() {
        addSession()
        store.openFind()
        #expect(store.findShown)
        let request = store.findFocusRequest
        store.openFind()
        #expect(store.findShown)
        #expect(store.findFocusRequest == request + 1)
        store.closeFind()
        #expect(!store.findShown)
    }

    @Test func pressWithoutAPageDoesNotSwallowTheNextOne() {
        store.openFind()
        #expect(!store.findVisible)
        addSession()
        store.openFind()
        #expect(store.findShown)
    }

    @Test(arguments: [true, false])
    func pressOverTheFilsOrFriseDoesNotSwallowTheNextOne(fils: Bool) {
        addSession()
        if fils { store.showFils = true } else { store.showFrise = true }
        store.openFind()
        #expect(!store.findVisible)
        store.showFils = false
        store.showFrise = false
        store.openFind()
        #expect(store.findShown)
    }

    @Test func hiddenBarShowsAgainOnTheNextPress() {
        addSession()
        store.openFind()
        store.showFils = true
        #expect(!store.findShown)
        store.openFind()
        store.showFils = false
        store.openFind()
        #expect(store.findShown)
    }

    @Test func findSearchesThePreviewInFront() {
        addSession()
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let preview = FilSession(filID: UUID(), configuration: configuration)
        store.peek = Peek(session: preview, sourceID: store.activeID!)
        store.openFind()
        #expect(store.findShown)
        #expect(store.navigatedSession === preview)
        store.closePeek()
        #expect(!store.findVisible)
    }
}
