import Foundation

enum AppFolder {
    static let release = folder("Elio")

    // The beta keeps its own data so it never writes over the installed release; it starts from a copy of it.
    // Both start from the data of Trame, the app's former name, when it is there.
    static let url: URL = {
        guard let name = Bundle.main.object(forInfoDictionaryKey: "ElioDataFolder") as? String else {
            adopt(release, from: [folder("Trame")])
            return release
        }
        let url = folder(name)
        adopt(url, from: [folder("Trame Bêta"), release, folder("Trame")])
        return url
    }()

    static var updatesEnabled: Bool { Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil }

    private static func folder(_ name: String) -> URL {
        URL.applicationSupportDirectory.appending(path: name, directoryHint: .isDirectory)
    }

    private static func adopt(_ url: URL, from sources: [URL]) {
        let files = FileManager.default
        guard !files.fileExists(atPath: url.path),
              let source = sources.first(where: { files.fileExists(atPath: $0.path) }) else { return }
        try? files.copyItem(at: source, to: url)
    }
}
