import Foundation
import Testing
import Translation
import WebKit
@testable import Elio

@MainActor
struct PageTranslationTests {
    private func page(_ html: String) async -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        let delegate = PageLoad()
        webView.navigationDelegate = delegate
        webView.loadHTMLString(html, baseURL: URL(string: "https://elio.test/"))
        await delegate.wait()
        return webView
    }

    private func text(_ selector: String, in webView: WKWebView) async throws -> String {
        try await webView.evaluateJavaScript("document.querySelector('\(selector)').textContent") as? String ?? ""
    }

    private static let sample = """
    <!doctype html><body><h1> Hello   world </h1><p id="p">Read <a href="/x">this</a> now.</p><code>let x = 1</code>
    <script>var a = "not me";</script><textarea>typed text</textarea><p translate="no">Keep me</p><p>42</p>
    """

    @Test func theTextComesByBlocksAndIsReplacedWhereItStands() async throws {
        let webView = await page(Self.sample)
        let blocks = try await PageTranslation.collect(in: webView)
        #expect(blocks.map { $0.map(\.text) } == [[" Hello world "], ["Read ", "this", " now."]])
        try await PageTranslation.apply(blocks.joined().map { PageTranslation.Piece(index: $0.index, text: $0.text.uppercased()) }, in: webView)
        #expect(try await text("h1", in: webView) == " HELLO WORLD ")
        #expect(try await text("#p", in: webView) == "READ THIS NOW.")
        #expect(try await text("a", in: webView) == "THIS")
        #expect(try await text("code", in: webView) == "let x = 1")
        #expect(try await text("[translate]", in: webView) == "Keep me")
        // A second ask starts from the page's own words, not from the translation.
        #expect(try await PageTranslation.collect(in: webView).map { $0.map(\.text) } == blocks.map { $0.map(\.text) })
        PageTranslation.revert(webView)
        try await Task.sleep(for: .milliseconds(200))
        #expect(try await text("h1", in: webView) == " Hello   world ")
        #expect(try await text("#p", in: webView) == "Read this now.")
    }

    @Test func aPageWithoutWordsHasNothingToTranslate() async throws {
        let webView = await page("<!doctype html><body><p>42</p><p> — </p>")
        #expect(try await PageTranslation.collect(in: webView).isEmpty)
    }

    @Test func whatIsOnScreenComesFirst() async throws {
        let webView = await page("""
        <!doctype html><body style="margin:0"><p style="height:3000px">Above the screen</p><p id="seen">On the screen</p>
        <p style="margin-top:3000px">Below the screen</p><p style="display:none">Not shown</p>
        <script>document.getElementById('seen').scrollIntoView()</script>
        """)
        webView.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        try await Task.sleep(for: .milliseconds(200))
        #expect(try await PageTranslation.collect(in: webView).map { $0.map(\.text).joined() }
            == ["On the screen", "Below the screen", "Above the screen", "Not shown"])
    }

    // Runs only where macOS already holds English and French: nothing is downloaded for a test.
    @Test func aSentenceCutByALinkIsTranslatedWholeAndTheLinkKeepsItsWord() async throws {
        let english = Locale.Language(identifier: "en"), french = Locale.Language(identifier: "fr")
        guard #available(macOS 26.4, *), await LanguageAvailability().status(from: english, to: french) == .installed else { return }
        let webView = await page(Self.sample)
        let box = TranslationBox(session: TranslationSession(installedSource: english, target: french))
        for block in try await PageTranslation.collect(in: webView) {
            try await PageTranslation.apply(try await PageTranslation.translate(block, with: box), in: webView)
        }
        let sentence = try await text("#p", in: webView)
        let link = try await text("a", in: webView)
        #expect(!link.trimmingCharacters(in: .whitespaces).isEmpty && sentence.contains(link))
        #expect(sentence.lowercased().contains("maintenant") && !sentence.contains("Read"))
        #expect(!(try await text("h1", in: webView)).contains("Hello"))
    }
}
