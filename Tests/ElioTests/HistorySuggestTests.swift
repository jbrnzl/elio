import Foundation
import Testing
@testable import Elio

@MainActor
struct HistorySuggestTests {
    private let store: Store
    private let space = Space(name: "Perso")

    init() {
        store = Store(folder: FileManager.default.temporaryDirectory.appending(path: "ElioTests-missing-\(UUID().uuidString)"), live: false)
        store.spaces = [space]
        store.activeSpaceID = space.id
        let fil = Fil(title: "Swift", currentURL: URL(string: "https://swift.org"), spaceID: space.id)
        store.fils = [fil]
        store.activeID = fil.id
    }

    private func visit(_ address: String, _ title: String, daysAgo: Double = 0, times: Int = 1, archived: Bool = false) {
        let url = URL(string: address)!
        let date = Date.now.addingTimeInterval(-daysAgo * 86_400)
        var fil = Fil(title: title, currentURL: url, spaceID: space.id)
        fil.archived = archived
        fil.visits = [Visit(url: url, title: title, date: date)]
        store.fils.append(fil)
        for _ in 0..<times { store.history.append(HistoryEntry(filID: fil.id, url: url, title: title, date: date)) }
    }

    private var ranking: SiteRanking { SiteRanking(history: store.history, fils: store.fils) }

    private func open() {
        store.coucheVisible = true
        store.coucheMode = .normal
    }

    private func type(_ text: String) -> String? {
        let old = store.coucheQuery
        store.coucheQuery = text
        guard let suffix = store.completeCouche(after: old, typing: true) else { return nil }
        store.coucheQuery = text + suffix
        _ = store.completeCouche(after: text, typing: true)
        return suffix
    }

    @Test func frequencyBeatsASingleRecentVisit() {
        visit("https://gitlab.com", "GitLab", daysAgo: 0)
        visit("https://github.com", "GitHub", daysAgo: 2, times: 3)
        #expect(ranking.matching("git").map(\.site) == ["github.com", "gitlab.com"])
    }

    @Test func recencyBeatsAnOldRepeat() {
        visit("https://gitlab.com", "GitLab", daysAgo: 200, times: 3)
        visit("https://github.com", "GitHub", daysAgo: 1)
        #expect(ranking.matching("git").first?.site == "github.com")
    }

    @Test func oneRowPerSiteWithWwwFolded() {
        visit("https://www.github.com/a", "A")
        visit("https://github.com/b", "B", times: 2)
        let sites = ranking.matching("github")
        #expect(sites.map(\.site) == ["github.com"])
        #expect(sites.first?.url.absoluteString == "https://github.com/b")
    }

    @Test func archivedFilsCountAndDeletedOnesDoNot() {
        visit("https://github.com", "GitHub", archived: true)
        #expect(ranking.matching("gith").count == 1)
        store.delete(store.fils.last!.id)
        #expect(ranking.matching("gith").isEmpty)
    }

    @Test func atMostFiveSites() {
        for i in 0..<8 { visit("https://site\(i).example", "Site \(i)") }
        #expect(ranking.matching("site").count == 5)
    }

    @Test func completesTheSiteKeepingTheTypedCase() {
        visit("https://github.com/jbrnzl/elio", "Elio")
        #expect(ranking.completion(for: "gith") == "ub.com")
        #expect(ranking.completion(for: "GitH") == "ub.com")
        #expect(ranking.completion(for: "www.gith") == "ub.com")
        #expect(ranking.completion(for: "github.com/jb") == "rnzl/elio")
    }

    @Test(arguments: ["", "git hub", "zz", "github.com"])
    func noCompletion(typed: String) {
        visit("https://github.com", "GitHub")
        #expect(ranking.completion(for: typed) == nil)
    }

    @Test func typingCompletesAndDeletingDoesNot() {
        visit("https://github.com", "GitHub")
        open()
        #expect(type("gith") == "ub.com")
        #expect(store.coucheQuery == "github.com")
        #expect(store.coucheTyped == "gith")
        #expect(type("githu") == "b.com")
        store.coucheQuery = "githu"
        #expect(store.completeCouche(after: "github.com", typing: true) == nil)
        #expect(store.coucheCompletion == nil)
        store.coucheQuery = "gith"
        #expect(store.completeCouche(after: "githu", typing: true) == nil)
    }

    @Test func composingOrCodeChangesDoNotComplete() {
        visit("https://github.com", "GitHub")
        open()
        store.coucheQuery = "gith"
        #expect(store.completeCouche(after: "git", typing: false) == nil)
    }

    @Test func replacingTheEditedURLCompletes() {
        visit("https://github.com", "GitHub")
        store.activeSession?.webView.load(URLRequest(url: URL(string: "https://swift.org")!))
        store.editURL()
        let url = store.coucheQuery
        #expect(store.completeCouche(after: "", typing: true) == nil)
        store.coucheQuery = "g"
        #expect(store.completeCouche(after: url, typing: true) == "ithub.com")
    }

    @Test func enterAndTheFirstRowOpenTheCompletion() {
        visit("https://github.com", "GitHub")
        visit("https://gitlab.com/x", "GitLab")
        open()
        _ = type("gith")
        let rows = store.coucheRows
        #expect(rows.first?.id == "direct")
        #expect(rows.first?.detail?.hasPrefix("GitHub") == true)
        guard case .open(let text) = rows.first?.action else { Issue.record("no open"); return }
        #expect(text == "github.com")
        #expect(!rows.contains { $0.id == "site-github.com" })
    }

    @Test func sitesComeRightUnderTheFirstRow() {
        visit("https://swiftpackageindex.com", "Swift Package Index")
        open()
        store.coucheQuery = "swiftp"
        let rows = store.coucheRows
        #expect(rows.first?.id == "direct")
        #expect(rows.dropFirst().first?.id == "site-swiftpackageindex.com")
        store.coucheMode = .newFil
        guard case .newFil(let text) = store.coucheRows.dropFirst().first?.action else { Issue.record("no new fil"); return }
        #expect(text == "https://swiftpackageindex.com")
    }

    @Test func bangStillWinsTab() {
        visit("https://youtube.com", "YouTube")
        open()
        #expect(type("you") == "tube.com")
        #expect(Bang.matching(store.coucheTyped)?.id == "youtube")
        let rows = store.coucheRows
        #expect(rows.first?.id == "direct")
        #expect(rows.contains { $0.id == "bang-youtube" })
    }

    @Test func activeBangNeverCompletes() {
        visit("https://github.com", "GitHub")
        open()
        store.activateBang(Bang.matching("you")!)
        store.coucheQuery = "gith"
        #expect(store.completeCouche(after: "", typing: true) == nil)
    }
}
