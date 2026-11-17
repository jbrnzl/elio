import Foundation
import Testing
@testable import Elio

@MainActor
@Suite(.serialized)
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
        var seen: [[String]] = []
        // No deadline: tests running alongside can hold the main actor for seconds.
        var settled = false
        Task {
            await store.library.pendingSave?.value
            Store.saveQueue.sync {}
            settled = true
        }
        while titles() != ["Fil 5"], !settled {
            if !titles().isEmpty { seen.append(titles()) }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(titles() == ["Fil 5"])
        #expect(seen.isEmpty, "intermediate saves: \(seen)")
    }

    @Test func largeHistorySavesOffTheMainThread() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = Store(folder: folder, live: false)
        store.fils = (0..<40).map { n in
            var fil = Fil(title: "Fil \(n)", currentURL: URL(string: "https://example.com/\(n)"))
            fil.visits = (0..<2000).map { Visit(url: URL(string: "https://example.com/\(n)/page/\($0)?q=some+query")!, title: "A page title \($0)", date: .now) }
            return fil
        }
        // The gap is only printed: tests running alongside share the main actor. Run alone, it stays near the 5 ms tick.
        let start = ContinuousClock.now
        store.save()
        let call = ContinuousClock.now - start
        var last = ContinuousClock.now
        var longest = Duration.zero
        while !FileManager.default.fileExists(atPath: file.path), ContinuousClock.now - start < .seconds(5) {
            try await Task.sleep(for: .milliseconds(5))
            longest = max(longest, ContinuousClock.now - last)
            last = ContinuousClock.now
        }
        let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0
        let quitStart = ContinuousClock.now
        store.saveNow()
        print("[save] 80000 visits, \(size / 1024) KB: save() \(call), longest main-thread gap \(longest), saveNow \(ContinuousClock.now - quitStart)")
        #expect(size > 1_000_000)
        #expect(call < .milliseconds(20))
        #expect(titles().count == 40)
        #expect(store.fils.allSatisfy { $0.visits.count == 2000 })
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
