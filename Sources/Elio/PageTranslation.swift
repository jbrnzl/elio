import NaturalLanguage
import SwiftUI
import Translation
import WebKit

private enum PieceIndex: AttributedStringKey {
    typealias Value = Int
    static let name = "elio.piece"
}

private final class SourceItem: NSMenuItem {
    private let pick: @MainActor (Locale.Language) -> Void
    private let language: Locale.Language

    init(_ language: Locale.Language, _ pick: @escaping @MainActor (Locale.Language) -> Void) {
        self.language = language
        self.pick = pick
        super.init(title: PageTranslation.name(of: language), action: #selector(chosen), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError() }

    @MainActor @objc private func chosen() { pick(language) }
}

// One batch at a time: what the page adds meanwhile waits for the next round.
@MainActor
final class Follower: NSObject, WKScriptMessageHandler {
    typealias Translator = @Sendable ([PageTranslation.Piece]) async throws -> [PageTranslation.Piece]
    private let translator: Translator
    private var running = false
    private var again = false

    init(_ translator: @escaping Translator) {
        self.translator = translator
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let webView = message.webView as? PageWebView else { return }
        guard !running else { return again = true }
        running = true
        Task {
            repeat {
                again = false
                await PageTranslation.translateAdded(in: webView, with: translator)
            } while again
            running = false
        }
    }
}

// A session is not Sendable, and its calls leave the main actor: one block at a time, never two at once.
struct TranslationBox: @unchecked Sendable {
    let session: TranslationSession
}

// Translates a page where it stands, on the Mac: it keeps its address, its login and its layout.
@MainActor
@Observable
final class PageTranslation {
    static let world = WKContentWorld.world(name: "elio-translate")

    // A text node of the page, by its rank among those collected.
    struct Piece: Equatable, Sendable {
        let index: Int
        let text: String
    }

    private(set) var configuration: TranslationSession.Configuration?
    @ObservationIgnored private weak var page: PageWebView?
    @ObservationIgnored private(set) var job: Task<Void, Never>?
    @ObservationIgnored private(set) var sessions: [String: TranslationBox] = [:]
    @ObservationIgnored var toast: (String, String?, (@MainActor () -> Void)?) -> Void = { _, _, _ in }
    @ObservationIgnored var status: (Locale.Language, Locale.Language) async -> LanguageAvailability.Status = { await PageTranslation.status($0, $1) }
    @ObservationIgnored var translator: ((Locale.Language, Locale.Language) -> Follower.Translator)?

    // The source is always given: without it the framework asks the reader for each block it cannot place.
    func translate(_ webView: PageWebView, to language: String, from chosen: Locale.Language? = nil) {
        let target = Locale.Language(identifier: language)
        Self.unfollow(webView)
        let previous = job
        job = Task {
            previous?.cancel()
            await previous?.value
            guard !Task.isCancelled else { return }
            let declared = (try? await webView.evaluateJavaScript("document.documentElement.lang") as? String) ?? ""
            let blocks = ((try? await Self.collect(in: webView)) ?? []).map { $0.map(\.text).joined() }
            guard blocks.contains(where: { $0.contains(where: \.isLetter) }) else { return toast("Rien à traduire sur cette page.", nil, nil) }
            let found = Self.languages(in: blocks)
            let others = found.map(\.language).filter { $0.languageCode != target.languageCode }
            guard let source = chosen ?? Self.source(declared: declared, found: found) else {
                return offerChoice("Elio ne reconnaît pas la langue de cette page.", webView, language, others)
            }
            if source.languageCode == target.languageCode {
                return offerChoice("La page semble déjà en \(Self.name(of: target)).", webView, language, others)
            }
            switch await status(source, target) {
            case .installed:
                await translatePage(webView, with: installedTranslator(source, target))
            case .supported:
                // Asking again while the sheet downloads would restart it from zero.
                if configuration?.source == source, configuration?.target == target {
                    return toast("Le téléchargement de la langue est en cours.", nil, nil)
                }
                page = webView
                configuration = TranslationSession.Configuration(source: source, target: target)
            default:
                offerChoice("Elio ne sait pas traduire du \(Self.name(of: source)) en \(Self.name(of: target)).", webView, language,
                            others.filter { $0.languageCode != source.languageCode })
            }
        }
    }

    // A guess never ends the request: the reader can still say which language the page is in.
    private func offerChoice(_ text: String, _ webView: PageWebView, _ target: String, _ likely: [Locale.Language]) {
        toast(text, "Choisir la langue") { [weak self, weak webView] in
            guard let self, let webView else { return }
            Task {
                let all = await Self.supportedLanguages()
                let menu = Self.sourceMenu(likely: likely, all: all, target: Locale.Language(identifier: target)) { source in
                    self.translate(webView, to: target, from: source)
                }
                let point = webView.window.map { webView.convert($0.mouseLocationOutsideOfEventStream, from: nil) } ?? .zero
                menu.popUp(positioning: nil, at: point, in: webView)
            }
        }
    }

    // The likely languages first, then every one the Mac can translate from, by name.
    static func sourceMenu(likely: [Locale.Language], all: [Locale.Language], target: Locale.Language,
                           pick: @escaping @MainActor (Locale.Language) -> Void) -> NSMenu {
        let menu = NSMenu(title: "Langue de la page")
        var seen: Set<String> = [target.languageCode?.identifier ?? ""]
        let unique = { (languages: [Locale.Language]) in languages.filter { seen.insert($0.languageCode?.identifier ?? $0.minimalIdentifier).inserted } }
        let first = unique(likely)
        let rest = unique(all).sorted { name(of: $0).localizedCompare(name(of: $1)) == .orderedAscending }
        for language in first { menu.addItem(SourceItem(language, pick)) }
        if !first.isEmpty, !rest.isEmpty { menu.addItem(.separator()) }
        for language in rest { menu.addItem(SourceItem(language, pick)) }
        return menu
    }

    // SwiftUI hands over a session only when a language is missing: the system sheet downloads it once, then the page follows.
    func run(_ session: TranslationSession) async {
        let box = TranslationBox(session: session)
        await download { try await Self.prepare(box) }
    }

    // The sheet's session lives only as long as its task, and clearing the configuration ends that task:
    // the page is translated afterwards, in Elio's own job, by a session of its own.
    func download(_ prepare: () async throws -> Void) async {
        guard let started = configuration, let source = started.source, let target = started.target else { return }
        let webView = page
        var failure: Error?
        do { try await prepare() } catch { failure = error }
        guard configuration == started else { return }
        var installed = false
        for attempt in 0..<10 where failure == nil {
            if attempt > 0 { try? await Task.sleep(for: .milliseconds(300)) }
            installed = await status(source, target) == .installed
            if installed { break }
        }
        configuration = nil
        page = nil
        guard installed, let webView else {
            return toast(failure.map { $0 is CancellationError ? Self.interrupted : Self.message(for: $0) } ?? Self.interrupted, nil, nil)
        }
        let previous = job
        job = Task {
            previous?.cancel()
            await previous?.value
            await translatePage(webView, with: installedTranslator(source, target))
        }
    }

    static let interrupted = "Le téléchargement de la langue n’a pas abouti : la page n’a pas été traduite."

    private func installedTranslator(_ source: Locale.Language, _ target: Locale.Language) -> Follower.Translator {
        if let translator { return translator(source, target) }
        let key = Self.key(source, target)
        let box = sessions[key] ?? TranslationBox(session: TranslationSession(installedSource: source, target: target))
        sessions[key] = box
        return { try await Self.translate($0, with: box) }
    }

    // The engine takes about half a second a sentence: what is on screen goes first, and each block shows as it comes.
    private func translatePage(_ webView: PageWebView, with translator: @escaping Follower.Translator) async {
        guard let url = webView.url else { return }
        do {
            let blocks = try await Self.collect(in: webView)
            guard !blocks.isEmpty else { return toast("Rien à traduire sur cette page.", nil, nil) }
            toast("Traduction de la page…", nil, nil)
            for (number, block) in blocks.enumerated() {
                try Task.checkCancellation()
                let pieces = try await translator(block)
                // The page left, or the original was asked back.
                guard webView.url == url, number == 0 || webView.translatedURL == url else { return }
                try await Self.apply(pieces, in: webView)
                webView.translatedURL = url
            }
            Self.follow(webView, with: translator)
            toast("Page traduite.", "Voir l’original") { [weak webView] in webView?.showOriginal() }
        } catch is CancellationError {
        } catch {
            toast(Self.message(for: error), nil, nil)
        }
    }

    // The words decide, block by block and weighed by their letters: the recognizer judges a whole text by its start,
    // and a page starts with its menus and its cookie banner, often in the reader's language.
    // A label repeated on every comment counts once, and words alone count only when the page has no sentences.
    nonisolated static func languages(in blocks: [String]) -> [(language: Locale.Language, letters: Int)] {
        var seen: Set<String> = []
        let unique = blocks.map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }.filter { seen.insert($0.lowercased()).inserted }
        let sentences = unique.filter { $0.split(separator: " ").count >= 3 }
        let found = weigh(sentences)
        return (found.first?.letters ?? 0) >= 40 ? found : weigh(unique)
    }

    private nonisolated static func weigh(_ blocks: [String]) -> [(language: Locale.Language, letters: Int)] {
        let recognizer = NLLanguageRecognizer()
        var letters: [String: Int] = [:]
        var budget = 20000
        for block in blocks.sorted(by: { $0.count > $1.count }) where budget > 0 {
            let sample = String(block.prefix(2000))
            let count = sample.count(where: \.isLetter)
            guard count >= 4 else { continue }
            recognizer.reset()
            recognizer.processString(sample)
            guard let (language, confidence) = recognizer.languageHypotheses(withMaximum: 1).first, confidence >= 0.5 else { continue }
            letters[language.rawValue, default: 0] += count
            budget -= count
        }
        return letters.sorted { $0.value > $1.value }.map { (Locale.Language(identifier: $0.key), $0.value) }
    }

    // The declared language serves only when the words are too few to tell: many pages keep their template's lang.
    nonisolated static func source(declared: String, found: [(language: Locale.Language, letters: Int)]) -> Locale.Language? {
        if let top = found.first, top.letters >= 40 { return top.language }
        let trimmed = declared.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty, Locale.Language(identifier: trimmed).languageCode != nil { return Locale.Language(identifier: trimmed) }
        return found.first?.language
    }

    nonisolated static func source(declared: String, blocks: [String]) -> Locale.Language? {
        source(declared: declared, found: languages(in: blocks))
    }

    nonisolated static func status(_ source: Locale.Language, _ target: Locale.Language) async -> LanguageAvailability.Status {
        await LanguageAvailability().status(from: source, to: target)
    }

    nonisolated static func supportedLanguages() async -> [Locale.Language] {
        await LanguageAvailability().supportedLanguages
    }

    nonisolated static func prepare(_ box: TranslationBox) async throws {
        try await box.session.prepareTranslation()
    }

    nonisolated static func message(for error: Error) -> String {
        switch error {
        case TranslationError.unableToIdentifyLanguage: "Elio ne reconnaît pas la langue de cette page."
        case TranslationError.unsupportedSourceLanguage, TranslationError.unsupportedTargetLanguage, TranslationError.unsupportedLanguagePairing:
            "Le Mac ne sait pas traduire entre ces deux langues."
        case TranslationError.notInstalled: "La langue n’a pas été téléchargée : la traduction n’a pas pu commencer."
        default: "La traduction de la page a échoué."
        }
    }

    nonisolated static func name(of language: Locale.Language) -> String {
        language.languageCode.flatMap { Locale.current.localizedString(forLanguageCode: $0.identifier) } ?? language.minimalIdentifier
    }

    private static func key(_ source: Locale.Language, _ target: Locale.Language) -> String {
        source.minimalIdentifier + ">" + target.minimalIdentifier
    }

    // A block is translated whole, each text node a run of it: the sentence keeps its sense,
    // and its links and emphasis find their words again. Before macOS 26.4 each node is translated alone.
    nonisolated static func translate(_ block: [Piece], with box: TranslationBox) async throws -> [Piece] {
        if #available(macOS 26.4, *) {
            var text = AttributedString()
            for piece in block {
                var run = AttributedString(piece.text)
                run[PieceIndex.self] = piece.index
                text.append(run)
            }
            let answer = try await box.session.translate(text)
            guard let target = answer.attributedTargetText else { return [] }
            var texts: [Int: String] = [:]
            var last = block.first?.index
            for run in target.runs {
                guard let index = run[PieceIndex.self] ?? last else { continue }
                texts[index, default: ""] += String(target[run.range].characters)
                last = index
            }
            return block.map { Piece(index: $0.index, text: texts[$0.index] ?? "") }
        }
        var pieces: [Piece] = []
        for piece in block where piece.text.contains(where: \.isLetter) {
            let answer = try await box.session.translate(piece.text.trimmingCharacters(in: .whitespaces))
            pieces.append(Piece(index: piece.index, text: (piece.text.hasPrefix(" ") ? " " : "") + answer.targetText + (piece.text.hasSuffix(" ") ? " " : "")))
        }
        return pieces
    }

