import AppKit
import Testing
import WebKit
@testable import Elio

// Catches the page's right-click menu before AppKit shows it, so nothing ever appears on screen.
@MainActor
enum MenuSpy {
    static var menus: [NSMenu] = []
    private static var installed = false

    static func install() {
        guard !installed, let method = class_getClassMethod(NSMenu.self, NSSelectorFromString("popUpContextMenu:withEvent:forView:")) else { return }
        installed = true
        let block: @convention(block) (AnyObject, NSMenu, NSEvent?, NSView?) -> Void = { _, menu, _, _ in
            MainActor.assumeIsolated { menus.append(menu) }
        }
        method_setImplementation(method, imp_implementationWithBlock(block))
    }
}

@MainActor
@Suite(.serialized)
struct LinkMenuTests {
    static let page = """
    <html><body style="margin:0">
    <a href="https://elio.test/linked" style="display:block;width:300px;height:50px">linked</a>
    </body></html>
    """

    private func pageInStore() async throws -> (Store, FilSession, PageWebView, NSWindow) {
        let store = Store(library: Library(private: ()), live: false)
        let id = store.openFil(URL(string: "about:blank")!, inBackground: false)
        let session = try #require(store.sessions[id])
        let web = try #require(session.webView as? PageWebView)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        web.frame = window.contentLayoutRect
        window.contentView = web
        web.loadHTMLString(Self.page, baseURL: URL(string: "https://elio.test/")!)
        for _ in 0..<50 {
            if (try? await web.evaluateJavaScript("document.links.length")) as? Int == 1 { break }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return (store, session, web, window)
    }

    private func mouse(_ type: NSEvent.EventType, _ flags: NSEvent.ModifierFlags, in window: NSWindow) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(with: type, location: NSPoint(x: 100, y: window.contentLayoutRect.height - 25), modifierFlags: flags,
                                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                                        eventNumber: 0, clickCount: 1, pressure: 1))
    }

    private func newFil(in store: Store, after count: Int) async {
        for _ in 0..<50 where store.fils.count == count { try? await Task.sleep(for: .milliseconds(100)) }
    }

    @Test func commandClickingALinkOpensItInABackgroundFil() async throws {
        let (store, _, web, window) = try await pageInStore()
        let before = store.fils.count
        web.mouseDown(with: try mouse(.leftMouseDown, .command, in: window))
        web.mouseUp(with: try mouse(.leftMouseUp, .command, in: window))
        await newFil(in: store, after: before)
        #expect(store.fils.count == before + 1)
        #expect(store.fils.contains { $0.currentURL?.absoluteString == "https://elio.test/linked" })
        #expect(web.url?.absoluteString == "https://elio.test/")
    }

    @Test func openingALinkInANewFilFromTheRealMenuAddsAFil() async throws {
        MenuSpy.install()
        let (store, _, web, window) = try await pageInStore()
        MenuSpy.menus = []
        web.rightMouseDown(with: try mouse(.rightMouseDown, [], in: window))
        for _ in 0..<50 where MenuSpy.menus.isEmpty { try? await Task.sleep(for: .milliseconds(100)) }
        let menu = try #require(MenuSpy.menus.last)
        web.adapt(menu)
        let item = try #require(menu.items.first { $0.identifier?.rawValue == "WKMenuItemIdentifierOpenLinkInNewWindow" })
        #expect(item.title == "Ouvrir le lien dans un nouveau fil")

        let before = store.fils.count
        menu.performActionForItem(at: menu.index(of: item))
        await newFil(in: store, after: before)
        #expect(store.fils.count == before + 1)
        #expect(store.fils.contains { $0.currentURL?.absoluteString == "https://elio.test/linked" })
        #expect(web.url?.absoluteString == "https://elio.test/")
    }

    @Test func theRealLinkMenuOpensFirstAndTranslatesLast() async throws {
        MenuSpy.install()
        let (_, _, web, window) = try await pageInStore()
        MenuSpy.menus = []
        let event = try mouse(.rightMouseDown, [], in: window)
        web.rightMouseDown(with: event)
        for _ in 0..<50 where MenuSpy.menus.isEmpty { try? await Task.sleep(for: .milliseconds(100)) }
        let menu = try #require(MenuSpy.menus.last)
        web.willOpenMenu(menu, with: event)
        let ids = menu.items.map { $0.isSeparatorItem ? "---" : $0.identifier?.rawValue.replacingOccurrences(of: "WKMenuItemIdentifier", with: "") ?? "" }
        #expect(ids == ["OpenLink", "OpenLinkInNewWindow", "---", "DownloadLinkedFile", "CopyLink", "---", PageWebView.translatePageItem, "ShareMenu"])
        #expect(menu.items[1].title == "Ouvrir le lien dans un nouveau fil")
    }
}
