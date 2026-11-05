import AppKit
import Foundation
import QuartzCore
import Testing
import WebKit
@testable import Elio

// Times real page loads with Elio's configuration and without each of its pieces.
// Run with ELIO_NETWORK_TESTS=1 ELIO_BENCH=1 swift test --filter PageLoadBenchmark; ELIO_BENCH_OUT=<file.csv> keeps the rows.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["ELIO_BENCH"] == "1" && ProcessInfo.processInfo.environment["ELIO_NETWORK_TESTS"] == "1"),
       .serialized)
struct PageLoadBenchmark {
    enum Variant: String, CaseIterable {
        case baseline, full, noRules, noExtensions, noScripts, noDelegate, noUserAgent, netOnly, cssOnly
    }

    static let sites = [
        "https://www.lemonde.fr/", "https://www.leboncoin.fr/", "https://github.com/", "https://www.youtube.com/",
        "https://fr.wikipedia.org/wiki/Paris", "https://www.google.com/search?q=meteo+paris", "https://www.amazon.fr/",
        "https://www.reddit.com/",
    ]

    struct Timing {
        var commit: Double?
        var finish: Double?
        var dcl: Double?
        var load: Double?
        var maxGap = 0.0
        var failed: String?
    }

    // Records the four moments, then hands every delegate call to Elio's own delegate.
    final class Recorder: NSObject, WKNavigationDelegate {
        let inner: (any WKNavigationDelegate)?
        let start = CACurrentMediaTime()
        var timing = Timing()
        var done: CheckedContinuation<Void, Never>?

        init(inner: (any WKNavigationDelegate)?) { self.inner = inner }

        private var elapsed: Double { (CACurrentMediaTime() - start) * 1000 }

        func finish() { done?.resume(); done = nil }

        override func responds(to selector: Selector!) -> Bool {
            super.responds(to: selector) || (inner?.responds(to: selector) ?? false)
        }

