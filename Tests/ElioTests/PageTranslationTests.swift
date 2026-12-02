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

    private static let article = """
    <article><p>The city council voted on Tuesday to expand the bike lane network across the downtown area, a decision that followed \
    months of public hearings.</p><p>Supporters said the plan would reduce traffic and improve safety, while opponents worried about \
    the loss of parking spaces for local businesses.</p></article>
    """

    private static let frenchChrome = """
    <nav><a href="/">Accueil</a> <a href="/a">Actualités</a> <a href="/c">Se connecter</a> <a href="/s">Rechercher</a></nav>
    <div id="cookies"><p>Nous utilisons des cookies pour améliorer votre expérience et mesurer l’audience.</p>\
    <button>Tout accepter</button><button>Tout refuser</button></div>
    """

    @Test func theWordsDecideTheSourceAndTheDeclaredLanguageOnlyFillsIn() {
        let english = String(repeating: "The quick brown fox jumps over the lazy dog while the children watch from the garden. ", count: 4)
        let french = String(repeating: "Le renard brun saute par-dessus le chien paresseux pendant que les enfants regardent depuis le jardin. ", count: 4)
        #expect(PageTranslation.source(declared: "de-DE", blocks: ["Hallo"])?.languageCode == "de")
        #expect(PageTranslation.source(declared: "", blocks: [french])?.languageCode == "fr")
        #expect(PageTranslation.source(declared: "en", blocks: [french])?.languageCode == "fr")
        #expect(PageTranslation.source(declared: "fr", blocks: [english])?.languageCode == "en")
        #expect(PageTranslation.source(declared: " en-US ", blocks: [english])?.languageCode == "en")
        #expect(PageTranslation.source(declared: "", blocks: ["ok"]) == nil)
        // The recognizer alone calls this whole text French: it judges by the start.
        let banner = "Nous utilisons des cookies pour améliorer votre expérience et mesurer l’audience. Tout accepter"
        #expect(PageTranslation.source(declared: "", blocks: [banner, "Accueil", "Se connecter", english])?.languageCode == "en")
    }

    @Test func aPageDeclaredFrenchButWrittenInEnglishIsEnglish() async throws {
        let webView = await page("<!doctype html><html lang=\"fr\"><body>" + Self.article)
        let blocks = try await PageTranslation.collect(in: webView).map { $0.map(\.text).joined() }
        #expect(PageTranslation.source(declared: "fr", blocks: blocks)?.languageCode == "en")
    }

    @Test func frenchMenusAndBannerOnScreenDoNotMakeAnEnglishArticleFrench() async throws {
        let webView = await page("<!doctype html><html lang=\"fr\"><body>" + Self.frenchChrome + Self.article)
        webView.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        let blocks = try await PageTranslation.collect(in: webView).map { $0.map(\.text).joined() }
        #expect(blocks.first?.contains("Accueil") == true)
        #expect(PageTranslation.source(declared: "fr", blocks: blocks)?.languageCode == "en")
        #expect(PageTranslation.source(declared: "", blocks: blocks)?.languageCode == "en")
    }

    // A forum shown in French: every comment carries the same French buttons, each a block of its own.
    private static let portugueseThread: String = {
        let comments = ["Concordo totalmente", "Isso é verdade", "Não sei, mas acho que sim", "Obrigado pela dica!", "Muito bom",
                        "Eu também acho isso", "Alguém sabe onde comprar isso em Portugal?", "Faz sentido", "Exatamente o que eu pensei",
                        "Boa tarde a todos", "Valeu, mano", "Que absurdo"]
        let buttons = "<button>Répondre</button><button>Partager</button><button>Signaler</button><button>Suivre</button><button>Enregistrer</button>"
        return "<!doctype html><html lang=\"fr\"><body>" + frenchChrome
            + comments.map { "<div class=comment><p>\($0)</p>\(buttons)</div>" }.joined()
    }()

    @Test func aPortugueseThreadUnderFrenchButtonsIsPortuguese() async throws {
        let webView = await page(Self.portugueseThread)
        webView.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        let blocks = try await PageTranslation.collect(in: webView).map { $0.map(\.text).joined() }
        #expect(PageTranslation.source(declared: "fr", blocks: blocks)?.languageCode == "pt")
        #expect(PageTranslation.source(declared: "pt", blocks: blocks)?.languageCode == "pt")
    }

    @Test func aPageThatSeemsAlreadyInTheTargetStillOffersToPickItsLanguage() async throws {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let webView = PageWebView(frame: .zero, configuration: configuration)
        let delegate = PageLoad()
        webView.navigationDelegate = delegate
        webView.loadHTMLString("<!doctype html><html lang=fr><body>" + Self.frenchChrome, baseURL: URL(string: "https://elio.test/"))
        await delegate.wait()
        let translation = PageTranslation()
        var toasts: [(String, String?)] = []
        translation.toast = { text, title, _ in toasts.append((text, title)) }
        translation.translate(webView, to: "fr")
        await translation.job?.value
        #expect(toasts.map(\.0) == ["La page semble déjà en \(PageTranslation.name(of: Locale.Language(identifier: "fr")))."])
        #expect(toasts.first?.1 == "Choisir la langue")
    }

    @Test func theLanguageMenuPutsTheLikelyFirstAndLeavesTheTargetOut() {
        let languages = ["fr", "en", "de", "es"].map(Locale.Language.init(identifier:))
        var picked: [String] = []
        let menu = PageTranslation.sourceMenu(likely: [Locale.Language(identifier: "es"), Locale.Language(identifier: "fr")], all: languages,
                                              target: Locale.Language(identifier: "fr")) { picked.append($0.minimalIdentifier) }
        let names = ["es", "de", "en"].map { PageTranslation.name(of: Locale.Language(identifier: $0)) }
        let rest = names.dropFirst().sorted { $0.localizedCompare($1) == .orderedAscending }
        #expect(menu.items.map { $0.isSeparatorItem ? "—" : $0.title } == [names[0], "—"] + rest)
        let item = menu.items[0]
        _ = (item.target as? NSObject)?.perform(item.action, with: item)
        #expect(picked == ["es"])
    }

    private func eventually(_ check: () async throws -> Bool) async throws -> Bool {
        for _ in 0..<40 {
            if try await check() { return true }
            try await Task.sleep(for: .milliseconds(50))
        }
        return false
    }

    @Test func textThePageAddsOnceTranslatedIsTranslatedTooUntilTheOriginalIsAskedBack() async throws {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let webView = PageWebView(frame: .zero, configuration: configuration)
        let delegate = PageLoad()
        webView.navigationDelegate = delegate
        webView.loadHTMLString("<!doctype html><body><p id=a>First reply</p><div id=thread></div>", baseURL: URL(string: "https://elio.test/"))
        await delegate.wait()
        let calls = Calls()
        let upper: Follower.Translator = { block in
            await calls.add()
            return block.map { PageTranslation.Piece(index: $0.index, text: $0.text.uppercased()) }
        }
        for block in try await PageTranslation.collect(in: webView) { try await PageTranslation.apply(try await upper(block), in: webView) }
        webView.translatedURL = webView.url
        PageTranslation.follow(webView, with: upper)
        let add = { (id: String, text: String) in
            _ = try await webView.evaluateJavaScript("document.getElementById('thread').insertAdjacentHTML('beforeend', '<p id=\(id)>\(text) <b>here</b></p>')")
        }
        try await add("b", "Second reply")
        #expect(try await eventually { try await text("#b", in: webView) == "SECOND REPLY HERE" })
        try await add("c", "Third reply")
        #expect(try await eventually { try await text("#c", in: webView) == "THIRD REPLY HERE" })
        // Elio's own replacements bring nothing new to translate.
        let settled = await calls.count
        try await Task.sleep(for: .milliseconds(800))
        #expect(await calls.count == settled)
        #expect(try await text("#a", in: webView) == "FIRST REPLY")
        webView.showOriginal()
        try await add("d", "Fourth reply")
        try await Task.sleep(for: .milliseconds(800))
        #expect(try await text("#d", in: webView) == "Fourth reply here")
        #expect(try await text("#b", in: webView) == "Second reply here")
    }

    // A page to German with the pair only « supported »: the sheet's download is played by the test.
    private func downloading(_ statuses: [LanguageAvailability.Status]) async -> (PageTranslation, PageWebView, Toasts) {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let webView = PageWebView(frame: .zero, configuration: configuration)
        let delegate = PageLoad()
        webView.navigationDelegate = delegate
        webView.loadHTMLString("<!doctype html><html lang=en><body><p id=p>Read this now, please.</p>", baseURL: URL(string: "https://elio.test/"))
        await delegate.wait()
        let translation = PageTranslation()
        let toasts = Toasts()
        translation.toast = { text, _, _ in toasts.all.append(text) }
        var left = statuses
        translation.status = { _, _ in left.count > 1 ? left.removeFirst() : left[0] }
        translation.translator = { _, _ in { block in block.map { PageTranslation.Piece(index: $0.index, text: $0.text.uppercased()) } } }
        translation.translate(webView, to: "de")
        await translation.job?.value
        return (translation, webView, toasts)
    }

    @Test func aLanguageIsDownloadedOnceThenThePageIsTranslated() async throws {
        let (translation, webView, toasts) = await downloading([.supported, .supported, .installed])
        let asked = try #require(translation.configuration)
        #expect(asked.source?.languageCode == "en" && asked.target?.languageCode == "de")
        // Asking again while the sheet is up leaves its download alone.
        translation.translate(webView, to: "de")
        await translation.job?.value
        #expect(translation.configuration == asked)
        #expect(toasts.all == ["Le téléchargement de la langue est en cours."])
        var prepared = 0
        await translation.download { prepared += 1 }
        await translation.job?.value
        #expect(prepared == 1 && translation.configuration == nil)
        #expect(try await text("#p", in: webView) == "READ THIS NOW, PLEASE.")
        #expect(toasts.all.last == "Page traduite.")
    }

    @Test func aDownloadThatFailsOrIsCancelledSaysSoOnce() async throws {
        for outcome: Error? in [URLError(.networkConnectionLost), CancellationError(), nil] {
            let (translation, webView, toasts) = await downloading([.supported])
            await translation.download { if let outcome { throw outcome } }
            await translation.job?.value
            #expect(translation.configuration == nil)
            #expect(try await text("#p", in: webView) == "Read this now, please.")
            let expected = outcome is URLError ? "La traduction de la page a échoué." : PageTranslation.interrupted
            #expect(toasts.all == [expected])
            // A new ask starts a new download instead of waiting on the old one.
            translation.translate(webView, to: "de")
            await translation.job?.value
            #expect(translation.configuration != nil)
        }
    }

    @Test func aDownloadReplacedByAnotherPairStaysQuiet() async throws {
        let (translation, webView, toasts) = await downloading([.supported])
        await translation.download {
            translation.translate(webView, to: "es")
            await translation.job?.value
            throw CancellationError()
        }
        #expect(translation.configuration?.target?.languageCode == "es")
        #expect(toasts.all.isEmpty)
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
        _ = try await webView.evaluateJavaScript("document.body.insertAdjacentHTML('beforeend', '<p id=q>Thank you for reading.</p>')")
        #expect(try await eventually { !(try await text("#q", in: webView)).contains("Thank") })
        webView.showOriginal()
        translation.translate(webView, to: "fr")
        await translation.job?.value
        #expect(translation.sessions.count == 1 && translation.configuration == nil)
        #expect(toasts.filter { $0 == "Page traduite." }.count == 2)
        translation.translate(webView, to: "en")
        await translation.job?.value
        #expect(toasts.last == "La page semble déjà en \(PageTranslation.name(of: english)).")
    }
}

private actor Calls {
    private(set) var count = 0
    func add() { count += 1 }
}

@MainActor
private final class Toasts {
    var all: [String] = []
}
