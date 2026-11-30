import Foundation
import Testing
@testable import Elio

@MainActor
struct HistoryViewTests {
    private func store() -> Store {
        Store(folder: FileManager.default.temporaryDirectory.appending(path: "ElioTests-missing-\(UUID().uuidString)"), live: false)
    }

    private func entry(_ title: String, _ url: String, _ date: Date = .now) -> HistoryEntry {
        HistoryEntry(filID: UUID(), url: URL(string: url)!, title: title, date: date)
    }

    @Test(arguments: ["historique", "histo", "history", "frise", "ouvrir l’historique", "Historique"])
    func intentLayerOffersTheHistory(query: String) {
        let store = store()
        store.coucheQuery = query
        let first = store.coucheRows.first
        #expect(first?.id == "frise", "\(query)")
        #expect(first?.title == "Ouvrir l’historique")
        guard case .frise = first?.action else { Issue.record("\(query) does not open the history"); return }
    }

    @Test func noFriseLeftInUserVisibleStrings() throws {
        let sources = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Sources/Elio").standardized
        let files = try FileManager.default.contentsOfDirectory(at: sources, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" && $0.lastPathComponent != "WhatsNew.swift" }
        #expect(files.count > 20)
        let literal = try Regex(#""(?:[^"\\\n]|\\.)*""#)
        var found: [String] = []
        for file in files {
            for (n, line) in try String(contentsOf: file, encoding: .utf8).split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                for match in line.matches(of: literal) where match.output[0].substring?.lowercased().contains("frise") == true {
                    let text = String(match.output[0].substring ?? "")
                    if text != "\"frise\"" { found.append("\(file.lastPathComponent):\(n + 1) \(text)") }
                }
            }
        }
        #expect(found.isEmpty, "\(found)")
        let readme = try String(contentsOf: sources.appending(path: "../../README.md").standardized, encoding: .utf8)
        #expect(!readme.lowercased().contains("frise"))
        #expect(!readme.contains("Timeline"))
    }

    @Test func searchMatchesTitleAddressAndTextIgnoringAccentsAndCase() {
        let crepes = entry("Recette des crêpes", "https://cuisine.example/crepes")
        let velo = entry("Réparer un vélo", "https://atelier.example/reparation")
        let notes = entry("Notes de réunion", "https://docs.example/n/42")
        let all = [crepes, velo, notes]
        #expect(HistorySearch.filter(all, query: "") == all)
        #expect(HistorySearch.filter(all, query: "CREPE") == [crepes])
        #expect(HistorySearch.filter(all, query: "velo") == [velo])
        #expect(HistorySearch.filter(all, query: "atelier.example") == [velo])
        #expect(HistorySearch.filter(all, query: "réunion docs") == [notes])
        #expect(HistorySearch.filter(all, query: "budget").isEmpty)
        let texts = [notes.url: Retrieval.fold("Ordre du jour : le Budget de l’année prochaine")]
        #expect(HistorySearch.filter(all, query: "budget annee", texts: texts) == [notes])
    }

    @Test func storeFiltersAndKeysFollowTheMatches() {
        let store = store()
        let old = entry("Ancienne page", "https://a.example", .now.addingTimeInterval(-60))
        let new = entry("Nouvelle page", "https://b.example")
        store.history = [old, new]
        store.openFrise()
        #expect(store.historyShown == [old, new])
        #expect(store.friseIndex == 1)
        store.historyQuery = "ancienne"
        #expect(store.historyShown == [old])
        #expect(store.friseIndex == 0)
        store.escapeHistory()
        #expect(store.historyQuery.isEmpty && store.showFrise)
        #expect(store.historyShown == [old, new])
        store.escapeHistory()
        #expect(!store.showFrise)
    }

    @Test func daysGroupNewestFirstWithFrenchLabels() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Europe/Paris"))
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 15)))
        let at = { (day: Int, hour: Int) in calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour))! }
        let morning = entry("Matin", "https://a.example", at(30, 9))
        let noon = entry("Midi", "https://b.example", at(30, 12))
        let yesterday = entry("Hier soir", "https://c.example", at(29, 22))
        let older = entry("Jeudi", "https://d.example", at(26, 10))
        let lastYear = HistoryEntry(filID: UUID(), url: URL(string: "https://e.example")!, title: "Vieux",
                                    date: calendar.date(from: DateComponents(year: 2025, month: 3, day: 4, hour: 10))!)
        let days = HistorySearch.days([older, morning, lastYear, yesterday, noon], now: now, calendar: calendar)
        #expect(days.map(\.label) == ["Aujourd’hui", "Hier", "Jeudi 26 novembre", "Mardi 4 mars 2025"])
        #expect(days[0].entries == [noon, morning])
        #expect(days[1].entries == [yesterday])
        #expect(HistorySearch.days([], now: now, calendar: calendar).isEmpty)
    }
}
