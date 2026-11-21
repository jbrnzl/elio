import Foundation
import Testing
@testable import Elio

@MainActor
struct MiddleClickTests {
    let store: Store
    let space: Space
    let pin: Fil

    init() {
        store = Store(folder: FileManager.default.temporaryDirectory.appending(path: "ElioTests-middle-\(UUID().uuidString)"), live: false)
        var space = Space(name: "Perso")
        pin = Fil(title: "Pin", currentURL: URL(string: "about:blank"), kind: .pin, spaceID: space.id)
        space.layout = [pin.id]
        self.space = space
        store.spaces = [space]
        store.activeSpaceID = space.id
        store.fils = [pin]
    }

    @Test func aClosedPinLeavesTheSidebar() {
        store.middleClick(pin.id)
        #expect(store.sidebarEntries.isEmpty)
        #expect(store.fils.first?.kind == .thread)
        #expect(store.fils.first?.archived == true)
    }

    @Test func anOpenPinOnlyCloses() {
        store.awake.insert(pin.id)
        store.middleClick(pin.id)
        #expect(store.fils.first?.kind == .pin)
        #expect(store.spaces[0].layout == [pin.id])
    }
}
