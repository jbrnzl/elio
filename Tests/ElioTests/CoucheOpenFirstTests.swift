import Foundation
import Testing
@testable import Elio

@MainActor
struct CoucheOpenFirstTests {
    private let store: Store
    private let space = Space(name: "Perso")

    init() {
        store = Store(folder: FileManager.default.temporaryDirectory.appending(path: "ElioTests-missing-\(UUID().uuidString)"), live: false)
        store.spaces = [space]
        store.activeSpaceID = space.id
        let active = Fil(title: "Accueil", currentURL: URL(string: "https://swift.org"), spaceID: space.id)
        store.fils = [active]
        store.activeID = active.id
        store.coucheVisible = true
    }

    @discardableResult
    private func fil(_ title: String, _ address: String, archived: Bool = false) -> Fil {
        var fil = Fil(title: title, currentURL: URL(string: address), spaceID: space.id)
        fil.archived = archived
        store.fils.append(fil)
        return fil
    }

    private func history(_ address: String, _ title: String, times: Int = 5) {
        let url = URL(string: address)!
        for _ in 0..<times { store.history.append(HistoryEntry(filID: store.activeID!, url: url, title: title, date: .now)) }
    }

    private func type(_ text: String) {
        let old = store.coucheQuery
        store.coucheQuery = text
        if let suffix = store.completeCouche(after: old, typing: true) {
            store.coucheQuery = text + suffix
            _ = store.completeCouche(after: text, typing: true)
        }
    }

    @Test(arguments: ["gith", "GitH", "www.git", "jbr"])
    func openFilStartingWithTheTextComesFirst(typed: String) {
        let open = fil("jbrnzl/elio", "https://github.com/jbrnzl/elio")
        store.coucheQuery = typed
        let first = store.coucheRows.first
        #expect(first?.id == "f-\(open.id)")
        guard case .fil(let id) = first?.action else { Issue.record("not a fil"); return }
        #expect(id == open.id)
    }

    @Test func titleStartBeatsTheHistorySiteAndItsCompletion() {
        let open = fil("Elio", "https://github.com/jbrnzl/elio")
        history("https://elio.app", "Elio")
        type("eli")
        #expect(store.coucheQuery == "eli")
        #expect(store.coucheRows.first?.id == "f-\(open.id)")
    }

    @Test func completionFollowsTheOpenFilSite() {
        let open = fil("Pull requests", "https://github.com/pulls")
        history("https://gitlab.com", "GitLab", times: 20)
        type("git")
        #expect(store.coucheQuery == "github.com")
        #expect(store.coucheRows.first?.id == "f-\(open.id)")
    }

    @Test func inANewFilEnterStillSwitches() {
        let open = fil("Calendrier", "https://calendar.example")
        store.coucheMode = .newFil
        store.coucheQuery = "cal"
        guard case .fil(let id) = store.coucheRows.first?.action else { Issue.record("not a fil"); return }
        #expect(id == open.id)
    }

    @Test(arguments: ["e", "elio swift", "github.com/jbrnzl", "rnzl"])
    func weakerMatchesStayBelowTheSearch(typed: String) {
        fil("Elio", "https://github.com/jbrnzl/elio")
        store.coucheQuery = typed
        #expect(store.coucheRows.first?.id != nil && store.coucheRows.first?.id.hasPrefix("f-") == false)
    }

    @Test func archivedAndActiveFilsDoNotJumpAhead() {
        fil("GitHub", "https://github.com", archived: true)
        store.fils[0].title = "GitHub actif"
        store.coucheQuery = "git"
        #expect(store.coucheRows.first?.id == "direct")
    }

    @Test func noOpenFilKeepsTheHistoryCompletion() {
        history("https://gitlab.com", "GitLab")
        type("gitl")
        #expect(store.coucheQuery == "gitlab.com")
        #expect(store.coucheRows.first?.id == "direct")
    }
}
