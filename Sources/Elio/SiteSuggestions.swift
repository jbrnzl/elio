import Foundation

struct SiteSuggestion: Equatable {
    let site: String
    let url: URL
    let title: String
    let score: Int
    let date: Date
}

@MainActor
struct SiteRanking {
    private struct Page {
        var url: URL
        let key: String
        let site: String
        var title: String
        var score = 0
        var date: Date
    }

    let sites: [SiteSuggestion]
    private let pages: [Page]

    init(history: [HistoryEntry], fils: [Fil], now: Date = .now) {
        var pages: [String: Page] = [:]
        func add(_ url: URL, _ title: String, _ date: Date, _ weight: Int) {
            guard let key = Self.key(url) else { return }
            var page = pages[key] ?? Page(url: url, key: key, site: Self.site(url) ?? key, title: title, date: date)
            page.score += weight
            if date >= page.date { page.date = date; page.url = url; if !title.isEmpty { page.title = title } }
            pages[key] = page
        }
        for entry in history { add(entry.url, entry.title, entry.date, Self.weight(age: now.timeIntervalSince(entry.date))) }
        let logged = Set(history.compactMap { Self.key($0.url) })
        for fil in fils {
            for visit in fil.visits {
                guard let key = Self.key(visit.url), !logged.contains(key) else { continue }
                add(visit.url, visit.title, visit.date, 10)
            }
        }
        // Ties break on the address: a dictionary's order changes from one keystroke to the next.
        let ranked = pages.values.sorted { ($0.score, $0.date, $1.key) > ($1.score, $1.date, $0.key) }
        var sites: [String: SiteSuggestion] = [:]
        var order: [String] = []
        for page in ranked {
            let site = page.site
            if let best = sites[site] {
                sites[site] = SiteSuggestion(site: site, url: best.url, title: best.title, score: best.score + page.score, date: max(best.date, page.date))
            } else {
                sites[site] = SiteSuggestion(site: site, url: page.url, title: page.title, score: page.score, date: page.date)
                order.append(site)
            }
        }
        self.pages = ranked
        self.sites = order.compactMap { sites[$0] }.sorted { ($0.score, $0.date, $1.site) > ($1.score, $1.date, $0.site) }
    }

    static func weight(age: TimeInterval) -> Int {
        switch age / 86_400 {
        case ..<4: 100
        case ..<14: 70
        case ..<31: 50
        case ..<90: 30
        default: 10
        }
    }

    static func site(_ url: URL) -> String? {
        guard var host = url.host()?.lowercased(), !host.isEmpty else { return nil }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        return host
    }

    // « https://www.GitHub.com/a/ » → « github.com/a »: what the user would type to reach the page.
    static func key(_ url: URL) -> String? {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https", let host = site(url) else { return nil }
        var rest = url.absoluteString
        if let range = rest.range(of: url.host() ?? "", options: .caseInsensitive) { rest = String(rest[range.upperBound...]) }
        while rest.hasSuffix("/") { rest.removeLast() }
        return host + rest
    }

    // The rest of the best address that starts with what was typed, keeping the typed case.
    func completion(for typed: String) -> String? {
        guard !typed.isEmpty, !typed.contains(where: \.isWhitespace) else { return nil }
        var text = typed.lowercased()
        for prefix in ["https://", "http://", "www."] where text.hasPrefix(prefix) { text.removeFirst(prefix.count) }
        guard !text.isEmpty else { return nil }
        let candidate = text.contains("/")
            ? pages.first { $0.key.hasPrefix(text) }?.key
            : sites.first { $0.site.hasPrefix(text) }?.site
        guard let candidate, candidate.count > text.count else { return nil }
        return String(candidate.dropFirst(text.count))
    }

    func matching(_ typed: String, limit: Int = 5) -> [SiteSuggestion] {
        let words = Store.fold(typed).lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return [] }
        var bare = words[0]
        if bare.hasPrefix("www.") { bare.removeFirst(4) }
        let starts = words.count == 1 ? sites.filter { $0.site.hasPrefix(bare) } : []
        let contains = sites.filter { site in
            !starts.contains(site) && words.allSatisfy { Store.fold(site.site + " " + site.title + " " + site.url.absoluteString).lowercased().contains($0) }
        }
        return Array((starts + contains).prefix(limit))
    }
}
