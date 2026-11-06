import Foundation
import Testing
@testable import Elio

@MainActor
struct LibraryTests {
    private func library() -> Library {
        Library(folder: FileManager.default.temporaryDirectory.appending(path: "ElioTests-missing-\(UUID().uuidString)"))
    }

    @Test func windowsShareFilsButNotTheActiveOne() {
        let library = library()
        let a = Store(library: library, live: false)
        let b = Store(library: library, live: false)
        let first = Fil(title: "Un", currentURL: URL(string: "https://example.com/1"))
        let second = Fil(title: "Deux", currentURL: URL(string: "https://example.com/2"))
        a.fils = [first, second]
        a.activeID = first.id
        b.activeID = second.id
        #expect(b.fils.map(\.id) == [first.id, second.id])
        #expect(a.activeID == first.id)
        #expect(b.activeID == second.id)
    }
}
