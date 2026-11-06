import Foundation
import Testing
import WebKit
@testable import Elio

@MainActor
@Suite(.serialized)
struct WebNotificationsTests {
    final class Poster: NotificationPoster {
        var authorizations = 0
        var posted: [(id: String, title: String, subtitle: String, body: String, info: [String: String])] = []
        var removed: [String] = []
        func authorize() async -> Bool { authorizations += 1; return true }
        func post(id: String, title: String, subtitle: String, body: String, silent: Bool, info: [String: String]) {
            posted.append((id, title, subtitle, body, info))
        }
        func remove(id: String) { removed.append(id) }
    }

    final class Waiter: NSObject, WKNavigationDelegate {
        var done: CheckedContinuation<Void, Never>?
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { done?.resume(); done = nil }
    }

    private let file = FileManager.default.temporaryDirectory.appending(path: "ElioTests-notifications-\(UUID().uuidString).json")
    private let poster = Poster()
    private let waiter = Waiter()

    private func notifications(answer: Bool? = true, asked: @escaping () -> Void = {}) -> WebNotifications {
        let n = WebNotifications(file: file)
        n.poster = poster
        n.ask = { _, _ in asked(); return answer }
        return n
    }

    private func page(_ n: WebNotifications, base: String = "https://chat.elio.test/", html: String = "<p>page</p>") async -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        n.install(in: configuration.userContentController)
        let webView = WKWebView(frame: .init(x: 0, y: 0, width: 400, height: 300), configuration: configuration)
        webView.navigationDelegate = waiter
        await withCheckedContinuation { continuation in
            waiter.done = continuation
            webView.loadHTMLString(html, baseURL: URL(string: base))
        }
        return webView
    }

    private func run(_ js: String, in webView: WKWebView) async -> String {
        (try? await webView.callAsyncJavaScript(js, contentWorld: .page)).map { "\($0)" } ?? "error"
    }

    @Test func askedOncePerSiteAndRemembered() async throws {
        defer { try? FileManager.default.removeItem(at: file) }
        var asks = 0
        let n = notifications { asks += 1 }
        let webView = await page(n)
        #expect(await run("return Notification.permission", in: webView) == "default")
        #expect(await run("return (await navigator.permissions.query({ name: 'notifications' })).state", in: webView) == "prompt")
        #expect(await run("return await Notification.requestPermission()", in: webView) == "granted")
        #expect(await run("return await Notification.requestPermission()", in: webView) == "granted")
        #expect(asks == 1)
        #expect(poster.authorizations == 1)
        #expect(n.decisions == ["https://chat.elio.test": .granted])

        let relaunched = notifications { asks += 1 }
        let next = await page(relaunched)
        #expect(await run("return Notification.permission", in: next) == "granted")
        #expect(asks == 1)
    }

    @Test func grantedSitePostsAndClickOpensItsFil() async throws {
        defer { try? FileManager.default.removeItem(at: file) }
        let fil = UUID()
        var opened: UUID?
        let n = notifications()
        n.filID = { _ in fil }
        n.open = { opened = $0 }
        let webView = await page(n)
        _ = await run("return await Notification.requestPermission()", in: webView)
        let shown = await run("""
            return await new Promise(resolve => {
              const n = new Notification('Nouveau message', { body: 'Salut', tag: 'dm' });
              n.onclick = () => { window.clicked = true; };
              n.onshow = () => resolve('show');
              n.onerror = () => resolve('error');
            })
            """, in: webView)
        #expect(shown == "show")
        let post = try #require(poster.posted.first)
        #expect(post.title == "Nouveau message")
        #expect(post.body == "Salut")
        #expect(post.subtitle == "chat.elio.test")
        #expect(post.id == "https://chat.elio.test#dm")
        #expect(post.info["fil"] == fil.uuidString)

        n.clicked(fil: post.info["fil"], page: post.info["page"])
        #expect(opened == fil)
        try await Task.sleep(for: .milliseconds(200))
        #expect(await run("return String(window.clicked)", in: webView) == "true")
    }

    @Test func refusedOrUnknownSitesPostNothing() async throws {
        defer { try? FileManager.default.removeItem(at: file) }
        let n = notifications(answer: false)
        let webView = await page(n)
        let before = await run("return await new Promise(r => { const n = new Notification('x'); n.onerror = () => r('error'); n.onshow = () => r('show'); })", in: webView)
        #expect(before == "error")
        #expect(await run("return await Notification.requestPermission()", in: webView) == "denied")
        #expect(poster.authorizations == 0)
        let after = await run("return await new Promise(r => { const n = new Notification('x'); n.onerror = () => r('error'); n.onshow = () => r('show'); })", in: webView)
        #expect(after == "error")
        #expect(poster.posted.isEmpty)
    }

    @Test func noPromptWithoutAUserGesture() async throws {
        defer { try? FileManager.default.removeItem(at: file) }
        var asks = 0
        let n = notifications { asks += 1 }
        let webView = await page(n, html: "<script>Notification.requestPermission().then(p => { window.answer = p })</script>")
        try await Task.sleep(for: .milliseconds(200))
        #expect(await run("return String(window.answer) + '/' + String(navigator.userActivation?.isActive)", in: webView) == "default/true")
        #expect(asks == 0)
    }

    @Test func noWindowLeavesTheSiteUndecided() async throws {
        defer { try? FileManager.default.removeItem(at: file) }
        let n = notifications(answer: nil)
        let webView = await page(n)
        #expect(await run("return await Notification.requestPermission()", in: webView) == "default")
        #expect(n.decisions.isEmpty)
    }

    @Test func forgettingLetsTheSiteAskAgain() async throws {
        defer { try? FileManager.default.removeItem(at: file) }
        var asks = 0
        let n = notifications { asks += 1 }
        let webView = await page(n)
        _ = await run("return await Notification.requestPermission()", in: webView)
        n.forget("https://chat.elio.test")
        #expect(WebNotifications(file: file).decisions.isEmpty)
        let reloaded = await page(n)
        #expect(await run("return Notification.permission", in: reloaded) == "default")
        let refused = await run("return await new Promise(r => { const n = new Notification('x'); n.onerror = () => r('error'); n.onshow = () => r('show'); })", in: webView)
        #expect(refused == "error")
        _ = await run("return await Notification.requestPermission()", in: reloaded)
        #expect(asks == 2)
    }

    @Test func decisionsAreKeptPerOrigin() async throws {
        defer { try? FileManager.default.removeItem(at: file) }
        let n = notifications()
        _ = await run("return await Notification.requestPermission()", in: await page(n))
        let other = await page(n, base: "https://other.elio.test/")
        #expect(await run("return Notification.permission", in: other) == "default")
    }
}
