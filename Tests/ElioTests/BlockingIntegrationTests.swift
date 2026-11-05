import AppKit
import Foundation
import QuartzCore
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

    struct Blocking {
        var rules: [WKContentRuleList]
        var cosmetics: GenericCosmetics?
        var allowing: [String] = []
    }

    private static var compiled: [String: [WKContentRuleList]] = [:]
    private static var converted: [FilterConverter.Chunk] = []
    static var cosmetic = ""
    private static let store: WKContentRuleListStore = {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ElioTests-rules", directoryHint: .isDirectory)
        try? FileManager.default.removeItem(at: folder)
        return WKContentRuleListStore(url: folder)!
    }()

    static func chunks() async throws -> [FilterConverter.Chunk] {
        try await convert().chunks
    }

    static func convert() async throws -> (chunks: [FilterConverter.Chunk], cosmetic: String) {
        var texts: [String] = []
        for list in FilterList.all where list.bundled {
            let (data, response) = try await URLSession.shared.data(from: list.url)
            try #require((response as? HTTPURLResponse)?.statusCode == 200, "\(list.id) download failed")
            texts.append(String(decoding: data, as: UTF8.self))
        }
        return await Task.detached { FilterConverter.convert(texts) }.value
    }

    static func lists(allowing hosts: [String] = []) async throws -> [WKContentRuleList] {
        let key = hosts.joined(separator: ",")
        if let lists = compiled[key] { return lists }
        if converted.isEmpty { (converted, cosmetic) = try await convert() }
        var lists: [WKContentRuleList] = []
        for chunk in converted {
            let json = hosts.isEmpty ? chunk.json : FilterConverter.appending(FilterConverter.allowRule(for: hosts), to: chunk.json)
            lists.append(try #require(try await store.compileContentRuleList(forIdentifier: chunk.id + key, encodedContentRuleList: json)))
        }
        compiled[key] = lists
        return lists
    }

    static func blocking(allowing hosts: [String] = []) async throws -> Blocking {
        let rules = try await lists(allowing: hosts)
        return Blocking(rules: rules, cosmetics: GenericCosmetics(text: cosmetic), allowing: hosts)
    }

    // Elio 0.16: the generic selectors as WebKit rules, matched on every page.
    static func legacyBlocking() async throws -> Blocking {
        let rules = try await lists().filter { !$0.identifier.hasPrefix("css") }
        if let legacy = compiled["legacy"] { return Blocking(rules: rules + legacy) }
        var lines: [String] = []
        var off: [String] = []
        for line in cosmetic.split(separator: "\n") {
            if line.hasPrefix("@") { off.append("*" + line.dropFirst()); continue }
            let parts = line.split(separator: "\t", maxSplits: 1)
            let except = parts.count > 1 ? parts[1].split(separator: ",").map { "*" + $0 } : nil
            lines.append(FilterConverter.Rule(unlessDomain: except, action: "css-display-none", selector: String(parts[0])).encoded)
        }
        if !off.isEmpty { lines.append(FilterConverter.Rule(ifDomain: off, action: "ignore-previous-rules").encoded) }
        var legacy = [try #require(try await store.compileContentRuleList(forIdentifier: "legacy-generic", encodedContentRuleList: "[" + lines.joined(separator: ",") + "]"))]
        for chunk in converted where chunk.id.hasPrefix("css") {
            let json = chunk.json.replacingOccurrences(of: "\"resource-type\":[\"document\"],", with: "")
            legacy.append(try #require(try await store.compileContentRuleList(forIdentifier: "legacy-" + chunk.id, encodedContentRuleList: json)))
        }
        compiled["legacy"] = legacy
        return Blocking(rules: rules + legacy)
    }

    static func install(_ blocking: Blocking?, in controller: WKUserContentController) {
        guard let blocking else { return }
        blocking.rules.forEach(controller.add)
        guard let cosmetics = blocking.cosmetics else { return }
        let allowing = blocking.allowing
        controller.addScriptMessageHandler(GenericCosmeticsHandler { tokens, first, url in
            let host = url?.host()?.lowercased() ?? ""
            if allowing.contains(where: { host == $0 || host.hasSuffix("." + $0) }) { return nil }
            return cosmetics.reply(tokens: tokens, first: first, url: url)
        }, contentWorld: GenericCosmetics.world, name: "elioCosmetic")
        controller.addUserScript(WKUserScript(source: GenericCosmetics.script, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: GenericCosmetics.world))
    }

    final class Waiter: NSObject, WKNavigationDelegate {
        var done: CheckedContinuation<Void, Never>?
        func finish() { done?.resume(); done = nil }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish() }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { finish() }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { finish() }
    }

    static func load(_ url: String, blocking: Blocking?, script: String? = nil, settle: Double = 6, probe: String = "''") async throws -> Page {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        configuration.userContentController.addUserScript(WKUserScript(
            source: "document.addEventListener('play', (e) => { e.target.muted = true; e.target.pause(); }, true);",
            injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page
        ))
        install(blocking, in: configuration.userContentController)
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
        let on = try await Self.load(url, blocking: Self.blocking())
        let off = try await Self.load(url, blocking: nil)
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
        let off = try await Self.load(url, blocking: nil, probe: Self.bannerProbe)
        let on = try await Self.load(url, blocking: Self.blocking(), probe: Self.bannerProbe)
        let allowed = try await Self.load(url, blocking: Self.blocking(allowing: [site]), probe: Self.bannerProbe)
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

    static func specificSelectors(on host: String) -> [String] {
        converted.filter { $0.id.hasPrefix("css") }.flatMap { chunk -> [String] in
            let rules = (try? JSONSerialization.jsonObject(with: Data(chunk.json.utf8)) as? [[String: [String: Any]]]) ?? []
            return rules.compactMap { rule in
                let domains = (rule["trigger"]?["if-domain"] as? [String] ?? []).map { $0.replacingOccurrences(of: "*", with: "") }
                guard domains.contains(where: { host == $0 || host.hasSuffix("." + $0) }) else { return nil }
                return rule["action"]?["selector"] as? String
            }
        }
    }

    // The new hiding (site rules once per page, generic ones after load) must hide what Elio 0.16 hid.
    @Test(arguments: ["https://www.lemonde.fr/", "https://www.marmiton.org/", "https://www.leboncoin.fr/", "https://www.leparisien.fr/",
                      "https://www.jeuxvideo.com/"])
    func hidingMatchesTheOldRules(url: String) async throws {
        _ = try await Self.lists()
        let host = URL(string: url)!.host()!
        let selectors = GenericCosmetics(text: Self.cosmetic).selectors(on: host) + Self.specificSelectors(on: host)
        let data = try JSONSerialization.data(withJSONObject: selectors)
        let probe = """
        JSON.stringify((() => {
          const seen = new Set();
          let hidden = 0, shown = 0;
          for (const selector of \(String(decoding: data, as: UTF8.self))) {
            let found;
            try { found = document.querySelectorAll(selector); } catch (e) { continue; }
            for (const element of found) {
              if (seen.has(element)) continue;
              seen.add(element);
              if (element.getClientRects().length === 0) hidden++; else shown++;
            }
          }
          return {hidden, shown};
        })())
        """
        let off = try await Self.load(url, blocking: nil, probe: probe)
        let before = try await Self.load(url, blocking: Self.legacyBlocking(), probe: probe)
        let after = try await Self.load(url, blocking: Self.blocking(), probe: probe)
        Self.report("hidden \(host) selectors \(selectors.count): off \(off.custom) before \(before.custom) after \(after.custom)")
        let shown = { (page: Page) in (try? JSONSerialization.jsonObject(with: Data(page.custom.utf8)) as? [String: Int])?["shown"] ?? -1 }
        #expect(shown(before) == 0)
        #expect(shown(after) == 0)
    }

    // What the first page of a launch waits for on the blocker side: looking up the compiled lists, then reading the generic selectors.
    @Test func startupLookups() async throws {
        let ids = try await Self.lists().map(\.identifier)
        let folder = FileManager.default.temporaryDirectory.appending(path: "ElioTests-rules", directoryHint: .isDirectory)
        var serial: [Double] = []
        var parallel: [Double] = []
        for _ in 0..<5 {
            var start = CACurrentMediaTime()
            let store = try #require(WKContentRuleListStore(url: folder))
            for id in ids { _ = try await store.contentRuleList(forIdentifier: id) }
            serial.append((CACurrentMediaTime() - start) * 1000)
            start = CACurrentMediaTime()
            let fresh = try #require(WKContentRuleListStore(url: folder))
            let tasks = ids.map { id in Task { try? await fresh.contentRuleList(forIdentifier: id) } }
            for task in tasks { _ = await task.value }
            parallel.append((CACurrentMediaTime() - start) * 1000)
        }
        let text = Self.cosmetic
        let start = CACurrentMediaTime()
        let cosmetics = await Task.detached { GenericCosmetics(text: text) }.value
        let parse = (CACurrentMediaTime() - start) * 1000
        Self.report("startup lookups ms serial \(serial.map { Int($0) }) parallel \(parallel.map { Int($0) }), generic parse \(Int(parse)) ms for \(cosmetics.count) selectors")
    }

    @Test func allowedSiteLoadsAsWithoutRules() async throws {
        let url = "https://www.marmiton.org/"
        let on = try await Self.load(url, blocking: Self.blocking())
        let allowed = try await Self.load(url, blocking: Self.blocking(allowing: ["marmiton.org"]))
        Self.report("toggle \(url): ad/tracker blocked \(on.ads), allowed \(allowed.ads)")
        #expect(allowed.ads > on.ads)
    }

    @Test func adblockTesterScore() async throws {
        let url = "https://adblock-tester.com/"
        let probe = "document.querySelector('.final-score-value')?.textContent.trim()"
        let on = try await Self.load(url, blocking: Self.blocking(), settle: 15, probe: probe)
        let off = try await Self.load(url, blocking: nil, settle: 15, probe: probe)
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
        let on = try await Self.load(url, blocking: Self.blocking(), script: ContentBlocker.youTubeScript, settle: 8, probe: probe)
        let off = try await Self.load(url, blocking: nil, settle: 8, probe: probe)
        Self.report("youtube on \(on.custom) off \(off.custom)")
        #expect(on.custom.contains(#""parse":{"playerResponse":{},"x":1}"#))
        #expect(on.custom.contains(#""initial":["videoDetails"]"#))
        #expect(on.custom.contains(#""video":true"#))
        #expect(on.custom.contains(#""playing":0"#))
        #expect(off.custom.contains(#""playing":0"#))
        #expect(off.custom.contains("adPlacements"))
    }
}
