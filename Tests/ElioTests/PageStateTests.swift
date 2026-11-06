import AppKit
import Foundation
import Testing
import WebKit
@testable import Elio

// What a page keeps when Elio recreates its web view (sleep/wake) or relaunches, and what WebKit offers for notifications.
@MainActor
@Suite(.serialized)
struct PageStateTests {
    final class Waiter: NSObject, WKNavigationDelegate {
        var done: CheckedContinuation<Void, Never>?
        func finish() { done?.resume(); done = nil }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish() }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { finish() }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { finish() }
    }

    private func page(_ store: WKWebsiteDataStore, html: String = "<p>page</p>", base: String = "https://elio.test/") async -> (WKWebView, Waiter) {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = store
        let webView = WKWebView(frame: .init(x: 0, y: 0, width: 400, height: 300), configuration: configuration)
        let waiter = Waiter()
        webView.navigationDelegate = waiter
        await withCheckedContinuation { continuation in
            waiter.done = continuation
            webView.loadHTMLString(html, baseURL: URL(string: base))
        }
        return (webView, waiter)
    }

    private func run(_ js: String, in webView: WKWebView) async -> String {
        (try? await webView.callAsyncJavaScript(js, contentWorld: .page)).map { "\($0)" } ?? "error"
    }

    // Favicons.harvest reads webView.url, then runs its script in whatever document is shown.
    @Test func urlMovesBeforeTheDocument() async throws {
        let (webView, waiter) = await page(.nonPersistent(), base: "https://a.test/")
        webView.load(URLRequest(url: URL(string: "https://b.invalid/")!))
        let url = webView.url?.host()
        let document = await run("return location.host", in: webView)
        print("[state] during a navigation: webView.url \(url ?? "nil"), document \(document)")
        #expect(url == "b.invalid")
        #expect(document == "a.test")
        _ = waiter
    }

    @Test func wakingDropsSessionStorage() async throws {
        let store = WKWebsiteDataStore.nonPersistent()
        let (first, _) = await page(store)
        _ = await run("localStorage.setItem('k', 'local'); sessionStorage.setItem('k', 'session'); return 1", in: first)
        first.removeFromSuperview()
        let (woken, _) = await page(store)
        let local = await run("return String(localStorage.getItem('k'))", in: woken)
        let session = await run("return String(sessionStorage.getItem('k'))", in: woken)
        print("[state] after a new web view on the same store: localStorage \(local), sessionStorage \(session)")
        #expect(local == "local")
        #expect(session == "null")
    }

    @Test func notificationsInAWebView() async throws {
        let (webView, _) = await page(.nonPersistent())
        let support = await run("return typeof Notification === 'undefined' ? 'none' : Notification.permission", in: webView)
        let push = await run("return String('PushManager' in window) + '/' + String(!!navigator.serviceWorker)", in: webView)
        let asked = await run("return typeof Notification === 'undefined' ? 'none' : await Notification.requestPermission()", in: webView)
        let after = await run("return typeof Notification === 'undefined' ? 'none' : Notification.permission", in: webView)
        print("[state] Notification: \(support), PushManager/serviceWorker: \(push), requestPermission: \(asked), then: \(after)")
    }

    @Test func svgIconsDecode() {
        let svg = #"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16"><circle cx="8" cy="8" r="8" fill="red"/></svg>"#
        let image = NSImage(data: Data(svg.utf8))
        print("[state] SVG favicon: \(image?.isValid == true ? "decodes" : "does not decode")")
        #expect(image?.isValid == true)
    }

    // Run twice: ELIO_COOKIE_PHASE=set swift test --filter sessionCookie, then ELIO_COOKIE_PHASE=check.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["ELIO_COOKIE_PHASE"] != nil))
    func sessionCookieAcrossRelaunch() async throws {
        let id = UUID(uuidString: "6E1F0C6A-5D2B-4C1E-9B7A-0E110C00C1E0")!
        let store = WKWebsiteDataStore(forIdentifier: id)
        let cookies = store.httpCookieStore
        if ProcessInfo.processInfo.environment["ELIO_COOKIE_PHASE"] == "set" {
            for (name, expires) in [("session", nil), ("persistent", Date.now.addingTimeInterval(86_400))] as [(String, Date?)] {
                var properties: [HTTPCookiePropertyKey: Any] = [.domain: "elio.test", .path: "/", .name: name, .value: "1", .secure: "TRUE"]
                if let expires { properties[.expires] = expires }
                await cookies.setCookie(try #require(HTTPCookie(properties: properties)))
            }
            let (_, _) = await page(store)
            try await Task.sleep(for: .seconds(2))
            print("[state] set: \(await cookies.allCookies().map(\.name).sorted())")
        } else {
            let (_, _) = await page(store)
            print("[state] after relaunch: \(await cookies.allCookies().map(\.name).sorted())")
            try? await WKWebsiteDataStore.remove(forIdentifier: id)
        }
    }
}
