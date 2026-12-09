import Foundation

struct FilterList: Identifiable, Sendable {
    let id: String
    let name: String
    let author: String
    let licence: String
    let url: URL
    let bundled: Bool

    static let all = [
        FilterList(id: "easylist", name: "EasyList", author: "The EasyList authors", licence: "CC BY-SA 3.0",
                   url: URL(string: "https://easylist.to/easylist/easylist.txt")!, bundled: true),
        FilterList(id: "easyprivacy", name: "EasyPrivacy", author: "The EasyList authors", licence: "CC BY-SA 3.0",
                   url: URL(string: "https://easylist.to/easylist/easyprivacy.txt")!, bundled: true),
        FilterList(id: "liste-fr", name: "Liste FR", author: "The EasyList authors", licence: "CC BY-SA 3.0",
                   url: URL(string: "https://raw.githubusercontent.com/easylist/listefr/master/liste_fr.txt")!, bundled: true),
        FilterList(id: "peter-lowe", name: "Peter Lowe’s Ad and tracking server list", author: "Peter Lowe", licence: "Libre réutilisation, avec mention",
                   url: URL(string: "https://pgl.yoyo.org/adservers/serverlist.php?hostformat=adblockplus&showintro=0&mimetype=plaintext")!, bundled: true),
        FilterList(id: "easylist-cookie", name: "EasyList Cookie List", author: "The EasyList authors", licence: "CC BY 3.0",
                   url: URL(string: "https://secure.fanboy.co.nz/fanboy-cookiemonster.txt")!, bundled: true),
        FilterList(id: "ublock", name: "uBlock filters", author: "Raymond Hill et les auteurs d’uAssets", licence: "GPL-3.0, téléchargée, jamais intégrée",
                   url: URL(string: "https://ublockorigin.github.io/uAssets/filters/filters.txt")!, bundled: false),
        FilterList(id: "ublock-privacy", name: "uBlock filters – Privacy", author: "Raymond Hill et les auteurs d’uAssets", licence: "GPL-3.0, téléchargée, jamais intégrée",
                   url: URL(string: "https://ublockorigin.github.io/uAssets/filters/privacy.txt")!, bundled: false),
    ]
}

// Turns Adblock Plus / uBlock filter lists into WebKit content rule lists, each small enough for one WKContentRuleList.
enum FilterConverter {
    static let version = 5
    static let chunkSize = 50_000

    struct Chunk: Sendable {
        let id: String
        let json: String
    }

    private static let subresourceTypes = ["image", "style-sheet", "script", "font", "media", "svg-document", "ping", "fetch", "websocket", "other"]
    private static let typeNames: [String: [String]] = [
        "script": ["script"], "image": ["image"], "stylesheet": ["style-sheet"], "css": ["style-sheet"], "font": ["font"],
        "media": ["media"], "xmlhttprequest": ["fetch"], "xhr": ["fetch"], "ping": ["ping"], "beacon": ["ping"],
        "websocket": ["websocket"], "other": ["other"], "object": ["other"], "popup": ["popup"],
    ]
    private static let proceduralMarkers = [
        ":has-text(", ":-abp-", ":contains(", ":upward(", ":xpath(", ":remove(", ":style(", ":matches-css", ":matches-attr(",
        ":matches-path(", ":matches-prop(", ":matches-media(", ":min-text-length(", ":watch-attr(", ":others(", ":if(", ":if-not(",
        ":nth-ancestor(", ":remove-attr(", ":remove-class(", ":shadow", ":is-shadow", "{", "}",
    ]

    struct Rule: Hashable {
        var filter = ".*"
        var caseSensitive = false
        var types: [String]?
        var loadContext: String?
        var loadType: String?
        var ifDomain: [String]?
        var unlessDomain: [String]?
        var action = "block"
        var selector: String?

        var encoded: String {
            var trigger = ["\"url-filter\":\(quote(filter))"]
            if caseSensitive { trigger.append("\"url-filter-is-case-sensitive\":true") }
            if let types { trigger.append("\"resource-type\":\(array(types))") }
            if let loadContext { trigger.append("\"load-context\":[\(quote(loadContext))]") }
            if let loadType { trigger.append("\"load-type\":[\(quote(loadType))]") }
            if let ifDomain { trigger.append("\"if-domain\":\(array(ifDomain))") }
            if let unlessDomain { trigger.append("\"unless-domain\":\(array(unlessDomain))") }
            let selectorPart = selector.map { ",\"selector\":\(quote($0))" } ?? ""
            return "{\"trigger\":{\(trigger.joined(separator: ","))},\"action\":{\"type\":\"\(action)\"\(selectorPart)}}"
        }
    }

