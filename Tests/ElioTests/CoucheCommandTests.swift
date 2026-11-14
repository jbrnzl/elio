import Foundation
import Testing
@testable import Elio

@MainActor
struct CoucheCommandTests {
    private func first(_ query: String) -> String? {
        let store = Store(folder: FileManager.default.temporaryDirectory.appending(path: "ElioTests-missing-\(UUID().uuidString)"), live: false)
        store.coucheQuery = query
        return store.coucheRows.first?.id
    }

    private func words(_ query: String) -> [String] {
        Store.fold(query).split(separator: " ").map(String.init)
    }

    @Test(arguments: ["lubrification des vis trapézoidales", "idée cadeau noël", "fenêtre de toit velux", "lire un fichier csv python",
                      "aide juridictionnelle", "bug bounty programme", "arc de triomphe", "retour vers le futur", "mode privé chrome extension", "vis"])
    func longQueriesSearchFirst(query: String) {
        #expect(first(query) == "direct")
    }

    @Test(arguments: [("aide", "tour"), ("visite", "tour"), ("visi", "tour"), ("visite guidée", "tour"), ("raccourcis clavier", "tour"),
                      ("bug", "feedback-bug"), ("signaler un bug", "feedback-bug"), ("idée", "feedback-bug"),
                      ("mode privé", "private-window"), ("fenêtre privée", "private-window"), ("nouvelle fenêtre privée", "private-window"),
                      ("arc", "import-arc"), ("importer depuis arc", "import-arc"), ("impor", "import-arc")])
    func commandsLead(query: String, id: String) {
        #expect(first(query)?.hasPrefix(id.hasPrefix("feedback") ? "feedback" : id) == true, "\(query)")
    }

    @Test func readerWordsMatchWholeQueriesOnly() {
        let reader = ["lecture", "lire", "lecteur", "reader", "view"]
        #expect(Store.isCommand(words("lecture"), reader))
        #expect(Store.isCommand(words("mode lecture"), reader))
        #expect(Store.isCommand(words("lect"), reader))
        #expect(!Store.isCommand(words("lire un fichier csv python"), reader))
        #expect(!Store.isCommand(words("lecture rapide"), reader))
    }

    @Test func aTypedFillerKeepsTheCommand() {
        #expect(Store.isCommand(words("signaler u"), ["bug", "signaler"]))
        #expect(!Store.isCommand(words("u"), ["bug", "signaler"]))
        #expect(!Store.isCommand(words("le"), ["bug"]))
    }

    @Test func aShortPrefixIsNotACommand() {
        #expect(!Store.isCommand(words("vis"), ["visite"]))
        #expect(!Store.isCommand(words("pri"), ["prive"]))
        #expect(Store.isCommand(words("visi"), ["visite"]))
        #expect(Store.isCommand(words("pub"), ["pub", "publicite"]))
    }
}
