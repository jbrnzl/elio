import AppKit
import SwiftUI
import WebKit

// Site icons, fetched from the site itself (never from a third-party service) and cached on disk.
@MainActor
@Observable
final class Favicons {
    static let shared = Favicons()
    static let refreshAfter: TimeInterval = 7 * 86_400

    private(set) var images: [String: NSImage] = [:]
    @ObservationIgnored private var requested: Set<String> = []
    @ObservationIgnored private let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"
    @ObservationIgnored private let folder: URL

    init(folder: URL = AppFolder.url.appending(path: "favicons", directoryHint: .isDirectory)) {
        self.folder = folder
    }

    // An icon read from the page itself wins over one guessed without the user's cookies (the files of older versions).
    private func pageFile(_ host: String) -> URL { folder.appending(path: "\(host).page.icon") }
    private func guessFile(_ host: String) -> URL { folder.appending(path: "\(host).icon") }

    // `fetch: false` (private windows) only shows icons already known, so nothing reaches the cache.
    func image(for url: URL?, fetch: Bool = true) -> NSImage? {
        guard let host = url?.host() else { return nil }
        if let image = images[host] { return image }
        guard fetch else { return nil }
        if !requested.contains(host) {
            requested.insert(host)
            Task { await load(host) }
        }
        return nil
    }

    private func load(_ host: String) async {
        for file in [pageFile(host), guessFile(host)] {
            if let image = NSImage(contentsOf: file), image.isValid {
                images[host] = image
                return
            }
        }
        guard let root = URL(string: "https://\(host)/") else { return }
        var candidates: [URL] = []
        if let (data, response) = try? await URLSession.shared.data(for: request(root)) {
            candidates = declaredIcons(in: String(decoding: data, as: UTF8.self), base: response.url ?? root)
        }
        candidates += ["/favicon.ico", "/apple-touch-icon.png", "/favicon.png"].compactMap { URL(string: $0, relativeTo: root) }
        for url in candidates {
            guard let (data, response) = try? await URLSession.shared.data(for: request(url)),
                  (response as? HTTPURLResponse)?.statusCode == 200 else { continue }
            guard !hasPageIcon(host) else { return }
            if store(data, for: host, file: guessFile(host)) { return }
        }
    }

    private func hasPageIcon(_ host: String) -> Bool {
        FileManager.default.fileExists(atPath: pageFile(host).path)
    }

    private func pageIconIsFresh(_ host: String) -> Bool {
        guard let date = (try? FileManager.default.attributesOfItem(atPath: pageFile(host).path))?[.modificationDate] as? Date else { return false }
        return Date.now.timeIntervalSince(date) < Self.refreshAfter
    }

    // Sites behind a login or a bot check only hand their icon to the page itself.
    // `url` is the page that finished: by the time this runs the view may already be loading another one.
    func harvest(from webView: WKWebView, expecting url: URL) async {
        guard let host = url.host(), !pageIconIsFresh(host) else { return }
        let js = """
        const scheme = matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light';
        const score = (link) => {
          const rel = link.rel.toLowerCase();
          const sizes = (link.getAttribute('sizes') || '').toLowerCase();
          const largest = sizes === 'any' || /svg/.test(link.type) || /\\.svg($|\\?)/.test(link.href) ? 1000
            : Math.max(0, ...sizes.split(/\\s+/).map(s => parseInt(s, 10) || 0));
          return (rel.split(/\\s+/).includes('icon') ? 2000 : 1000) + largest;
        };
        const links = [...document.querySelectorAll('link[rel~="icon" i], link[rel~="apple-touch-icon" i]')]
          .filter(l => !/prefers-color-scheme/.test(l.media || '') || l.media.includes(scheme))
          .sort((a, b) => score(b) - score(a))
          .map(l => l.href);
        for (const href of [...links, new URL('/favicon.ico', location.href).href]) {
          try {
            const response = await fetch(href, { credentials: 'include', signal: AbortSignal.timeout(5000) });
            if (!response.ok) continue;
            const bytes = new Uint8Array(await response.arrayBuffer());
            let binary = '';
            for (const byte of bytes) binary += String.fromCharCode(byte);
            return [location.hostname, btoa(binary)];
          } catch {}
        }
        return [location.hostname, null];
        """
        guard let result = try? await webView.callAsyncJavaScript(js, contentWorld: .defaultClient) as? [Any],
              result.first as? String == host,
              let encoded = result.last as? String, let data = Data(base64Encoded: encoded) else { return }
        store(data, for: host, file: pageFile(host))
    }

    @discardableResult
    private func store(_ data: Data, for host: String, file: URL) -> Bool {
        guard let image = NSImage(data: data), image.isValid else { return false }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: file)
        images[host] = image
        return true
    }

    private func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        return request
    }

    private func declaredIcons(in html: String, base: URL) -> [URL] {
        html.matches(of: /(?i)<link\b[^>]*>/).compactMap { match in
            let tag = String(match.output)
            guard let rel = attribute("rel", in: tag)?.lowercased().split(separator: " "),
                  rel.contains("icon") || rel.contains("apple-touch-icon"),
                  let href = attribute("href", in: tag)?.replacingOccurrences(of: "&amp;", with: "&") else { return nil }
            return URL(string: href, relativeTo: base)?.absoluteURL
        }
    }

    private func attribute(_ name: String, in tag: String) -> String? {
        guard let regex = try? Regex("(?i)\\b\(name)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s>]+))"),
              let match = tag.firstMatch(of: regex) else { return nil }
        return (1...3).lazy.compactMap { match.output[$0].substring.map(String.init) }.first
    }
}

struct FaviconView: View {
    @Environment(Store.self) private var store: Store?
    let url: URL?
    let title: String
    var size: CGFloat = 16

    var body: some View {
        Group {
            if let image = Favicons.shared.image(for: url, fetch: store?.isPrivate != true) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .clipShape(.rect(cornerRadius: size * 0.2))
            } else {
                RoundedRectangle(cornerRadius: size * 0.25)
                    .fill(.quaternary)
                    .overlay {
                        Text(String(title.prefix(1)).uppercased())
                            .font(.system(size: size * 0.6, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
            }
        }
        .frame(width: size, height: size)
    }
}
