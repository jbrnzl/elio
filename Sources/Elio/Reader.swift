import Foundation
import WebKit

struct ReaderPage: Decodable, Equatable {
    struct Block: Decodable, Equatable {
        enum Kind: String, Decodable {
            case heading = "h", paragraph = "p", item = "li", quote = "q", code = "pre", image = "img", caption = "cap"
        }

        let kind: Kind
        var text: String?
        var src: String?
        var level: Int?

        var rich: AttributedString {
            let text = text ?? ""
            guard kind != .heading, kind != .code, kind != .caption else { return AttributedString(text) }
            return (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
                ?? AttributedString(text)
        }

        func contains(_ query: String) -> Bool {
            kind != .image && String(rich.characters).range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }

    let url: URL
    let title: String
    let site: String
    var byline: String?
    var date: String?
    var hero: String?
    let blocks: [Block]

    var published: Date? {
        guard let date else { return nil }
        return (try? Date(date, strategy: .iso8601)) ?? (try? Date(String(date.prefix(10)), strategy: .iso8601.year().month().day()))
    }

    var plainText: String {
        ([title] + blocks.compactMap { $0.kind == .image ? nil : String($0.rich.characters) }).joined(separator: "\n\n")
    }
}

enum Reader {
    static let minimumText = 400

    @MainActor
    static func extract(from webView: WKWebView) async -> ReaderPage? {
        let json = await withCheckedContinuation { continuation in
            webView.evaluateJavaScript(script, in: nil, in: .defaultClient) { result in
                continuation.resume(returning: try? result.get() as? String)
            }
        }
        guard let data = json?.data(using: .utf8), let page = try? JSONDecoder().decode(ReaderPage.self, from: data) else { return nil }
        let length = page.blocks.reduce(0) { $0 + ($1.kind == .image ? 0 : ($1.text?.count ?? 0)) }
        return length >= minimumText ? page : nil
    }

    // Images come from the thread's own data store, so a logged-in site serves them as it does to the page.
    @MainActor
    static func imageSession(for webView: WKWebView) async -> URLSession {
        let cookies = await webView.configuration.websiteDataStore.httpCookieStore.allCookies()
        let configuration = URLSessionConfiguration.ephemeral
        for cookie in cookies { configuration.httpCookieStorage?.setCookie(cookie) }
        return URLSession(configuration: configuration)
    }

