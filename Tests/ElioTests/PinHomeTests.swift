import Foundation
import Testing
@testable import Elio

@MainActor
struct PinHomeTests {
    private func pin(home: String, at current: String?) -> Fil {
        var fil = Fil(title: "Mail", currentURL: current.flatMap(URL.init(string:)), homeURL: URL(string: home))
        fil.kind = .pin
        return fil
    }

    @Test func atHomeShowsNothing() {
        #expect(!isAwayFromHome(pin(home: "https://mail.example.com/inbox", at: "https://mail.example.com/inbox")))
        #expect(!isAwayFromHome(pin(home: "https://mail.example.com/inbox", at: nil)))
    }

    @Test func cosmeticDifferencesStayHome() {
        #expect(!isAwayFromHome(pin(home: "https://www.example.com/", at: "http://example.com")))
        #expect(!isAwayFromHome(pin(home: "https://example.com/app", at: "https://Example.com/app/#top")))
    }

    @Test func anotherPageIsAway() {
        #expect(isAwayFromHome(pin(home: "https://github.com", at: "https://github.com/jbrnzl/elio")))
        #expect(isAwayFromHome(pin(home: "https://example.com/search", at: "https://example.com/search?q=elio")))
        #expect(isAwayFromHome(pin(home: "https://example.com", at: "https://other.example.org")))
    }

    @Test func threadsAreNeverAway() {
        var thread = pin(home: "https://github.com", at: "https://github.com/jbrnzl")
        thread.kind = .thread
        #expect(!isAwayFromHome(thread))
    }
}
