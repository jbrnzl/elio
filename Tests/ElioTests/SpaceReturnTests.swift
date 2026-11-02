import Foundation
import Testing
@testable import Elio

@MainActor
struct SpaceReturnTests {
    private func store() -> Store {
        // A folder that does not exist: the store reads nothing and its saves fail quietly.
        let folder = FileManager.default.temporaryDirectory.appending(path: "ElioTests-missing-\(UUID().uuidString)")
        return Store(folder: folder, live: false)
    }

    @Test func spaceLeftWithoutFilComesBackEmpty() {
        let store = store()
        var work = Space(name: "Travail")
        let perso = Space(name: "Perso")
        var pin = Fil(title: "Mail", spaceID: work.id, homeURL: URL(string: "https://mail.example.com"))
        pin.kind = .pin
        work.layout = [pin.id]
        work.lastActiveID = pin.id
        store.spaces = [work, perso]
        store.fils = [pin]
        store.activeSpaceID = work.id
        store.activeID = nil

        store.switchSpace(to: perso.id)
        #expect(store.activeID == nil)
        store.switchSpace(to: work.id)
        #expect(store.activeID == nil)
        #expect(store.spaces[0].lastActiveID == nil)
    }
}
