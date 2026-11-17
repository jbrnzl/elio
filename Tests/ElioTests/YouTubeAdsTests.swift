import Foundation
import Testing
import WebKit
@testable import Elio

// The YouTube script on a made-up watch page: nothing here reaches the network.
@MainActor
@Suite(.serialized)
struct YouTubeAdsTests {
    final class Waiter: NSObject, WKNavigationDelegate {
        var done: CheckedContinuation<Void, Never>?
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { done?.resume(); done = nil }
    }

    static let player = """
    <ytd-watch-flexy player-unavailable><div id="movie_player"></div></ytd-watch-flexy>
    <yt-playability-error-supported-renderers></yt-playability-error-supported-renderers>
    <script>
      window.asks = [];
      window.answer = { playabilityStatus: { status: 'OK' }, videoDetails: { videoId: 'abc' } };
      window.request = () => JSON.parse(JSON.stringify({
        videoId: 'abc', context: { client: { clientName: 'WEB' } }, playbackContext: { contentPlaybackContext: { referer: 'x' } }
      }));
      const player = document.getElementById('movie_player');
      player.getPlayerResponse = () => window.answer;
      player.loadVideoById = (id, start) => { window.asks.push({ id, start, request: window.request() }); };
      window.walled = () => ({
        playabilityStatus: { status: 'UNPLAYABLE', errorScreen: { playerErrorMessageRenderer: { subreason: { runs: [
          { navigationEndpoint: { urlEndpoint: { url: 'https://support.google.com/youtube/answer/3037019' } } }
        ] } } } }
      });
    </script>
    """

