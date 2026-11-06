import Foundation
import Testing
import WebKit
@testable import Elio

@MainActor
@Suite(.serialized)
struct WakeStateTests {
    final class Pages: NSObject, WKURLSchemeHandler {
        func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
            let url = task.request.url!
            let html = "<title>\(url.path)</title><p>\(url.path)</p>"
            task.didReceive(URLResponse(url: url, mimeType: "text/html", expectedContentLength: html.utf8.count, textEncodingName: "utf-8"))
            task.didReceive(Data(html.utf8))
            task.didFinish()
        }
        func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}
    }

    final class Waiter: NSObject, WKNavigationDelegate {
        var done: CheckedContinuation<Void, Never>?
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { done?.resume(); done = nil }
    }

    private let store = WKWebsiteDataStore.nonPersistent()
    private let pages = Pages()
    private let waiter = Waiter()

    private func view() -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = store
        configuration.setURLSchemeHandler(pages, forURLScheme: "elio-test")
        let webView = WKWebView(frame: .init(x: 0, y: 0, width: 300, height: 200), configuration: configuration)
        webView.navigationDelegate = waiter
        return webView
    }

    private func wait(_ start: () -> Void) async {
        await withCheckedContinuation { continuation in
            waiter.done = continuation
            start()
        }
    }

    private func run(_ js: String, in webView: WKWebView) async -> String {
        (try? await webView.callAsyncJavaScript(js, contentWorld: .page)).map { "\($0)" } ?? "error"
    }

    @Test func interactionStateKeepsHistoryButNotSessionStorage() async throws {
        let first = view()
        await wait { first.load(URLRequest(url: URL(string: "elio-test://site/one")!)) }
        await wait { first.load(URLRequest(url: URL(string: "elio-test://site/two")!)) }
        _ = await run("sessionStorage.setItem('k', 'kept'); return 1", in: first)
        let state = first.interactionState
        let woken = view()
        await wait { woken.interactionState = state }
        let session = await run("return String(sessionStorage.getItem('k'))", in: woken)
        print("[wake] url \(woken.url?.absoluteString ?? "nil"), back \(woken.canGoBack), sessionStorage \(session)")
        #expect(woken.url?.path == "/two")
        #expect(woken.canGoBack)
        #expect(session == "null")
    }
}
