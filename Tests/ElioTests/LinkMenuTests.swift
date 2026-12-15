import AppKit
import Testing
import WebKit
@testable import Elio

// Catches the page's right-click menu before AppKit shows it, so nothing ever appears on screen.
@MainActor
enum MenuSpy {
    static var menus: [NSMenu] = []
    static var onMenu: (NSMenu) -> Void = { _ in }
    private static var installed = false

    static func install() {
        guard !installed, let method = class_getClassMethod(NSMenu.self, NSSelectorFromString("popUpContextMenu:withEvent:forView:")) else { return }
        installed = true
        let block: @convention(block) (AnyObject, NSMenu, NSEvent?, NSView?) -> Void = { _, menu, _, _ in
            MainActor.assumeIsolated { menus.append(menu); onMenu(menu) }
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

    private func pageInStore(_ html: String = page, ready: String = "document.links.length === 1") async throws -> (Store, FilSession, PageWebView, NSWindow) {
        let store = Store(library: Library(private: ()), live: false)
        let id = store.openFil(URL(string: "about:blank")!, inBackground: false)
        let session = try #require(store.sessions[id])
        let web = try #require(session.webView as? PageWebView)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        web.frame = window.contentLayoutRect
        window.contentView = web
        web.loadHTMLString(html, baseURL: URL(string: "https://elio.test/")!)
        for _ in 0..<50 {
            if (try? await web.evaluateJavaScript(ready)) as? Bool == true { break }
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
        #expect(item.title == "Ouvrir le lien dans un nouvel onglet")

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
        #expect(ids == ["OpenLinkInNewWindow", PageWebView.besideItem, "OpenLink", "---", "DownloadLinkedFile", "CopyLink", "---",
                        PageWebView.translatePageItem, "ShareMenu"])
        #expect(menu.items[0].title == "Ouvrir le lien dans un nouvel onglet")
    }

    // The right-click as WebKit builds it, with the link the page reported when the menu came up.
    private func rightClick(_ html: String, ready: String) async throws -> (Store, PageWebView, NSMenu, URL?) {
        MenuSpy.install()
        let (store, _, web, window) = try await pageInStore(html, ready: ready)
        MenuSpy.menus = []
        var reported: URL?
        MenuSpy.onMenu = { _ in reported = web.contextLink?.url }
        defer { MenuSpy.onMenu = { _ in } }
        let event = try mouse(.rightMouseDown, [], in: window)
        web.rightMouseDown(with: event)
        for _ in 0..<50 where MenuSpy.menus.isEmpty { try? await Task.sleep(for: .milliseconds(100)) }
        let menu = try #require(MenuSpy.menus.last)
        web.willOpenMenu(menu, with: event)
        return (store, web, menu, reported)
    }

    private func firstTwo(_ menu: NSMenu) -> [String] {
        menu.items.prefix(2).map { "\($0.identifier?.rawValue ?? "") \($0.title)" }
    }

    @Test func anImageInsideALinkOpensTheLinkFirst() async throws {
        let html = """
        <html><body style="margin:0"><a href="https://elio.test/photo"><img width="300" height="50" style="display:block"
        src="data:image/gif;base64,R0lGODlhAQABAIAAAP///wAAACH5BAEAAAAALAAAAAABAAEAAAICRAEAOw=="></a></body></html>
        """
        let (_, _, menu, reported) = try await rightClick(html, ready: "document.images[0]?.complete === true")
        #expect(reported?.absoluteString == "https://elio.test/photo")
        #expect(firstTwo(menu) == ["\(PageWebView.openLinkItem) Ouvrir le lien dans un nouvel onglet", "\(PageWebView.besideItem) Ouvrir le lien en vue partagée"])
        #expect(menu.items.contains { $0.identifier?.rawValue == "WKMenuItemIdentifierCopyImage" })
        #expect(menu.items.filter { $0.title == "Ouvrir le lien dans un nouvel onglet" }.count == 1)
    }

    @Test func aLinkUnderAnOverlayStillOpensInANewFil() async throws {
        let html = """
        <html><body style="margin:0"><div style="position:relative;width:300px;height:50px">
        <a href="https://elio.test/under" style="display:block;width:300px;height:50px">under</a>
        <div style="position:absolute;inset:0;background:rgba(0,0,0,.1)"></div></div></body></html>
        """
        let (store, web, menu, reported) = try await rightClick(html, ready: "document.links.length === 1")
        #expect(reported?.absoluteString == "https://elio.test/under")
        #expect(!menu.items.contains { $0.identifier?.rawValue == PageWebView.openLinkItem })
        #expect(firstTwo(menu) == ["\(PageWebView.newFilItem) Ouvrir le lien dans un nouvel onglet", "\(PageWebView.besideItem) Ouvrir le lien en vue partagée"])
        let before = store.fils.count
        menu.performActionForItem(at: 0)
        #expect(store.fils.count == before + 1)
        #expect(store.fils.contains { $0.currentURL?.absoluteString == "https://elio.test/under" })
        #expect(web.url?.absoluteString == "https://elio.test/")
    }

    @Test func openingALinkBesideFromTheRealMenuOpensItBeside() async throws {
        let (store, web, menu, _) = try await rightClick(Self.page, ready: "document.links.length === 1")
        var beside: [URL] = []
        store.sessions.values.first { $0.webView === web }?.onOpenBeside = { beside.append($0) }
        let item = try #require(menu.items.first { $0.identifier?.rawValue == PageWebView.besideItem })
        menu.performActionForItem(at: menu.index(of: item))
        for _ in 0..<50 where beside.isEmpty { try? await Task.sleep(for: .milliseconds(100)) }
        #expect(beside.map(\.absoluteString) == ["https://elio.test/linked"])
        #expect(web.url?.absoluteString == "https://elio.test/")
    }

    @Test func anAriaLinkWithAnAddressOpensInANewFil() async throws {
        let html = """
        <html><body style="margin:0"><div role="link" data-href="/aria" onclick="location = this.dataset.href"
        style="width:300px;height:50px">aria</div></body></html>
        """
        let (_, _, menu, reported) = try await rightClick(html, ready: "!!document.querySelector('[role=link]')")
        #expect(reported?.absoluteString == "https://elio.test/aria")
        #expect(firstTwo(menu) == ["\(PageWebView.newFilItem) Ouvrir le lien dans un nouvel onglet", "\(PageWebView.besideItem) Ouvrir le lien en vue partagée"])
    }

    @Test func plainTextOffersNoLink() async throws {
        let html = "<html><body style=\"margin:0\"><p style=\"width:300px;height:50px;margin:0\">texte</p></body></html>"
        let (_, _, menu, reported) = try await rightClick(html, ready: "!!document.querySelector('p')")
        #expect(reported == nil)
        #expect(!menu.items.contains { [PageWebView.newFilItem, PageWebView.besideItem, PageWebView.openLinkItem].contains($0.identifier?.rawValue) })
    }
}
