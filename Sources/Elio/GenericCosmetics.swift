import Foundation
import WebKit

// Generic hiding filters, applied once a page has loaded and only for the ids and classes it actually uses.
struct GenericCosmetics: Sendable {
    private var selectors: [String] = []
    private var except: [Int: [String]] = [:]
    private var byToken: [String: [Int]] = [:]
    private var always: [Int] = []
    private var offSites: [String] = []

    var count: Int { selectors.count }

    init(text: String = "") {
        for line in text.split(separator: "\n") {
            if line.hasPrefix("@") { offSites.append(String(line.dropFirst())); continue }
            let parts = line.split(separator: "\t", maxSplits: 1)
            let index = selectors.count
            selectors.append(String(parts[0]))
            if parts.count > 1 { except[index] = parts[1].split(separator: ",").map(String.init) }
            if let token = Self.token(of: parts[0]) { byToken[token, default: []].append(index) } else { always.append(index) }
        }
    }

    // The first id or class of the selector's first compound: no element carries it, the selector cannot match.
    static func token(of selector: Substring) -> String? {
        var depth = 0
        var index = selector.startIndex
        while index < selector.endIndex {
            let c = selector[index]
            switch c {
            case "[", "(": depth += 1
            case "]", ")": depth -= 1
            case " ", ">", "+", "~", ",": if depth == 0 { return nil }
            case "#", ".":
                guard depth == 0 else { break }
                let start = selector.index(after: index)
                let end = selector[start...].firstIndex { !($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") } ?? selector.endIndex
                if end > start, end == selector.endIndex || selector[end] != "\\" { return String(c) + selector[start..<end] }
                return nil
            default: break
            }
            index = selector.index(after: index)
        }
        return nil
    }

    private static func matches(_ host: String, _ site: String) -> Bool {
        host == site || host.hasSuffix("." + site)
    }

    func isOff(on host: String) -> Bool {
        offSites.contains { Self.matches(host, $0) }
    }

    func reply(tokens: [String], first: Bool, url: URL?) -> String? {
        guard let host = url?.host()?.lowercased(), !isOff(on: host) else { return nil }
        let css = css(for: tokens, first: first, host: host)
        return css.isEmpty ? nil : css
    }

    func selectors(on host: String) -> [String] {
        isOff(on: host) ? [] : selectors.indices.filter { !(except[$0]?.contains { Self.matches(host, $0) } ?? false) }.map { selectors[$0] }
    }

    func css(for tokens: [String], first: Bool, host: String) -> String {
        var picked = first ? always : []
        for token in tokens { picked += byToken[token] ?? [] }
        return picked
            .filter { index in !(except[index]?.contains { Self.matches(host, $0) } ?? false) }
            .map { selectors[$0] + "{display:none!important}" }
            .joined(separator: "\n")
    }

    @MainActor static let world = WKContentWorld.world(name: "elio-cosmetic")

    static let script = """
    (() => {
      const handler = window.webkit?.messageHandlers?.elioCosmetic;
      if (!handler) return;
      const seen = new Set();
      let queued = [];
      let first = true;
      let timer = null;
      const add = (token) => { if (!seen.has(token)) { seen.add(token); queued.push(token); } };
      const scan = (element) => {
        if (element.id) add('#' + element.id);
        for (const name of element.classList || []) add('.' + name);
      };
      const collect = (root) => {
        scan(root);
        for (const element of root.querySelectorAll('[id],[class]')) scan(element);
      };
      const flush = async () => {
        timer = null;
        if (!queued.length && !first) return;
        const tokens = queued;
        queued = [];
        const isFirst = first;
        first = false;
        const css = await handler.postMessage({ tokens, first: isFirst });
        if (!css) return;
        const style = document.createElement('style');
        style.textContent = css;
        (document.head || document.documentElement).appendChild(style);
      };
      const start = () => {
        collect(document.documentElement);
        flush();
        new MutationObserver((records) => {
          for (const record of records) {
            if (record.type === 'attributes') scan(record.target);
            else for (const node of record.addedNodes) if (node.nodeType === 1) collect(node);
          }
          if (queued.length && !timer) timer = setTimeout(flush, 100);
        }).observe(document.documentElement, { childList: true, subtree: true, attributes: true, attributeFilter: ['id', 'class'] });
      };
      if (document.readyState === 'complete') start(); else window.addEventListener('load', () => setTimeout(start), { once: true });
    })();
    """
}

final class GenericCosmeticsHandler: NSObject, WKScriptMessageHandlerWithReply {
    // Rules follow the page's main document, as WebKit's own if-domain does.
    let lookup: @MainActor (_ tokens: [String], _ first: Bool, _ url: URL?) async -> String?

    init(lookup: @escaping @MainActor ([String], Bool, URL?) async -> String?) {
        self.lookup = lookup
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) async -> (Any?, String?) {
        guard let body = message.body as? [String: Any], let tokens = body["tokens"] as? [String] else { return (nil, nil) }
        let first = body["first"] as? Bool ?? false
        let url = await message.webView?.url
        return (await lookup(tokens, first, url), nil)
    }
}
