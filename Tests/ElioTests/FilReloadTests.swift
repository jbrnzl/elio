import Foundation
import Testing
import WebKit
@testable import Elio

// The paths that drop a live page the user never closed.
@MainActor
@Suite(.serialized)
struct FilReloadTests {
    private func store(fils count: Int) -> Store {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ElioTests-reload-\(UUID().uuidString)", directoryHint: .isDirectory)
        let store = Store(folder: folder, live: false)
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        store.library.configurations[nil] = configuration
        store.fils = (0..<count).map { Fil(title: "Fil \($0)", currentURL: URL(string: "https://reload.test/\($0)")) }
        for fil in store.fils { _ = store.session(for: fil.id) }
        store.activeID = store.fils[0].id
        return store
    }

    // Nine fils used in the last few minutes: the oldest is released although the user left it a minute ago.
    @Test func ninthRecentFilSleepsWithinAMinute() async throws {
        let store = store(fils: 10)
        for (i, fil) in store.fils.enumerated() { store.lastUsed[fil.id] = .now.addingTimeInterval(-Double(i) * 10) }
        let left = store.fils[9].id
        await store.sleepInactivePages()
        print("[reload] after 90 s away, beyond the 8 most recent: awake \(store.awake.contains(left))")
        #expect(!store.awake.contains(left))
        #expect(store.sessions[left] == nil)
        #expect(store.awake.count == 9)
    }

    @Test func filLeftFifteenMinutesSleeps() async throws {
        let store = store(fils: 2)
        let left = store.fils[1].id
        store.lastUsed[left] = .now.addingTimeInterval(-Store.sleepAfter - 1)
        await store.sleepInactivePages()
        #expect(store.sessions[left] == nil)
        #expect(store.wakeStates[left] != nil)
    }

    // macOS reclaiming a background page's memory: the page is dropped without keeping its history.
    @Test func hiddenCrashDropsHistory() async throws {
        let store = store(fils: 2)
        let hidden = try #require(store.sessions[store.fils[1].id])
        store.pageCrashed(hidden)
        #expect(store.sessions[store.fils[1].id] == nil)
        #expect(store.wakeStates[store.fils[1].id] == nil)
    }
}