    // The text of the page by blocks, what is on screen first; code, fields and what the page marks as not to translate stay.
    static func collect(in webView: WKWebView) async throws -> [[Piece]] {
        let found = try await webView.callAsyncJavaScript(script + "return window.elioTranslate.collect()", contentWorld: world) as? [[[Any]]] ?? []
        return found.map { block in block.compactMap { pair in
            guard pair.count == 2, let index = pair[0] as? Int, let text = pair[1] as? String else { return nil }
            return Piece(index: index, text: text)
        } }
    }

    static func apply(_ pieces: [Piece], in webView: WKWebView) async throws {
        guard !pieces.isEmpty else { return }
        _ = try await webView.callAsyncJavaScript("return window.elioTranslate ? window.elioTranslate.apply(items) : 0",
                                                  arguments: ["items": pieces.map { [$0.index, $0.text] as [Any] }], contentWorld: world)
    }

    static func revert(_ webView: WKWebView) {
        unfollow(webView)
        webView.evaluateJavaScript("window.elioTranslate && window.elioTranslate.revert()", in: nil, in: world)
    }

    static let followName = "elioFollow"

    // Text the page adds once translated, a reply thread unfolded or more comments, follows in the same language.
    static func follow(_ webView: PageWebView, with translator: @escaping Follower.Translator) {
        unfollow(webView)
        webView.configuration.userContentController.add(Follower(translator), contentWorld: world, name: followName)
        webView.evaluateJavaScript("window.elioTranslate && window.elioTranslate.watch()", in: nil, in: world)
    }

