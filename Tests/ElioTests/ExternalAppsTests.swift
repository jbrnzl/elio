import Foundation
import Testing
import WebKit
@testable import Elio

// Kept in memory: a named suite leaves an empty file in ~/Library/Preferences at every run.
private final class MemoryDefaults: UserDefaults {
    nonisolated(unsafe) private var values: [String: Any] = [:]

    override func object(forKey defaultName: String) -> Any? { values[defaultName] }
    override func stringArray(forKey defaultName: String) -> [String]? { values[defaultName] as? [String] }
    override func set(_ value: Any?, forKey defaultName: String) { values[defaultName] = value }
}

@MainActor
@Suite(.serialized)
struct ExternalAppsTests {
    private let zoom = URL(string: "zoommtg://zoom.us/join?confno=123")!
    private let app = URL(fileURLWithPath: "/Applications/zoom.us.app")

    private func withDefaults<T>(_ body: () async throws -> T) async rethrows -> T {
        let saved = ExternalApps.defaults
        ExternalApps.defaults = MemoryDefaults()
        defer { ExternalApps.defaults = saved }
        return try await body()
    }

    @Test func webSchemesStayInWebKit() {
        let configuration = WKWebViewConfiguration()
        for url in ["https://x.com/", "http://a.test/", "about:blank", "data:text/html,hi", "file:///tmp/a.html",
                    "blob:https://a.test/1", "javascript:void(0)", "webkit-extension://abc/popup.html"] {
            #expect(!ExternalApps.needsHandoff(URL(string: url)!, in: configuration), "\(url)")
        }
    }

    @Test func appSchemesAreHandedOff() {
        let configuration = WKWebViewConfiguration()
        for url in ["zoommtg://zoom.us/join", "spotify:track:1", "slack://open", "figma://file/1", "notion://www.notion.so/x",
                    "msteams:/l/meetup-join/1", "mailto:a@b.test", "tel:+33100000000", "facetime:a@b.test"] {
            #expect(ExternalApps.needsHandoff(URL(string: url)!, in: configuration), "\(url)")
        }
    }

    @Test func asksWithTheAppNameUntilTheSiteIsAllowed() {
        #expect(ExternalApps.decide(zoom, site: "zoom.us", allowed: [], app: app) == .ask("zoom.us"))
        #expect(ExternalApps.decide(zoom, site: "zoom.us", allowed: ["zoom.us|zoommtg"], app: app) == .open)
        #expect(ExternalApps.decide(zoom, site: "evil.test", allowed: ["zoom.us|zoommtg"], app: app) == .ask("zoom.us"))
        #expect(ExternalApps.decide(zoom, site: "zoom.us", allowed: ["zoom.us|spotify"], app: app) == .ask("zoom.us"))
        #expect(ExternalApps.decide(zoom, site: nil, allowed: ["zoom.us|zoommtg"], app: app) == .ask("zoom.us"))
    }

    @Test func noAppWinsOverAStoredChoice() {
        #expect(ExternalApps.decide(zoom, site: "zoom.us", allowed: ["zoom.us|zoommtg"], app: nil) == .noApp)
    }

    @Test func choiceIsStoredPerSiteAndScheme() async {
        await withDefaults {
            ExternalApps.allow(zoom, site: "zoom.us")
            ExternalApps.allow(URL(string: "SPOTIFY:track:1")!, site: "zoom.us")
            ExternalApps.allow(zoom, site: nil)
            #expect(ExternalApps.allowed == ["zoom.us|zoommtg", "zoom.us|spotify"])
        }
    }

    // A page's four usual ways to reach an app: a click, a new window, a script and a hidden iframe.
    @Test(arguments: [
        "<a id=go href='elio-test-handoff:click'>go</a><script>document.getElementById('go').click()</script>",
        "<a id=go target=_blank rel=noopener href='elio-test-handoff:blank'>go</a><script>document.getElementById('go').click()</script>",
        "<script>location.href = 'elio-test-handoff:script'</script>",
        "<iframe src='elio-test-handoff:iframe'></iframe>",
    ])
    func everyPatternReachesTheAppWithoutLeavingThePage(_ html: String) async throws {
        try await withDefaults {
            ExternalApps.allow(URL(string: "elio-test-handoff:x")!, site: "handoff.test")
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .nonPersistent()
            configuration.preferences.javaScriptCanOpenWindowsAutomatically = true
            let session = FilSession(filID: UUID(), configuration: configuration)
            var opened: [URL] = []
            session.appFor = { _ in URL(fileURLWithPath: "/Applications/Fake.app") }
            session.openExternal = { opened.append($0) }
            session.webView.loadHTMLString(html, baseURL: URL(string: "https://handoff.test/page"))
            for _ in 0..<50 where opened.isEmpty { try await Task.sleep(for: .milliseconds(100)) }
            #expect(opened.count == 1)
            #expect(opened.first?.scheme == "elio-test-handoff")
            #expect(session.webView.url?.host() == "handoff.test")
        }
    }

    @Test func noAppTellsTheFilAndOpensNothing() async throws {
        try await withDefaults {
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .nonPersistent()
            let session = FilSession(filID: UUID(), configuration: configuration)
            var opened: [URL] = []
            var noApp = 0
            session.appFor = { _ in nil }
            session.openExternal = { opened.append($0) }
            session.onNoApp = { noApp += 1 }
            session.webView.loadHTMLString("<script>location.href = 'elio-test-handoff:none'</script>", baseURL: URL(string: "https://handoff.test/"))
            for _ in 0..<50 where noApp == 0 { try await Task.sleep(for: .milliseconds(100)) }
            #expect(noApp == 1)
            #expect(opened.isEmpty)
        }
    }
}
