import Foundation
import Testing
import WebKit
@testable import Elio

// youtube.com's cached 301 to www, stored by a page's fetch, came back without cookies: YouTube asked for consent again.
@MainActor
struct CachedRedirectTests {
    final class Pages: NSObject, WKURLSchemeHandler {
        func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
            let html = "<title>page</title>"
            task.didReceive(URLResponse(url: task.request.url!, mimeType: "text/html", expectedContentLength: html.utf8.count, textEncodingName: "utf-8"))
            task.didReceive(Data(html.utf8))
            task.didFinish()
        }
        func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}
    }

    final class Recorder: NSObject, WKNavigationDelegate {
        var policies: [URLRequest.CachePolicy] = []
        var done: CheckedContinuation<Void, Never>?
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            policies.append(action.request.cachePolicy)
            return .allow
        }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { done?.resume(); done = nil }
    }

    @Test func loadDoesNotTrustCachedRedirects() async {
        let pages = Pages()
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.setURLSchemeHandler(pages, forURLScheme: "elio-test")
        let session = FilSession(filID: UUID(), configuration: configuration)
        let recorder = Recorder()
        session.webView.navigationDelegate = recorder
        await withCheckedContinuation { continuation in
            recorder.done = continuation
            session.load(URL(string: "elio-test://site/")!)
        }
        #expect(recorder.policies.first.map { $0 != .useProtocolCachePolicy } == true)
    }
}
