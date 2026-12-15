import Foundation
import Testing
import WebKit
@testable import Elio

@MainActor
struct CloseSpaceTests {
    let store: Store
    let perso = Space(name: "Perso")
    let work = Space(name: "Travail", emoji: "💼")
    let folder: Folder
    let pin: Fil, filed: Fil, thread: Fil, favorite: Fil, elsewhere: Fil

    init() {
        store = Store(folder: FileManager.default.temporaryDirectory.appending(path: "ElioTests-missing-\(UUID().uuidString)"), live: false)
        folder = Folder(name: "Projets", spaceID: work.id)
        var pin = Fil(title: "Agenda", currentURL: URL(string: "about:blank"), spaceID: work.id)
        pin.kind = .pin
        var filed = Fil(title: "Tickets", currentURL: URL(string: "about:blank"), spaceID: work.id)
        filed.kind = .pin
        filed.folderID = folder.id
        var favorite = Fil(title: "Mail", currentURL: URL(string: "about:blank"), spaceID: work.id)
        favorite.kind = .pin
        favorite.isFavorite = true
        self.pin = pin
        self.filed = filed
        self.favorite = favorite
        thread = Fil(title: "Compte rendu", currentURL: URL(string: "about:blank"), spaceID: work.id)
        elsewhere = Fil(title: "Recette", currentURL: URL(string: "about:blank"), spaceID: perso.id)
        var work = work
        work.layout = [pin.id, folder.id]
        store.spaces = [perso, work]
        store.folders = [folder]
        store.fils = [thread, elsewhere, pin, filed, favorite]
        store.activeSpaceID = work.id
        // Ready-made pages, so nothing reaches the keychain the real configuration uses.
        for fil in store.fils { store.sessions[fil.id] = FilSession(filID: fil.id, configuration: WKWebViewConfiguration()) }
        store.awake = Set(store.fils.map(\.id))
        store.library.register(store)
    }

    private func archived(_ fil: Fil) -> Bool { store.fils.first { $0.id == fil.id }?.archived ?? false }

    @Test func everythingInTheSpaceGoesButTheSpaceStays() {
        #expect(store.closableFils(in: work.id).count == 3)
        store.activate(thread.id)
        store.closeSpace(work.id)
        #expect(archived(pin) && archived(filed) && archived(thread))
        #expect(!archived(favorite) && !archived(elsewhere))
        #expect(store.spaces.count == 2 && store.spaces[1].layout == [pin.id])
        #expect(store.sidebarEntries.isEmpty && store.threads.isEmpty)
        #expect(store.activeID == nil)
        #expect(store.sessions[thread.id] == nil && store.sessions[elsewhere.id] != nil)
        #expect(store.toast?.text == "Les 3 onglets de Travail sont fermés.")
    }

    @Test func rouvrirBringsItAllBack() {
        store.closeSpace(work.id)
        store.toast?.action?()
        #expect(!archived(pin) && !archived(filed) && !archived(thread))
        #expect(store.spaces[1].layout == [pin.id, folder.id])
        #expect(store.sidebarEntries.count == 2)
    }

    @Test func undoReopensOneFilWithItsFolder() {
        store.closeSpace(work.id)
        #expect(store.canReopen)
        for fil in store.fils { store.sessions[fil.id] = store.sessions[fil.id] ?? FilSession(filID: fil.id, configuration: WKWebViewConfiguration()) }
        store.reopenClosed()
        #expect(!archived(filed))
        #expect(store.spaces[1].layout.contains(folder.id))
    }

    @Test func otherWindowsLetGoOfIt() {
        let window = Store(library: store.library, live: false)
        store.library.register(window)
        window.activeSpaceID = work.id
        window.activate(pin.id)
        window.splits[work.id] = Split(otherID: thread.id, otherOnLeft: false)
        store.closeSpace(work.id)
        #expect(window.activeID == nil)
        #expect(window.splits[work.id] == nil)
    }

    @Test func anEmptySpaceHasNothingToClose() {
        store.closeSpace(perso.id)
        store.closeSpace(perso.id)
        #expect(store.closableFils(in: perso.id).isEmpty)
        #expect(archived(elsewhere))
        let before = store.toast?.text
        store.closeSpace(perso.id)
        #expect(store.toast?.text == before)
    }
}
