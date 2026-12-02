import AppKit
import Network
import Testing
import WebKit
@testable import Elio

// Serves a few paths on 127.0.0.1 and remembers each request line.
final class RouteServer: @unchecked Sendable {
    struct Route { var type: String; var headers = ""; var body: Data }
    private let listener: NWListener
    private let log = Log()
    let port: UInt16
    var requests: [String] { log.lock.withLock { log.lines } }

    private final class Log: @unchecked Sendable { let lock = NSLock(); var lines: [String] = [] }

    init(_ routes: [String: Route]) async throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        self.listener = listener
        let log = log
        listener.newConnectionHandler = { connection in
            connection.start(queue: .global())
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, _ in
                let line = data.flatMap { String(data: $0, encoding: .utf8) }?.components(separatedBy: "\r\n").first ?? ""
                log.lock.withLock { log.lines.append(line) }
                let path = line.split(separator: " ").dropFirst().first.map { String($0.split(separator: "?").first ?? "") } ?? "/"
                let route = routes[path] ?? Route(type: "text/plain", body: Data("missing".utf8))
                let status = routes[path] == nil ? "404 Not Found" : "200 OK"
                let head = "HTTP/1.1 \(status)\r\nContent-Type: \(route.type)\r\nContent-Length: \(route.body.count)\r\n\(route.headers)Connection: close\r\n\r\n"
                connection.send(content: Data(head.utf8) + route.body, completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        let port = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<UInt16, Error>) in
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready: continuation.resume(returning: listener.port?.rawValue ?? 0); listener.stateUpdateHandler = nil
                case .failed(let error): continuation.resume(throwing: error); listener.stateUpdateHandler = nil
                default: break
                }
            }
            listener.start(queue: .global())
        }
        self.port = port
    }

    deinit { listener.cancel() }
}