    static func unfollow(_ webView: WKWebView) {
        webView.configuration.userContentController.removeScriptMessageHandler(forName: followName, contentWorld: world)
        webView.evaluateJavaScript("window.elioTranslate && window.elioTranslate.unwatch()", in: nil, in: world)
    }

    // Only the text nodes not seen yet, numbered after those already collected.
    static func added(in webView: WKWebView) async throws -> [[Piece]] {
        let found = try await webView.callAsyncJavaScript("return window.elioTranslate ? window.elioTranslate.added() : []", contentWorld: world) as? [[[Any]]] ?? []
        return found.map { block in block.compactMap { pair in
            guard pair.count == 2, let index = pair[0] as? Int, let text = pair[1] as? String else { return nil }
            return Piece(index: index, text: text)
        } }
    }

    static func translateAdded(in webView: PageWebView, with translator: Follower.Translator) async {
        guard let url = webView.url, webView.translatedURL == url, let blocks = try? await added(in: webView) else { return }
        for block in blocks {
            guard let pieces = try? await translator(block), webView.url == url, webView.translatedURL == url else { return }
            try? await apply(pieces, in: webView)
        }
    }

    static let script = #"""
    (() => {
      if (window.elioTranslate) return;
      let nodes = [];
      let known = new WeakSet();
      let observer = null;
      let timer = null;
      const originals = new Map();
      const kept = 'script, style, noscript, textarea, code, pre, svg, math, [contenteditable=""], [contenteditable="true"], [translate="no"], .notranslate';
      const inline = /^(a|abbr|b|bdi|bdo|cite|del|dfn|em|font|i|ins|label|mark|q|s|small|span|strong|sub|sup|time|u)$/;
      const blockOf = (node) => {
        let element = node.parentElement;
        while (element.parentElement && inline.test(element.localName)) element = element.parentElement;
        return element;
      };
      // On screen first, then what follows, then what was scrolled past, then what is not shown.
      const rank = (element) => {
        const box = element.getBoundingClientRect();
        if (!box.width && !box.height) return 3;
        return box.bottom < 0 ? 2 : box.top > window.innerHeight ? 1 : 0;
      };
      window.elioTranslate = {
        collect(fresh) {
          if (!fresh) nodes = [];
          const blocks = [];
          if (!document.body) return [];
          const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
          let owner = null;
          while (walker.nextNode()) {
            const node = walker.currentNode;
            if (!node.parentElement || node.parentElement.closest(kept)) continue;
            if (fresh && known.has(node)) continue;
            known.add(node);
            if (blockOf(node) !== owner) {
              owner = blockOf(node);
              blocks.push({ rank: rank(owner), pieces: [] });
            }
            blocks[blocks.length - 1].pieces.push([nodes.length, (originals.get(node) ?? node.nodeValue).replace(/\s+/g, ' ')]);
            nodes.push(node);
          }
          return blocks.filter((block) => block.pieces.some(([, text]) => /\p{L}{2}/u.test(text)))
            .sort((a, b) => a.rank - b.rank).map((block) => block.pieces);
        },
        added() {
          return this.collect(true);
        },
        // Elio's own replacements change text, never add nodes: watching additions alone cannot loop.
        watch() {
          this.unwatch();
          const post = () => { timer = null; window.webkit.messageHandlers.elioFollow.postMessage(0); };
          observer = new MutationObserver((records) => {
            if (!timer && records.some((record) => record.addedNodes.length)) timer = setTimeout(post, 300);
          });
          observer.observe(document.body, { childList: true, subtree: true });
          post();
        },
        unwatch() {
          if (observer) observer.disconnect();
          clearTimeout(timer);
          observer = null;
          timer = null;
        },
        apply(items) {
          for (const [index, text] of items) {
            const node = nodes[index];
            if (!node) continue;
            if (!originals.has(node)) originals.set(node, node.nodeValue);
            node.nodeValue = text;
          }
          return originals.size;
        },
        revert() {
          for (const [node, text] of originals) node.nodeValue = text;
          originals.clear();
        },
      };
    })();
    """#
}
