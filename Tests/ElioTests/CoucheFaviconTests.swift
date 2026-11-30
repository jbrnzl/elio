import Foundation
import Testing
@testable import Elio

@MainActor
struct CoucheFaviconTests {
    private let store: Store
    private let space = Space(name: "Perso")

    init() {
        store = Store(folder: FileManager.default.temporaryDirectory.appending(path: "ElioTests-missing-\(UUID().uuidString)"), live: false)
        store.spaces = [space]
        store.activeSpaceID = space.id
        let active = Fil(title: "Accueil", currentURL: URL(string: "https://swift.org"), spaceID: space.id)
        store.fils = [active]
        store.activeID = active.id
        store.coucheVisible = true
    }

    @Test func historySitesCarryTheirAddress() {
        let url = URL(string: "https://github.com/jbrnzl/elio")!
        var fil = Fil(title: "Elio", currentURL: url, spaceID: space.id)
        fil.archived = true
        fil.visits = [Visit(url: url, title: "Elio", date: .now)]
        store.fils.append(fil)
        store.history.append(HistoryEntry(filID: fil.id, url: url, title: "Elio", date: .now))
        store.coucheQuery = "elio"
        #expect(store.coucheRows.first { $0.id == "site-github.com" }?.site == url)
    }

    @Test func openFilsAndPinsCarryTheirAddress() {
        let fil = Fil(title: "Docs Swift", currentURL: URL(string: "https://developer.apple.com/swift"), spaceID: space.id)
        var pin = Fil(title: "Docs agenda", currentURL: URL(string: "https://calendar.example/day"), spaceID: space.id)
        pin.kind = .pin
        pin.homeURL = URL(string: "https://calendar.example")
        store.fils += [fil, pin]
        store.coucheQuery = "docs"
        let rows = store.coucheRows
        #expect(rows.first { $0.id == "f-\(fil.id)" }?.site == fil.currentURL)
        #expect(rows.first { $0.id == "f-\(pin.id)" }?.site == pin.currentURL)
    }

    @Test func visitsCarryTheirAddressInANewFilToo() {
        let url = URL(string: "https://swift.org/blog")!
        store.fils[0].visits = [Visit(url: url, title: "Blog", date: .now)]
        store.coucheMode = .newFil
        #expect(store.coucheRows.first { $0.id.hasPrefix("v-") }?.site == url)
    }

    @Test func actionsKeepTheirSymbol() {
        store.coucheQuery = "swift"
        #expect(store.coucheRows.first?.site == nil)
    }
}
