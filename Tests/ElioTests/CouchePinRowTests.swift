import Foundation
import Testing
@testable import Elio

@MainActor
struct CouchePinRowTests {
    private let store: Store
    private let space = Space(name: "Pro", emoji: "💼")

    init() {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ElioTests-missing-\(UUID().uuidString)")
        store = Store(folder: folder, live: false)
        store.spaces = [space]
        store.activeSpaceID = space.id
    }

    private func row(for fil: Fil, query: String) -> CoucheRow? {
        store.coucheMode = .normal
        store.coucheQuery = query
        return store.coucheRows.first { $0.id == "f-\(fil.id)" }
    }

    // The pin kept its bank page, then browsed to Instagram: the row speaks of the page it shows.
    @Test func pinAwayFromHomeShowsItsCurrentPage() {
        let instagram = URL(string: "https://www.instagram.com/")!
        var pin = Fil(title: "Instagram", currentURL: instagram, kind: .pin, spaceID: space.id,
                      homeURL: URL(string: "https://ind.millenniumbcp.pt/")!, homeTitle: "Millennium")
        pin.visits = [Visit(url: instagram, title: "Instagram", date: .now)]
        store.fils = [pin]
        let row = row(for: pin, query: "insta")
        #expect(row?.title == "Instagram")
        #expect(row?.detail == "www.instagram.com · 💼 Pro")
        #expect(row?.site == instagram)
        #expect(row?.badge == "Épingle")
    }

    @Test func favoriteIsTaggedFavori() {
        let search = URL(string: "https://www.google.com/search?q=instagram")!
        let favorite = Fil(title: "instagram - Recherche Google", currentURL: search, kind: .pin,
                           homeURL: URL(string: "https://inforestudante.cespu.pt/")!, isFavorite: true)
        store.fils = [favorite]
        let row = row(for: favorite, query: "insta")
        #expect(row?.detail == "www.google.com")
        #expect(row?.site == search)
        #expect(row?.badge == "Favori")
    }

    @Test func pinAtHomeKeepsItsHome() {
        let home = URL(string: "https://mail.example.com/")!
        let pin = Fil(title: "Mail", currentURL: home, kind: .pin, spaceID: space.id, homeURL: home)
        store.fils = [pin]
        let row = row(for: pin, query: "mail")
        #expect(row?.detail == "mail.example.com · 💼 Pro")
        #expect(row?.site == home)
    }

    @Test func asleepPinWithoutCurrentPageUsesItsHome() {
        let home = URL(string: "https://mail.example.com/")!
        let pin = Fil(title: "Mail", kind: .pin, spaceID: space.id, homeURL: home)
        store.fils = [pin]
        let row = row(for: pin, query: "mail")
        #expect(row?.detail == "mail.example.com · 💼 Pro")
        #expect(row?.site == home)
    }
}
