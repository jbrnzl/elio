import Foundation

struct PageRecord: Codable, Hashable, Sendable {
    var id: UUID
    var filID: UUID
    var url: URL
    var title: String
    var date: Date

    var entry: HistoryEntry { HistoryEntry(id: id, filID: filID, url: url, title: title, date: date) }
}

struct PreparedPage: Sendable {
    let record: PageRecord
    let passages: [String]
    let counts: [[String: Int]]
    let lengths: [Int]
    let titleTerms: Set<String>

    init(record: PageRecord, text: String) {
        self.record = record
        passages = Retrieval.passages(text)
        let terms = passages.map(Retrieval.terms)
        counts = terms.map { $0.reduce(into: [:]) { $0[$1, default: 0] += 1 } }
        lengths = terms.map(\.count)
        titleTerms = Set(Retrieval.terms(record.title))
    }
}

struct Retrieved: Sendable {
    let record: PageRecord
    let excerpt: String
}

enum Retrieval {
    static let passageSize = 600

    static let stopwords: Set<String> = [
        "les", "des", "une", "est", "que", "qui", "quoi", "dans", "pour", "par", "sur", "avec", "sans", "pas", "plus",
        "mais", "ou", "donc", "car", "son", "sa", "ses", "leur", "leurs", "mon", "mes", "ton", "tes", "nos", "vos",
        "ce", "cet", "cette", "ces", "aux", "du", "au", "il", "elle", "ils", "elles", "nous", "vous", "tu", "je", "on",
        "se", "ne", "en", "et", "la", "le", "un", "de", "da", "y", "a", "comment", "quel", "quelle", "quels", "quelles",
        "pourquoi", "quand", "combien", "fait", "faire", "etre", "avoir", "ete", "sont", "ont", "peut", "dit", "disait",
        "page", "pages", "elio", "moi", "toi", "lui", "ma", "ta", "tout", "tous", "toute", "toutes", "tres", "bien",
        "the", "and", "for", "are", "was", "with", "that", "this", "what", "how", "why", "when", "who", "which",
        "from", "into", "about", "you", "your", "can", "does", "did", "not", "but", "has", "have", "had",
    ]

    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    }

    // A crude stem: French and English words sharing their first six letters are treated as the same word.
    static func terms(_ text: String) -> [String] {
        fold(text).split { !$0.isLetter && !$0.isNumber }.compactMap { word in
            let isNumber = word.allSatisfy(\.isNumber)
            guard word.count >= 3 || (isNumber && word.count >= 2) else { return nil }
            let word = String(word)
            guard !stopwords.contains(word) else { return nil }
            return String(word.prefix(6))
        }
    }

    static func passages(_ text: String, size: Int = passageSize) -> [String] {
        var result: [String] = []
        var current = ""
        func flush() {
            if !current.isEmpty { result.append(current) }
            current = ""
        }
        for line in text.split(whereSeparator: \.isNewline) {
            var rest = Substring(line.trimmingCharacters(in: .whitespaces))
            guard !rest.isEmpty else { continue }
            if current.count + rest.count > size { flush() }
            while rest.count > size {
                let cut = rest.index(rest.startIndex, offsetBy: size)
                let head = rest[..<cut]
                let floor = rest.index(rest.startIndex, offsetBy: size / 2)
                var end = head.lastIndex { ".!?".contains($0) }.map { rest.index(after: $0) } ?? head.lastIndex(of: " ") ?? cut
                if end < floor { end = cut }
                result.append(rest[..<end].trimmingCharacters(in: .whitespaces))
                rest = rest[end...].drop { $0 == " " }
            }
            current += (current.isEmpty ? "" : "\n") + rest
        }
        flush()
        return result
    }

    // BM25 over the passages of every page, then the best passages of the best pages until the budget is spent.
    // The pinned page, the one on screen, comes first and keeps up to `pinnedShare` of the budget.
    static func select(question: String, pages: [PreparedPage], pinned: URL? = nil, host: String? = nil,
                       budget: Int, maxPages: Int = 5, perPage: Int = 3, pinnedShare: Double = 0.45,
                       now: Date = .now) -> [Retrieved] {
        let query = Set(terms(question))
        let total = pages.reduce(0) { $0 + $1.passages.count }
        guard total > 0 else { return [] }
        let averageLength = max(1, Double(pages.reduce(0) { $0 + $1.lengths.reduce(0, +) }) / Double(total))
        var frequency: [String: Int] = [:]
        for page in pages {
            for counts in page.counts {
                for term in query where counts[term] != nil { frequency[term, default: 0] += 1 }
            }
        }
        let idf = query.reduce(into: [String: Double]()) { result, term in
            let n = Double(frequency[term] ?? 0)
            result[term] = log(1 + (Double(total) - n + 0.5) / (n + 0.5))
        }

        struct Scored { let page: PreparedPage; let score: Double; let passages: [(index: Int, score: Double)] }
        var scored: [Scored] = []
        var pinnedOffTopic = false
        for page in pages {
            let passages = page.counts.indices.map { i -> (index: Int, score: Double) in
                let length = Double(page.lengths[i])
                let score = query.reduce(0.0) { sum, term in
                    guard let tf = page.counts[i][term].map(Double.init) else { return sum }
                    return sum + idf[term, default: 0] * tf * 2.2 / (tf + 1.2 * (0.25 + 0.75 * length / averageLength))
                }
                return (i, score)
            }.sorted { $0.score > $1.score }
            let hits = passages.filter { $0.score > 0 }
            let titleScore = query.intersection(page.titleTerms).reduce(0.0) { $0 + idf[$1, default: 0] }
            var score = (hits.first?.score ?? 0) + 0.5 * (hits.dropFirst().first?.score ?? 0) + titleScore
            let isPinned = page.record.url == pinned
            let isHost = host != nil && page.record.url.host() == host
            if isHost { score += 50 }
            if isPinned && score == 0 { pinnedOffTopic = true }
            guard score > 0 || isPinned else { continue }
            let days = max(0, now.timeIntervalSince(page.record.date) / 86400)
            score *= 1 + 0.2 * exp(-days / 7)
            let chosen = hits.isEmpty ? [(index: 0, score: 0.0)] : hits
            scored.append(Scored(page: page, score: isPinned ? .infinity : score, passages: chosen))
        }
        // The page on screen stays as context unless another page answers and it does not.
        if pinnedOffTopic && scored.count > 1 { scored.removeAll { $0.page.record.url == pinned } }
        let best = scored.sorted { $0.score > $1.score }.prefix(maxPages)

        var picked: [[Int]] = Array(repeating: [], count: best.count)
        var used = 0
        func fits(_ page: Int, _ passage: Int, cap: Int) -> Bool {
            let length = best[page].page.passages[passage].count + 8
            guard used + length <= cap else { return false }
            used += length
            picked[page].append(passage)
            return true
        }
        if let first = best.first, first.page.record.url == pinned {
            let cap = Int(Double(budget) * pinnedShare)
            for passage in first.passages.prefix(perPage + 1) { _ = fits(0, passage.index, cap: cap) }
            if picked[0].isEmpty, let lead = first.page.passages.first {
                picked[0] = [0]
                used = min(lead.count, cap)
            }
        }
        for round in 0..<perPage {
            for (i, page) in best.enumerated() where page.page.record.url != pinned && page.passages.count > round {
                _ = fits(i, page.passages[round].index, cap: budget)
            }
        }

        return best.enumerated().compactMap { i, page in
            guard !picked[i].isEmpty else { return nil }
            var excerpt = picked[i].sorted().map { page.page.passages[$0] }.joined(separator: "\n[…]\n")
            if page.page.record.url == pinned { excerpt = String(excerpt.prefix(Int(Double(budget) * pinnedShare))) }
            return Retrieved(record: page.page.record, excerpt: excerpt)
        }
    }
}

