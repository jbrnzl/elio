import Foundation
import Testing
import WebKit
@testable import Elio

@MainActor
struct ClosedFolderTests {
    let store: Store
    let home = Space(name: "Perso")
    let work: Space
    let thread: Fil, tucked: Fil, other: Fil

    init() {
        store = Store(folder: FileManager.default.temporaryDirectory.appending(path: "ElioTests-missing-\(UUID().uuidString)"), live: false)
        var work = Space(name: "Travail")
        let folder = Folder(name: "Outils", spaceID: work.id)
        work.layout = [folder.id]
        self.work = work
        thread = Fil(title: "Fil", currentURL: URL(string: "about:blank"), spaceID: work.id)
        tucked = Fil(title: "Rangé", currentURL: URL(string: "about:blank"), kind: .pin, spaceID: work.id, folderID: folder.id)
        other = Fil(title: "Autre", currentURL: URL(string: "about:blank"), kind: .pin, spaceID: work.id, folderID: folder.id)
        store.spaces = [home, work]
        store.folders = [folder]
        store.fils = [thread, tucked, other]
        store.activeSpaceID = work.id
        // Ready-made pages, so nothing reaches the keychain the real configuration uses.
        for fil in [thread, tucked] {
            store.sessions[fil.id] = FilSession(filID: fil.id, configuration: WKWebViewConfiguration())
            store.awake.insert(fil.id)
        }
        store.library.register(store)
        store.activate(thread.id)
    }

    @Test func aClosedFolderShowsItsOpenPinsAndThePinOnThePage() {
        let folder = store.folders[0]
        let pins = store.fils.filter { $0.folderID == folder.id }
        #expect(store.shown(pins, in: folder).map(\.id) == [tucked.id])
        store.awake.remove(tucked.id)
        #expect(store.shown(pins, in: folder).isEmpty)
        store.activeID = other.id
        #expect(store.shown(pins, in: folder).map(\.id) == [other.id])
        store.toggleFolder(folder.id)
        #expect(store.shown(pins, in: store.folders[0]).map(\.id) == [tucked.id, other.id])
    }

    @Test func aPinOpenedFromAnotherSpaceShowsUnderItsClosedFolder() {
        store.switchSpace(to: home.id)
        store.activate(tucked.id)
        #expect(store.activeSpaceID == work.id)
        #expect(store.shownItems.contains { $0.id == tucked.id })
    }

    @Test func thePinOpenInAClosedFolderIsInTheCycle() {
        store.activate(tucked.id)
        store.activate(thread.id)
        store.cycleFils(backwards: false, holding: true)
        #expect(store.switcher?.order == [thread.id, tucked.id])
    }

    @Test func aSpaceComesBackToItsPinInAClosedFolder() {
        store.activate(tucked.id)
        store.switchSpace(to: home.id)
        #expect(store.activeID == nil)
        store.switchSpace(to: work.id)
        #expect(store.activeID == tucked.id)
    }
}
