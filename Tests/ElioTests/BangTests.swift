import Foundation
import Testing
@testable import Elio

@MainActor
struct BangTests {
    @Test(arguments: [
        ("yt", "youtube"), ("you", "youtube"), ("YouTu", "youtube"), ("wik", "wikipedia"), ("wikipé", "wikipedia"),
        ("trad", "translate"), ("tra", "translate"), ("TRANSL", "translate"), ("am", "amazon"), ("gi", "github"),
        ("re", "reddit"), ("ma", "maps"), ("im", "images"), ("google", "maps"), ("  you  ", "youtube"),
    ])
    func prefixFindsTheBang(typed: String, id: String) {
        #expect(Bang.matching(typed)?.id == id)
    }

    @Test(arguments: ["w", "r"])
    func singleLetterOnlyWhenExactAlias(typed: String) {
        #expect(Bang.matching(typed) != nil)
    }

    @Test(arguments: ["", " ", "y", "g", "zz", "youtubes", "you lofi", "swift"])
    func noBang(typed: String) {
        #expect(Bang.matching(typed) == nil)
    }

    @Test func exactAliasBeatsALongerPrefix() {
        #expect(Bang.matching("tr")?.id == "translate")
        #expect(Bang.matching("map")?.id == "maps")
    }

    @Test func prefixShowsTheTabRow() {
        let store = Store(folder: FileManager.default.temporaryDirectory.appending(path: "elio-bang-\(UUID().uuidString)"), live: false)
        store.coucheQuery = "you"
        #expect(store.coucheRows.contains { $0.id == "bang-youtube" })
        #expect(store.coucheRows.first?.id == "direct")
    }
}
