import Foundation
import Testing
import WebKit
@testable import Elio

@MainActor
struct GitHubPRTests {
    private func fixture(_ name: String) -> URL {
        URL(filePath: #filePath).deletingLastPathComponent().appending(path: "Fixtures/\(name)")
    }

    @Test func aScopeIsAnOrganizationOrRepositories() {
        #expect(GitHubPRs.qualifiers(scope: "acme") == "org:acme")
        #expect(GitHubPRs.qualifiers(scope: " acme/web, acme/api ") == "repo:acme/web repo:acme/api")
    }

    @Test func mineAndToReviewWithoutDraftsFromSearch() throws {
        let parts = GitHubPRs.queries(scope: "acme").compactMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }
        #expect(parts.allSatisfy { $0.host == "github.com" && $0.path == "/search" })
        #expect(parts.map { $0.queryItems?.first { $0.name == "type" }?.value } == ["pullrequests", "pullrequests"])
        #expect(parts.map { $0.queryItems?.first { $0.name == "q" }?.value } == [
            "is:open is:pr archived:false draft:false author:@me org:acme",
            "is:open is:pr archived:false draft:false review-requested:@me org:acme"])
    }

    @Test func aListDrawnAfterTheLoadIsWaitedFor() async {
        let fetcher = GitHubPRFetcher()
        fetcher.override = fixture("github-search-late.html")
        let result = await fetcher.fetch(scope: "acme", dataStore: .nonPersistent())
        #expect(result == .prs([
            GitHubPR(key: "https://github.com/acme/web/pull/2517", url: URL(string: "https://github.com/acme/web/pull/2517")!, title: "Remove the stale config snapshot"),
            GitHubPR(key: "https://github.com/acme/api/pull/578", url: URL(string: "https://github.com/acme/api/pull/578")!, title: "Loosen frame checks"),
        ]))
    }

    @Test func aFailedRefreshIsShownOnTheFolder() async {
        let store = Store(folder: FileManager.default.temporaryDirectory.appending(path: "ElioTests-missing-\(UUID().uuidString)"), live: false)
        let space = Space(name: "Travail", emoji: "💼")
        let folder = Folder(name: "Pull requests", spaceID: space.id, source: .githubPRs(scope: "acme"))
        store.spaces = [space]
        store.folders = [folder]
        // A ready-made configuration, so nothing reaches the keychain the real one uses.
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        store.library.configurations[nil] = configuration
        store.library.prFetcher.override = fixture("missing.html")
        await store.refreshLiveFolder(folder.id)
        #expect(store.library.liveFolders[folder.id]?.failed == true)
        store.library.prFetcher.override = fixture("github-pulls.html")
        await store.refreshLiveFolder(folder.id)
        #expect(store.library.liveFolders[folder.id]?.failed == false)
        #expect(store.fils.filter { $0.folderID == folder.id }.count == 2)
    }

    @Test func aFolderDeletedWhileItsListsLoadGetsNoPin() async {
        let store = Store(folder: FileManager.default.temporaryDirectory.appending(path: "ElioTests-missing-\(UUID().uuidString)"), live: false)
        var space = Space(name: "Travail", emoji: "💼")
        let folder = Folder(name: "Pull requests", spaceID: space.id, source: .githubPRs(scope: "acme"))
        space.layout = [folder.id]
        store.spaces = [space]
        store.folders = [folder]
        // A ready-made configuration, so nothing reaches the keychain the real one uses.
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        store.library.configurations[nil] = configuration
        store.library.prFetcher.override = fixture("github-pulls.html")
        let refresh = Task { await store.refreshLiveFolder(folder.id) }
        while !store.library.syncingFolders.contains(folder.id) { await Task.yield() }
        store.deleteFolder(folder.id)
        await refresh.value
        #expect(store.fils.isEmpty)
        #expect(store.library.liveFolders[folder.id] == nil)
    }

    @Test func onlyPullRequestLinksCountWithTheirLongestTitle() {
        let prs = GitHubPRs.prs(from: [["/acme/web/pull/101", "Fix the login"], ["/acme/web/pull/101", "3"],
                                       ["/acme/web/pull/101#x", "comment"], ["/acme/web/issues/2", "Issue"],
                                       ["/acme/web/pull/101", "Fix the login redirect"]])
        #expect(prs == [GitHubPR(key: "https://github.com/acme/web/pull/101", url: URL(string: "https://github.com/acme/web/pull/101")!,
                                 title: "Fix the login redirect")])
    }

    @Test func aSavedListIsReadOffScreen() async {
        let fetcher = GitHubPRFetcher()
        fetcher.override = fixture("github-pulls.html")
        let result = await fetcher.fetch(scope: "acme", dataStore: .nonPersistent())
        #expect(result == .prs([
            GitHubPR(key: "https://github.com/acme/web/pull/101", url: URL(string: "https://github.com/acme/web/pull/101")!, title: "Fix the login redirect"),
            GitHubPR(key: "https://github.com/acme/api/pull/7", url: URL(string: "https://github.com/acme/api/pull/7")!, title: "Add rate limits"),
        ]))
    }

    @Test func aSignedOutPageIsRecognized() async {
        let fetcher = GitHubPRFetcher()
        fetcher.override = fixture("github-signed-out.html")
        #expect(await fetcher.fetch(scope: "acme", dataStore: .nonPersistent()) == .signedOut)
        #expect(GitHubPRs.isSignedOut(finalURL: URL(string: "https://github.com/login?return_to=x"), login: "someone"))
        #expect(!GitHubPRs.isSignedOut(finalURL: URL(string: "https://github.com/pulls"), login: "someone"))
    }

    private func pr(_ n: Int, _ title: String) -> GitHubPR {
        let url = URL(string: "https://github.com/acme/web/pull/\(n)")!
        return GitHubPR(key: url.absoluteString, url: url, title: title)
    }

    private func row(_ pr: GitHubPR, folder: UUID?) -> Fil {
        var fil = Fil(title: pr.title, currentURL: pr.url, kind: .pin, folderID: folder, homeURL: pr.url)
        fil.sourceKey = pr.key
        return fil
    }

    @Test func theFolderFollowsTheOpenPullRequests() {
        let folder = UUID()
        var renamed = row(pr(2, "Old"), folder: folder)
        renamed.renamed = true
        let rows = [row(pr(1, "Old title"), folder: folder), renamed, row(pr(3, "Merged"), folder: folder), row(pr(4, "Closed, on screen"), folder: folder)]
        let plan = GitHubPRs.plan(folderID: folder, fils: rows, fetched: [pr(1, "New title"), pr(2, "Changed"), pr(5, "Fresh")], inUse: [rows[3].id])
        #expect(plan.retitle == [rows[0].id: "New title"])
        #expect(plan.add == [pr(5, "Fresh")])
        #expect(plan.remove == [rows[2].id])
        #expect(plan.keepUntilLeft == [rows[3].id])
    }

    @Test func aRowTakenOutIsLeftAloneAndNotAddedTwice() {
        let folder = UUID()
        let outside = row(pr(1, "Mine now"), folder: nil)
        var plain = Fil(title: "Kept by hand", currentURL: URL(string: "https://github.com/acme/web/pull/2/files"), kind: .pin)
        plain.homeURL = URL(string: "https://github.com/acme/web/pull/2")
        let plan = GitHubPRs.plan(folderID: folder, fils: [outside, plain], fetched: [pr(1, "Mine now"), pr(2, "Kept by hand")], inUse: [])
        #expect(plan.release == [outside.id])
        #expect(plan.add.isEmpty)
    }

    @Test func applyingAddsPinsAtTheEndOfTheFolderAndRemovesClosedOnes() {
        let store = Store(folder: FileManager.default.temporaryDirectory.appending(path: "ElioTests-missing-\(UUID().uuidString)"), live: false)
        let space = Space(name: "Travail")
        let folder = Folder(name: "Pull requests", spaceID: space.id, isOpen: true, source: .githubPRs(scope: "acme"))
        var work = space
        work.layout = [folder.id]
        store.spaces = [work]
        store.folders = [folder]
        store.activeSpaceID = space.id
        let closed = row(pr(9, "Merged"), folder: folder.id)
        store.fils = [closed]
        store.apply(GitHubPRs.plan(folderID: folder.id, fils: store.fils, fetched: [pr(1, "One"), pr(2, "Two")], inUse: []), to: folder)
        let pins = store.sidebarEntries.flatMap { entry -> [Fil] in if case .folder(_, let pins) = entry { pins } else { [] } }
        #expect(pins.map(\.title) == ["One", "Two"])
        #expect(pins.allSatisfy { $0.kind == .pin && $0.sourceKey != nil && $0.spaceID == space.id })
    }

    @Test func aLiveRowKeepsThePullRequestTitleNotThePages() {
        var fil = row(pr(1, "Fix the login redirect"), folder: UUID())
        fil.follow(pageTitle: "Fix the login redirect by someone · Pull Request #1 · acme/web")
        #expect(fil.title == "Fix the login redirect")
    }

    @Test func olderSavesStillDecode() throws {
        let folder = try JSONDecoder().decode(Folder.self, from: Data(#"{"id":"6F9F1D2E-6C1B-4B8C-9C55-1A2B3C4D5E6F","name":"PR","spaceID":"6F9F1D2E-6C1B-4B8C-9C55-1A2B3C4D5E60","isOpen":false}"#.utf8))
        #expect(folder.source == nil)
        let fil = try JSONDecoder().decode(Fil.self, from: Data(#"{"id":"6F9F1D2E-6C1B-4B8C-9C55-1A2B3C4D5E6F","title":"PR"}"#.utf8))
        #expect(fil.sourceKey == nil)
        let saved = try JSONDecoder().decode(Folder.self, from: JSONEncoder().encode(Folder(name: "PR", spaceID: UUID(), source: .githubPRs(scope: "acme"))))
        #expect(saved.source == .githubPRs(scope: "acme"))
    }
}
