import Foundation
import Testing
@testable import Elio

@MainActor
struct SiteRankingOrderTests {
    // Two Date.now calls in a row can return the same instant, so ties happen in real use too.
    private let date = Date.now
    private var fils: [Fil] {
        var fil = Fil(title: "Swift", currentURL: URL(string: "https://swift.org"))
        fil.visits = ["https://swift.org/blog", "https://swift.org/documentation", "https://swift.org/packages",
                      "https://swiftpackageindex.com", "https://swiftui.example", "https://swiftlang.example"]
            .map { Visit(url: URL(string: $0)!, title: $0, date: date) }
        return [fil]
    }

    @Test func tiesAlwaysRankTheSameWay() {
        let first = SiteRanking(history: [], fils: fils, now: date)
        for _ in 0..<200 {
            let again = SiteRanking(history: [], fils: fils, now: date)
            #expect(again.sites == first.sites)
            #expect(again.matching("swift") == first.matching("swift"))
            #expect(again.completion(for: "swift.org/") == first.completion(for: "swift.org/"))
        }
    }
}
