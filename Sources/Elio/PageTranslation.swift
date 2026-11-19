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
    @ObservationIgnored var toast: (String, String?, (@MainActor () -> Void)?) -> Void = { _, _, _ in }

    func translate(_ webView: PageWebView, to language: String) {
        page = webView
        let target = Locale.Language(identifier: language)
        if configuration?.target == target { configuration?.invalidate() } else { configuration = .init(target: target) }
    }

    // SwiftUI hands over a session each time a page asks; the system offers to download a language it misses.
    // The engine takes about half a second a sentence: what is on screen goes first, and each block shows as it comes.
    func run(_ session: TranslationSession) async {
        guard let webView = page, let url = webView.url else { return }
        let box = TranslationBox(session: session)
        do {
            let blocks = try await Self.collect(in: webView)
            guard !blocks.isEmpty else { return toast("Rien à traduire sur cette page.", nil, nil) }
            toast("Traduction de la page…", nil, nil)
            for (number, block) in blocks.enumerated() {
                let pieces = try await Self.translate(block, with: box)
                // The page left, or the original was asked back.
                guard webView.url == url, number == 0 || webView.translatedURL == url else { return }
                try await Self.apply(pieces, in: webView)
                webView.translatedURL = url
            }
            toast("Page traduite.", "Voir l’original") { [weak webView] in webView?.showOriginal() }
        } catch is CancellationError {
        } catch {
            toast("Traduction impossible : \(error.localizedDescription)", nil, nil)
        }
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
