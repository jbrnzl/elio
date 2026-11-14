import Foundation
import Testing
import WebKit
@testable import Elio

@MainActor
struct MediaBarPickTests {
    private let a = UUID(), b = UUID()
    private let now = Date()

    @Test func hidesTheVisibleFil() {
        let playing = [MediaBarCandidate(id: a, playing: true, paused: false, heardAt: now)]
        #expect(Store.mediaBarPick(playing, hidden: [a], now: now) == nil)
        #expect(Store.mediaBarPick(playing, hidden: [b], now: now) == a)
    }

    @Test func keepsAPausedFilForFiveMinutes() {
        let paused = { at in [MediaBarCandidate(id: a, playing: false, paused: true, heardAt: at)] }
        #expect(Store.mediaBarPick(paused(now.addingTimeInterval(-60)), hidden: [], now: now) == a)
        #expect(Store.mediaBarPick(paused(now.addingTimeInterval(-301)), hidden: [], now: now) == nil)
        #expect(Store.mediaBarPick([MediaBarCandidate(id: a, playing: false, paused: false, heardAt: now)], hidden: [], now: now) == nil)
    }

    @Test func showsTheMostRecent() {
        let candidates = [
            MediaBarCandidate(id: a, playing: true, paused: false, heardAt: now.addingTimeInterval(-120)),
            MediaBarCandidate(id: b, playing: false, paused: true, heardAt: now.addingTimeInterval(-10)),
        ]
        #expect(Store.mediaBarPick(candidates, hidden: [], now: now) == b)
        #expect(Store.mediaBarPick(candidates, hidden: [b], now: now) == a)
    }
}

// A page plays a silent sound and registers mediaSession handlers. Nothing is audible.
@MainActor
@Suite(.serialized)
struct NowPlayingTests {
    private static var silentWAV: String {
        let samples = 8000
        var data = Data("RIFF".utf8)
        func le<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        le(UInt32(36 + samples * 2)); data.append(contentsOf: Array("WAVEfmt ".utf8))
        le(UInt32(16)); le(UInt16(1)); le(UInt16(1)); le(UInt32(8000)); le(UInt32(16000)); le(UInt16(2)); le(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); le(UInt32(samples * 2))
        data.append(Data(count: samples * 2))
        return "data:audio/wav;base64," + data.base64EncodedString()
    }

    private func session(_ script: String = "") async throws -> FilSession {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        MediaWatch.shared.install(in: configuration.userContentController)
        let session = FilSession(filID: UUID(), configuration: configuration)
        session.webView.loadHTMLString("<audio loop src=\"\(Self.silentWAV)\"></audio><script>\(script)</script>", baseURL: URL(string: "https://media.test/"))
        try await until { !session.webView.isLoading }
        return session
    }

    private func run(_ js: String, in session: FilSession) async throws -> Any? {
        try await session.webView.evaluateJavaScript(js)
    }

    private func until(_ condition: () async -> Bool) async throws {
        for _ in 0..<100 where await !condition() { try await Task.sleep(for: .milliseconds(50)) }
        #expect(await condition())
    }

    private static let site = """
    window.hits = [];
    navigator.mediaSession.metadata = new MediaMetadata({ title: 'Silence n°4', artist: 'Personne' });
    window.ret = navigator.mediaSession.setActionHandler('nexttrack', () => hits.push('next'));
    navigator.mediaSession.setActionHandler('pause', () => { hits.push('pause'); document.querySelector('audio').pause(); });
    """

    @Test func readsTitleAndActions() async throws {
        let s = try await session(Self.site)
        #expect(s.nowPlaying == nil)
        _ = try await run("document.querySelector('audio').play(); 1", in: s)
        try await until { s.nowPlaying?.state == .playing }
        #expect(s.nowPlaying?.title == "Silence n°4")
        #expect(s.nowPlaying?.artist == "Personne")
        #expect(s.nowPlaying?.actions == [.nexttrack, .pause])
        #expect(try await run("window.ret === undefined", in: s) as? Bool == true)
    }

    @Test func runsTheSiteHandlers() async throws {
        let s = try await session(Self.site)
        _ = try await run("document.querySelector('audio').play(); 1", in: s)
        try await until { s.nowPlaying?.state == .playing }
        s.mediaAction(.nexttrack)
        try await until { (try? await run("hits.join()", in: s)) as? String == "next" }
        s.mediaAction(.pause)
        try await until { s.nowPlaying?.state == .paused }
        #expect(try await run("hits.join()", in: s) as? String == "next,pause")
    }

    @Test func pausesAndPlaysWithoutHandlers() async throws {
        let s = try await session()
        _ = try await run("document.querySelector('audio').play(); 1", in: s)
        try await until { s.nowPlaying?.state == .playing }
        #expect(s.nowPlaying?.actions.isEmpty == true)
        let heard = s.mediaHeardAt
        s.mediaAction(.pause)
        try await until { s.nowPlaying?.state == .paused && !s.media.playing }
        #expect(s.mediaHeardAt != heard)
        s.mediaAction(.play)
        try await until { s.nowPlaying?.state == .playing }
    }

    @Test func showsAPauseAtOnceAndAQuickResume() async throws {
        let s = try await session()
        _ = try await run("document.querySelector('audio').play(); 1", in: s)
        try await until { s.nowPlaying?.state == .playing }
        s.mediaAction(.pause)
        #expect(s.nowPlaying?.state == .paused)
        s.mediaAction(.play)
        #expect(s.nowPlaying?.state == .playing)
        try await Task.sleep(for: .milliseconds(600))
        #expect(s.nowPlaying?.state == .playing)
        #expect(try await run("document.querySelector('audio').paused", in: s) as? Bool == false)
    }

    @Test func removingAHandlerHidesTheAction() async throws {
        let s = try await session(Self.site)
        _ = try await run("document.querySelector('audio').play(); 1", in: s)
        try await until { s.nowPlaying?.actions.contains(.nexttrack) == true }
        _ = try await run("navigator.mediaSession.setActionHandler('nexttrack', null); 1", in: s)
        try await until { s.nowPlaying?.actions.contains(.nexttrack) == false }
    }

    @Test func leavesNoGlobalsForTheSite() async throws {
        let s = try await session()
        let keys = try await run("Object.keys(window).filter(k => k.toLowerCase().includes('elio')).join()", in: s) as? String
        #expect(keys == "")
        #expect(try await run("typeof window.__elioMediaAction", in: s) as? String == "function")
        #expect(try await run("MediaSession.prototype.setActionHandler.name", in: s) as? String == "setActionHandler")
    }

    @Test func forgetsOnNavigation() async throws {
        let s = try await session(Self.site)
        _ = try await run("document.querySelector('audio').play(); 1", in: s)
        try await until { s.nowPlaying != nil }
        s.webView.loadHTMLString("<p>next</p>", baseURL: URL(string: "https://media.test/other"))
        try await until { s.nowPlaying == nil }
    }
}
