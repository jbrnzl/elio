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

    private func page(_ html: String = "", at address: String = "https://www.youtube.com/watch?v=abc&t=42", trace: YouTubeTrace? = nil,
                      walls: YouTubeTrace? = nil, store: WKWebsiteDataStore = .nonPersistent()) async -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = store
        if let trace { configuration.userContentController.add(trace, contentWorld: .page, name: YouTubeTrace.name) }
        if let walls {
            configuration.userContentController.add(walls, contentWorld: YouTubeTrace.world, name: YouTubeTrace.wallName)
            configuration.userContentController.addUserScript(
                WKUserScript(source: YouTubeTrace.wallScript, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: YouTubeTrace.world))
        }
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

    private func wait(for script: String, in webView: WKWebView, tenths: Int = 60) async throws {
        for _ in 0..<tenths {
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
        #expect(try await run("const ask = window.asks[0]; return [ask.id, ask.start, ask.request.params, ask.request.playbackContext.contentPlaybackContext.referer]", in: webView)
            == #"["abc",42,"oAEBogYBLg","x#reloadxhr"]"#)
        try await wait(for: "window.asks.length === 2", in: webView)
        #expect(try await run("return window.asks[1].request.params", in: webView) == #""eAFgAQ""#)

        _ = try await run("window.answer = { playabilityStatus: { status: 'OK' }, videoDetails: { videoId: 'abc' } }; return 0", in: webView)
        try await Task.sleep(for: .seconds(3.2))
        #expect(try await run("return window.asks.length", in: webView) == "2")
        #expect(try await run("return window.request().params", in: webView) == #""eAFgAQ""#)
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

    // What YouTube checks to tell a browser someone tampered with: each replaced built-in must read as the original.
    @Test func theReplacedBuiltInsCannotBeToldFromTheOriginals() async throws {
        let look = """
        const text = (fn) => [fn.name, fn.length, Object.prototype.hasOwnProperty.call(fn, 'prototype'), Function.prototype.toString.call(fn)].join('|');
        return [fetch, JSON.parse, JSON.stringify, Promise.prototype.then, setTimeout, Function.prototype.toString, XMLHttpRequest.prototype.open,
                Node.prototype.appendChild, Response.prototype.json, Object.getOwnPropertyDescriptor(XMLHttpRequest.prototype, 'responseText').get,
                Object.getOwnPropertyDescriptor(XMLHttpRequest.prototype, 'response').get].map(text)
        """
        let untouched = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        let waiter = Waiter()
        untouched.navigationDelegate = waiter
        await withCheckedContinuation { continuation in
            waiter.done = continuation
            untouched.loadHTMLString("", baseURL: URL(string: "https://www.youtube.com/watch?v=abc"))
        }
        let original = try await run(look, in: untouched)
        let webView = await page()
        #expect(try await run(look, in: webView) == original)
        #expect(original.contains("fetch|1|false|function fetch()"))
        // Once the page has set its first player data, the property is a plain one again.
        _ = try await run("window.ytInitialPlayerResponse = { adPlacements: [1], videoDetails: {} }; return 0", in: webView)
        #expect(try await run("const d = Object.getOwnPropertyDescriptor(window, 'ytInitialPlayerResponse'); return ['value' in d, 'get' in d, Object.keys(d.value)]", in: webView)
            == #"[true,false,["videoDetails"]]"#)
    }

    @Test func aWallThatStaysIsWrittenDown() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "ElioTests-wall-\(UUID().uuidString)/youtube-wall.log")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let webView = await page(Self.player, walls: YouTubeTrace(file: file.path))
        _ = try await run("window.answer = window.walled(); return 0", in: webView)
        try await wait(for: "window.asks.length === 5", in: webView, tenths: 160)
        var report = ""
        for _ in 0..<60 where report.isEmpty {
            // A page that is not on screen only keeps its timers going while it is spoken to.
            _ = try await run("return 0", in: webView)
            try await Task.sleep(for: .milliseconds(100))
            report = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        }
        #expect(report.contains(#""walled":true"#) && report.contains("3037019"))
        #expect(report.components(separatedBy: #""ask":"abc""#).count == 6)
        #expect(try await run("return localStorage.getItem('elio-youtube-shape')", in: webView) == "null")
        #expect(try await run("return window.request().params === undefined", in: webView) == "true")
    }

    static let drawWall = """
    document.querySelector('yt-playability-error-supported-renderers').innerHTML = '<ytd-enforcement-message-view-model>wall</ytd-enforcement-message-view-model>';
    """

    @Test func aWallThePageDrawsIsAskedAgainWhateverTheAnswerLooksLike() async throws {
        let webView = await page(Self.player)
        _ = try await run("window.answer = { playabilityStatus: { status: 'UNPLAYABLE', errorScreen: { somethingNew: {} } } }; \(Self.drawWall) return 0", in: webView)
        try await wait(for: "window.asks.length === 1", in: webView)
        #expect(try await run("return [window.asks[0].id, window.asks[0].request.params]", in: webView) == #"["abc","oAEBogYBLg"]"#)
    }

    @Test func aWalledShortIsAskedAgainInItsOwnPlayer() async throws {
        let short = Self.player.replacingOccurrences(of: #"id="movie_player""#, with: #"id="shorts-player""#)
            .replacingOccurrences(of: "getElementById('movie_player')", with: "getElementById('shorts-player')")
        let webView = await page(short, at: "https://www.youtube.com/shorts/abcdefghijk")
        _ = try await run("window.answer = window.walled(); return 0", in: webView)
        try await wait(for: "window.asks.length === 1", in: webView)
        #expect(try await run("return [window.asks[0].id, window.asks[0].request.params]", in: webView) == #"["abcdefghijk","oAEBogYBLg"]"#)
    }

    @Test func theShapeThatPlayedIsAskedFirstFromThenOn() async throws {
        let store = WKWebsiteDataStore.nonPersistent()
        let webView = await page(Self.player, store: store)
        _ = try await run("document.getElementById('movie_player').getStatsForNerds = () => window.stats || {}; window.answer = window.walled(); return 0", in: webView)
        try await wait(for: "window.asks.length === 1", in: webView)
        _ = try await run("window.answer = { playabilityStatus: { status: 'OK' }, videoDetails: { videoId: 'abc' } }; window.stats = { resolution: '1280x720@30' }; return 0", in: webView)
        try await wait(for: "localStorage.getItem('elio-youtube-shape') === 'oaeb'", in: webView)
        let next = await page(Self.player, store: store)
        #expect(try await run("return window.request().params", in: next) == #""oAEBogYBLg""#)
    }

    @Test func theWallStaysOutOfSightWhileAskedAgain() async throws {
        let webView = await page(Self.player)
        _ = try await run("window.answer = window.walled(); \(Self.drawWall) return 0", in: webView)
        try await wait(for: "window.asks.length === 1", in: webView)
        #expect(try await run("return getComputedStyle(document.querySelector('ytd-enforcement-message-view-model')).visibility", in: webView) == #""hidden""#)
    }

    @Test func aWalledFirstAnswerIsAskedAgainBeforeThePlayerTakesItIn() async throws {
        let webView = await page(Self.player + "<script>window.ytInitialPlayerResponse = { ...window.walled(), videoDetails: { videoId: 'abc' } }; document.getElementById('movie_player').getPlayerResponse = () => null;</script>")
        try await wait(for: "window.asks.length === 1", in: webView, tenths: 15)
    }

    @Test func aClickToAnotherVideoIsAskedInTheSameShape() async throws {
        let webView = await page(Self.player)
        _ = try await run("window.answer = window.walled(); return 0", in: webView)
        try await wait(for: "window.asks.length === 1", in: webView)
        let click = "JSON.parse(JSON.stringify({ context: { client: { clientName: 'WEB' } }, playerRequest: { videoId: 'def', playbackContext: { contentPlaybackContext: {} } } })).playerRequest.params"
        #expect(try await run("return \(click)", in: webView) == #""oAEBogYBLg""#)
    }

    static let mutedStart = """
        const player = document.getElementById('movie_player');
        window.sound = { muted: true, volume: 0 };
        player.isMuted = () => window.sound.muted;
        player.unMute = () => { window.sound.muted = false; };
        player.setVolume = (volume) => { window.sound.volume = volume; };
        player.getPlayerState = () => window.asks.length ? 1 : -1;
        window.answer = window.walled();
        """

    @Test func aVideoAskedAgainGetsTheSoundSetInThePlayer() async throws {
        let webView = await page(Self.player)
        _ = try await run("""
            sessionStorage.setItem('yt-player-volume', JSON.stringify({ data: JSON.stringify({ volume: 64, muted: false }) }));
            \(Self.mutedStart) return 0
            """, in: webView)
        try await wait(for: "window.sound.muted === false", in: webView)
        #expect(try await run("return window.sound", in: webView) == #"{"muted":false,"volume":64}"#)
    }

    @Test func aVideoMutedInThePlayerStaysMuted() async throws {
        let webView = await page(Self.player)
        _ = try await run("""
            localStorage.setItem('yt-player-volume', JSON.stringify({ data: JSON.stringify({ volume: 80, muted: true }) }));
            \(Self.mutedStart) return 0
            """, in: webView)
        try await wait(for: "window.asks.length === 1", in: webView)
        try await Task.sleep(for: .seconds(1))
        #expect(try await run("return window.sound.muted", in: webView) == "true")
    }

    @Test func theVideoAskedAgainIsTheOneOfThePage() async throws {
        let webView = await page(Self.player)
        _ = try await run("window.answer = { playabilityStatus: { status: 'OK' }, videoDetails: { videoId: 'before' } }; \(Self.drawWall) return 0", in: webView)
        try await wait(for: "window.asks.length === 1", in: webView)
        #expect(try await run("return window.asks[0].id", in: webView) == #""abc""#)
    }

    // The shapes of YouTube's refusal that are not its player error with the troubleshooting link.
    @Test(arguments: [
        "{ playabilityStatus: { status: 'UNPLAYABLE', errorScreen: { button: { url: 'https://support.google.com/youtube/answer/14129599' } } } }",
        "{ playabilityStatus: { status: 'UNPLAYABLE', errorScreen: { enforcementMessageViewModel: { title: { content: 'x' } } } } }",
        "{ playabilityStatus: { status: 'UNPLAYABLE' }, auxiliaryUi: { messageRenderers: { enforcementMessageViewModel: {} } } }",
    ])
    func theOtherShapesOfAWallAreAskedAgainToo(answer: String) async throws {
        let webView = await page(Self.player)
        _ = try await run("window.answer = \(answer); return 0", in: webView)
        try await wait(for: "window.asks.length === 1", in: webView)
        #expect(try await run("return window.asks.length", in: webView) == "1")
    }

    @Test func aWallDrawnOverAVideoThatPlaysIsTakenDownAndWrittenDown() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "ElioTests-wall-\(UUID().uuidString)/youtube-wall.log")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let webView = await page(Self.player, walls: YouTubeTrace(file: file.path))
        _ = try await run("\(Self.drawWall) return 0", in: webView)
        try await wait(for: "document.querySelector('yt-playability-error-supported-renderers').hidden", in: webView)
        #expect(try await run("return document.querySelector('ytd-watch-flexy').hasAttribute('player-unavailable')", in: webView) == "false")
        var report = ""
        for _ in 0..<40 where report.isEmpty {
            _ = try await run("return 0", in: webView)
            try await Task.sleep(for: .milliseconds(100))
            report = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        }
        #expect(report.contains("drawn over a video that plays"))
        #expect(try await run("return window.asks.length", in: webView) == "0")
    }

    @Test func aVideoYouTubeWillNotPlayIsLeftAloneAndWrittenDown() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "ElioTests-wall-\(UUID().uuidString)/youtube-wall.log")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let webView = await page(Self.player, walls: YouTubeTrace(file: file.path))
        _ = try await run("window.answer = { playabilityStatus: { status: 'UNPLAYABLE', reason: 'Private video' } }; return 0", in: webView)
        var report = ""
        for _ in 0..<40 where report.isEmpty {
            _ = try await run("return 0", in: webView)
            try await Task.sleep(for: .milliseconds(100))
            report = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        }
        #expect(report.contains("unplayable, left alone") && report.contains("Private video"))
        #expect(try await run("return window.asks.length", in: webView) == "0")
    }

    @Test func aVideoThatStallsIsWrittenDownAndLeftToThePlayer() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "ElioTests-wall-\(UUID().uuidString)/youtube-wall.log")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let webView = await page(Self.player, walls: YouTubeTrace(file: file.path))
        _ = try await run("""
            const player = document.getElementById('movie_player');
            player.getPlayerStateObject = () => ({ isBuffering: true });
            player.getStatsForNerds = () => ({ debug_info: 'x', buffer_health_seconds: '0.40 s', resolution: '1920x1080' });
            return 0
            """, in: webView)
        var report = ""
        for _ in 0..<130 where report.isEmpty {
            _ = try await run("return 0", in: webView)
            try await Task.sleep(for: .milliseconds(100))
            report = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        }
        #expect(report.contains(#""report":"stalls""#) && report.contains("1920x1080"))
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
