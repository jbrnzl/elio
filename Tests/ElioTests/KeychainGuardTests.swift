import Testing
@testable import Elio

struct KeychainGuardTests {
    // Any keychain call from a test would stop the run instead of asking the user for access.
    @Test func testsAreRecognized() {
        #expect(Keychain.isTesting)
    }

    @Test func onlyElioOwnsKeychainItems() {
        #expect(Keychain.owners == ["fr.johann.elio", "fr.johann.elio.beta"])
    }
}
