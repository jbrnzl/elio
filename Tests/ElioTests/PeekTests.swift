import AppKit
import Foundation
import SwiftUI
import Testing
import WebKit
@testable import Elio

@MainActor
struct LinkPolicyTests {
    private let mail = URL(string: "https://mail.google.com/mail/u/0/")!

    private func target(_ url: String, home: URL? = URL(string: "https://mail.google.com/mail/u/0/"), current: URL? = nil,
                        modifiers: NSEvent.ModifierFlags = [], newWindow: Bool = false) -> LinkPolicy.Target {
        LinkPolicy.target(pinHome: home, current: current, url: URL(string: url)!, modifiers: modifiers, isNewWindow: newWindow)
    }

    @Test func sameSiteStaysInThePin() {
        #expect(target("https://mail.google.com/mail/u/0/#inbox/123") == .stay)
        #expect(target("https://accounts.google.com/signin") == .stay)
    }

    @Test func otherSitePeeks() {
        #expect(target("https://www.lemonde.fr/article") == .peek)
        #expect(target("https://google.co.uk/") == .peek)
    }

    @Test func newWindowFromAPinPeeksEvenOnItsOwnSite() {
        #expect(target("https://mail.google.com/attachment", newWindow: true) == .peek)
    }

    @Test func modifiersKeepTheirBehaviour() {
        #expect(target("https://www.lemonde.fr/", modifiers: .command) == .newFil)
        #expect(target("https://www.lemonde.fr/", modifiers: [.command, .option]) == .beside)
        #expect(target("https://www.lemonde.fr/", home: nil, modifiers: .command) == .newFil)
    }

    @Test func threadsAndNonWebLinksStay() {
        #expect(target("https://www.lemonde.fr/", home: nil) == .stay)
        #expect(target("https://www.lemonde.fr/", home: nil, newWindow: true) == .stay)
        #expect(target("mailto:someone@example.com") == .stay)
    }

    @Test func thePageTheUserIsOnCountsAsThePinsSite() {
        #expect(target("https://login.microsoftonline.com/next", current: URL(string: "https://login.microsoftonline.com/start")) == .stay)
    }

    // What ad scripts do on every click: a window opened by script, or by a click the page made up.
    @Test func aWindowThePageOpensByItselfToAnotherSiteIsUnasked() {
        let page = URL(string: "https://films.example.com/watch")
        let ad = URL(string: "https://ads.example.net/pop")
        #expect(LinkPolicy.opensUnasked(type: .other, button: 0, from: page, to: ad))
        #expect(LinkPolicy.opensUnasked(type: .linkActivated, button: 0, from: page, to: ad))
        #expect(!LinkPolicy.opensUnasked(type: .linkActivated, button: 1, from: page, to: ad))
        #expect(!LinkPolicy.opensUnasked(type: .other, button: 0, from: page, to: URL(string: "https://www.example.com/help")))
        #expect(LinkPolicy.opensUnasked(type: .other, button: 0, from: page, to: URL(string: "about:blank")))
        #expect(LinkPolicy.opensUnasked(type: .other, button: 0, from: page, to: nil))
        #expect(!LinkPolicy.opensUnasked(type: .formSubmitted, button: 1, from: page, to: ad))
        #expect(LinkPolicy.opensUnasked(type: .formSubmitted, button: 0, from: page, to: ad))
    }

    @Test func aWindowGoingWhereTheClickedLinkSaidIsAsked() {
        let link = URL(string: "https://www.other.example/article")
        #expect(LinkPolicy.isClicked(URL(string: "https://other.example/article?ref=x"), clicked: link))
        #expect(!LinkPolicy.isClicked(URL(string: "https://ads.example.net/pop"), clicked: link))
        #expect(!LinkPolicy.isClicked(URL(string: "https://other.example/"), clicked: nil))
        #expect(!LinkPolicy.isClicked(nil, clicked: link))
    }

    @Test func registrableDomains() {
        #expect(LinkPolicy.site(of: URL(string: "https://news.bbc.co.uk/x")!) == "bbc.co.uk")
        #expect(LinkPolicy.site(of: URL(string: "https://app.notion.so/")!) == "notion.so")
        #expect(LinkPolicy.site(of: URL(string: "http://127.0.0.1:8080/")!) == "127.0.0.1")
        #expect(LinkPolicy.site(of: URL(string: "http://localhost:8080/")!) == "localhost")
    }
}

@MainActor
struct PeekStoreTests {
    private func store() -> (Store, Fil) {
        let store = Store(folder: FileManager.default.temporaryDirectory.appending(path: "ElioTests-missing-\(UUID().uuidString)"), live: false)
        let space = Space(name: "Perso")
        var pin = Fil(title: "Mail", spaceID: space.id, homeURL: URL(string: "https://mail.example.com"))
        pin.kind = .pin
        store.spaces = [space]
        store.fils = [pin]
        store.activeSpaceID = space.id
        store.activeID = pin.id
        return (store, pin)
    }

    private func openPeek(in store: Store, from pin: Fil) {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        store.peek = Peek(session: FilSession(filID: UUID(), configuration: configuration), sourceID: pin.id)
    }

    @Test func pinsKnowTheirHome() {
        let (store, pin) = store()
        #expect(store.pinHome(of: pin.id) == URL(string: "https://mail.example.com"))
        store.fils[0].kind = .thread
        #expect(store.pinHome(of: pin.id) == nil)
    }

