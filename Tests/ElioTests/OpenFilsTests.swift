import Foundation
import Testing
@testable import Elio

@MainActor
struct OpenFilsTests {
    private let docs = Fil(title: "Swift Documentation", currentURL: URL(string: "https://developer.apple.com/documentation/swiftui"))
    private let video = Fil(title: "Afro house", currentURL: URL(string: "https://www.youtube.com/results?search_query=afro+house"))
    private let mail = Fil(title: "Boîte de réception", currentURL: URL(string: "https://mail.proton.me/inbox"))

    private func titles(_ query: String, active: UUID? = nil, awake: Set<UUID> = [], fils: [Fil]? = nil) -> [String] {
        let words = Store.fold(query).split(separator: " ").map(String.init)
        return Store.openFils(matching: words, in: fils ?? [docs, video, mail], except: active, awake: awake).map(\.title)
    }

    @Test func matchesTitleIgnoringCaseAndAccents() {
        #expect(titles("boite") == ["Boîte de réception"])
        #expect(titles("AFRO") == ["Afro house"])
    }

    @Test func matchesHostAndPath() {
        #expect(titles("youtube") == ["Afro house"])
        #expect(titles("proton inbox") == ["Boîte de réception"])
        #expect(titles("swiftui") == ["Swift Documentation"])
    }

    @Test func ignoresQueryString() {
        #expect(titles("search_query").isEmpty)
    }

    @Test func awakeFirst() {
        let a = Fil(title: "Notes A", currentURL: URL(string: "https://a.example.com"))
        let b = Fil(title: "Notes B", currentURL: URL(string: "https://b.example.com"))
        #expect(titles("notes", awake: [b.id], fils: [a, b]) == ["Notes B", "Notes A"])
    }

    @Test func skipsActiveAndArchived() {
        var archived = mail
        archived.archived = true
        #expect(titles("afro", active: video.id).isEmpty)
        #expect(titles("boite", fils: [archived]).isEmpty)
    }

    @Test func keepsPinsAndCapsAtFour() {
        var pin = Fil(title: "Apple", homeURL: URL(string: "https://www.apple.com"))
        pin.kind = .pin
        #expect(titles("apple", fils: [pin]) == ["Apple"])
        let many = (1...6).map { Fil(title: "Page \($0)") }
        #expect(titles("page", fils: many).count == 4)
    }
}