    private func page(_ html: String = "", at address: String = "https://www.youtube.com/watch?v=abc&t=42", trace: YouTubeTrace? = nil) async -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        if let trace { configuration.userContentController.add(trace, contentWorld: .page, name: YouTubeTrace.name) }
        configuration.userContentController.addUserScript(
            WKUserScript(source: ContentBlocker.youTubeScript, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page))
        let webView = WKWebView(frame: .zero, configuration: configuration)
        let waiter = Waiter()
        webView.navigationDelegate = waiter
        await withCheckedContinuation { continuation in
            waiter.done = continuation
            webView.loadHTMLString(html, baseURL: URL(string: address))
        }
        return webView
    }

    private func run(_ script: String, in webView: WKWebView) async throws -> String {
        try await webView.callAsyncJavaScript("return JSON.stringify(await (async () => { \(script) })())", contentWorld: .page) as? String ?? ""
    }

    private func wait(for script: String, in webView: WKWebView) async throws {
        for _ in 0..<60 {
            if try await run("return \(script)", in: webView) == "true" { return }
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    @Test func adsLeaveThePlayerData() async throws {
        let webView = await page()
        #expect(try await run(#"return JSON.parse('{"adPlacements":[1],"playerResponse":{"playerAds":[1]},"x":1}')"#, in: webView)
            == #"{"playerResponse":{},"x":1}"#)
        #expect(try await run(#"return JSON.parse('[{"playerResponse":{"adSlots":[1],"videoDetails":{}}}]')"#, in: webView)
            == #"[{"playerResponse":{"videoDetails":{}}}]"#)
        let shorts = #"{"entries":[{"command":{"reelWatchEndpoint":{"adClientParams":{"isAd":true}}}},{"command":{"reelWatchEndpoint":{"videoId":"a"}}}]}"#
        #expect(try await run("return JSON.parse('\(shorts)').entries.length", in: webView) == "1")
        #expect(try await run("window.ytInitialPlayerResponse = { adPlacements: [1], videoDetails: {} }; return Object.keys(window.ytInitialPlayerResponse)", in: webView)
            == #"["videoDetails"]"#)
        #expect(try await run("return [JSON.parse, JSON.stringify, fetch, setTimeout].every((f) => String(f).includes('[native code]'))", in: webView) == "true")
    }

    @Test func otherSitesAreLeftAlone() async throws {
        let webView = await page(at: "https://example.com/watch?v=abc")
        #expect(try await run(#"return JSON.parse('{"adPlacements":[1]}')"#, in: webView) == #"{"adPlacements":[1]}"#)
    }

    @Test func aWalledVideoIsAskedAgainAnotherWay() async throws {
        let webView = await page(Self.player)
        #expect(try await run("return window.request().params === undefined", in: webView) == "true")
        _ = try await run("window.answer = window.walled(); return 0", in: webView)
        try await wait(for: "window.asks.length === 1", in: webView)
        #expect(try await run("const ask = window.asks[0]; return [ask.id, ask.start, ask.request.params]", in: webView) == #"["abc",42,"oAEBogYBLg"]"#)
        try await wait(for: "window.asks.length === 2", in: webView)
        #expect(try await run("return window.asks[1].request.params", in: webView) == #""YAHI""#)

        _ = try await run("window.answer = { playabilityStatus: { status: 'OK' }, videoDetails: { videoId: 'abc' } }; return 0", in: webView)
        try await Task.sleep(for: .seconds(3.2))
        #expect(try await run("return window.asks.length", in: webView) == "2")
        #expect(try await run("return window.request().params", in: webView) == #""YAHI""#)
        #expect(try await run("return document.querySelector('ytd-watch-flexy').hasAttribute('player-unavailable')", in: webView) == "false")
        #expect(try await run("return document.querySelector('yt-playability-error-supported-renderers').hidden", in: webView) == "true")
        #expect(try await run("return JSON.stringify({ videoId: 'abc' })", in: webView) == #""{\"videoId\":\"abc\"}""#)
    }

    @Test func aTracedPageWritesWhatItAnswers() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "ElioTests-youtube-\(UUID().uuidString).log")
        defer { try? FileManager.default.removeItem(at: file) }
        let webView = await page(Self.player, trace: YouTubeTrace(file: file.path))
        _ = try await run("window.answer = window.walled(); return 0", in: webView)
        try await wait(for: "window.asks.length === 1", in: webView)
        try await Task.sleep(for: .milliseconds(300))
        let lines = (try? String(contentsOf: file, encoding: .utf8))?.split(separator: "\n") ?? []
        #expect(lines.contains { $0.contains(#""status":"UNPLAYABLE""#) && $0.contains(#""walled":true"#) && $0.contains("3037019") && $0.contains(#""tries":0"#) })
        #expect(lines.contains { $0.contains(#""ask":"abc""#) && $0.contains(#""shape":0"#) })
    }

    @Test func aVideoYouTubeWillNotPlayIsLeftAlone() async throws {
        let webView = await page(Self.player)
        _ = try await run("window.answer = { playabilityStatus: { status: 'UNPLAYABLE', reason: 'Private video' } }; return 0", in: webView)
        try await Task.sleep(for: .seconds(1.5))
        #expect(try await run("return window.asks.length", in: webView) == "0")
    }

    @Test func aFrameMadeOnThePageSharesItsFetch() async throws {
        let webView = await page("<body></body>")
        let script = "const frame = document.createElement('iframe'); document.body.appendChild(frame); return frame.contentWindow.fetch === window.fetch"
        #expect(try await run(script, in: webView) == "true")
    }

    @Test func theSkippedAdReportAndItsWaitAreDropped() async throws {
        let webView = await page()
        let report = """
        const seen = [];
        await Promise.resolve().then(function () { seen.push('onAbnormalityDetected'); });
        await Promise.resolve().then(function () { seen.push('kept'); });
        return seen
        """
        #expect(try await run(report, in: webView) == #"["kept"]"#)
        let started = Date.now
        #expect(try await run("await new Promise((resolve) => setTimeout(resolve, 17000)); return 1", in: webView) == "1")
        #expect(Date.now.timeIntervalSince(started) < 5)
    }
}
