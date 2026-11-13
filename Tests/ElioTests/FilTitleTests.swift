import Foundation
import Testing
import WebKit
@testable import Elio

@MainActor
@Suite(.serialized)
struct FilTitleTests {
    private func decoded(_ json: String) throws -> Fil {
        try JSONDecoder().decode(Fil.self, from: Data(json.utf8))
    }

    private func saved(title: String, url: String, visit: String?, extra: String = "") -> String {
        let visits = visit.map { #"[{"id":"\#(UUID().uuidString)","url":"\#(url)","title":"\#($0)","date":0}]"# } ?? "[]"
        return #"{"id":"\#(UUID().uuidString)","title":"\#(title)","currentURL":"\#(url)","visits":\#(visits)\#(extra)}"#
    }

    @Test func everyFilFollowsThePageUnlessRenamed() {
        var thread = Fil(title: "Makerworld", currentURL: nil)
        thread.follow(pageTitle: "Christmas Tree Realistic Effect - Free 3D Print Model - MakerWorld")
        #expect(thread.title == "Christmas Tree Realistic Effect - Free 3D Print Model - MakerWorld")
        var pin = Fil(title: "Mail", currentURL: nil, kind: .pin)
        pin.follow(pageTitle: "Inbox (3)")
        #expect(pin.title == "Inbox (3)")
        var renamed = Fil(title: "Vacances", currentURL: nil, kind: .pin)
        renamed.renamed = true
        renamed.follow(pageTitle: "Booking.com")
        #expect(renamed.title == "Vacances")
    }

    // The user's fils, as 0.18 saved them: customTitle came from a guess, not from a rename.
    @Test func savedFilsTakeTheirPageTitle() throws {
        let makerworld = try decoded(saved(title: "Makerworld", url: "https://makerworld.com/en/models/1962805",
                                           visit: "Christmas Tree Realistic Effect - Free 3D Print Model - MakerWorld",
                                           extra: #","customTitle":true"#))
        #expect(makerworld.title == "Christmas Tree Realistic Effect - Free 3D Print Model - MakerWorld")
        #expect(!makerworld.renamed)
        let github = try decoded(saved(title: "github.com", url: "https://github.com/linagora/twake-on-matrix/pull/3580/changes",
                                       visit: "chore(deps): Add livekit_client and flutter_webrtc for MatrixRTC calls",
                                       extra: #","customTitle":false"#))
        #expect(github.title == "chore(deps): Add livekit_client and flutter_webrtc for MatrixRTC calls")
        let renamed = try decoded(saved(title: "Vacances", url: "https://booking.com", visit: "Booking.com", extra: #","renamed":true"#))
        #expect(renamed.title == "Vacances")
        let unvisited = try decoded(saved(title: "Notion", url: "https://notion.so", visit: nil))
        #expect(unvisited.title == "Notion")
    }

    // Polls instead of a fixed pause: a busy machine runs the page's timers late.
    private func waitFor(_ condition: () -> Bool) async throws {
        for _ in 0..<100 where !condition() { try await Task.sleep(for: .milliseconds(50)) }
    }

    final class Waiter: NSObject, WKNavigationDelegate {
        var done: CheckedContinuation<String, Never>?
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { done?.resume(returning: webView.title ?? ""); done = nil }
    }

    // What didFinish sees, and what the page's title becomes after, without any new navigation.
    @Test func titleMovesAfterDidFinish() async throws {
        let session = FilSession(filID: UUID(), configuration: WKWebViewConfiguration())
        var reported: [String] = []
        session.onTitle = { reported.append($0.webView.title ?? "") }
        let waiter = Waiter()
        session.webView.navigationDelegate = waiter
        let html = """
            <title>GitHub</title>
            <script>
              addEventListener('load', () => setTimeout(() => {
                document.title = 'Loading…';
                document.title = 'Pull requests · linagora/twake-on-matrix';
              }, 100));
              window.next = () => { history.pushState({}, '', '/pull/3580'); document.title = 'chore(deps): Add livekit_client'; };
            </script>
            """
        let atFinish = await withCheckedContinuation { continuation in
            waiter.done = continuation
            session.webView.loadHTMLString(html, baseURL: URL(string: "https://github.test/pulls"))
        }
        print("[title] at didFinish: \"\(atFinish)\"")
        #expect(atFinish != "Pull requests · linagora/twake-on-matrix")
        try await waitFor { reported.last == "Pull requests · linagora/twake-on-matrix" }
        #expect(reported == ["Pull requests · linagora/twake-on-matrix"])

        _ = try await session.webView.evaluateJavaScript("next(); 1")
        try await waitFor { reported.last == "chore(deps): Add livekit_client" }
        #expect(reported.last == "chore(deps): Add livekit_client")
        #expect(reported.count == 2)
    }

    @Test func storeKeepsTheLiveTitleExceptForRenamedFils() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ElioTests-titles-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = Store(folder: folder, live: false)
        let url = URL(string: "https://github.test/pull/3580")!
        var renamed = Fil(title: "Ma PR", currentURL: url, kind: .pin)
        renamed.renamed = true
        let thread = Fil(title: "github.test", visits: [Visit(url: url, title: "github.test", date: .now)], currentURL: url)
        store.fils = [thread, renamed]
        var reported = 0
        for fil in store.fils {
            let session = FilSession(filID: fil.id, configuration: WKWebViewConfiguration())
            session.onTitle = { store.pageTitleChanged($0); reported += 1 }
            session.webView.loadHTMLString("<title>chore(deps): Add livekit_client</title>", baseURL: url)
            let expected = reported + 1
            try await waitFor { reported >= expected }
        }
        #expect(store.fils[0].title == "chore(deps): Add livekit_client")
        #expect(store.fils[0].visits.last?.title == "chore(deps): Add livekit_client")
        #expect(store.fils[1].title == "Ma PR")
    }
}