    @Test func promotingMovesTheLivePageIntoANewFil() {
        let (store, pin) = store()
        openPeek(in: store, from: pin)
        let peek = try! #require(store.peek)
        #expect(peek.sourceID == pin.id)
        let webView = peek.session.webView

        store.promotePeek()
        #expect(store.peek == nil)
        #expect(store.fils.map(\.id) == [pin.id, peek.session.filID])
        #expect(store.activeID == peek.session.filID)
        #expect(store.sessions[peek.session.filID]?.webView === webView)
        #expect(store.fils[1].kind == .thread && store.fils[1].spaceID == pin.spaceID)
    }

    @Test func aPromotedFilPinnedLaterKeepsItsLinksInPeeks() throws {
        let (store, pin) = store()
        store.library.configurations[nil] = {
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .nonPersistent()
            return configuration
        }()
        store.openPeek(URL(string: "about:blank")!, from: pin.id)
        let session = try #require(store.peek?.session)
        store.promotePeek()
        let index = try #require(store.fils.firstIndex { $0.id == session.filID })
        store.fils[index].kind = .pin
        store.fils[index].homeURL = URL(string: "https://news.example.com")
        #expect(session.pinHome() == URL(string: "https://news.example.com"))
        session.onPeek?(URL(string: "https://other.example.org")!)
        #expect(store.peek?.sourceID == session.filID)
    }

    @Test func backAndForwardFollowThePeekWhileItIsOpen() async throws {
        let (store, pin) = store()
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let page = FilSession(filID: pin.id, configuration: configuration)
        store.sessions[pin.id] = page
        #expect(store.navigatedSession === page)

        let peekSession = FilSession(filID: UUID(), configuration: configuration)
        store.peek = Peek(session: peekSession, sourceID: pin.id)
        #expect(store.navigatedSession === peekSession)
        let folder = FileManager.default.temporaryDirectory.appending(path: "ElioPeekHistory-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let one = folder.appending(path: "one.html"), two = folder.appending(path: "two.html")
        try Data("<p>one</p>".utf8).write(to: one)
        try Data("<p>two</p>".utf8).write(to: two)
        peekSession.webView.loadFileURL(one, allowingReadAccessTo: folder)
        try await waitUntil { peekSession.webView.url?.lastPathComponent == "one.html" && !peekSession.webView.isLoading }
        peekSession.webView.loadFileURL(two, allowingReadAccessTo: folder)
        try await waitUntil { peekSession.canGoBack }
        #expect(!page.canGoBack)

        store.navigatedSession?.webView.goBack()
        try await waitUntil { peekSession.canGoForward }
        #expect(peekSession.webView.url?.lastPathComponent == "one.html")

        store.closePeek()
        #expect(store.navigatedSession === page)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<100 where !condition() { try await Task.sleep(for: .milliseconds(50)) }
        #expect(condition())
    }

    @Test func closingDropsThePeek() {
        let (store, pin) = store()
        openPeek(in: store, from: pin)
        store.closePeek()
        #expect(store.peek == nil)
        #expect(store.fils.count == 1)
        #expect(store.activeID == pin.id)
    }

    // Lays the peek out offscreen; ELIO_PEEK_RENDER=<path> also writes the picture there.
    @Test func peekRendersOffscreen() throws {
        let (store, pin) = store()
        openPeek(in: store, from: pin)
        let peek = try #require(store.peek)
        let host = NSHostingView(rootView: PeekView(peek: peek).environment(store).frame(width: 1000, height: 700))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 700), styleMask: [.borderless], backing: .buffered, defer: true)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let web = peek.session.webView
        #expect(web.superview != nil)
        let frame = web.convert(web.bounds, to: host)
        #expect(abs(frame.width - 800) <= 1)
        #expect(frame.midX == 500)
        if let path = ProcessInfo.processInfo.environment["ELIO_PEEK_RENDER"], let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }
    }
}

// SwiftUI still updates the peek's host after the new fil's host took the page: the page must stay in the window.
@MainActor
struct PeekPromoteWindowTests {
    @Test func thePromotedPageStaysInTheWindow() async throws {
        let store = Store(folder: FileManager.default.temporaryDirectory.appending(path: "ElioTests-missing-\(UUID().uuidString)"), live: false)
        let space = Space(name: "Perso")
        var pin = Fil(title: "Mail", spaceID: space.id, homeURL: URL(string: "https://mail.example.com"))
        pin.kind = .pin
        store.spaces = [space]
        store.fils = [pin]
        store.activeSpaceID = space.id
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        store.sessions[pin.id] = FilSession(filID: pin.id, configuration: configuration)
        store.awake.insert(pin.id)
        store.library.register(store)
        store.activeID = pin.id
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 700),
                              styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: RootView().environment(store))
        func settle() async throws {
            for _ in 0..<4 {
                window.contentView!.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(100))
            }
        }
        try await settle()
        let session = FilSession(filID: UUID(), configuration: configuration)
        store.peek = Peek(session: session, sourceID: pin.id)
        try await settle()
        let web = session.webView
        #expect(web.window === window)

        store.promotePeek()
        try await settle()
        #expect(web.window === window)
        #expect(web.frame == web.superview?.bounds)
        #expect(web.layer?.cornerRadius != 9)
    }
}
