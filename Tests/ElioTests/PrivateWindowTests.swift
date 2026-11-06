import Foundation
import Testing
import WebKit
@testable import Elio

@MainActor
struct PrivateWindowTests {
    private func privateStore() -> Store {
        let store = Store(library: Library(private: ()), live: false)
        let space = Space(name: "Navigation privée")
        store.spaces = [space]
        store.activeSpaceID = space.id
        return store
    }

    @Test func pagesKeepNoWebsiteData() {
        let configuration = privateStore().configuration(for: nil)
        #expect(!configuration.websiteDataStore.isPersistent)
        #expect(configuration.webExtensionController == nil)
    }

    @Test func eachPrivateWindowHasItsOwnDataStore() {
        let a = privateStore().configuration(for: nil), b = privateStore().configuration(for: nil)
        #expect(a.websiteDataStore !== b.websiteDataStore)
    }

    @Test func itsFolderCannotBeWritten() {
        let store = privateStore()
        store.fils = [Fil(title: "Secret", currentURL: URL(string: "https://example.com"))]
        store.saveNow()
        #expect(!FileManager.default.fileExists(atPath: store.folder.path))
        #expect(store.library.extensions.contexts.isEmpty)
    }

    @Test func noPinsInAPrivateWindow() {
        let store = privateStore()
        let fil = Fil(title: "Page", currentURL: URL(string: "https://example.com"), spaceID: store.activeSpaceID)
        store.fils = [fil]
        store.togglePin(fil.id)
        store.toggleFavorite(fil.id)
        #expect(store.fils[0].kind == .thread)
        #expect(!store.fils[0].isFavorite)
        #expect(store.toast != nil)
    }

    @Test func closingDropsEverything() {
        let store = privateStore()
        let fil = Fil(title: "Page", currentURL: URL(string: "https://example.com"))
        store.fils = [fil]
        store.sessions[fil.id] = FilSession(filID: fil.id, configuration: store.configuration(for: nil))
        store.closePrivate()
        #expect(store.fils.isEmpty && store.sessions.isEmpty && store.library.configurations.isEmpty)
    }

    @Test func theCoucheOffersAPrivateWindow() {
        let store = Store(folder: FileManager.default.temporaryDirectory.appending(path: "ElioTests-missing-\(UUID().uuidString)"), live: false)
        for query in ["privé", "incognito", "navigation privee"] {
            store.coucheQuery = query
            #expect(store.coucheRows.first?.id == "private-window", "\(query)")
        }
    }
}