    static func allowRule(for hosts: [String]) -> String {
        Rule(ifDomain: hosts.sorted().map { "*" + $0 }, action: "ignore-previous-rules").encoded
    }

    static func appending(_ rule: String, to json: String) -> String {
        json == "[]" ? "[\(rule)]" : String(json.dropLast()) + ",\(rule)]"
    }

    static let cosmeticFile = "cosmetic.txt"

    static func chunks(from lists: [String]) -> [Chunk] {
        convert(lists).chunks
    }

    // Generic hiding selectors stay out of the rule lists: WebKit would match tens of thousands of them on every page.
    // `cosmetic` holds them for GenericCosmetics, one selector per line, then a tab and the sites it skips.
    static func convert(_ lists: [String]) -> (chunks: [Chunk], cosmetic: String) {
        var parser = Parser()
        for list in lists {
            for line in list.split(whereSeparator: \.isNewline) {
                parser.add(line.trimmingCharacters(in: .whitespaces))
            }
        }
        return (parser.chunks(), parser.cosmetic())
    }

    private struct Parser {
        var blocks: [Rule] = []
        var important: [Rule] = []
        var exceptions: [Rule] = []
        var pageExceptions: [Rule] = []
        var genericHideExceptions: [Rule] = []
        var elemHideExceptions: [Rule] = []
        var badFilters: Set<String> = []
        var networkLines: [String] = []
        var genericSelectors: [String] = []
        var genericSeen: Set<String> = []
        var negatedGeneric: [String: [String]] = [:]
        var specific: [String: (domains: [String], selectors: [String])] = [:]
        var specificOrder: [String] = []
        var unhidden: Set<String> = []
        var unhiddenOn: [String: Set<String>] = [:]

        mutating func add(_ line: String) {
            guard !line.isEmpty, !line.hasPrefix("!"), !line.hasPrefix("["), !line.hasPrefix("# ") else { return }
            if let range = line.range(of: "#@#") {
                addUnhide(domains: String(line[..<range.lowerBound]), selector: String(line[range.upperBound...]))
            } else if let range = line.range(of: "##") {
                addHide(domains: String(line[..<range.lowerBound]), selector: String(line[range.upperBound...]))
            } else if ["#?#", "#$#", "#%#", "#@?#", "#@$#", "#@%#", "$$", "$@$"].contains(where: line.contains) {
                return
            } else if line.hasSuffix("$badfilter") || line.contains("$badfilter,") || line.contains(",badfilter") {
                badFilters.insert(line.replacingOccurrences(of: ",badfilter", with: "").replacingOccurrences(of: "$badfilter,", with: "$")
                    .replacingOccurrences(of: "$badfilter", with: ""))
            } else {
                networkLines.append(line)
            }
        }

        mutating func addHide(domains: String, selector: String) {
            guard let selector = FilterConverter.selector(selector) else { return }
            let (positive, negative) = FilterConverter.domains(domains, separator: ",")
            if domains.isEmpty {
                if genericSeen.insert(selector).inserted { genericSelectors.append(selector) }
            } else if positive.isEmpty {
                if negative.isEmpty { return }
                negatedGeneric[selector, default: []] += negative
            } else {
                let key = positive.sorted().joined(separator: ",")
                if specific[key] == nil { specificOrder.append(key); specific[key] = (positive.sorted(), []) }
                specific[key]?.selectors.append(selector)
            }
        }

        mutating func addUnhide(domains: String, selector: String) {
            let (positive, _) = FilterConverter.domains(domains, separator: ",")
            if domains.isEmpty { unhidden.insert(selector) } else { unhiddenOn[selector, default: []].formUnion(positive) }
        }

