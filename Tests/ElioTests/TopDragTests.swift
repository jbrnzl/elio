import AppKit
import SwiftUI
import Testing
import WebKit
@testable import Elio

// The title bar's drag band covers the top of the page: nothing there may move the window when dragged.
@MainActor
struct TopDragTests {
    let store: Store
    let window: NSWindow

    init() async throws {
        store = Store(folder: FileManager.default.temporaryDirectory.appending(path: "ElioTests-missing-\(UUID().uuidString)"), live: false)
        // Read from the test process's preferences otherwise, where only an earlier test may have set it.
        store.sidebarPinned = true
        store.barPlace = .page
        let space = Space(name: "Perso", emoji: "🪐")
        let fil = Fil(title: "Recherche", currentURL: nil, spaceID: space.id)
        store.spaces = [space]
        store.fils = [fil]
        store.activeSpaceID = space.id
        // A ready-made page, so nothing reaches the keychain the real configuration uses.
        store.sessions[fil.id] = FilSession(filID: fil.id, configuration: WKWebViewConfiguration())
        store.awake.insert(fil.id)
        store.library.register(store)
        store.activeID = fil.id
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 700),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: true)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.contentView = NSHostingView(rootView: RootView().environment(store))
        try await settle()
    }

    // The window is never shown, so an animated layout may not have run its course when the test looks at it.
    private func change(_ body: () -> Void) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction, body)
    }

    private func settle() async throws {
        for _ in 0..<3 {
            window.contentView!.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(250))
        }
    }

    private var band: CGFloat { window.contentView!.bounds.height - window.contentLayoutRect.height }

    private var bar: CGFloat { store.dockShown ? TopDock.height : TopDock.compactHeight }

    // Every point over the page below the bar, inside the title bar's band, that would move the window.
    private func movers() -> [CGPoint] {
        let content = window.contentView!
        let frame = content.superview!
        let web = store.activeSession!.webView
        let page = web.convert(web.bounds, to: content).insetBy(dx: 1, dy: 1)
        var found: [CGPoint] = []
        for y in stride(from: page.maxY - bar, to: max(page.minY, content.bounds.height - band), by: -2) {
            for x in stride(from: page.minX, to: page.maxX, by: 4) {
                // The frame view itself is the window's own resize corner.
                if let hit = frame.hitTest(frame.convert(NSPoint(x: x, y: y), from: content)), hit !== frame, hit.mouseDownCanMoveWindow {
                    found.append(CGPoint(x: x, y: content.bounds.height - y))
                }
            }
        }
        return found
    }

    // What AppKit tells the window server not to drag from, in the frame view's coordinates.
    private func covered() -> [CGRect] {
        typealias Region = @convention(c) (AnyObject, Selector, CGRect, Bool, Bool) -> OpaquePointer?
        typealias Enumerator = @convention(c) (OpaquePointer) -> OpaquePointer?
        typealias NextRect = @convention(c) (OpaquePointer) -> UnsafePointer<CGRect>?
        let frame = window.contentView!.superview!
        let selector = NSSelectorFromString("_regionForOpaqueDescendants:forMove:forUnderTitlebar:")
        let region = unsafeBitCast(frame.method(for: selector), to: Region.self)
        let library = dlopen(nil, RTLD_NOW)
        let enumerate = unsafeBitCast(dlsym(library, "CGSRegionEnumerator"), to: Enumerator.self)
        let next = unsafeBitCast(dlsym(library, "CGSNextRect"), to: NextRect.self)
        var rects: [CGRect] = []
        if let opaque = region(frame, selector, frame.bounds, true, true), let all = enumerate(opaque) {
            while let rect = next(all) { rects.append(rect.pointee) }
        }
        return rects
    }

    // Every point over a page below the bar, inside the title bar's band, that the window server would drag the window from.
    private func serverMovers() -> [CGPoint] {
        let frame = window.contentView!.superview!
        let covered = covered()
        var found: [CGPoint] = []
        for web in store.sessions.values.map(\.webView) where web.window === window {
            let page = web.convert(web.bounds, to: frame).insetBy(dx: 2, dy: 2)
            for y in stride(from: page.maxY - (store.splitPartner == nil ? bar : 0), to: max(page.minY, frame.bounds.height - band), by: -4) {
                for x in stride(from: page.minX, to: page.maxX, by: 8) where !covered.contains(where: { $0.contains(CGPoint(x: x, y: y)) }) {
                    found.append(CGPoint(x: x, y: frame.bounds.height - y))
                }
            }
        }
        return found
    }

    @Test(arguments: [true, false])
    func theWindowServerLeavesThePageAlone(pinned: Bool) async throws {
        change { store.sidebarPinned = pinned }
        try await settle()
        #expect(store.sidebarVisible == pinned)
        #expect(serverMovers().isEmpty)
    }

    @Test func theSidebarTopBandStillMovesTheWindow() {
        let frame = window.contentView!.superview!
        let page = frame.convert(store.activeSession!.webView.bounds, from: store.activeSession!.webView)
        let spot = CGPoint(x: 136, y: frame.bounds.height - 26)
        #expect(page.minX > spot.x)
        #expect(!covered().contains { $0.contains(spot) })
    }

    @Test(arguments: [true, false])
    func aColoredSpaceLeavesThePageAlone(pinned: Bool) async throws {
        store.spaces[0].theme = SpaceTheme(colors: [SpaceColor(red: 0.2, green: 0.4, blue: 0.9)], light: SpaceColor(red: 1, green: 1, blue: 1))
        change { store.sidebarPinned = pinned }
        try await settle()
        #expect(serverMovers().isEmpty)
    }

    @Test(arguments: [true, false])
    func bothSidesOfASplitLeaveThePageAlone(pinned: Bool) async throws {
        let other = Fil(title: "Autre", currentURL: nil, spaceID: store.spaces[0].id)
        store.fils.append(other)
        store.sessions[other.id] = FilSession(filID: other.id, configuration: WKWebViewConfiguration())
        store.awake.insert(other.id)
        change {
            store.sidebarPinned = pinned
            store.split = Split(otherID: other.id)
        }
        defer { store.split = nil }
        store.findVisible = true
        try await settle()
        #expect(store.splitPartner != nil)
        #expect(serverMovers().isEmpty)
    }

    @Test func theTitleBarBandCoversTheTopOfThePage() {
        #expect(band >= 28)
    }

    // The bar a view belongs to, from the AppKit host that holds it.
    private func bar(of view: NSView?) -> String {
        sequence(first: view, next: { $0?.superview }).compactMap { $0 }.map { String(reflecting: type(of: $0)) }.first { $0.contains("StaysPut") } ?? ""
    }

    @Test func theAddressFieldDoesNotMoveTheWindow() async throws {
        store.pointerNearBottom = true
        try await settle()
        #expect(store.dockShown)
        #expect(movers().isEmpty)
        let content = window.contentView!
        let web = store.activeSession!.webView
        let field = content.hitTest(NSPoint(x: web.convert(web.bounds, to: content).midX, y: content.bounds.height - TopDock.height / 2))
        #expect(field?.mouseDownCanMoveWindow == false)
        #expect(bar(of: field).contains("AddressPill"))
    }

    @Test func theHiddenBarLeavesThePageToThePage() async throws {
        change {
            store.pointerNearBottom = false
            store.scrolledAway = true
        }
        try await settle()
        #expect(!store.dockShown)
        #expect(movers().isEmpty)
        let height = window.contentView!.bounds.height
        let beside = window.contentView!.hitTest(NSPoint(x: store.sidebarWidth + 40, y: height - 30))
        #expect(beside is WKWebView)
        let web = store.activeSession!.webView
        let middle = web.convert(web.bounds, to: window.contentView!).midX
        #expect(bar(of: window.contentView!.hitTest(NSPoint(x: middle, y: height - TopDock.compactHeight / 2))).contains("CompactBar"))
        #expect(window.contentView!.hitTest(NSPoint(x: middle, y: height - TopDock.compactHeight - 6)) is WKWebView)
    }

    @Test func theSidebarEdgeResizesWithItsOwnCursor() throws {
        let content = window.contentView!
        let from = store.sidebarWidth
        defer { store.sidebarWidth = from }
        func mouse(_ type: NSEvent.EventType, x: CGFloat) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: content.bounds.height / 2), modifierFlags: [], timestamp: 0,
                                            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        let edge = try #require(content.hitTest(NSPoint(x: from - 3, y: content.bounds.height / 2)))
        #expect(!edge.mouseDownCanMoveWindow)
        NSCursor.arrow.set()
        edge.mouseMoved(with: try mouse(.mouseMoved, x: from - 3))
        #expect(NSCursor.current !== NSCursor.arrow)
        edge.mouseDown(with: try mouse(.leftMouseDown, x: from - 3))
        edge.mouseDragged(with: try mouse(.leftMouseDragged, x: from + 37))
        edge.mouseUp(with: try mouse(.leftMouseUp, x: from + 37))
        #expect(store.sidebarWidth == from + 40)
    }

    @Test func theEmptyPartOfTheBarStillMovesTheWindow() {
        let height = window.contentView!.bounds.height
        let hit = window.contentView!.hitTest(NSPoint(x: 600, y: height - 4))
        #expect(hit?.mouseDownCanMoveWindow == true)
    }
}
