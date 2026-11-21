import Foundation

// Site searches reached by the start of an alias then Tab, like « you » ⇥ « lofi » ↩ for YouTube.
struct Bang: Identifiable, Equatable {
    let id: String
    let name: String
    let aliases: [String]
    let home: String
    let template: String

    static let all: [Bang] = [
        Bang(id: "youtube", name: "YouTube", aliases: ["yt", "youtube"],
             home: "https://www.youtube.com", template: "https://www.youtube.com/results?search_query=%s"),
        Bang(id: "maps", name: "Google Maps", aliases: ["map", "maps", "gm"],
             home: "https://www.google.com/maps", template: "https://www.google.com/maps/search/%s"),
        Bang(id: "wikipedia", name: "Wikipédia", aliases: ["w", "wiki", "wikipedia"],
             home: "https://fr.wikipedia.org", template: "https://fr.wikipedia.org/w/index.php?search=%s"),
        Bang(id: "images", name: "Google Images", aliases: ["img", "images"],
             home: "https://www.google.com/imghp", template: "https://www.google.com/search?tbm=isch&q=%s"),
        Bang(id: "translate", name: "Traduction", aliases: ["tr", "trad", "traduction", "translate"],
             home: "https://translate.google.com", template: "https://translate.google.com/?sl=auto&tl=fr&text=%s"),
        Bang(id: "amazon", name: "Amazon", aliases: ["amz", "amazon"],
             home: "https://www.amazon.fr", template: "https://www.amazon.fr/s?k=%s"),
        Bang(id: "reddit", name: "Reddit", aliases: ["r", "reddit"],
             home: "https://www.reddit.com", template: "https://www.reddit.com/search/?q=%s"),
        Bang(id: "chatgpt", name: "ChatGPT", aliases: ["gpt", "chatgpt"],
             home: "https://chatgpt.com", template: "https://chatgpt.com/?q=%s"),
        Bang(id: "github", name: "GitHub", aliases: ["gh", "github"],
             home: "https://github.com", template: "https://github.com/search?q=%s"),
    ]

    // An exact alias wins; otherwise the shortest alias or name that starts with what was typed, from two letters.
    static func matching(_ text: String) -> Bang? {
        let typed = fold(text.trimmingCharacters(in: .whitespaces))
        guard !typed.isEmpty, !typed.contains(where: \.isWhitespace) else { return nil }
        if let exact = all.first(where: { $0.aliases.map(fold).contains(typed) }) { return exact }
        guard typed.count >= 2 else { return nil }
        let candidates = all.enumerated().compactMap { index, bang -> (length: Int, index: Int, bang: Bang)? in
            let lengths = (bang.aliases + [bang.name]).map(fold).filter { $0.hasPrefix(typed) }.map(\.count)
            return lengths.min().map { ($0, index, bang) }
        }
        return candidates.min { ($0.length, $0.index) < ($1.length, $1.index) }?.bang
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    func address(for query: String) -> String {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return home }
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=#?/")
        return template.replacingOccurrences(of: "%s", with: trimmed.addingPercentEncoding(withAllowedCharacters: allowed) ?? trimmed)
    }
}
