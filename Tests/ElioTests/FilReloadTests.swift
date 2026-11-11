import Foundation
import Testing
import WebKit
@testable import Elio

// A fil the user opened stays loaded: only memory pressure or a crash drops it, and it comes back with its history.
@MainActor
@Suite(.serialized)
struct FilReloadTests {
    final class Waiter: NSObject, WKNavigationDelegate {
        var done: CheckedContinuation<Void, Never>?
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { done?.resume(); done = nil }
    }

    private func folder() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "ElioTests-reload-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    // Without an address a woken fil loads nothing, so only the test navigates its pages.
    private func store(fils count: Int, in folder: URL? = nil, addresses: Bool = false) -> Store {
        let store = Store(folder: folder ?? self.folder(), live: false)
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        store.library.configurations[nil] = configuration
        store.fils = (0..<count).map { Fil(title: "Fil \($0)", currentURL: addresses ? URL(string: "https://reload.test/\($0)") : nil) }
        return store
    }

    private func wake(_ store: Store) {
        for fil in store.fils { _ = store.session(for: fil.id) }
        store.activeID = store.fils[0].id
    }

    private let pages = FileManager.default.temporaryDirectory.appending(path: "ElioTests-reload-pages-\(UUID().uuidString)", directoryHint: .isDirectory)

    // Two pages, so the fil has a page to go back to.
    private func browse(_ webView: WKWebView) async throws {
        try FileManager.default.createDirectory(at: pages, withIntermediateDirectories: true)
        let waiter = Waiter()
        let delegate = webView.navigationDelegate
        webView.navigationDelegate = waiter
        for page in ["first", "second"] {
            let url = pages.appending(path: "\(page).html")
            try Data("<title>\(page)</title>".utf8).write(to: url)
            await withCheckedContinuation { continuation in
                waiter.done = continuation
                webView.loadFileURL(url, allowingReadAccessTo: pages)
            }
        }
        webView.navigationDelegate = delegate
    }

    private func restored(_ state: Any, in store: Store) async throws -> WKBackForwardList {
        let woken = WKWebView(frame: .zero, configuration: store.library.configurations[nil]!)
        woken.interactionState = state
        for _ in 0..<50 where woken.backForwardList.backItem == nil { try await Task.sleep(for: .milliseconds(100)) }
        return woken.backForwardList
    }

    @Test func hiddenFilsStayLoadedWithoutMemoryPressure() async throws {
        let store = store(fils: 10)
        wake(store)
        for (i, fil) in store.fils.enumerated() { store.lastUsed[fil.id] = .now.addingTimeInterval(-Double(i) * 3600) }
        try await Task.sleep(for: .milliseconds(200))
        #expect(store.awake.count == 10)
        #expect(store.sessions.count == 10)
    }

    @Test func memoryWarningSleepsTheOlderHalfOfHiddenFils() async throws {
        let store = store(fils: 10)
        wake(store)
        for (i, fil) in store.fils.enumerated() { store.lastUsed[fil.id] = .now.addingTimeInterval(-Double(i) * 60) }
        await store.relieveMemory(critical: false)
        #expect(store.awake == Set(store.fils.prefix(5).map(\.id)))
        await store.relieveMemory(critical: true)
        #expect(store.awake == [store.fils[0].id])
    }

    @Test func hiddenCrashKeepsHistory() async throws {
        let store = store(fils: 2)
        defer { try? FileManager.default.removeItem(at: store.folder); try? FileManager.default.removeItem(at: pages) }
        wake(store)
        let id = store.fils[1].id
        let hidden = try #require(store.sessions[id])
        try await browse(hidden.webView)
        let beforeCrash = hidden.webView.interactionState as? Data
        let pid = try #require(hidden.webView.value(forKey: "_webProcessIdentifier") as? Int32)
        #expect(pid > 0)
        kill(pid, SIGKILL)
        for _ in 0..<50 where store.sessions[id] != nil { try await Task.sleep(for: .milliseconds(100)) }
        #expect(store.sessions[id] == nil)
        let state = try #require(store.wakeStates[id])
        #expect(state as? Data == beforeCrash)

        let list = try await restored(state, in: store)
        #expect(list.backItem?.url.lastPathComponent == "first.html")
        #expect(list.currentItem?.url.lastPathComponent == "second.html")
    }

    @Test func wakeStateSurvivesRelaunch() async throws {
        let folder = folder()
        defer { try? FileManager.default.removeItem(at: folder); try? FileManager.default.removeItem(at: pages) }
        let before = store(fils: 2, in: folder)
        wake(before)
        let fil = before.fils[1]
        let session = try #require(before.sessions[fil.id])
        try await browse(session.webView)
        before.fils[1].currentURL = session.webView.url
        before.saveWakeStates()

        let after = store(fils: 0, in: folder)
        after.fils = before.fils
        let state = try #require(after.savedWakeState(fil.id))
        #expect(state as? Data == before.sessions[fil.id]?.webView.interactionState as? Data)
        #expect(try await restored(state, in: after).backItem?.url.lastPathComponent == "first.html")

        after.fils[1].currentURL = URL(string: "https://reload.test/elsewhere")
        #expect(after.savedWakeState(fil.id) == nil)
        after.forgetWakeState(fil.id)
        after.fils[1].currentURL = before.fils[1].currentURL
        #expect(after.savedWakeState(fil.id) == nil)
    }

    @Test func wokenFilShowsItsSnapshotUntilLoaded() async throws {
        let store = store(fils: 2, addresses: true)
        let id = store.fils[1].id
        store.snapshots[id] = NSImage(size: NSSize(width: 10, height: 10))
        let session = store.session(for: id)
        #expect(session.waking)
        session.webView(session.webView, didFinish: nil)
        #expect(!session.waking)
        #expect(!store.session(for: store.fils[0].id).waking)
    }

    // 158 pins at launch: none is loaded until it is opened.
    @Test func launchLoadsNoFil() throws {
        let folder = folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let fils = (0..<158).map { Fil(title: "Pin \($0)", currentURL: URL(string: "https://reload.test/\($0)"), kind: .pin) }
        let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(fils))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: ["fils": encoded]).write(to: folder.appending(path: "fils.json"))
        let store = Store(folder: folder, live: false)
        store.load()
        #expect(store.fils.count == 158)
        #expect(store.sessions.isEmpty)
        #expect(store.awake.isEmpty)
    }
}
