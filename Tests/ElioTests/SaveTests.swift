import Foundation
import Testing
@testable import Elio

@MainActor
struct SaveTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "ElioTests-save-\(UUID().uuidString)", directoryHint: .isDirectory)
    private var file: URL { folder.appending(path: "fils.json") }

    private func titles() -> [String] {
        struct Saved: Decodable { let fils: [Fil] }
        return ((try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) })?.fils.map(\.title) ?? []
    }

    @Test func burstsOfSavesWriteOnceTheySettle() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = Store(folder: folder, live: false)
        for n in 1...5 {
            store.fils = [Fil(title: "Fil \(n)", currentURL: nil)]
            store.save()
        }
        #expect(titles().isEmpty)
        try await Task.sleep(for: .milliseconds(900))
        #expect(titles() == ["Fil 5"])
    }

    @Test func quitWritesThePendingSave() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = Store(folder: folder, live: false)
        store.fils = [Fil(title: "Avant", currentURL: nil)]
        store.save()
        store.fils = [Fil(title: "Dernier", currentURL: nil)]
        store.save()
        store.saveNow()
        #expect(titles() == ["Dernier"])
    }
}
