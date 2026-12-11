import Foundation
import Testing
import WebKit
@testable import Elio

@MainActor
struct StillWatchingTests {
    private func clicks(at site: String, dialog: String) async throws -> [String] {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        StillWatching.install(in: configuration.userContentController)
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 400, height: 300), configuration: configuration)
        let delegate = PageLoad()
        webView.navigationDelegate = delegate
        webView.loadHTMLString("""
            <!doctype html><meta charset=utf-8><button onclick="clicked.push('card')">Reprendre la lecture</button>
            <script>window.clicked = []</script>
            """, baseURL: URL(string: "https://\(site)/")!)
        await delegate.wait()
        _ = try await webView.evaluateJavaScript("""
            setTimeout(() => document.body.insertAdjacentHTML('beforeend', `\(dialog)`), 100); 0
            """)
        try await Task.sleep(for: .seconds(1.2))
        return try await webView.evaluateJavaScript("clicked") as? [String] ?? []
    }

    private let dialog = """
        <div role=dialog><div><h2>Toujours là ?</h2><p>La lecture est en pause.</p></div>\
        <div><button onclick="clicked.push('resume')"><span>Reprendre</span></button><button>Quitter</button></div></div>
        """

    @Test func theStillThereQuestionOnTF1IsAnswered() async throws {
        #expect(try await clicks(at: "prod-player.tf1.fr", dialog: dialog) == ["resume"])
    }

    @Test func otherSitesAndOtherResumeButtonsAreLeftAlone() async throws {
        #expect(try await clicks(at: "example.com", dialog: dialog).isEmpty)
        #expect(try await clicks(at: "www.tf1.fr", dialog: "<p>Nouveautés</p>").isEmpty)
    }
}
