import Foundation
import Testing
import WebKit
@testable import Elio

@MainActor
@Suite(.serialized)
struct StopMediaOnCloseTests {
    // One second of zero samples, and the element is muted too: nothing can be heard.
    private static let silentPage: String = {
        var wav = Data()
        func append<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { wav.append(contentsOf: $0) } }
        let samples = 8000
        wav.append(contentsOf: Array("RIFF".utf8)); append(UInt32(36 + samples * 2))
        wav.append(contentsOf: Array("WAVEfmt ".utf8)); append(UInt32(16)); append(UInt16(1)); append(UInt16(1))
        append(UInt32(8000)); append(UInt32(16000)); append(UInt16(2)); append(UInt16(16))
        wav.append(contentsOf: Array("data".utf8)); append(UInt32(samples * 2))
        wav.append(Data(count: samples * 2))
        return "<audio loop muted src=\"data:audio/wav;base64,\(wav.base64EncodedString())\"></audio>"
    }()

    private func playingSession(in store: Store, id: UUID) async throws -> FilSession {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.mediaTypesRequiringUserActionForPlayback = []
        let session = FilSession(filID: id, configuration: configuration)
        store.sessions[id] = session
        session.webView.loadHTMLString(Self.silentPage, baseURL: nil)
        try await waitFor { session.webView.isLoading == false && session.webView.url != nil }
        _ = try? await session.webView.callAsyncJavaScript("document.querySelector('audio').play(); return 1", contentWorld: .page)
        try await waitFor { try await isPlaying(session.webView) }
        return session
    }

    private struct TimedOut: Error {}

    private func waitFor(_ condition: () async throws -> Bool) async throws {
        for _ in 0..<50 {
            if try await condition() { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw TimedOut()
    }

    private func isPlaying(_ webView: WKWebView) async throws -> Bool {
        try await webView.callAsyncJavaScript("return !document.querySelector('audio').paused", contentWorld: .page) as? Bool ?? false
    }

    private func store() -> Store {
        Store(folder: FileManager.default.temporaryDirectory.appending(path: "elio-stop-\(UUID().uuidString)"), live: false)
    }

    @Test func aClosedFilSeenByExtensionsReleasesItsPage() async throws {
        let store = store()
        let id = UUID()
        weak var page: WKWebView?
        do {
            let session = try await playingSession(in: store, id: id)
            _ = store.extensions.tab(for: session)
            page = session.webView
        }
        store.sleep(id)
        try await Task.sleep(for: .milliseconds(200))
        #expect(page == nil)
    }

    @Test func aClosedFilStopsPlayingEvenIfItsPageLivesOn() async throws {
        let store = store()
        let id = UUID()
        let held = try await playingSession(in: store, id: id).webView
        store.sleep(id)
        try await Task.sleep(for: .milliseconds(200))
        #expect(try await !isPlaying(held))
    }
}
