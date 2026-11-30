import Foundation

struct HistoryDay: Identifiable, Equatable {
    let start: Date
    let label: String
    let entries: [HistoryEntry]

    var id: Date { start }
}

enum HistorySearch {
    // Every word must appear in the title, the address or the page's saved text; texts are already folded.
    static func filter(_ entries: [HistoryEntry], query: String, texts: [URL: String] = [:]) -> [HistoryEntry] {
        let words = Retrieval.fold(query).split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return entries }
        return entries.filter { entry in
            let head = Retrieval.fold(entry.title + " " + entry.url.absoluteString)
            return words.allSatisfy { head.contains($0) || texts[entry.url]?.contains($0) == true }
        }
    }

    static func dayLabel(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "Aujourd’hui" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) { return "Hier" }
        let format = DateFormatter()
        format.locale = Locale(identifier: "fr_FR")
        format.calendar = calendar
        format.timeZone = calendar.timeZone
        format.dateFormat = calendar.isDate(date, equalTo: now, toGranularity: .year) ? "EEEE d MMMM" : "EEEE d MMMM y"
        let label = format.string(from: date)
        return label.prefix(1).uppercased() + label.dropFirst()
    }

    // Newest day first, newest page first within a day.
    static func days(_ entries: [HistoryEntry], now: Date = .now, calendar: Calendar = .current) -> [HistoryDay] {
        var days: [HistoryDay] = []
        var current: [HistoryEntry] = []
        var start: Date?
        for entry in entries.sorted(by: { $0.date > $1.date }) {
            let day = calendar.startOfDay(for: entry.date)
            if day != start, let start {
                days.append(HistoryDay(start: start, label: dayLabel(start, now: now, calendar: calendar), entries: current))
                current = []
            }
            start = day
            current.append(entry)
        }
        if let start { days.append(HistoryDay(start: start, label: dayLabel(start, now: now, calendar: calendar), entries: current)) }
        return days
    }
}
