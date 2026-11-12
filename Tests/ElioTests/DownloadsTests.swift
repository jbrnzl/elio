import Foundation
import Testing
@testable import Elio

@MainActor
struct DownloadsTests {
    let folder = FileManager.default.temporaryDirectory.appending(path: "ElioTests-downloads-\(UUID().uuidString)")
    let manager = DownloadManager()

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        manager.folder = folder
    }

    private func key() -> ObjectIdentifier { ObjectIdentifier(NSObject()) }

    private func waitForWrites() { DownloadManager.writes.sync {} }

    @Test func aDownloadGoesFromRunningToDone() {
        var events: [String] = []
        manager.onEvent = { text, _ in events.append(text) }
        let k = key()
        manager.begin(k, download: nil, file: folder.appending(path: "a.pdf"), source: URL(string: "https://example.com/a.pdf"))
        #expect(manager.items.first?.state == .running)
        #expect(manager.isRunning)
        #expect(events.isEmpty)
        manager.finish(k)
        #expect(manager.items.first?.state == .done)
        #expect(!manager.isRunning)
        #expect(events == ["Téléchargé : a.pdf"])
    }

    @Test func aFailureIsKeptAndToldOnce() {
        var events: [String] = []
        manager.onEvent = { text, _ in events.append(text) }
        let k = key()
        manager.begin(k, download: nil, file: folder.appending(path: "b.zip"), source: nil)
        manager.fail(k)
        #expect(manager.items.first?.state == .failed)
        #expect(events == ["Échec du téléchargement de b.zip"])
    }

    @Test func theListKeepsTheThirtyMostRecent() {
        for i in 0..<35 {
            let k = key()
            manager.begin(k, download: nil, file: folder.appending(path: "\(i).txt"), source: nil)
            manager.finish(k)
        }
        #expect(manager.items.count == DownloadManager.kept)
        #expect(manager.items.first?.name == "34.txt")
        #expect(manager.items.last?.name == "5.txt")
    }

    @Test func aRunningDownloadIsNeverDroppedToMakeRoom() {
        let first = key()
        manager.begin(first, download: nil, file: folder.appending(path: "big.iso"), source: nil)
        for i in 0..<35 {
            let k = key()
            manager.begin(k, download: nil, file: folder.appending(path: "\(i).txt"), source: nil)
            manager.finish(k)
        }
        #expect(manager.items.contains { $0.name == "big.iso" && $0.state == .running })
    }

    @Test func theListComesBackAfterARelaunch() {
        let list = folder.appending(path: "downloads.json")
        manager.restore(from: list)
        let done = key(), cut = key()
        manager.begin(done, download: nil, file: folder.appending(path: "a.pdf"), source: nil)
        manager.finish(done)
        manager.begin(cut, download: nil, file: folder.appending(path: "b.pdf"), source: nil)
        waitForWrites()
        let next = DownloadManager()
        next.restore(from: list)
        #expect(next.items.map(\.name) == ["b.pdf", "a.pdf"])
        #expect(next.items.map(\.state) == [.failed, .done])
    }

    @Test func aPrivateListIsNeverWritten() {
        let k = key()
        manager.begin(k, download: nil, file: folder.appending(path: "a.pdf"), source: nil)
        manager.finish(k)
        waitForWrites()
        #expect(!FileManager.default.fileExists(atPath: folder.appending(path: "downloads.json").path))
    }

    @Test func clearingKeepsRunningDownloadsAndFiles() throws {
        let file = folder.appending(path: "a.pdf")
        try Data("x".utf8).write(to: file)
        let done = key(), going = key()
        manager.begin(done, download: nil, file: file, source: nil)
        manager.finish(done)
        manager.begin(going, download: nil, file: folder.appending(path: "b.pdf"), source: nil)
        manager.clear()
        #expect(manager.items.map(\.name) == ["b.pdf"])
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    @Test func twoDownloadsOfTheSameNameGetTwoFiles() {
        let first = manager.destination(for: "a.pdf")
        manager.begin(key(), download: nil, file: first, source: nil)
        #expect(manager.destination(for: "a.pdf").lastPathComponent == "a 2.pdf")
    }
}