        mutating func addNetwork(_ text: String) {
            var line = Substring(text)
            let exception = line.hasPrefix("@@")
            if exception { line = line.dropFirst(2) }
            var pattern = line
            var options: [Substring] = []
            if let dollar = line.lastIndex(of: "$"), !(line.hasPrefix("/") && line[dollar...].contains("/")) {
                pattern = line[..<dollar]
                options = line[line.index(after: dollar)...].split(separator: ",")
            }
            var rule = Rule()
            var types: Set<String> = []
            var negatedTypes: Set<String> = []
            var subdocument: Bool?
            var document = false
            var isImportant = false
            var elemHide = false
            var genericHide = false
            var replaced = false
            for option in options {
                let negated = option.hasPrefix("~")
                let name = negated ? option.dropFirst() : option
                if let mapped = FilterConverter.typeNames[String(name)] {
                    if negated { negatedTypes.formUnion(mapped) } else { types.formUnion(mapped) }
                    continue
                }
                switch name {
                case "subdocument", "frame": subdocument = !negated
                case "document", "doc": if negated { return } else { document = true }
                case "third-party", "3p": rule.loadType = negated ? "first-party" : "third-party"
                case "first-party", "1p": rule.loadType = negated ? "third-party" : "first-party"
                case "match-case": rule.caseSensitive = true
                case "important": isImportant = true
                case "elemhide", "ehide": elemHide = true
                case "generichide", "ghide": genericHide = true
                case "all": break
                default:
                    if name.hasPrefix("rewrite=") || name.hasPrefix("redirect=") {
                        replaced = true
                        continue
                    }
                    guard name.hasPrefix("domain=") || name.hasPrefix("from=") else { return }
                    let value = name.split(separator: "=", maxSplits: 1).last.map(String.init) ?? ""
                    let (positive, negative) = FilterConverter.domains(value, separator: "|")
                    if !positive.isEmpty { rule.ifDomain = positive.map { "*" + $0 } }
                    else if !negative.isEmpty { rule.unlessDomain = negative.map { "*" + $0 } }
                    else { return }
                }
            }
            // WebKit cannot hand the page a silent file in place of an ad: for audio and video, blocking it is the next best.
            if replaced, exception || types != ["media"] { return }
            guard let filter = FilterConverter.urlFilter(pattern) else { return }
            rule.filter = filter
            let hostAnchored = pattern.hasPrefix("||")

            if exception && (document || elemHide || genericHide) {
                guard rule.ifDomain == nil, rule.unlessDomain == nil, let host = FilterConverter.host(pattern) else { return }
                let page = Rule(ifDomain: ["*" + host], action: "ignore-previous-rules")
                if document { pageExceptions.append(page) }
                else if genericHide { genericHideExceptions.append(page) }
                else { elemHideExceptions.append(page) }
                return
            }
            if !negatedTypes.isEmpty && types.isEmpty {
                types = Set(FilterConverter.subresourceTypes + ["popup"]).subtracting(negatedTypes)
                if subdocument == nil { subdocument = true }
            }
            var emitted: [Rule] = []
            if !types.isEmpty || document {
                var main = rule
                main.types = (types.union(document ? ["document"] : [])).sorted()
                emitted.append(main)
            } else if subdocument == nil {
                if !hostAnchored { rule.types = FilterConverter.subresourceTypes }
                emitted.append(rule)
            }
            if subdocument == true && !document {
                var frame = rule
                frame.types = ["document"]
                frame.loadContext = "child-frame"
                emitted.append(frame)
            }
            if exception {
                exceptions += emitted.map { var r = $0; r.action = "ignore-previous-rules"; return r }
            } else if isImportant {
                important += emitted
            } else {
                blocks += emitted
            }
        }

        mutating func chunks() -> [Chunk] {
            for line in networkLines where !badFilters.contains(line) { addNetwork(line) }
            var result: [Chunk] = []
            let tail = dedupe(exceptions + pageExceptions).map(\.encoded)
            let isPageBlock = { (rule: Rule) in rule.types?.contains("document") == true && rule.loadContext == nil }
            let blockLines = dedupe(blocks.filter { !isPageBlock($0) }).map(\.encoded)
            let pageBlockLines = dedupe(blocks.filter(isPageBlock)).map(\.encoded)
            let importantLines = dedupe(important).map(\.encoded)
            // Like Adblock Plus, a rule blocks a whole page only when it says $document: `||t.co^` must not break every X link.
            let sparePages = Rule(types: ["document"], loadContext: "top-frame", action: "ignore-previous-rules").encoded
            let limit = FilterConverter.chunkSize
            var start = 0
            var index = 0
            while start < max(blockLines.count, importantLines.count + pageBlockLines.count > 0 ? 1 : 0) {
                let slice = blockLines[start..<min(start + limit, blockLines.count)]
                let first = start == 0
                let lines = Array(slice) + [sparePages] + (first ? pageBlockLines : []) + tail + (first ? importantLines : [])
                result.append(Chunk(id: "net-\(index)", json: "[" + lines.joined(separator: ",") + "]"))
                start += limit
                index += 1
            }

            var specificLines: [String] = []
            for key in specificOrder {
                guard let entry = specific[key] else { continue }
                for selector in Set(entry.selectors).sorted() where !unhidden.contains(selector) {
                    let blocked = unhiddenOn[selector] ?? []
                    let domains = entry.domains.filter { !blocked.contains($0) }
                    if domains.isEmpty { continue }
                    // Typed "document", WebKit checks the rule once per page instead of once per request.
                    specificLines.append(Rule(types: ["document"], ifDomain: domains.map { "*" + $0 }, action: "css-display-none", selector: selector).encoded)
                }
            }
            let cssTail = dedupe(elemHideExceptions + pageExceptions).map(\.encoded)
            var cssStart = 0
            index = 0
            while cssStart < specificLines.count {
                let slice = specificLines[cssStart..<min(cssStart + limit, specificLines.count)]
                result.append(Chunk(id: "css-\(index)", json: "[" + (Array(slice) + cssTail).joined(separator: ",") + "]"))
                cssStart += limit
                index += 1
            }
            return result
        }