// Links and buttons that only answer with a file: each one must download it, and leave no empty fil or preview behind.
@MainActor
struct DownloadLinksTests {
    static let file = Data("the document".utf8)
    static let attachment = "Content-Disposition: attachment; filename=\"doc.bin\"\r\n"
    let folder = FileManager.default.temporaryDirectory.appending(path: "ElioTests-dl-\(UUID().uuidString)")
    let manager = DownloadManager()

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        manager.folder = folder
    }

    private static let page = """
    <!doctype html><body style="margin:0">
    <a id="dl" href="/file" download="attr.bin" style="display:block;width:400px;height:60px">download attribute</a>
    <div style="width:400px;height:60px" onclick="
      fetch('/raw').then(r => r.blob()).then(b => { const a = document.createElement('a'); a.href = window.URL.createObjectURL(b); a.download = 'blob.bin'; document.body.appendChild(a); a.click() })">blob with download</div>
    <div style="width:400px;height:60px" onclick="
      const a = document.createElement('a'); a.href = window.URL.createObjectURL(new Blob(['the document'], {type: 'application/octet-stream'})); document.body.appendChild(a); a.click()">blob link</div>
    <div style="width:400px;height:60px" onclick="window.open(window.URL.createObjectURL(new Blob(['the document'], {type: 'application/octet-stream'})))">blob window</div>
    <a href="data:application/octet-stream;base64,dGhlIGRvY3VtZW50" download="data.bin" style="display:block;width:400px;height:60px">data link</a>
    <form action="/post" method="post" target="_blank"><button name="q" value="1" style="width:400px;height:60px">post new window</button></form>
    <form action="/post" method="post"><button name="q" value="1" style="width:400px;height:60px">post</button></form>
    <div id="other" style="width:400px;height:60px">window to another site</div>
    <div style="width:400px;height:60px" onclick="const w = window.open(''); w.location = '/file'">blank window</div>
    <a href="/file" target="_blank" style="display:block;width:400px;height:60px">new window link</a>
    <div style="width:400px;height:60px" onclick="window.open('/page2')">page window</div>
    <div style="width:400px;height:60px" onclick="window.open('/raw')">raw window</div>
    <div id="pdf" style="width:400px;height:60px">pdf on another site</div>
    """

    private func server() async throws -> RouteServer {
        try await RouteServer([
            "/": .init(type: "text/html", body: Data(Self.page.utf8)),
            "/page2": .init(type: "text/html", body: Data("<title>two</title>".utf8)),
            "/file": .init(type: "text/plain", headers: Self.attachment, body: Self.file),
            "/post": .init(type: "text/plain", headers: Self.attachment, body: Self.file),
            "/doc.pdf": .init(type: "application/pdf", body: PDFInlineTests.pdf),
            "/raw": .init(type: "application/x-elio-unknown", body: Self.file),
        ])
    }

    private func arrived(_ name: String? = nil) async -> URL? {
        for _ in 0..<100 {
            if let item = manager.items.first(where: { $0.state != .running && (name == nil || $0.name == name) }) {
                return item.state == .done ? item.file : nil
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return nil
    }

    // MARK: A page in a fil, clicked for real

    final class Seen { var peeks: [String] = []; var refused: [String] = []; var opened: [String] = [] }

    private func loadedSession(_ server: RouteServer) async throws -> (FilSession, NSWindow, Seen) {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        LinkPolicy.install(in: configuration.userContentController)
        let session = FilSession(filID: UUID(), configuration: configuration)
        session.downloads = manager
        session.webView.frame = NSRect(x: 0, y: 0, width: 400, height: 800)
        let window = NSWindow(contentRect: session.webView.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = session.webView
        let seen = Seen()
        session.onPeek = { seen.peeks.append($0.absoluteString) }
        session.onUnaskedWindow = { url, _ in seen.refused.append(url.absoluteString) }
        session.onOpenInNewFil = { seen.opened.append($0.absoluteString) }
        let other = "http://localhost:\(server.port)/file"
        session.webView.load(URLRequest(url: URL(string: "http://127.0.0.1:\(server.port)/")!))
        for _ in 0..<100 {
            if (try? await session.webView.evaluateJavaScript("document.readyState == 'complete' && !!document.getElementById('other')")) as? Bool == true { break }
            try? await Task.sleep(for: .milliseconds(100))
        }
        _ = try await session.webView.evaluateJavaScript("document.getElementById('other').onclick = () => window.open('\(other)'); document.getElementById('pdf').onclick = () => window.open('http://localhost:\(server.port)/doc.pdf'); true")
        try? await Task.sleep(for: .milliseconds(300))
        return (session, window, seen)
    }

    private func click(_ session: FilSession, _ window: NSWindow, row: Int) async throws {
        let y = 800 - CGFloat(row) * 60 - 30
        _ = try? await session.webView.evaluateJavaScript("0")
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try #require(NSEvent.mouseEvent(with: type, location: NSPoint(x: 200, y: y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                        windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
            if type == .leftMouseDown { session.webView.mouseDown(with: event) } else { session.webView.mouseUp(with: event) }
            try await Task.sleep(for: .milliseconds(80))
        }
    }

    private func clickDownloads(row: Int, name: String? = nil) async throws -> Seen {
        let server = try await server()
        let (session, window, seen) = try await loadedSession(server)
        defer { window.close() }
        let page = session.webView.url
        try await click(session, window, row: row)
        let file = await arrived(name)
        #expect(file.flatMap { try? Data(contentsOf: $0) } == Self.file, "\(manager.items.map { "\($0.name) \($0.state)" }) \(seen.refused) \(seen.peeks) \(server.requests)")
        #expect(session.webView.url == page)
        _ = server
        return seen
    }

    @Test func aLinkWithTheDownloadAttribute() async throws {
        _ = try await clickDownloads(row: 0, name: "doc.bin")
    }

    @Test func aBlobTheButtonMadeWithTheDownloadAttribute() async throws {
        _ = try await clickDownloads(row: 1, name: "blob.bin")
    }

    @Test func aBlobLinkTheButtonClicks() async throws {
        _ = try await clickDownloads(row: 2)
    }

    @Test func aBlobTheButtonOpensInAWindow() async throws {
        let seen = try await clickDownloads(row: 3)
        #expect(seen.refused.isEmpty && seen.peeks.isEmpty)
    }

    @Test func aDataLinkWithTheDownloadAttribute() async throws {
        _ = try await clickDownloads(row: 4, name: "data.bin")
    }

    @Test func aFormPostedToANewWindowThatAnswersWithAFile() async throws {
        _ = try await clickDownloads(row: 5, name: "doc.bin")
    }

    @Test func aFormPostedThatAnswersWithAFile() async throws {
        _ = try await clickDownloads(row: 6, name: "doc.bin")
    }

    @Test func aButtonOpeningAFileOnAnotherSiteIsNotRefused() async throws {
        let seen = try await clickDownloads(row: 7, name: "doc.bin")
        #expect(seen.refused.isEmpty && seen.peeks.isEmpty)
    }

    @Test func aBlankWindowSentToAFile() async throws {
        let seen = try await clickDownloads(row: 8, name: "doc.bin")
        #expect(seen.refused.isEmpty && seen.peeks.isEmpty)
    }

    @Test func aNewWindowLinkToAFile() async throws {
        _ = try await clickDownloads(row: 9, name: "doc.bin")
    }

    @Test func aWindowWithWhatWebKitCannotShow() async throws {
        _ = try await clickDownloads(row: 11)
    }

    @Test func aPageWindowTheButtonOpensStillOpens() async throws {
        let server = try await server()
        let (session, window, seen) = try await loadedSession(server)
        defer { window.close() }
        try await click(session, window, row: 10)
        for _ in 0..<50 where session.webView.url?.path() != "/page2" { try await Task.sleep(for: .milliseconds(100)) }
        #expect(session.webView.url?.path() == "/page2")
        #expect(manager.items.isEmpty)
        _ = (server, seen)
    }

    @Test func aPDFTheButtonOpensOnAnotherSiteShowsInTheFil() async throws {
        let server = try await server()
        let (session, window, seen) = try await loadedSession(server)
        defer { window.close() }
        try await click(session, window, row: 12)
        for _ in 0..<50 where session.webView.url?.path() != "/doc.pdf" { try await Task.sleep(for: .milliseconds(100)) }
        #expect(session.webView.url?.absoluteString == "http://localhost:\(server.port)/doc.pdf")
        #expect(seen.refused.isEmpty)
        #expect(manager.items.isEmpty)
    }

    @Test func aPageTheButtonOpensOnAnotherSiteIsStillRefused() async throws {
        let server = try await server()
        let (session, window, seen) = try await loadedSession(server)
        defer { window.close() }
        _ = try await session.webView.evaluateJavaScript("document.getElementById('other').onclick = () => window.open('http://localhost:\(server.port)/page2'); true")
        try await click(session, window, row: 7)
        for _ in 0..<50 where seen.refused.isEmpty { try await Task.sleep(for: .milliseconds(100)) }
        #expect(seen.refused == ["http://localhost:\(server.port)/page2"])
        #expect(session.webView.url?.path() == "/")
        #expect(manager.items.isEmpty)
    }

    // MARK: A new fil or preview whose only answer is a file

    private func store() -> (Store, Fil) {
        let store = Store(library: Library(private: ()), live: false)
        store.downloads.folder = folder
        let fil = Fil(title: "Here", currentURL: nil)
        store.fils = [fil]
        _ = store.session(for: fil.id)
        store.activeID = fil.id
        return (store, fil)
    }

    // A bare store never readies its content blocker, so a new fil waits: load it as it would.
    private func loadNew(in store: Store, _ url: URL) {
        for fil in store.fils { if let s = store.sessions[fil.id], s.webView.url == nil, fil.currentURL == url { s.load(url) } }
    }

    private func arrived(in store: Store) async -> Data? {
        for _ in 0..<100 {
            if let item = store.downloads.items.first(where: { $0.state != .running }) {
                return item.state == .done ? try? Data(contentsOf: item.file) : nil
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return nil
    }

    private func settle(until done: () -> Bool) async {
        for _ in 0..<50 where !done() { try? await Task.sleep(for: .milliseconds(100)) }
    }

    @Test func aBackgroundFilThatOnlyDownloadsGoes() async throws {
        let server = try await server()
        let (store, fil) = store()
        let url = URL(string: "http://127.0.0.1:\(server.port)/file")!
        store.openInBackgroundFil(url)
        #expect(store.fils.count == 2)
        loadNew(in: store, url)
        #expect(await arrived(in: store) == Self.file)
        await settle { store.fils.count == 1 }
        #expect(store.fils.map(\.id) == [fil.id])
        #expect(store.activeID == fil.id)
        _ = server
    }

    @Test func aNewFilThatOnlyDownloadsGivesBackTheOneBefore() async throws {
        let server = try await server()
        let (store, fil) = store()
        store.newFil("http://127.0.0.1:\(server.port)/file")
        #expect(store.activeID != fil.id)
        loadNew(in: store, URL(string: "http://127.0.0.1:\(server.port)/file")!)
        #expect(await arrived(in: store) == Self.file)
        await settle { store.fils.count == 1 }
        #expect(store.fils.map(\.id) == [fil.id])
        #expect(store.activeID == fil.id)
        _ = server
    }

    @Test func aPreviewThatOnlyDownloadsCloses() async throws {
        let server = try await server()
        let (store, fil) = store()
        store.openPeek(URL(string: "http://127.0.0.1:\(server.port)/file")!, from: fil.id)
        #expect(store.peek != nil)
        #expect(await arrived(in: store) == Self.file)
        await settle { store.peek == nil }
        #expect(store.peek == nil)
        #expect(store.fils.map(\.id) == [fil.id])
        _ = server
    }

    @Test func aFilWithAPageStaysWhenALinkDownloads() async throws {
        let server = try await server()
        let (store, fil) = store()
        let session = try #require(store.sessions[fil.id])
        session.load(URL(string: "http://127.0.0.1:\(server.port)/page2")!)
        await settle { session.webView.title == "two" && !session.webView.isLoading }
        _ = try await session.webView.evaluateJavaScript("location.href = '/file'")
        #expect(await arrived(in: store) == Self.file)
        try await Task.sleep(for: .milliseconds(300))
        #expect(store.fils.map(\.id) == [fil.id])
        #expect(session.webView.url?.path() == "/page2")
        _ = server
    }
}


