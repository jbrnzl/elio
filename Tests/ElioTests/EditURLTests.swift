import Foundation
import Testing
@testable import Elio

@MainActor
struct EditURLTests {
    private let store: Store

    init() {
        store = Store(folder: FileManager.default.temporaryDirectory.appending(path: "ElioTests-missing-\(UUID().uuidString)"), live: false)
        let space = Space(name: "Perso")
        let fil = Fil(title: "Swift", currentURL: URL(string: "https://swift.org/documentation"), spaceID: space.id)
        store.spaces = [space]
        store.activeSpaceID = space.id
        store.fils = [fil]
        store.activeID = fil.id
    }

    private func firstAction() -> String? {
        guard case .open(let text) = store.coucheRows.first?.action else { return nil }
        return text
    }

    @Test func showsThePageURLAsText() {
        store.editURL()
        #expect(store.coucheVisible)
        #expect(store.coucheMode == .normal)
        #expect(store.coucheQuery == "https://swift.org/documentation")
        #expect(store.prefilledQuery == store.coucheQuery)
        #expect(firstAction() == "https://swift.org/documentation")
    }

    @Test func enterOpensTheEditedURLInThisFil() {
        store.editURL()
        store.coucheQuery = "https://swift.org/blog"
        #expect(store.coucheRows.first?.id == "direct")
        #expect(firstAction() == "https://swift.org/blog")
    }

    @Test func secondPressCloses() {
        store.editURL()
        store.editURL()
        #expect(!store.coucheVisible)
    }

    @Test func intentLayerStaysEmpty() {
        store.editURL()
        store.closeCouche()
        store.toggleCouche()
        #expect(store.coucheQuery.isEmpty)
        #expect(store.prefilledQuery == nil)
    }
}
