import Foundation
import Testing
@testable import Elio

struct WhatsNewTests {
    @Test func releasesComeNewestFirstAndSaySomething() {
        let versions = WhatsNew.releases.map(\.version)
        #expect(versions == versions.sorted { $0.compare($1, options: .numeric) == .orderedDescending })
        #expect(Set(versions).count == versions.count)
        #expect(WhatsNew.releases.allSatisfy { !$0.items.isEmpty })
    }

    @Test func onlyVersionsAheadOfThisCopyAreUpcoming() {
        #expect(WhatsNew.isUpcoming("0.26", current: "0.25"))
        #expect(WhatsNew.isUpcoming("0.100", current: "0.25"))
        #expect(!WhatsNew.isUpcoming("0.25", current: "0.25"))
        #expect(!WhatsNew.isUpcoming("0.24", current: "0.25"))
        #expect(!WhatsNew.isUpcoming("0.26", current: ""))
    }
}