        func cosmetic() -> String {
            var lines = (genericHideExceptions + elemHideExceptions + pageExceptions)
                .compactMap { $0.ifDomain?.first.map { "@" + $0.dropFirst() } }
            lines = Array(Set(lines)).sorted()
            var listed = Set<String>()
            for selector in genericSelectors + negatedGeneric.keys.sorted() where !unhidden.contains(selector) {
                guard listed.insert(selector).inserted else { continue }
                let except = Set(negatedGeneric[selector] ?? []).union(unhiddenOn[selector] ?? []).sorted()
                lines.append(except.isEmpty ? selector : selector + "\t" + except.joined(separator: ","))
            }
            return lines.joined(separator: "\n")
        }

        private func dedupe(_ rules: [Rule]) -> [Rule] {
            var seen: Set<Rule> = []
            return rules.filter { seen.insert($0).inserted }
        }
    }

    static func urlFilter(_ pattern: Substring) -> String? {
        var text = pattern
        guard text.allSatisfy(\.isASCII) else { return nil }
        if text.hasPrefix("/") && text.hasSuffix("/") && text.count > 2 {
            let body = text.dropFirst().dropLast()
            let unsupported = ["|", "{", "}", "(?", "\\d", "\\w", "\\s", "\\b", "\\D", "\\W", "\\S", "\\B"]
            return unsupported.contains(where: body.contains) ? nil : String(body)
        }
        var prefix = ""
        var suffix = ""
        if text.hasPrefix("||") {
            prefix = "^[^:]+://+([^:/]+\\.)?"
            text = text.dropFirst(2)
        } else if text.hasPrefix("|") {
            prefix = "^"
            text = text.dropFirst()
        }
        if text.hasSuffix("|") {
            suffix = "$"
            text = text.dropLast()
        }
        while text.hasPrefix("*") { text = text.dropFirst(); if prefix == "^" { prefix = "" } }
        while text.hasSuffix("*") { text = text.dropLast(); suffix = "" }
        var body = ""
        for character in text {
            switch character {
            case "*": body += ".*"
            case "^": body += "[/:?=&]"
            case ".", "?", "+", "(", ")", "[", "]", "{", "}", "\\", "$", "|": body += "\\" + String(character)
            default: body.append(character)
            }
        }
        if body.isEmpty && prefix.isEmpty { return ".*" }
        if body.isEmpty { return nil }
        return prefix + body + suffix
    }

    static func host(_ pattern: Substring) -> String? {
        guard pattern.hasPrefix("||") else { return nil }
        var host = pattern.dropFirst(2)
        while let last = host.last, "^|/".contains(last) { host = host.dropLast() }
        let (positive, _) = domains(String(host), separator: ",")
        return positive.count == 1 && positive[0] == host.lowercased() ? positive[0] : nil
    }

    static func selector(_ text: String) -> String? {
        let selector = text.trimmingCharacters(in: .whitespaces)
        guard !selector.isEmpty, !selector.hasPrefix("+js"), !selector.hasPrefix("^"),
              !proceduralMarkers.contains(where: selector.contains) else { return nil }
        return selector
    }

    static func domains(_ text: String, separator: Character) -> (positive: [String], negative: [String]) {
        var positive: [String] = []
        var negative: [String] = []
        for part in text.split(separator: separator) {
            let negated = part.hasPrefix("~")
            let domain = (negated ? part.dropFirst() : part).lowercased()
            guard !domain.isEmpty, domain.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") }),
                  !domain.hasSuffix(".") else { continue }
            if negated { negative.append(domain) } else { positive.append(domain) }
        }
        return (positive, negative)
    }
}

private func quote(_ text: String) -> String {
    var out = "\""
    for scalar in text.unicodeScalars {
        switch scalar {
        case "\"": out += "\\\""
        case "\\": out += "\\\\"
        case "\n": out += "\\n"
        case "\t": out += "\\t"
        default:
            if scalar.value < 0x20 { out += String(format: "\\u%04x", scalar.value) } else { out.unicodeScalars.append(scalar) }
        }
    }
    return out + "\""
}

private func array(_ values: [String]) -> String {
    "[" + values.map(quote).joined(separator: ",") + "]"
}
