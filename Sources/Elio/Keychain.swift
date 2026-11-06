import Foundation

// Every keychain call goes through here: tests stop dead, and only the real Elio and Elio Bêta reach the login keychain.
enum Keychain {
    static let owners: Set<String> = ["fr.johann.elio", "fr.johann.elio.beta"]

    static var isTesting: Bool {
        let info = ProcessInfo.processInfo
        return NSClassFromString("XCTestCase") != nil || info.environment["XCTestConfigurationFilePath"] != nil
            || info.environment["XCTestBundlePath"] != nil || info.processName.contains("xctest")
            || info.processName == "swiftpm-testing-helper"
    }

    static func allowed() -> Bool {
        if isTesting { fatalError("A test reached the keychain. Inject a key or a vault instead: tests never touch SecItem.") }
        return Bundle.main.bundleIdentifier.map(owners.contains) ?? false
    }
}
