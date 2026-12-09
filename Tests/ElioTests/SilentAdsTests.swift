import Foundation
import Testing
import WebKit
@testable import Elio

@MainActor
struct SilentAdsTests {
    private func page(at site: String, allowed: Bool = false) async -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.mediaTypesRequiringUserActionForPlayback = []
        if let script = SilentAds.script(skipping: { _ in allowed }) {
            configuration.userContentController.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page))
        }
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 400, height: 300), configuration: configuration)
        let delegate = PageLoad()
        webView.navigationDelegate = delegate
        webView.loadHTMLString("<!doctype html><video id=ad muted preload=none></video><video id=show muted preload=none></video><video id=tag muted preload=none></video>",
                               baseURL: URL(string: "https://\(site)/")!)
        await delegate.wait()
        return webView
    }

    private func sources(_ webView: WKWebView) async throws -> [String] {
        let value = try await webView.evaluateJavaScript("""
            ad.src = 'https://delivery.tf1.fr/pub/spot.mp4';
            show.src = 'https://vod.tf1.fr/episode.mp4';
            tag.setAttribute('src', 'https://slpubmedias.tf1.fr/x/spot.mp4');
            [ad.src, show.src, tag.getAttribute('src')]
            """)
        return value as? [String] ?? []
    }

    @Test func anAdOnTF1IsSwappedForSilence() async throws {
        let webView = await page(at: "www.tf1.fr")
        let found = try await sources(webView)
        #expect(found[0].hasPrefix("data:audio/mpeg") && found[2].hasPrefix("data:audio/mpeg"))
        #expect(found[1] == "https://vod.tf1.fr/episode.mp4")
    }

    @Test func theAdBlockerBaitLoadsOnTF1() async throws {
        let webView = await page(at: "www.tf1.fr")
        let result = try await webView.callAsyncJavaScript("""
            const bait = await fetch('https://static.adsafeprotected.com/favicon.ico').then(r => r.status, () => 'failed');
            const ads = await fetch('https://adproxy.tf1.fr/web-tf1/display').then(r => r.status, () => 'failed');
            return [bait, ads];
            """, contentWorld: .page)
        #expect(result as? [Int] == [200, 200])
    }

    @Test func otherSitesAndAllowedOnesKeepTheirAddresses() async throws {
        for webView in [await page(at: "elio.test"), await page(at: "www.tf1.fr", allowed: true)] {
            let found = try await sources(webView)
            #expect(found[0] == "https://delivery.tf1.fr/pub/spot.mp4")
        }
    }
}
