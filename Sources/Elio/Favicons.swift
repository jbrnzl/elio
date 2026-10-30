import AppKit
import SwiftUI
import WebKit

// Site icons, fetched from the site itself (never from a third-party service) and cached on disk.
@MainActor
@Observable
final class Favicons {
    static let shared = Favicons()

    private(set) var images: [String: NSImage] = [:]
    @ObservationIgnored private var requested: Set<String> = []
    @ObservationIgnored private let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"
    @ObservationIgnored private let folder = AppFolder.url.appending(path: "favicons", directoryHint: .isDirectory)

    func image(for url: URL?) -> NSImage? {
        guard let host = url?.host() else { return nil }
        if let image = images[host] { return image }
        if !requested.contains(host) {
            requested.insert(host)
            Task { await load(host) }
        }
        return nil
    }

    private func load(_ host: String) async {
        let file = folder.appending(path: "\(host).icon")
        if let image = NSImage(contentsOf: file), image.isValid {
            images[host] = image
            return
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
            if store(data, for: host) { return }
        }
    }

    // Sites behind a login or a bot check only hand their icon to the page itself.
    func harvest(from webView: WKWebView) async {
        guard let host = webView.url?.host(), images[host] == nil else { return }
        let js = """
        const links = [...document.querySelectorAll('link[rel~="icon" i], link[rel~="apple-touch-icon" i]')].map(l => l.href);
        for (const href of [...links, new URL('/favicon.ico', location.href).href]) {
          try {
            const response = await fetch(href, { credentials: 'include' });
            if (!response.ok) continue;
            const bytes = new Uint8Array(await response.arrayBuffer());
            let binary = '';
            for (const byte of bytes) binary += String.fromCharCode(byte);
            return btoa(binary);
          } catch {}
        }
        return null;
        """
        guard let encoded = try? await webView.callAsyncJavaScript(js, contentWorld: .defaultClient) as? String,
              let data = Data(base64Encoded: encoded) else { return }
        store(data, for: host)
    }

    @discardableResult
    private func store(_ data: Data, for host: String) -> Bool {
        guard let image = NSImage(data: data), image.isValid else { return false }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: folder.appending(path: "\(host).icon"))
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
    let url: URL?
    let title: String
    var size: CGFloat = 16

    var body: some View {
        Group {
            if let image = Favicons.shared.image(for: url) {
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
