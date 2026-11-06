import Foundation
import Testing
@testable import Elio

struct FilTitleTests {
    private func decoded(_ title: String) throws -> Fil {
        let json = #"{"id":"\#(UUID().uuidString)","title":"\#(title)"}"#
        return try JSONDecoder().decode(Fil.self, from: Data(json.utf8))
    }

    @Test func threadNamedAfterItsAddressFollowsThePage() {
        var fil = Fil(title: "github.com", currentURL: URL(string: "https://github.com"))
        fil.follow(pageTitle: "Me at the zoo - YouTube")
        #expect(fil.title == "Me at the zoo - YouTube")
    }

    @Test func namedThreadsAndPinsKeepTheirTitle() {
        var named = Fil(title: "Vacances", currentURL: nil)
        named.customTitle = true
        named.follow(pageTitle: "Booking.com")
        #expect(named.title == "Vacances")
        var pin = Fil(title: "Mail", currentURL: nil, kind: .pin)
        pin.follow(pageTitle: "Inbox (3)")
        #expect(pin.title == "Mail")
    }

    @Test func savedFilsGuessWhetherTheUserNamedThem() throws {
        #expect(try decoded("github.com").customTitle == false)
        #expect(try decoded("www.lemonde.fr").customTitle == false)
        #expect(try decoded("Recette tarte").customTitle == true)
        #expect(try decoded("Swift").customTitle == true)
    }
}
