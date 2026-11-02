import AppKit
import Foundation
import Testing
import WebKit
@testable import Elio

// Loads real pages with the bundled lists on and off. Run with ELIO_NETWORK_TESTS=1 swift test.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["ELIO_NETWORK_TESTS"] == "1"), .serialized)
struct BlockingIntegrationTests {
    struct Page {
        let title: String
        let text: Int
        let requests: [String]
        let adRequests: [String]
        var ads: Int { adRequests.count }
        let custom: String
    }

    static let adHosts = [
        "doubleclick.net", "googlesyndication.com", "googleadservices.com", "google-analytics.com", "googletagmanager.com",
        "googletagservices.com", "adservice.google", "amazon-adsystem.com", "criteo", "taboola", "outbrain", "smartadserver",
        "sascdn.com", "adnxs.com", "pubmatic.com", "rubiconproject.com", "teads", "scorecardresearch.com", "chartbeat",
        "hotjar", "facebook.net", "xiti.com", "ati-host.net", "at-internet", "quantserve", "moatads", "adsafeprotected",
        "doubleverify", "casalemedia", "openx.net", "3lift.com", "adsrvr.org", "bidswitch", "mediarithmics", "yieldmo",
        "sharethrough", "indexww.com", "cdn.tagcommander", "commander1.com", "adform",
        "ezoic", "prebid", "bing.com/bat", "clarity.ms", "tiktok", "snapchat", "pinterest", "ads.", "/ads/", "pixel",
    ]

    private static var compiled: [String: [WKContentRuleList]] = [:]
    private static var converted: [FilterConverter.Chunk] = []
    private static let store: WKContentRuleListStore = {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ElioTests-rules", directoryHint: .isDirectory)
        try? FileManager.default.removeItem(at: folder)
        return WKContentRuleListStore(url: folder)!
    }()

    static func chunks() async throws -> [FilterConverter.Chunk] {
        var texts: [String] = []
        for list in FilterList.all where list.bundled {
            let (data, response) = try await URLSession.shared.data(from: list.url)
            try #require((response as? HTTPURLResponse)?.statusCode == 200, "\(list.id) download failed")
            texts.append(String(decoding: data, as: UTF8.self))
        }
        return await Task.detached { FilterConverter.chunks(from: texts) }.value
    }

    static func lists(allowing hosts: [String] = []) async throws -> [WKContentRuleList] {
        let key = hosts.joined(separator: ",")
        if let lists = compiled[key] { return lists }
        if converted.isEmpty { converted = try await chunks() }
        var lists: [WKContentRuleList] = []
        for chunk in converted {
            let json = hosts.isEmpty ? chunk.json : FilterConverter.appending(FilterConverter.allowRule(for: hosts), to: chunk.json)
            lists.append(try #require(try await store.compileContentRuleList(forIdentifier: chunk.id + key, encodedContentRuleList: json)))
        }
        compiled[key] = lists
        return lists
    }

    final class Waiter: NSObject, WKNavigationDelegate {
        var done: CheckedContinuation<Void, Never>?
        func finish() { done?.resume(); done = nil }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish() }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { finish() }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { finish() }
    }