// The text of every page read, kept apart from the timeline so trimming the timeline does not forget it.
@MainActor
final class PageIndex {
    static let limit = 2000
    private let folder: URL
    private(set) var records: [PageRecord] = []
    private var prepared: [UUID: PreparedPage] = [:]

    init(folder: URL) {
        self.folder = folder
        if let data = try? Data(contentsOf: listURL), let saved = try? JSONDecoder().decode([PageRecord].self, from: data) {
            records = saved
        }
    }

    private var listURL: URL { folder.appending(path: "pages.json") }

    func textURL(_ id: UUID) -> URL {
        folder.appending(path: "text/\(id.uuidString).txt")
    }

    // Before this index, texts were only reachable through the timeline: take them over once, files untouched.
    func adopt(_ history: [HistoryEntry]) {
        guard !FileManager.default.fileExists(atPath: listURL.path) else { return }
        var seen = Set<URL>()
        var adopted: [PageRecord] = []
        for entry in history.reversed() where !seen.contains(entry.url) {
            guard FileManager.default.fileExists(atPath: textURL(entry.id).path) else { continue }
            seen.insert(entry.url)
            adopted.append(PageRecord(id: entry.id, filID: entry.filID, url: entry.url, title: entry.title, date: entry.date))
        }
        records = adopted.reversed()
        save()
    }

