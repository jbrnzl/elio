import Foundation
import Testing
import WebKit
@testable import Elio

@MainActor
struct UnpinTests {
    let store: Store
    let pin: Fil

    init() {
        store = Store(folder: FileManager.default.temporaryDirectory.appending(path: "ElioTests-missing-\(UUID().uuidString)"), live: false)
        var space = Space(name: "Perso")
        pin = Fil(title: "Mail", currentURL: URL(string: "about:blank"), kind: .pin, spaceID: space.id, homeURL: URL(string: "https://mail.example.com"))
        space.layout = [pin.id]
        store.spaces = [space]
        store.fils = [pin]
        store.activeSpaceID = space.id
    }

    @Test func aPinThatIsNotOpenJustLeavesTheSidebar() {
        store.unpin(pin.id)
        #expect(store.sidebarEntries.isEmpty && store.threads.isEmpty)
        #expect(store.fils.first?.archived == true)
        #expect(store.canReopen)
        store.undoSidebar()
        #expect(store.sidebarEntries.map(\.id) == [pin.id])
        #expect(store.fils.first?.kind == .pin && store.fils.first?.archived == false)
    }

    @Test func aPinThatIsOpenGoesOnAsAThread() {
        store.sessions[pin.id] = FilSession(filID: pin.id, configuration: WKWebViewConfiguration())
        store.awake.insert(pin.id)
        store.unpin(pin.id)
        #expect(store.sidebarEntries.isEmpty)
        #expect(store.threads.map(\.id) == [pin.id])
    }

    @Test func aWakingPageOnlyShowsAPictureOfItsOwnSize() {
        #expect(PageView.standsIn(CGSize(width: 1100, height: 700), for: CGSize(width: 1100, height: 700.5)))
        #expect(!PageView.standsIn(CGSize(width: 1000, height: 636), for: CGSize(width: 1100, height: 700)))
        #expect(!PageView.standsIn(CGSize(width: 1100, height: 700), for: CGSize(width: 860, height: 700)))
    }
}
