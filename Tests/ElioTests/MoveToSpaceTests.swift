import Foundation
import Testing
import WebKit
@testable import Elio

@MainActor
struct MoveToSpaceTests {
    let store: Store
    let here = Space(name: "Perso", emoji: "🪐")
    var there = Space(name: "Travail", emoji: "💼")
    let pin: Fil, thread: Fil, other: Fil, theirPin: Fil, theirThread: Fil

    init() {
        store = Store(folder: FileManager.default.temporaryDirectory.appending(path: "ElioTests-missing-\(UUID().uuidString)"), live: false)
        var pin = Fil(title: "Mail", currentURL: URL(string: "about:blank"), spaceID: here.id)
        pin.kind = .pin
        var theirPin = Fil(title: "Agenda", currentURL: URL(string: "about:blank"), spaceID: there.id)
        theirPin.kind = .pin
        self.pin = pin
        self.theirPin = theirPin
        thread = Fil(title: "Recette", currentURL: URL(string: "about:blank"), spaceID: here.id)
        other = Fil(title: "Météo", currentURL: URL(string: "about:blank"), spaceID: here.id)
        theirThread = Fil(title: "Compte rendu", currentURL: URL(string: "about:blank"), spaceID: there.id)
        var here = here
        here.layout = [pin.id]
        there.layout = [theirPin.id]
        store.spaces = [here, there]
        store.fils = [theirThread, thread, other, pin, theirPin]
        store.activeSpaceID = here.id
        // Ready-made pages, so nothing reaches the keychain the real configuration uses.
        for fil in store.fils { store.sessions[fil.id] = FilSession(filID: fil.id, configuration: WKWebViewConfiguration()) }
        store.library.register(store)
    }

    @Test func aPinGoesToTheEndOfThePinsThere() {
        store.move(pin.id, toSpace: there.id)
        #expect(store.spaces[1].layout == [theirPin.id, pin.id])
        #expect(store.spaces[0].layout.isEmpty)
        #expect(store.toast?.text == "Déplacé vers 💼 Travail")
    }

    @Test func aThreadGoesToTheTopOfTheFilsThere() {
        store.move(thread.id, toSpace: there.id)
        let theirs = store.fils.filter { $0.kind == .thread && $0.spaceID == there.id }.map(\.id)
        #expect(theirs == [thread.id, theirThread.id])
    }

    @Test func aFavoriteStaysOneThere() {
        store.toggleFavorite(other.id)
        store.move(other.id, toSpace: there.id)
        let moved = store.fils.first { $0.id == other.id }
        #expect(moved?.isFavorite == true && moved?.spaceID == there.id)
        #expect(store.spaces[1].layout == [theirPin.id])
        #expect(store.favorites.isEmpty)
    }

    @Test func thePageStaysOpenUnlessTheProfileChanges() {
        store.move(thread.id, toSpace: there.id)
        #expect(store.sessions[thread.id] != nil)
        store.spaces[0].profileID = UUID()
        store.move(other.id, toSpace: there.id)
        #expect(store.sessions[other.id] == nil)
    }

    @Test func theWindowShowingItFallsBackInItsOwnSpace() {
        let window = Store(library: store.library, live: false)
        store.library.register(window)
        window.activeSpaceID = here.id
        store.activate(other.id)
        store.activate(thread.id)
        window.activate(other.id)
        store.move(other.id, toSpace: there.id)
        #expect(window.activeID != other.id)
        #expect(window.activeID.map { id in store.fils.first { $0.id == id }?.spaceID } == here.id)
    }

    @Test func droppingInAPlaceOfTheOtherSpaceCountsAsAMove() {
        store.moveFil(thread.id, nextTo: theirThread.id, after: true)
        store.arrived(thread.id, from: here.id, profile: nil)
        #expect(store.toast?.text == "Déplacé vers 💼 Travail")
    }

    @Test func itsOwnSpaceChangesNothing() {
        store.move(thread.id, toSpace: here.id)
        #expect(store.toast == nil)
    }
}
