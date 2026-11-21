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

    @Test func theSourceIsThePagesDeclaredLanguageUnlessItsWordsPlainlySayOther() {
        let english = String(repeating: "The quick brown fox jumps over the lazy dog while the children watch from the garden. ", count: 4)
        let french = String(repeating: "Le renard brun saute par-dessus le chien paresseux pendant que les enfants regardent depuis le jardin. ", count: 4)
        #expect(PageTranslation.source(declared: "de-DE", text: "Hallo")?.languageCode == "de")
        #expect(PageTranslation.source(declared: "", text: french)?.languageCode == "fr")
        #expect(PageTranslation.source(declared: "en", text: french)?.languageCode == "fr")
        #expect(PageTranslation.source(declared: " en-US ", text: english)?.languageCode == "en")
        #expect(PageTranslation.source(declared: "", text: "ok") == nil)
    }

    @Test func aFailureSaysOneThingInFrench() {
        #expect(PageTranslation.message(for: TranslationError.unableToIdentifyLanguage) == "Elio ne reconnaît pas la langue de cette page.")
        #expect(PageTranslation.message(for: URLError(.timedOut)) == "La traduction de la page a échoué.")
        #expect(!PageTranslation.message(for: TranslationError.internalError).contains(":"))
    }

    // Runs only where macOS already holds English and French: no sheet, no download, and the session serves twice.
    @Test func anInstalledPairTranslatesWithoutAskingAndKeepsItsSession() async throws {
        let english = Locale.Language(identifier: "en"), french = Locale.Language(identifier: "fr")
        guard await LanguageAvailability().status(from: english, to: french) == .installed else { return }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let webView = PageWebView(frame: .zero, configuration: configuration)
        let delegate = PageLoad()
        webView.navigationDelegate = delegate
        webView.loadHTMLString("<!doctype html><html lang=en><body><p id=p>Read this now, please.</p>", baseURL: URL(string: "https://elio.test/"))
        await delegate.wait()
        let translation = PageTranslation()
        var toasts: [String] = []
        translation.toast = { text, _, _ in toasts.append(text) }
        translation.translate(webView, to: "fr")
        await translation.job?.value
        #expect(translation.configuration == nil)
        #expect(toasts.last == "Page traduite.")
        #expect(!(try await text("#p", in: webView)).contains("Read"))
        webView.showOriginal()
        translation.translate(webView, to: "fr")
        await translation.job?.value
        #expect(translation.sessions.count == 1 && translation.configuration == nil)
        #expect(toasts.filter { $0 == "Page traduite." }.count == 2)
        translation.translate(webView, to: "en")
        await translation.job?.value
        #expect(toasts.last == "La page est déjà en \(PageTranslation.name(of: english)).")
    }
}
