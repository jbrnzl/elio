import Foundation
import Testing
import WebKit
@testable import Elio

// Single-page sites like x.com move with pushState: the fil must reopen where it was at quit, not at the last full load.
@MainActor
@Suite(.serialized)
struct SameDocumentURLTests {
    final class Waiter: NSObject, WKNavigationDelegate {
        var done: CheckedContinuation<Void, Never>?
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { done?.resume(); done = nil }
    }

    private let folder = FileManager.default.temporaryDirectory.appending(path: "ElioTests-samedoc-\(UUID().uuidString)", directoryHint: .isDirectory)

    private func store() -> Store {
        let store = Store(folder: folder, live: false)
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        store.library.configurations[nil] = configuration
        store.library.register(store)
        return store
    }

    private func load(_ url: URL, in webView: WKWebView) async {
        let waiter = Waiter()
        let delegate = webView.navigationDelegate
        webView.navigationDelegate = waiter
        await withCheckedContinuation { continuation in
            waiter.done = continuation
            webView.loadFileURL(url, allowingReadAccessTo: folder)
        }
        webView.navigationDelegate = delegate
    }

    private func settle(until done: () -> Bool) async throws {
        for _ in 0..<50 where !done() { try await Task.sleep(for: .milliseconds(100)) }
    }

    @Test func pushStateURLIsSavedAndReopened() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let page = folder.appending(path: "feed.html")
        try Data("<title>feed</title>".utf8).write(to: page)
        let s = store()
        var fil = Fil(title: "Fil", currentURL: page)
        fil.lastActiveAt = .now
        s.fils = [fil]
        let session = s.session(for: fil.id)
        await load(page, in: session.webView)
        _ = try await session.webView.callAsyncJavaScript(
            "history.pushState({}, '', '?status=42'); location.hash = 'reply'", contentWorld: .page)
        try await settle { s.fils[0].currentURL?.fragment == "reply" }
        session.webView.goBack()
        try await settle { s.fils[0].currentURL?.fragment == nil }
        let pushed = try #require(session.webView.url)
        #expect(pushed.query == "status=42")
        #expect(s.fils[0].currentURL == pushed)

        s.activeID = fil.id
        s.closeSessionOnQuit(mode: .fresh)
        s.saveWakeStates()
        s.saveNow()

        let relaunched = store()
        relaunched.load()
        relaunched.loadLastSession()
        relaunched.reopenLastSession()
        #expect(relaunched.fils.first?.currentURL == pushed)
        #expect(relaunched.activeID == fil.id)
        let state = try #require(relaunched.savedWakeState(fil.id))
        let woken = WKWebView(frame: .zero, configuration: relaunched.library.configurations[nil]!)
        woken.interactionState = state
        try await settle { woken.url == pushed }
        #expect(woken.url == pushed)
        #expect(woken.canGoBack)
    }
}