    static let script = #"""
    (() => {
      const clean = s => (s || '').replace(/\s+/g, ' ').trim();
      const meta = n => clean(document.querySelector(`meta[property="${n}"], meta[name="${n}"]`)?.content);
      const skip = 'nav, header nav, footer, aside, form, button, select, script, style, noscript, svg, iframe, canvas, '
        + '[role=navigation], [role=complementary], [role=banner], [aria-hidden=true], [hidden], '
        + '.share, .sharing, .social, .related, .comments, #comments, .newsletter, .advert, .ad, .ads, .promo, .cookie';
      const proseLength = el => [...el.querySelectorAll('p')].reduce((n, p) => n + Math.min(clean(p.textContent).length, 1500), 0);

      const candidates = [...document.querySelectorAll('article, main, [role=main], [itemprop=articleBody], .post-content, .entry-content, .article-body, .article-content, #content')]
        .map(el => ({ el, n: proseLength(el) }));
      const most = Math.max(0, ...candidates.map(c => c.n));
      let root = candidates.filter(c => c.n >= most * 0.7 && c.n > 0)
        .find(c => !candidates.some(o => o !== c && o.n >= most * 0.7 && c.el.contains(o.el)))?.el;
      let best = most;
      if (!root || most < 300) {
        const parents = new Map();
        for (const p of document.querySelectorAll('p')) parents.set(p.parentElement, (parents.get(p.parentElement) || 0) + clean(p.textContent).length);
        best = 0;
        for (const [el, n] of parents) if (n > best) { best = n; root = el; }
      }
      if (!root || best < 200) return '';

      const escape = s => s.replace(/[\\`*_\[\]<>#]/g, '\\$&');
      const inline = node => {
        let out = '';
        for (const c of node.childNodes) {
          if (c.nodeType === 3) { out += escape(c.textContent); continue; }
          if (c.nodeType !== 1 || c.matches(skip)) continue;
          const tag = c.tagName, raw = inline(c), inner = raw.trim();
          const pad = s => (/^\s/.test(raw) ? ' ' : '') + s + (/\s$/.test(raw) ? ' ' : '');
          if (tag === 'BR') out += ' ';
          else if (tag === 'A' && /^https?:/.test(c.href) && inner) out += pad(`[${inner}](${c.href.replace(/[()\s]/g, ch => '%' + ch.charCodeAt(0).toString(16).padStart(2, '0'))})`);
          else if ((tag === 'STRONG' || tag === 'B') && inner) out += pad(`**${inner}**`);
          else if ((tag === 'EM' || tag === 'I') && inner) out += pad(`*${inner}*`);
          else if (tag === 'CODE' && inner) out += pad('`' + clean(c.textContent).replace(/`/g, '') + '`');
          else out += raw;
        }
        return out;
      };

      const blocks = [], seen = new Set();
      let total = 0;
      const push = b => { if (b.text || b.src) { blocks.push(b); total += (b.text || '').length; } };
      const image = img => {
        const src = img.currentSrc || img.src || img.dataset.src || '';
        const width = img.naturalWidth || +img.getAttribute('width') || 0;
        if (!/^https?:/.test(src) || seen.has(src) || (width && width < 160)) return;
        seen.add(src);
        push({ kind: 'img', src, text: clean(img.alt) });
      };
      const blockTags = /^(P|DIV|SECTION|ARTICLE|UL|OL|LI|H[1-6]|BLOCKQUOTE|PRE|FIGURE|TABLE|IMG|PICTURE)$/;
      const walk = el => {
        for (const c of el.children) {
          if (blocks.length > 600 || total > 80000) return;
          if (c.matches(skip)) continue;
          const style = getComputedStyle(c);
          if (style.display === 'none' || style.visibility === 'hidden') continue;
          const tag = c.tagName;
          if (/^H[1-6]$/.test(tag)) push({ kind: 'h', level: +tag[1], text: clean(c.textContent) });
          else if (tag === 'P' || (tag === 'DIV' && ![...c.children].some(k => blockTags.test(k.tagName)) && clean(c.textContent).length > 60)) {
            push({ kind: 'p', text: clean(inline(c)) });
            c.querySelectorAll('img').forEach(image);
          }
          else if (tag === 'LI') push({ kind: 'li', text: clean(inline(c)) });
          else if (tag === 'BLOCKQUOTE') push({ kind: 'q', text: clean(inline(c)) });
          else if (tag === 'PRE') push({ kind: 'pre', text: c.textContent.replace(/^\n+|\s+$/g, '') });
          else if (tag === 'IMG') image(c);
          else if (tag === 'FIGCAPTION') push({ kind: 'cap', text: clean(c.textContent) });
          else walk(c);
        }
      };
      walk(root);

      const fold = s => s.toLowerCase().normalize('NFD').replace(/[̀-ͯ]/g, '');
      const h1 = clean(document.querySelector('h1')?.textContent);
      const named = meta('og:title') || clean(document.title);
      const title = h1 && (!named || fold(named).startsWith(fold(h1))) ? h1 : named || h1;
      const first = blocks.findIndex(b => b.kind === 'h');
      if (first >= 0 && first < 3 && fold(blocks[first].text) === fold(title)) blocks.splice(first, 1);
      const byline = meta('author') || clean(root.querySelector('[rel=author], .author, .byline')?.textContent).slice(0, 80);
      const date = meta('article:published_time') || root.querySelector('time[datetime]')?.getAttribute('datetime') || '';
      const og = meta('og:image');
      const hero = /^https?:/.test(og) && !blocks.slice(0, 4).some(b => b.kind === 'img') ? og : null;
      return JSON.stringify({
        url: location.href, title, site: meta('og:site_name') || location.hostname.replace(/^www\./, ''),
        byline: byline || null, date: date || null, hero, blocks
      });
    })()
    """#
}
