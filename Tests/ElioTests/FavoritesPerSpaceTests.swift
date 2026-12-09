import Foundation
import Testing
import WebKit
@testable import Elio

@MainActor
struct FavoritesPerSpaceTests {
    let store: Store
    let here = Space(name: "Perso", emoji: "🪐")
    let there = Space(name: "Travail", emoji: "💼")
    let mail: Fil, agenda: Fil

    init() {
        store = Store(folder: FileManager.default.temporaryDirectory.appending(path: "ElioTests-missing-\(UUID().uuidString)"), live: false)
        mail = Fil(title: "Mail", currentURL: URL(string: "about:blank"), kind: .pin, spaceID: here.id)
        agenda = Fil(title: "Agenda", currentURL: URL(string: "about:blank"), kind: .pin, spaceID: there.id)
        var here = here, there = there
        here.layout = [mail.id]
        there.layout = [agenda.id]
        store.spaces = [here, there]
        store.fils = [mail, agenda]
        store.activeSpaceID = here.id
        for fil in store.fils { store.sessions[fil.id] = FilSession(filID: fil.id, configuration: WKWebViewConfiguration()) }
        store.library.register(store)
    }

    private var favorites: [UUID] { store.favorites.map(\.id) }

    @Test func aNewFavoriteShowsOnlyInItsSpace() {
        store.toggleFavorite(mail.id)
        #expect(favorites == [mail.id])
        store.switchSpace(to: there.id)
        #expect(favorites.isEmpty)
    }

    @Test func everywhereShowsItInEverySpaceAndOffKeepsItWhereYouAre() {
        store.toggleFavorite(mail.id)
        store.toggleEverywhere(mail.id)
        store.switchSpace(to: there.id)
        #expect(favorites == [mail.id])
        store.toggleEverywhere(mail.id)
        #expect(store.fils.first { $0.id == mail.id }?.spaceID == there.id)
        store.switchSpace(to: here.id)
        #expect(favorites.isEmpty)
    }

    @Test func favoritesFromBeforeStayInEverySpace() throws {
        let saved = #"{"id":"\#(UUID().uuidString)","title":"Mail","kind":"pin","isFavorite":true,"spaceID":"\#(here.id.uuidString)"}"#
        let fil = try JSONDecoder().decode(Fil.self, from: Data(saved.utf8))
        #expect(fil.inEverySpace)
        let fresh = try JSONDecoder().decode(Fil.self, from: JSONEncoder().encode(Fil(title: "Mail", kind: .pin, isFavorite: true)))
        #expect(!fresh.inEverySpace)
    }

    @Test func deletingASpaceTakesItsFavoritesButNotTheSharedOnes() {
        store.toggleFavorite(agenda.id)
        store.toggleFavorite(mail.id)
        store.toggleEverywhere(mail.id)
        store.fils[store.fils.firstIndex { $0.id == mail.id }!].spaceID = there.id
        store.deleteSpace(there.id)
        #expect(store.fils.map(\.id) == [mail.id])
        #expect(favorites == [mail.id])
    }

    @Test func activatingAFavoriteOfAnotherSpaceGoesThere() {
        store.toggleFavorite(mail.id)
        store.switchSpace(to: there.id)
        store.activate(mail.id)
        #expect(store.activeSpaceID == here.id)
    }

    @Test func undoBringsTheSharingBack() {
        store.toggleFavorite(mail.id)
        store.toggleEverywhere(mail.id)
        store.undoSidebar()
        #expect(store.fils.first { $0.id == mail.id }?.inEverySpace == false)
    }
}
