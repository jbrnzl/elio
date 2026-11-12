import Foundation
import Testing
import WebKit
@testable import Elio

// Closed by the user, a pin goes back to the page it keeps; put to sleep by Elio, it keeps where the user was.
@MainActor
@Suite(.serialized)
struct PinResetTests {
    private let home = URL(string: "https://mail.test/inbox")!
    private let away = URL(string: "https://mail.test/message/42")!

    private func store(renamed: Bool = false, homeTitle: String? = "Boîte de réception") -> (Store, UUID) {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ElioTests-pins-\(UUID().uuidString)", directoryHint: .isDirectory)
        let store = Store(folder: folder, live: false)
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        store.library.configurations[nil] = configuration
        var pin = Fil(title: renamed ? "Mon mail" : "Re: devis", currentURL: nil, kind: .pin, homeURL: home)
        pin.renamed = renamed
        pin.homeTitle = homeTitle
        let other = Fil(title: "Autre", currentURL: nil)
        store.fils = [pin, other]
        for fil in store.fils { _ = store.session(for: fil.id) }
        store.fils[0].currentURL = away
        store.activeID = pin.id
        return (store, pin.id)
    }

    private func wakeFile(_ store: Store, _ id: UUID) -> Bool {
        FileManager.default.fileExists(atPath: store.folder.appending(path: "wake/\(id.uuidString).plist").path())
    }

    @Test func closingAPinTakesItBackHome() throws {
        let (store, id) = store()
        defer { try? FileManager.default.removeItem(at: store.folder) }
        store.closeActive()
        let pin = try #require(store.fils.first { $0.id == id })
        #expect(pin.currentURL == home)
        #expect(pin.title == "Boîte de réception")
        #expect(!isAwayFromHome(pin))
        #expect(!pin.archived)
        #expect(store.sessions[id] == nil)
        #expect(store.wakeStates[id] == nil)
        #expect(!wakeFile(store, id))
        #expect(store.savedWakeState(id) == nil)
    }

    @Test func sleepingFromTheMenuTakesItBackHomeToo() throws {
        let (store, id) = store()
        defer { try? FileManager.default.removeItem(at: store.folder) }
        store.activeID = store.fils[1].id
        store.archive(id)
        #expect(store.fils[0].currentURL == home)
        #expect(store.fils[0].title == "Boîte de réception")
        #expect(store.wakeStates[id] == nil)
    }

    @Test func aNameGivenByHandStays() {
        let (store, id) = store(renamed: true)
        defer { try? FileManager.default.removeItem(at: store.folder) }
        store.closeActive()
        #expect(store.fils.first { $0.id == id }?.title == "Mon mail")
        #expect(store.fils.first { $0.id == id }?.currentURL == home)
    }

    @Test func memoryPressureKeepsWhereTheUserWas() async {
        let (store, id) = store()
        defer { try? FileManager.default.removeItem(at: store.folder) }
        store.activeID = store.fils[1].id
        await store.relieveMemory(critical: true)
        #expect(store.sessions[id] == nil)
        #expect(store.fils[0].currentURL == away)
        #expect(store.fils[0].title == "Re: devis")
        #expect(store.wakeStates[id] != nil)
        #expect(wakeFile(store, id))
    }

    // Pins saved before the pinned title was kept: the title last seen on the pinned page, else its host.
    @Test func olderPinsFindTheirPinnedTitle() {
        let (store, id) = store(homeTitle: nil)
        defer { try? FileManager.default.removeItem(at: store.folder) }
        #expect(store.pinnedTitle(of: store.fils[0]) == "mail.test")
        store.fils[0].visits = [Visit(url: URL(string: "https://mail.test/inbox/")!, title: "Inbox (3)", date: .now),
                                Visit(url: away, title: "Re: devis", date: .now)]
        store.closeActive()
        #expect(store.fils.first { $0.id == id }?.title == "Inbox (3)")
    }

    @Test func replacingThePinnedAddressKeepsTheCurrentPage() throws {
        let (store, id) = store()
        defer { try? FileManager.default.removeItem(at: store.folder) }
        store.replacePinnedURL(id)
        #expect(store.fils[0].homeURL == away)
        #expect(store.fils[0].homeTitle == "Re: devis")
        #expect(!isAwayFromHome(store.fils[0]))
        store.closeActive()
        #expect(store.fils[0].currentURL == away)
        #expect(store.fils[0].title == "Re: devis")
    }

    @Test func pinnedTitleIsSaved() throws {
        var pin = Fil(title: "Re: devis", currentURL: away, kind: .pin, homeURL: home)
        pin.homeTitle = "Boîte de réception"
        let decoded = try JSONDecoder().decode(Fil.self, from: JSONEncoder().encode(pin))
        #expect(decoded.homeTitle == "Boîte de réception")
    }
}
