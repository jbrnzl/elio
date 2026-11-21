import NaturalLanguage
import SwiftUI
import Translation
import WebKit

private enum PieceIndex: AttributedStringKey {
    typealias Value = Int
    static let name = "elio.piece"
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

    // The source is always given: without it the framework asks the reader for each block it cannot place.
    func translate(_ webView: PageWebView, to language: String) {
        let target = Locale.Language(identifier: language)
        let previous = job
        job = Task {
            previous?.cancel()
            await previous?.value
            guard !Task.isCancelled else { return }
            let declared = (try? await webView.evaluateJavaScript("document.documentElement.lang") as? String) ?? ""
            let text = ((try? await Self.collect(in: webView)) ?? []).joined().map(\.text).joined()
            guard text.contains(where: \.isLetter) else { return toast("Rien à traduire sur cette page.", nil, nil) }
            guard let source = Self.source(declared: declared, text: text) else {
                return toast("Elio ne reconnaît pas la langue de cette page.", nil, nil)
            }
            if source.languageCode == target.languageCode { return toast("La page est déjà en \(Self.name(of: target)).", nil, nil) }
            switch await LanguageAvailability().status(from: source, to: target) {
            case .installed:
                let key = Self.key(source, target)
                let box = sessions[key] ?? TranslationBox(session: TranslationSession(installedSource: source, target: target))
                sessions[key] = box
                await translatePage(webView, with: box)
            case .supported:
                page = webView
                let wanted = TranslationSession.Configuration(source: source, target: target)
                if configuration?.source == source, configuration?.target == target { configuration?.invalidate() } else { configuration = wanted }
            default:
                toast("Elio ne sait pas traduire du \(Self.name(of: source)) en \(Self.name(of: target)).", nil, nil)
            }
        }
    }

    // SwiftUI hands over a session only when a language is missing: the system sheet downloads it once, then the page follows.
    func run(_ session: TranslationSession) async {
        guard let webView = page, let source = configuration?.source, let target = configuration?.target else { return }
        let box = TranslationBox(session: session)
        do {
            try await Self.prepare(box)
        } catch is CancellationError {
            return
        } catch {
            return toast(Self.message(for: error), nil, nil)
        }
        configuration = nil
        sessions[Self.key(source, target)] = box
        await translatePage(webView, with: box)
    }

    // The engine takes about half a second a sentence: what is on screen goes first, and each block shows as it comes.
    private func translatePage(_ webView: PageWebView, with box: TranslationBox) async {
        guard let url = webView.url else { return }
        do {
            let blocks = try await Self.collect(in: webView)
            guard !blocks.isEmpty else { return toast("Rien à traduire sur cette page.", nil, nil) }
            toast("Traduction de la page…", nil, nil)
            for (number, block) in blocks.enumerated() {
                try Task.checkCancellation()
                let pieces = try await Self.translate(block, with: box)
                // The page left, or the original was asked back.
                guard webView.url == url, number == 0 || webView.translatedURL == url else { return }
                try await Self.apply(pieces, in: webView)
                webView.translatedURL = url
            }
            toast("Page traduite.", "Voir l’original") { [weak webView] in webView?.showOriginal() }
        } catch is CancellationError {
        } catch {
            toast(Self.message(for: error), nil, nil)
        }
    }

    // The declared language, unless the words plainly say another: many pages keep their template's lang.
    nonisolated static func source(declared: String, text: String) -> Locale.Language? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(String(text.prefix(4000)))
        let guess = recognizer.languageHypotheses(withMaximum: 1).first.map { (Locale.Language(identifier: $0.key.rawValue), $0.value) }
        let trimmed = declared.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty, Locale.Language(identifier: trimmed).languageCode != nil {
            let stated = Locale.Language(identifier: trimmed)
            if let (language, confidence) = guess, confidence > 0.9, text.count > 200, language.languageCode != stated.languageCode { return language }
            return stated
        }
        guard let (language, confidence) = guess, confidence > 0.5 else { return nil }
        return language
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
        webView.evaluateJavaScript("window.elioTranslate && window.elioTranslate.revert()", in: nil, in: world)
    }

    static let script = #"""
    (() => {
      if (window.elioTranslate) return;
      let nodes = [];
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
        collect() {
          nodes = [];
          const blocks = [];
          if (!document.body) return [];
          const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
          let owner = null;
          while (walker.nextNode()) {
            const node = walker.currentNode;
            if (!node.parentElement || node.parentElement.closest(kept)) continue;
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
