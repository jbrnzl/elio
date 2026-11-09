import AppKit
import Foundation
import Testing
import WebKit
@testable import Elio

@MainActor
struct MediaIndicatorTests {
    @Test func cameraThenMicrophoneThenSound() {
        var media = MediaActivity(playing: true, microphone: .active)
        #expect(media.indicator == .microphone(muted: false))
        media.camera = .muted
        #expect(media.indicator == .camera(muted: true))
        #expect(MediaActivity(playing: true).indicator == .sound)
        #expect(MediaActivity(playing: true, muted: true).indicator == .muted)
        #expect(MediaActivity(muted: true).indicator == .muted)
        #expect(MediaActivity().indicator == nil)
    }

    @Test func capturingKeepsAFilAwake() {
        #expect(MediaActivity(microphone: .muted).isCapturing)
        #expect(!MediaActivity(playing: true).isCapturing)
    }

    @Test func strongestOfAFolder() {
        #expect(MediaIndicator.strongest([nil, .sound, .microphone(muted: false), .muted]) == .microphone(muted: false))
        #expect(MediaIndicator.strongest([.muted, .sound]) == .sound)
        #expect(MediaIndicator.strongest([nil, nil]) == nil)
    }
}

// A page plays a silent sound: the fil sees it, pauses it, mutes and unmutes it. Nothing is audible.
@MainActor
@Suite(.serialized)
struct MediaWatchTests {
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

    private func session(_ html: String? = nil) async throws -> FilSession {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        MediaWatch.shared.install(in: configuration.userContentController)
        let session = FilSession(filID: UUID(), configuration: configuration)
        session.webView.loadHTMLString(html ?? "<audio loop src=\"\(Self.silentWAV)\"></audio>", baseURL: URL(string: "https://media.test/"))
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

    @Test func seesPlayingAndPaused() async throws {
        let s = try await session()
        #expect(!s.media.playing)
        _ = try await run("document.querySelector('audio').play(); 1", in: s)
        try await until { s.media.playing }
        #expect(s.media.indicator == .sound)
        _ = try await run("document.querySelector('audio').pause(); 1", in: s)
        try await until { !s.media.playing }
    }

    @Test func mutesAndUnmutes() async throws {
        let s = try await session()
        _ = try await run("document.querySelector('audio').play(); 1", in: s)
        try await until { s.media.playing }
        s.setMuted(true)
        try await until { (try? await run("document.querySelector('audio').muted", in: s)) as? Bool == true }
        #expect(s.media.indicator == .muted)
        s.setMuted(false)
        try await until { (try? await run("document.querySelector('audio').muted", in: s)) as? Bool == false }
        #expect(s.media.indicator == .sound)
    }

    @Test func pageMutedByItselfIsNotSound() async throws {
        let s = try await session()
        _ = try await run("const a = document.querySelector('audio'); a.muted = true; a.play(); 1", in: s)
        try await Task.sleep(for: .milliseconds(600))
        #expect(!s.media.playing)
    }

    @Test func mutesInsideAFrame() async throws {
        let s = try await session("<iframe srcdoc='<audio loop src=\"\(Self.silentWAV)\"></audio>'></iframe>")
        let audio = "document.querySelector('iframe').contentDocument.querySelector('audio')"
        try await until { (try? await run("!!\(audio)", in: s)) as? Bool == true }
        _ = try await run("\(audio).play(); 1", in: s)
        try await until { s.media.playing }
        s.setMuted(true)
        try await until { (try? await run("\(audio).muted", in: s)) as? Bool == true }
    }

    private static var silentVideo: String {
        let url = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "Fixtures/silent-video.mp4")
        return "data:video/mp4;base64," + ((try? Data(contentsOf: url))?.base64EncodedString() ?? "")
    }

    @Test func removedWhilePlaying() async throws {
        let s = try await session()
        _ = try await run("document.querySelector('audio').play(); 1", in: s)
        try await until { s.media.playing }
        _ = try await run("document.querySelector('audio').remove(); 1", in: s)
        try await until { !s.media.playing }
    }

    @Test func frameRemovedWhilePlaying() async throws {
        let s = try await session("<iframe srcdoc='<audio loop src=\"\(Self.silentWAV)\"></audio>'></iframe>")
        let audio = "document.querySelector('iframe').contentDocument.querySelector('audio')"
        try await until { (try? await run("!!\(audio)", in: s)) as? Bool == true }
        _ = try await run("\(audio).play(); 1", in: s)
        try await until { s.media.playing }
        _ = try await run("document.querySelector('iframe').remove(); 1", in: s)
        try await until { !s.media.playing }
    }

    @Test func frameNavigatedWhilePlaying() async throws {
        let s = try await session("<iframe srcdoc='<audio loop src=\"\(Self.silentWAV)\"></audio>'></iframe>")
        let audio = "document.querySelector('iframe').contentDocument.querySelector('audio')"
        try await until { (try? await run("!!\(audio)", in: s)) as? Bool == true }
        _ = try await run("\(audio).play(); 1", in: s)
        try await until { s.media.playing }
        _ = try await run("document.querySelector('iframe').srcdoc = '<p>next</p>'; 1", in: s)
        try await until { !s.media.playing }
    }

    @Test func videoWithoutSoundTrackIsNotSound() async throws {
        let s = try await session("<video loop preload=auto playsinline src=\"\(Self.silentVideo)\"></video>")
        // Video loads only in a window: this one stays off screen and behind everything.
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 64, height: 64), styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = s.webView
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        _ = try await run("document.querySelector('video').play(); 1", in: s)
        try await until { (try? await run("!document.querySelector('video').paused && document.querySelector('video').readyState >= 2", in: s)) as? Bool == true }
        let tracks = try await run("const v = document.querySelector('video'); [v.readyState, v.paused, v.audioTracks?.length, v.webkitAudioDecodedByteCount, v.currentTime, v.error?.code].join('/')", in: s)
        print("[media] silent video audioTracks: \(tracks ?? "nil")")
        try await Task.sleep(for: .milliseconds(600))
        #expect(!s.media.playing)
    }
}
