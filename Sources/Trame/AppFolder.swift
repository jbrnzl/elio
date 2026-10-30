import Foundation

enum AppFolder {
    static let release = URL.applicationSupportDirectory.appending(path: "Trame", directoryHint: .isDirectory)

    // The beta keeps its own data so it never writes over the installed release; it starts from a copy of it.
    static let url: URL = {
        guard let name = Bundle.main.object(forInfoDictionaryKey: "TrameDataFolder") as? String else { return release }
        let url = URL.applicationSupportDirectory.appending(path: name, directoryHint: .isDirectory)
        let files = FileManager.default
        if !files.fileExists(atPath: url.path), files.fileExists(atPath: release.path) {
            try? files.copyItem(at: release, to: url)
        }
        return url
    }()

    static var updatesEnabled: Bool { Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil }
}
