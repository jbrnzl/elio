import Foundation
import Testing
@testable import Elio

@MainActor
struct CoucheParityTests {
    private let store: Store
    private let docs: Fil
    private let other: Fil

    init() {
        // A folder that does not exist: the store reads nothing and its saves fail quietly.
        let folder = FileManager.default.temporaryDirectory.appending(path: "ElioTests-missing-\(UUID().uuidString)")
        store = Store(folder: folder, live: false)
        let space = Space(name: "Perso")
        var docs = Fil(title: "Swift", currentURL: URL(string: "https://swift.org/documentation"), spaceID: space.id)
        docs.visits = [Visit(url: URL(string: "https://swift.org/blog")!, title: "Swift blog", date: .now),
                       Visit(url: URL(string: "https://swift.org/documentation")!, title: "Swift docs", date: .now)]
        let other = Fil(title: "Recettes swift", currentURL: URL(string: "https://cuisine.example.com"), spaceID: space.id)
        store.spaces = [space]
        store.activeSpaceID = space.id
        store.fils = [docs, other]
        store.activeID = docs.id
        self.docs = docs
        self.other = other
    }

    private func rows(_ query: String, _ mode: CoucheMode, bang: Bang? = nil) -> [CoucheRow] {
        store.coucheMode = mode
        store.coucheQuery = query
        store.coucheBang = bang
        return store.coucheRows
    }

    @Test(arguments: ["", "swift", "bug", "idée", "moteur", "arc", "navigateur", "aide", "lecture", "diviser", "yt", "swift.org", "pourquoi swift ?"])
    func sameRowsInBothModes(query: String) {
        let normal = rows(query, .normal).map(\.id)
        #expect(!normal.isEmpty)
        #expect(rows(query, .newFil).map(\.id) == normal.filter { $0 != "new" })
    }

    @Test func sameBangRow() {
        let bang = Bang.matching("yt")!
        #expect(rows("chat", .newFil, bang: bang).map(\.id) == rows("chat", .normal, bang: bang).map(\.id))
    }

    @Test func feedbackOfferedInNewFil() {
        #expect(rows("bug", .newFil).contains { $0.id == "feedback-bug" })
    }

    @Test func navigationOpensANewFilOnlyInNewFilMode() {
        let normal = rows("swift", .normal)
        let newFil = rows("swift", .newFil)
        #expect(normal.contains { $0.id == "new" })
        for (a, b) in zip(normal.filter { $0.id != "new" }, newFil) {
            switch (a.action, b.action) {
            case (.open(let x), .newFil(let y)): #expect(x == y)
            case (.visit(let x, let id), .visitInNewFil(let y)):
                #expect(id == docs.id || id == other.id)
                #expect(x == y)
            case (.fil(let x), .fil(let y)): #expect(x == y)
            case (.bang(let x), .bang(let y)): #expect(x == y)
            case (.feedback(let x), .feedback(let y)): #expect(x == y)
            case (.split, .split), (.ask, .ask), (.reader, .reader), (.fils, .fils), (.frise, .frise): break
            default: Issue.record("\(a.id): \(a.action) became \(b.action)")
            }
        }
        #expect(normal.contains { if case .open = $0.action { true } else { false } })
        #expect(normal.contains { if case .visit = $0.action { true } else { false } })
    }

    @Test func bangSearchOpensANewFil() {
        let bang = Bang.matching("yt")!
        guard case .open(let target) = rows("chat", .normal, bang: bang).first?.action else { Issue.record("not .open"); return }
        guard case .newFil(let other) = rows("chat", .newFil, bang: bang).first?.action else { Issue.record("not .newFil"); return }
        #expect(target == other)
        #expect(target.contains("youtube.com"))
    }

    @Test func commandsActTheSame() {
        for query in ["bug", "moteur", "arc", "aide", "navigateur"] {
            for (a, b) in zip(rows(query, .normal).filter { $0.id != "new" }, rows(query, .newFil)) where a.id.hasPrefix("feedback") || a.id.hasPrefix("engine")
                || ["import-arc", "tour", "default-browser"].contains(a.id) {
                #expect(String(describing: a.action) == String(describing: b.action))
            }
        }
    }
}
