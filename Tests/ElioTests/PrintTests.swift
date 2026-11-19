import AppKit
import Testing
import WebKit
@testable import Elio

@MainActor
struct PrintTests {
    final class Asked { var count = 0 }

    // window.print() reaches Elio through a hook WebKit keeps private: this is what tells it is still there.
    @Test func aPagesPrintButtonReachesElio() async throws {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let session = FilSession(filID: UUID(), configuration: configuration)
        let asked = Asked()
        session.printPage = { _, _, done in
            asked.count += 1
            done()
        }
        let delegate = PageLoad()
        session.webView.navigationDelegate = delegate
        session.webView.loadHTMLString("<!doctype html><body><button onclick='window.print()'>Imprimer</button>", baseURL: URL(string: "https://elio.test/"))
        await delegate.wait()
        _ = try await session.webView.evaluateJavaScript("document.querySelector('button').click(); 1")
        for _ in 0..<30 where asked.count == 0 { try await Task.sleep(for: .milliseconds(100)) }
        #expect(asked.count == 1)
    }
}
