import Foundation
import WebKit

// Usage: convert-filters <output folder> [--all] [--require]
// Downloads the bundled filter lists (all of them with --all), converts them and checks that WebKit compiles every chunk.
// --require fails when a list has neither a fresh download nor a cached copy.
@main
struct ConvertFilters {
    static func main() async throws {
        let arguments = CommandLine.arguments.dropFirst()
        guard let output = arguments.first.map({ URL(fileURLWithPath: $0, isDirectory: true) }) else {
            FileHandle.standardError.write(Data("Usage: convert-filters <output folder> [--all]\n".utf8))
            exit(2)
        }
        let cache = URL(fileURLWithPath: ".build/filters", isDirectory: true)
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        var texts: [String] = []
        for list in FilterList.all where list.bundled || arguments.contains("--all") {
            let file = cache.appending(path: list.id + ".txt")
            do {
                let (data, response) = try await URLSession.shared.data(from: list.url)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                try data.write(to: file)
            } catch {
                print("\(list.id): download failed (\(error.localizedDescription)), using the cached copy")
            }
            guard let text = try? String(contentsOf: file, encoding: .utf8) else {
                print("\(list.id): no copy, skipped")
                if arguments.contains("--require") { exit(1) }
                continue
            }
            texts.append(text)
        }
        let start = Date()
        let (chunks, cosmetic) = FilterConverter.convert(texts)
        print(String(format: "converted in %.1f s", Date().timeIntervalSince(start)))
        let store = WKContentRuleListStore(url: cache.appending(path: "store"))!
        try? FileManager.default.removeItem(at: output)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        try cosmetic.write(to: output.appending(path: FilterConverter.cosmeticFile), atomically: true, encoding: .utf8)
        print("\(FilterConverter.cosmeticFile): \(cosmetic.split(separator: "\n").count) generic selectors and exceptions")
        var failed = false
        for chunk in chunks {
            let count = chunk.json.components(separatedBy: "{\"trigger\"").count - 1
            let compileStart = Date()
            do {
                _ = try await store.compileContentRuleList(forIdentifier: chunk.id, encodedContentRuleList: chunk.json)
                print(String(format: "%@: %d rules, %.1f MB, compiled in %.1f s", chunk.id, count, Double(chunk.json.utf8.count) / 1e6, Date().timeIntervalSince(compileStart)))
                try chunk.json.write(to: output.appending(path: chunk.id + ".json"), atomically: true, encoding: .utf8)
            } catch {
                failed = true
                print("\(chunk.id): \(count) rules, WebKit refused it: \(error)")
                await findBadRule(in: chunk.json, store: store)
            }
            try? await store.removeContentRuleList(forIdentifier: chunk.id)
        }
        if failed { exit(1) }
    }

    static func findBadRule(in json: String, store: WKContentRuleListStore) async {
        guard let data = json.data(using: .utf8), var rules = try? JSONSerialization.jsonObject(with: data) as? [Any] else { return }
        while rules.count > 1 {
            let half = Array(rules[..<(rules.count / 2)])
            let text = String(data: try! JSONSerialization.data(withJSONObject: half), encoding: .utf8)!
            let ok = (try? await store.compileContentRuleList(forIdentifier: "probe", encodedContentRuleList: text)) != nil
            rules = ok ? Array(rules[(rules.count / 2)...]) : half
        }
        if let rule = rules.first, let data = try? JSONSerialization.data(withJSONObject: rule) {
            print("  first bad rule: \(String(decoding: data, as: UTF8.self))")
        }
    }
}