        override func forwardingTarget(for selector: Selector!) -> Any? {
            inner?.responds(to: selector) == true ? inner : nil
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            inner?.webView?(webView, didStartProvisionalNavigation: navigation)
        }

        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            if timing.commit == nil { timing.commit = elapsed }
            inner?.webView?(webView, didCommit: navigation)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            timing.finish = elapsed
            inner?.webView?(webView, didFinish: navigation)
            finish()
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
            timing.failed = (error as NSError).localizedDescription
            inner?.webView?(webView, didFail: navigation, withError: error)
            finish()
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
            timing.failed = (error as NSError).localizedDescription
            inner?.webView?(webView, didFailProvisionalNavigation: navigation, withError: error)
            finish()
        }
    }

    private static var rules: [WKContentRuleList] = []
    private static let ruleFolder = FileManager.default.temporaryDirectory.appending(path: "ElioBench-rules", directoryHint: .isDirectory)
    private static var stores: [UUID] = []

    static func ruleLists() async throws -> [WKContentRuleList] {
        if !rules.isEmpty { return rules }
        try? FileManager.default.removeItem(at: ruleFolder)
        let store = try #require(WKContentRuleListStore(url: ruleFolder))
        for chunk in try await BlockingIntegrationTests.chunks() {
            rules.append(try #require(try await store.compileContentRuleList(forIdentifier: chunk.id, encodedContentRuleList: chunk.json)))
        }
        return rules
    }

    static func configuration(_ variant: Variant, store: WKWebsiteDataStore) async throws -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = store
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        configuration.userContentController.addUserScript(WKUserScript(
            source: "document.addEventListener('play', (e) => { e.target.muted = true; e.target.pause(); }, true);",
            injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page
        ))
        guard variant != .baseline else { return configuration }
        configuration.preferences.isElementFullscreenEnabled = true
        if variant != .noUserAgent { configuration.applicationNameForUserAgent = "Version/\(ProcessInfo.processInfo.operatingSystemVersion.majorVersion).0 Safari/605.1.15" }
        if variant != .noScripts {
            LoginAssistant.shared.install(in: configuration.userContentController)
            configuration.userContentController.addUserScript(WKUserScript(
                source: ContentBlocker.youTubeScript, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page
            ))
        }
        if variant != .noRules {
            try await ruleLists()
                .filter { variant == .netOnly ? !$0.identifier.hasPrefix("css") : variant == .cssOnly ? $0.identifier.hasPrefix("css") : true }
                .forEach(configuration.userContentController.add)
        }
        if variant != .noExtensions {
            configuration.webExtensionController = extensions.controller
        }
        return configuration
    }

    private static let extensions = WebExtensions()

    static func load(_ url: String, variant: Variant, store: WKWebsiteDataStore) async throws -> Timing {
        let configuration = try await configuration(variant, store: store)
        let frame = NSRect(x: 0, y: 0, width: 1280, height: 900)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
        let session = variant == .baseline ? nil : FilSession(filID: UUID(), configuration: configuration)
        let webView = session?.webView ?? WKWebView(frame: frame, configuration: configuration)
        webView.frame = frame
        window.contentView = webView
        window.orderBack(nil)
        defer { window.close() }
        let recorder = Recorder(inner: variant == .baseline || variant == .noDelegate ? nil : session)
        webView.navigationDelegate = recorder

        var last = CACurrentMediaTime()
        var maxGap = 0.0
        let ticker = Timer(timeInterval: 0.005, repeats: true) { _ in
            let now = CACurrentMediaTime()
            maxGap = max(maxGap, now - last)
            last = now
        }
        RunLoop.main.add(ticker, forMode: .common)
        await withCheckedContinuation { continuation in
            recorder.done = continuation
            webView.load(URLRequest(url: URL(string: url)!))
            Task { try? await Task.sleep(for: .seconds(25)); recorder.finish() }
        }
        ticker.invalidate()

        var timing = recorder.timing
        timing.maxGap = maxGap * 1000
        if timing.finish == nil, timing.failed == nil { timing.failed = "timeout" }
        let js = "(() => { const n = performance.getEntriesByType('navigation')[0]; return n ? [n.domContentLoadedEventEnd, n.loadEventEnd] : []; })()"
        if let values = try? await webView.evaluateJavaScript(js) as? [Double], values.count == 2 {
            timing.dcl = values[0] > 0 ? values[0] : nil
            timing.load = values[1] > 0 ? values[1] : nil
        }
        webView.navigationDelegate = nil
        return timing
    }

    static func format(_ value: Double?) -> String { value.map { String(format: "%.0f", $0) } ?? "" }

    @Test func pageLoads() async throws {
        _ = try await Self.ruleLists()
        var rows = ["run,site,variant,cache,commit,dcl,load,finish,maxGap,failed"]
        let runs = Int(ProcessInfo.processInfo.environment["ELIO_BENCH_RUNS"] ?? "") ?? 3
        let variants = ProcessInfo.processInfo.environment["ELIO_BENCH_VARIANTS"]?.split(separator: ",").compactMap { Variant(rawValue: String($0)) }
            ?? Variant.allCases.filter { ![.netOnly, .cssOnly].contains($0) }
        for run in 1...runs {
            let only = ProcessInfo.processInfo.environment["ELIO_BENCH_SITES"]?.split(separator: ",").map(String.init)
            for site in Self.sites where only?.contains(where: site.contains) ?? true {
                for variant in variants.shuffled() {
                    let id = UUID()
                    Self.stores.append(id)
                    let store = WKWebsiteDataStore(forIdentifier: id)
                    for cache in ["cold", "warm"] {
                        let t = try await Self.load(site, variant: variant, store: store)
                        let host = URL(string: site)!.host()!
                        let row = "\(run),\(host),\(variant.rawValue),\(cache),\(Self.format(t.commit)),\(Self.format(t.dcl)),\(Self.format(t.load)),\(Self.format(t.finish)),\(Self.format(t.maxGap)),\(t.failed ?? "")"
                        print("[bench] " + row)
                        rows.append(row)
                    }
                }
            }
        }
        if let out = ProcessInfo.processInfo.environment["ELIO_BENCH_OUT"] {
            try rows.joined(separator: "\n").write(toFile: out, atomically: true, encoding: .utf8)
        }
        try await Task.sleep(for: .seconds(2))
        for id in Self.stores { try? await WKWebsiteDataStore.remove(forIdentifier: id) }
        try? FileManager.default.removeItem(at: Self.ruleFolder)
    }

    // What Store.save() pays on the main thread after every page once visits have piled up.
    @Test(arguments: [50, 500, 2000])
    func saveCost(visitsPerFil: Int) throws {
        let fils = (0..<40).map { n in
            var fil = Fil(title: "Fil \(n)", currentURL: URL(string: "https://example.com/\(n)"))
            fil.visits = (0..<visitsPerFil).map { Visit(url: URL(string: "https://example.com/\(n)/page/\($0)?q=some+query")!, title: "A page title number \($0)", date: .now) }
            return fil
        }
        let history = (0..<400).map { HistoryEntry(filID: UUID(), url: URL(string: "https://example.com/h/\($0)")!, title: "History \($0)", date: .now) }
        let file = FileManager.default.temporaryDirectory.appending(path: "ElioBench-save.json")
        defer { try? FileManager.default.removeItem(at: file) }
        let start = CACurrentMediaTime()
        let data = try JSONEncoder().encode(["fils": fils]) + JSONEncoder().encode(history)
        try data.write(to: file, options: .atomic)
        let ms = (CACurrentMediaTime() - start) * 1000
        print("[bench] save \(40 * visitsPerFil) visits: \(data.count / 1024) KB in \(String(format: "%.1f", ms)) ms")
    }
}
