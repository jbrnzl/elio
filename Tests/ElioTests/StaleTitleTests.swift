import Foundation
import Testing
import WebKit
@testable import Elio

@MainActor
@Suite(.serialized)
struct StaleTitleTests {
    // Sends an untitled page and never finishes it, like a bank page left while it loads.
    final class Hanging: NSObject, WKURLSchemeHandler {
        func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
            let html = "<p>Connexion…</p>"
            task.didReceive(URLResponse(url: task.request.url!, mimeType: "text/html", expectedContentLength: -1, textEncodingName: "utf-8"))
            task.didReceive(Data(html.utf8))
        }
        func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}
    }

    private let hanging = Hanging()
    private let instagram = URL(string: "https://www.instagram.com/")!
    private let bank = URL(string: "elio-hang://ind.millenniumbcp.pt/")!

    private func waitFor(_ condition: () -> Bool) async throws {
        for _ in 0..<100 where !condition() { try await Task.sleep(for: .milliseconds(50)) }
    }

    private func setUp() -> (Store, FilSession, URL) {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ElioTests-stale-\(UUID().uuidString)", directoryHint: .isDirectory)
        let store = Store(folder: folder, live: false)
        let pin = Fil(title: "Instagram", currentURL: instagram, kind: .pin, homeURL: bank, homeTitle: "Millennium")
        store.fils = [pin]
        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(hanging, forURLScheme: "elio-hang")
        let session = FilSession(filID: pin.id, configuration: configuration)
        session.onTitle = { store.pageTitleChanged($0) }
        session.onSettledURL = { store.followURL($0) }
        store.sessions[pin.id] = session
        return (store, session, folder)
    }

    @Test func pageStoppedBeforeItsTitleDoesNotKeepTheLastOne() async throws {
        let (store, session, folder) = setUp()
        defer { try? FileManager.default.removeItem(at: folder) }
        session.webView.load(URLRequest(url: bank))
        try await waitFor { session.webView.estimatedProgress > 0.1 }
        session.webView.stopLoading()
        try await waitFor { store.fils[0].currentURL == bank }
        #expect(store.fils[0].currentURL == bank)
        #expect(store.fils[0].title == "ind.millenniumbcp.pt")
    }

    @Test func sleepingWhileLoadingDoesNotKeepTheLastTitle() async throws {
        let (store, session, folder) = setUp()
        defer { try? FileManager.default.removeItem(at: folder) }
        session.webView.load(URLRequest(url: bank))
        try await waitFor { session.webView.url == bank }
        store.sleep(store.fils[0].id)
        #expect(store.fils[0].currentURL == bank)
        #expect(store.fils[0].title == "ind.millenniumbcp.pt")
    }
}