    func record(_ entry: HistoryEntry, text: String) {
        try? FileManager.default.createDirectory(at: folder.appending(path: "text"), withIntermediateDirectories: true)
        try? text.write(to: textURL(entry.id), atomically: true, encoding: .utf8)
        for old in records where old.url == entry.url && old.id != entry.id { drop(old.id) }
        records.removeAll { $0.url == entry.url }
        let record = PageRecord(id: entry.id, filID: entry.filID, url: entry.url, title: entry.title, date: entry.date)
        records.append(record)
        prepared[entry.id] = PreparedPage(record: record, text: text)
        if records.count > Self.limit {
            for old in records.prefix(records.count - Self.limit) { drop(old.id) }
            records.removeFirst(records.count - Self.limit)
        }
        save()
    }

    func forget(filID: UUID) {
        for old in records where old.filID == filID { drop(old.id) }
        records.removeAll { $0.filID == filID }
        save()
    }

    func pages() async -> [PreparedPage] {
        let missing = records.filter { prepared[$0.id] == nil }
        if !missing.isEmpty {
            let urls = missing.map { textURL($0.id) }
            let loaded = await Task.detached(priority: .userInitiated) {
                zip(missing, urls).compactMap { record, url in
                    (try? String(contentsOf: url, encoding: .utf8)).map { PreparedPage(record: record, text: $0) }
                }
            }.value
            for page in loaded { prepared[page.record.id] = page }
        }
        return records.compactMap { prepared[$0.id] }
    }

    func foldedTexts() async -> [URL: String] {
        let all = await pages()
        return await Task.detached(priority: .userInitiated) {
            Dictionary(all.map { ($0.record.url, Retrieval.fold($0.passages.joined(separator: " "))) }) { first, _ in first }
        }.value
    }

    func search(_ question: String, current: (entry: HistoryEntry, text: String)? = nil, host: String? = nil,
                budget: Int) async -> [Source] {
        var pages = await pages()
        if let current {
            let record = PageRecord(id: current.entry.id, filID: current.entry.filID, url: current.entry.url,
                                    title: current.entry.title, date: current.entry.date)
            pages.removeAll { $0.record.url == record.url }
            pages.append(PreparedPage(record: record, text: current.text))
        }
        let pinned = current?.entry.url
        let all = pages
        let found = await Task.detached(priority: .userInitiated) {
            Retrieval.select(question: question, pages: all, pinned: pinned, host: host, budget: budget)
        }.value
        return found.enumerated().map { Source(number: $0 + 1, entry: $1.record.entry, excerpt: $1.excerpt) }
    }

    private func drop(_ id: UUID) {
        prepared[id] = nil
        try? FileManager.default.removeItem(at: textURL(id))
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(records) else { return }
        try? data.write(to: listURL, options: .atomic)
    }
}