    static func load(_ url: String, rules: [WKContentRuleList], script: String? = nil, settle: Double = 6, probe: String = "''") async throws -> Page {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        configuration.userContentController.addUserScript(WKUserScript(
            source: "document.addEventListener('play', (e) => { e.target.muted = true; e.target.pause(); }, true);",
            injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page
        ))
        rules.forEach(configuration.userContentController.add)
        if let script {
            configuration.userContentController.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page))
        }
        let frame = NSRect(x: 0, y: 0, width: 1280, height: 900)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
        let webView = WKWebView(frame: frame, configuration: configuration)
        webView.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"
        window.contentView = webView
        window.orderBack(nil)
        defer { window.close() }
        let waiter = Waiter()
        webView.navigationDelegate = waiter
        await withCheckedContinuation { continuation in
            waiter.done = continuation
            webView.load(URLRequest(url: URL(string: url)!))
            Task { try? await Task.sleep(for: .seconds(30)); waiter.finish() }
        }
        try await Task.sleep(for: .seconds(settle))
        let js = """
        JSON.stringify({
          title: document.title,
          text: document.body ? document.body.innerText.trim().length : 0,
          requests: performance.getEntriesByType('resource').map(r => r.name),
          custom: String((() => { try { return \(probe); } catch (e) { return 'error: ' + e; } })())
        })
        """
        let raw: String = try await withCheckedThrowingContinuation { continuation in
            webView.evaluateJavaScript(js) { value, error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume(returning: value as? String ?? "{}") }
            }
        }
        let object = try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any] ?? [:]
        let requests = object["requests"] as? [String] ?? []
        let ads = requests.filter { request in adHosts.contains { request.lowercased().contains($0) } }
        return Page(
            title: object["title"] as? String ?? "", text: object["text"] as? Int ?? 0, requests: requests, adRequests: ads,
            custom: object["custom"] as? String ?? ""
        )
    }

    static func report(_ line: String) {
        print("[blocking] " + line)
    }

    @Test(arguments: ["https://www.lemonde.fr/", "https://www.marmiton.org/", "https://www.leboncoin.fr/"])
    func newsSites(url: String) async throws {
        let on = try await Self.load(url, rules: Self.lists())
        let off = try await Self.load(url, rules: [])
        Self.report("\(url) requests on \(on.requests.count) off \(off.requests.count), ad/tracker on \(on.ads) off \(off.ads), title on «\(on.title)», text on \(on.text) off \(off.text)")
        #expect(!on.title.isEmpty)
        #expect(on.text > 200)
        #expect(on.adRequests.isEmpty, "\(on.adRequests)")
    }

    // Didomi's own popup, leboncoin's Didomi dialog and Le Monde's consent wall.
    static let bannerProbe = """
    JSON.stringify((() => {
      const shown = (e) => { const r = e.getBoundingClientRect(); return r.width > 0 && r.height > 0 && getComputedStyle(e).visibility !== 'hidden'; };
      const banner = [...document.querySelectorAll('#didomi-host *, #didomi-notice, .didomi-popup-container, #didomi-agree-to-all, .gdpr-lmd-wall')].some(shown);
      const locked = [document.documentElement, document.body].some(e => ['hidden', 'clip'].includes(getComputedStyle(e).overflowY) || getComputedStyle(e).position === 'fixed');
      return {banner, locked};
    })())
    """

    @Test(arguments: ["https://www.lemonde.fr/", "https://www.marmiton.org/", "https://www.leboncoin.fr/"])
    func cookieBanners(url: String) async throws {
        let site = URL(string: url)!.host()!.replacingOccurrences(of: "www.", with: "")
        let off = try await Self.load(url, rules: [], probe: Self.bannerProbe)
        let on = try await Self.load(url, rules: Self.lists(), probe: Self.bannerProbe)
        let allowed = try await Self.load(url, rules: Self.lists(allowing: [site]), probe: Self.bannerProbe)
        Self.report("cookies \(site) off \(off.custom) on \(on.custom) allowed \(allowed.custom), text on \(on.text) off \(off.text)")
        #expect(on.text > 200)
        let banners = {
            #expect(off.custom.contains(#""banner":true"#))
            #expect(on.custom.contains(#""banner":false"#))
            #expect(on.custom.contains(#""locked":false"#))
            #expect(allowed.custom.contains(#""banner":true"#))
        }
        if site == "leboncoin.fr" {
            withKnownIssue("leboncoin shows its Didomi dialog only on some loads, and EasyList Cookie does not hide it", isIntermittent: true, banners)
        } else {
            banners()
        }
    }

    @Test func allowedSiteLoadsAsWithoutRules() async throws {
        let url = "https://www.marmiton.org/"
        let on = try await Self.load(url, rules: Self.lists())
        let allowed = try await Self.load(url, rules: Self.lists(allowing: ["marmiton.org"]))
        Self.report("toggle \(url): ad/tracker blocked \(on.ads), allowed \(allowed.ads)")
        #expect(allowed.ads > on.ads)
    }

    @Test func adblockTesterScore() async throws {
        let url = "https://adblock-tester.com/"
        let probe = "document.querySelector('.final-score-value')?.textContent.trim()"
        let on = try await Self.load(url, rules: Self.lists(), settle: 15, probe: probe)
        let off = try await Self.load(url, rules: [], settle: 15, probe: probe)
        Self.report("adblock-tester score on \(on.custom) off \(off.custom)")
        #expect(Int(on.custom) ?? 0 > Int(off.custom) ?? 0)
    }

    @Test func youTubeAdsArePruned() async throws {
        let url = "https://www.youtube.com/watch?v=jNQXAC9IVRw"
        let probe = """
        JSON.stringify({
          parse: JSON.parse('{"adPlacements":[1],"playerResponse":{"playerAds":[1]},"x":1}'),
          initial: (window.ytInitialPlayerResponse = {adPlacements: [1], videoDetails: {}}, Object.keys(window.ytInitialPlayerResponse)),
          video: !!document.querySelector('video'),
          playing: [...document.querySelectorAll('video, audio')].filter(m => !m.paused && !m.muted).length,
          host: location.hostname
        })
        """
        let on = try await Self.load(url, rules: Self.lists(), script: ContentBlocker.youTubeScript, settle: 8, probe: probe)
        let off = try await Self.load(url, rules: [], settle: 8, probe: probe)
        Self.report("youtube on \(on.custom) off \(off.custom)")
        #expect(on.custom.contains(#""parse":{"playerResponse":{},"x":1}"#))
        #expect(on.custom.contains(#""initial":["videoDetails"]"#))
        #expect(on.custom.contains(#""video":true"#))
        #expect(on.custom.contains(#""playing":0"#))
        #expect(off.custom.contains(#""playing":0"#))
        #expect(off.custom.contains("adPlacements"))
    }
}
