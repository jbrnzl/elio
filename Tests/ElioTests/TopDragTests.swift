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

    private func settle() async throws {
        for _ in 0..<3 {
            window.contentView!.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(250))
        }
    }

    private var band: CGFloat { window.contentView!.bounds.height - window.contentLayoutRect.height }

    // Every point over the page, inside the title bar's band, that would move the window.
    private func movers() -> [CGPoint] {
        let content = window.contentView!
        let frame = content.superview!
        let web = store.activeSession!.webView
        let page = web.convert(web.bounds, to: content).insetBy(dx: 1, dy: 1)
        var found: [CGPoint] = []
        for y in stride(from: page.maxY, to: max(page.minY, content.bounds.height - band), by: -2) {
            for x in stride(from: page.minX, to: page.maxX, by: 4) {
                // The frame view itself is the window's own resize corner.
                if let hit = frame.hitTest(frame.convert(NSPoint(x: x, y: y), from: content)), hit !== frame, hit.mouseDownCanMoveWindow {
                    found.append(CGPoint(x: x, y: content.bounds.height - y))
                }
            }
        }
        return found
    }

    @Test func theTitleBarBandCoversTheTopOfThePage() {
        #expect(band >= 28)
    }

    @Test func theAddressBarDoesNotMoveTheWindow() async throws {
        store.pointerNearBottom = true
        try await settle()
        #expect(store.dockShown)
        #expect(movers().isEmpty)
    }

    @Test func theHiddenBarLeavesThePageToThePage() async throws {
        store.pointerNearBottom = false
        try await settle()
        #expect(!store.dockShown)
        #expect(movers().isEmpty)
        let height = window.contentView!.bounds.height
        let beside = window.contentView!.hitTest(NSPoint(x: store.sidebarWidth + 40, y: height - 30))
        #expect(beside is WKWebView)
    }

    @Test func theStripAboveThePageStillMovesTheWindow() {
        let height = window.contentView!.bounds.height
        let hit = window.contentView!.hitTest(NSPoint(x: 600, y: height - 4))
        #expect(hit?.mouseDownCanMoveWindow == true)
    }
}
