import AppKit
import Darwin
import Foundation
import Network
import Testing
import WebKit
@testable import Elio

@MainActor
final class MenuTarget: NSObject {
    var calls: [NSMenuItem] = []
    @objc func forwardContextMenuAction(_ sender: NSMenuItem) { calls.append(sender) }
}

@MainActor
final class DownloadWatcher {
    let manager: DownloadManager
    private var continuation: CheckedContinuation<Void, Never>?
    init(_ manager: DownloadManager) { self.manager = manager }
    func wait() async { await withCheckedContinuation { continuation = $0 } }
    func finished() { continuation?.resume(); continuation = nil }
}

// Serves one file on 127.0.0.1, enough for WebKit to run a real download.
final class OneFileServer: @unchecked Sendable {
    private let listener: NWListener
    let port: UInt16

    init(body: Data, type: String, headers: String = "") async throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        self.listener = listener
        listener.newConnectionHandler = { connection in
            connection.start(queue: .global())
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { _, _, _, _ in
                let head = "HTTP/1.1 200 OK\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\n\(headers)Connection: close\r\n\r\n"
                connection.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in connection.cancel() })
            }
        }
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
    }

    deinit { listener.cancel() }
}

@MainActor
struct ContextMenuTests {
    private func webView() -> PageWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        return PageWebView(frame: .zero, configuration: configuration)
    }

    @Test func ourIdentifiersAreWebKits() throws {
        let handle = dlopen("/System/Library/Frameworks/WebKit.framework/WebKit", RTLD_NOW)
        for name in PageWebView.newWindowItems {
            let symbol = try #require(dlsym(handle, "_" + name))
            #expect(symbol.assumingMemoryBound(to: NSString.self).pointee as String == name)
        }
    }

    @Test func newWindowItemsOpenANewFilAndStillRunWebKitsAction() throws {
        let web = webView()
        let target = MenuTarget()
        let menu = NSMenu()
        let open = NSMenuItem(title: "Ouvrir le lien dans une nouvelle fenêtre", action: #selector(MenuTarget.forwardContextMenuAction(_:)), keyEquivalent: "")
        open.identifier = NSUserInterfaceItemIdentifier("WKMenuItemIdentifierOpenLinkInNewWindow")
        open.target = target
        open.tag = 42
        let download = NSMenuItem(title: "Télécharger le fichier lié", action: #selector(MenuTarget.forwardContextMenuAction(_:)), keyEquivalent: "")
        download.identifier = NSUserInterfaceItemIdentifier("WKMenuItemIdentifierDownloadLinkedFile")
        download.target = target
        menu.items = [open, download]

        web.adapt(menu)
        #expect(open.title == "Ouvrir le lien dans un nouveau fil")
        #expect(open.target === web)
        #expect(download.target === target && download.title == "Télécharger le fichier lié")
        #expect(!web.takeMenuNewFil())

        web.openInNewFilFromMenu(open)
        #expect(target.calls.count == 1 && target.calls.first === open && target.calls.first?.tag == 42)
        #expect(web.takeMenuNewFil())
        #expect(!web.takeMenuNewFil())
    }

    @Test func contextMenuDownloadsLandWithTheirName() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ElioTests-downloads-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let gif = Data(base64Encoded: "R0lGODlhAQABAIAAAP///wAAACH5BAEAAAAALAAAAAABAAEAAAICRAEAOw==")!
        let server = try await OneFileServer(body: gif, type: "image/gif")
        let file = URL(string: "http://127.0.0.1:\(server.port)/images/chat%20qui%20danse.gif")!

        let manager = DownloadManager()
        manager.folder = folder
        let watcher = DownloadWatcher(manager)
        var events: [String] = []
        manager.onEvent = { text, url in
            events.append(text)
            if url != nil || text.hasPrefix("Échec") { watcher.finished() }
        }
        Task { try? await Task.sleep(for: .seconds(10)); watcher.finished() }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let session = FilSession(filID: UUID(), configuration: configuration)
        session.downloads = manager
        var started: WKDownload?
        session.webView.startDownload(using: URLRequest(url: file)) { download in
            session._webView(session.webView, contextMenuDidCreateDownload: download)
            started = download
        }
        await watcher.wait()
        #expect(started?.delegate === manager)

        let landed = folder.appending(path: "chat qui danse.gif")
        #expect(FileManager.default.fileExists(atPath: landed.path), "events: \(events)")
        #expect((try? Data(contentsOf: landed)) == gif)
        #expect(events == ["Téléchargé : chat qui danse.gif"])
        #expect(manager.items.map(\.name) == ["chat qui danse.gif"])
        #expect(manager.items.first?.state == .done)
        #expect(session.responds(to: NSSelectorFromString("_webView:contextMenuDidCreateDownload:")))
        _ = server
    }

}

@MainActor
struct ContextMenuOrderTests {
    private func ordered(_ ids: [String?]) -> [String] {
        PageWebView.order(ids).map { $0.flatMap { ids[$0] }?.replacingOccurrences(of: "WKMenuItemIdentifier", with: "") ?? "---" }
    }

    @Test func linkMenuFollowsSafarisOrder() {
        let webKit: [String?] = ["WKMenuItemIdentifierOpenLink", "WKMenuItemIdentifierOpenLinkInNewWindow", "WKMenuItemIdentifierDownloadLinkedFile",
                                 "WKMenuItemIdentifierCopyLink", nil, "WKMenuItemIdentifierShareMenu", PageWebView.translatePageItem]
        #expect(ordered(webKit) == ["OpenLink", "OpenLinkInNewWindow", "---", "DownloadLinkedFile", "CopyLink", "---",
                                    PageWebView.translatePageItem, "ShareMenu"])
    }

    @Test func translateSearchAndShareGoLastAndInspectAfterThem() {
        let ids: [String?] = ["WKMenuItemIdentifierLookUp", "WKMenuItemIdentifierTranslate", nil, "WKMenuItemIdentifierSearchWeb",
                              "WKMenuItemIdentifierCopy", nil, "WKMenuItemIdentifierSpeechMenu", "WKMenuItemIdentifierInspectElement",
                              "WKMenuItemIdentifierShareMenu", PageWebView.translatePageItem]
        #expect(ordered(ids) == ["Copy", "---", "SpeechMenu", "---", PageWebView.translatePageItem, "Translate", "LookUp",
                                 "SearchWeb", "ShareMenu", "---", "InspectElement"])
    }

    @Test func pageMenuKeepsTranslateUnderReloadAndAnUnknownItemStaysInTheMiddle() {
        let ids: [String?] = ["WKMenuItemIdentifierReload", nil, "", PageWebView.translatePageItem]
        #expect(ordered(ids) == ["Reload", "", "---", PageWebView.translatePageItem])
    }
}
