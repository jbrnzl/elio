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

    @Test func opensAndClosesOnAPage() {
        addSession()
        store.toggleFind()
        #expect(store.findShown)
        store.toggleFind()
        #expect(!store.findShown)
    }

    @Test func pressWithoutAPageDoesNotSwallowTheNextOne() {
        store.toggleFind()
        #expect(!store.findVisible)
        addSession()
        store.toggleFind()
        #expect(store.findShown)
    }

    @Test(arguments: [true, false])
    func pressOverTheFilsOrFriseDoesNotSwallowTheNextOne(fils: Bool) {
        addSession()
        if fils { store.showFils = true } else { store.showFrise = true }
        store.toggleFind()
        store.showFils = false
        store.showFrise = false
        store.toggleFind()
        #expect(store.findShown)
    }

    @Test func hiddenBarReopensOnTheNextPress() {
        addSession()
        store.toggleFind()
        store.showFils = true
        #expect(!store.findShown)
        store.toggleFind()
        store.showFils = false
        store.toggleFind()
        #expect(store.findShown)
    }
}
