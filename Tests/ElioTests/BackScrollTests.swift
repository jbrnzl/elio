import AppKit
import Foundation
import Network
import Testing
import WebKit
@testable import Elio

// Going back lands where the page was left, also in a fil woken from sleep, a crash or a relaunch.
@MainActor
@Suite(.serialized)
struct BackScrollTests {
    // A long list on 127.0.0.1 whose link goes to another site, localhost: WebKit swaps the web process.
    final class Pages: @unchecked Sendable {
        private let listener: NWListener
        let port: UInt16

        init() async throws {
            final class Port: @unchecked Sendable { var value: UInt16 = 0 }
            let shared = Port()
            let rows = (0..<400).map { "<li>Row \($0)</li>" }.joined()
            listener = try NWListener(using: .tcp)
            listener.newConnectionHandler = { connection in
                connection.start(queue: .global())
                connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, _ in
                    let path = data.flatMap { String(data: $0, encoding: .utf8) }?.split(separator: " ").dropFirst().first ?? "/"
                    let html = path == "/list"
                        ? "<title>list</title><ul>\(rows)</ul><a id='next' href='http://localhost:\(shared.value)/second'>next</a>"
                        : "<title>second</title><p>second</p>"
                    let body = Data(html.utf8)
                    let head = "HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
                    connection.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in connection.cancel() })
                }
            }
            let listener = listener
            port = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<UInt16, Error>) in
                listener.stateUpdateHandler = { state in
                    switch state {
                    case .ready: continuation.resume(returning: listener.port?.rawValue ?? 0); listener.stateUpdateHandler = nil
                    case .failed(let error): continuation.resume(throwing: error); listener.stateUpdateHandler = nil
                    default: break
                    }
                }
                listener.start(queue: .global())
            }
            shared.value = port
        }

        deinit { listener.cancel() }
    }

    private func scrollY(_ webView: WKWebView) async -> Double {
        (try? await webView.callAsyncJavaScript("return window.scrollY", contentWorld: .page) as? Double) ?? -1
    }

    private func until(_ webView: WKWebView, title: String) async throws {
        for _ in 0..<100 where !(webView.title == title && !webView.isLoading) { try await Task.sleep(for: .milliseconds(50)) }
    }

    private func window(showing webView: WKWebView) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
        window.contentView = webView
        window.orderBack(nil)
        return window
    }

    @Test func wokenFilGoesBackToWhereAnotherSitesPageWasLeft() async throws {
        let server = try await Pages()
        let store = Store(library: Library(private: ()), live: false)
        let fil = Fil(title: "Liste", currentURL: nil)
        store.fils = [fil]
        let first = store.makeSession(fil.id, profile: nil)
        store.sessions[fil.id] = first
        store.awake.insert(fil.id)
        let before = window(showing: first.webView)
        defer { before.close() }
        first.load(URL(string: "http://127.0.0.1:\(server.port)/list")!)
        try await until(first.webView, title: "list")
        _ = try await first.webView.callAsyncJavaScript("window.scrollTo(0, document.body.scrollHeight)", contentWorld: .page)
        let left = await scrollY(first.webView)
        #expect(left > 1000)
        _ = try await first.webView.callAsyncJavaScript("document.getElementById('next').click()", contentWorld: .page)
        try await until(first.webView, title: "second")

        store.sleep(fil.id)
        let state = try #require(store.wakeStates[fil.id])
        let woken = store.session(for: fil.id)
        let after = window(showing: woken.webView)
        defer { after.close() }
        if woken.webView.backForwardList.currentItem == nil { woken.webView.interactionState = state }
        try await until(woken.webView, title: "second")
        woken.goBack(via: "test")
        try await until(woken.webView, title: "list")
        var back = 0.0
        for _ in 0..<40 {
            back = await scrollY(woken.webView)
            if back > 0 { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        try await Task.sleep(for: .milliseconds(500))
        #expect(back == left)
        #expect(await scrollY(woken.webView) == left)
    }

    @Test func scrollsSurviveRelaunch() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ElioTests-backscroll-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let before = Store(folder: folder, live: false)
        before.library.configurations[nil] = configuration
        before.fils = [Fil(title: "Liste", currentURL: URL(string: "https://elio.test/second")!)]
        let id = before.fils[0].id
        before.wakeStates[id] = Data([1])
        before.wakeScrolls[id] = ["https://other.test/list": 6650]
        before.saveWakeStates()

        let after = Store(folder: folder, live: false)
        after.fils = before.fils
        #expect(after.savedScrolls(id) == ["https://other.test/list": 6650])
        after.forgetWakeState(id)
        #expect(after.savedScrolls(id) == nil)
    }
}
