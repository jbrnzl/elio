import Foundation
import Testing
import WebKit
@testable import Elio

@MainActor
struct SiteSecurityTests {
    private func state(_ url: String?, onlySecure: Bool = true, trusted: Bool = true, loading: Bool = false) -> SiteSecurity {
        .of(url: url.flatMap(URL.init(string:)), onlySecure: onlySecure, trusted: trusted, loading: loading)
    }

    @Test func httpsWithOnlySecureContentIsQuiet() {
        #expect(state("https://example.com/page") == .secure)
        #expect(!state("https://example.com/page").flagged)
    }

    @Test func plainHTTPIsFlagged() {
        #expect(state("http://example.com", onlySecure: false) == .insecure(.http))
        #expect(state("http://example.com", onlySecure: false).flagged)
    }

    @Test func mixedContentIsFlaggedOnceLoaded() {
        #expect(state("https://example.com", onlySecure: false) == .insecure(.mixed))
        #expect(state("https://example.com", onlySecure: false, loading: true) == .secure)
    }

    @Test func anUntrustedCertificateIsFlagged() {
        #expect(state("https://example.com", trusted: false) == .insecure(.certificate))
    }

    @Test func localPagesHaveNoState() {
        #expect(state(nil) == .none)
        #expect(state("about:blank") == .none)
        #expect(state("file:///tmp/page.html") == .none)
    }

    @Test func aSessionFollowsItsPage() async throws {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let session = FilSession(filID: UUID(), configuration: configuration)
        session.webView.loadHTMLString("<p>hi</p>", baseURL: URL(string: "http://example.test/"))
        for _ in 0..<100 where session.url == nil || session.isLoading { try await Task.sleep(for: .milliseconds(50)) }
        #expect(session.security == .insecure(.http))
    }

    @Test func recordsMatchTheSiteAndItsSubdomainsOnly() {
        #expect(SiteData.matches("example.com", site: "example.com"))
        #expect(SiteData.matches("mail.example.com", site: "example.com"))
        #expect(!SiteData.matches("notexample.com", site: "example.com"))
        #expect(!SiteData.matches("example.org", site: "example.com"))
    }

    private func cookie(_ domain: String) -> HTTPCookie {
        HTTPCookie(properties: [.domain: domain, .path: "/", .name: "id", .value: "1",
                                .expires: Date.now.addingTimeInterval(3600)])!
    }

    @Test func clearingASiteRemovesOnlyItsRecords() async {
        let store = WKWebsiteDataStore.nonPersistent()
        for domain in ["example.test", ".www.example.test", "other.test"] {
            await store.httpCookieStore.setCookie(cookie(domain))
        }
        let removed = await SiteData.clear(site: "example.test", in: store)
        #expect(removed > 0)
        let left = await store.httpCookieStore.allCookies().map(\.domain)
        #expect(left.allSatisfy { !$0.hasSuffix("example.test") })
        #expect(left.contains { $0.hasSuffix("other.test") })
    }

    @Test func clearingEverythingEmptiesEachStore() async {
        let stores = [WKWebsiteDataStore.nonPersistent(), .nonPersistent()]
        for (store, domain) in zip(stores, ["a.test", "b.test"]) { await store.httpCookieStore.setCookie(cookie(domain)) }
        await SiteData.clear(WKWebsiteDataStore.allWebsiteDataTypes(), in: stores)
        for store in stores { #expect(await store.httpCookieStore.allCookies().isEmpty) }
    }

    private func rows(_ query: String) -> [String] {
        let store = Store(folder: FileManager.default.temporaryDirectory.appending(path: "ElioTests-missing-\(UUID().uuidString)"), live: false)
        store.coucheQuery = query
        return store.coucheRows.map(\.id)
    }

    @Test(arguments: ["cache", "cookies", "effacer", "vider le cache", "effacer les cookies"])
    func clearingWordsLeadTheIntentLayer(query: String) {
        #expect(rows(query).prefix(2) == ["clear-cache", "clear-data"], "\(query)")
    }

    @Test func clearingWordsInsideASearchStaySearches() {
        #expect(!rows("cookies aux pépites de chocolat").contains("clear-data"))
        #expect(rows("cookies aux pépites de chocolat").first == "direct")
    }
}
