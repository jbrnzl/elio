import AppKit
import Testing
import VisionKit
import WebKit
@testable import Elio

@MainActor
struct LiveTextOverlayTests {
    private func page() -> (NSWindow, PageWebView) {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let page = PageWebView(frame: NSRect(x: 0, y: 0, width: 400, height: 300), configuration: configuration)
        let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 400, height: 300), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(page)
        return (window, page)
    }

    @Test func theLiveTextLayerNeverTakesTheClicks() throws {
        let (window, page) = page()
        defer { window.close() }
        let type = try #require(NSClassFromString("VKCImageAnalysisOverlayView") as? NSView.Type)
        let overlay = type.init(frame: page.bounds)
        page.addSubview(overlay)
        #expect(overlay.isHidden)
        let center = page.convert(NSPoint(x: page.bounds.midX, y: page.bounds.midY), to: nil)
        let hit = try #require(window.contentView?.hitTest(window.contentView!.convert(center, from: nil)))
        #expect(hit !== overlay && !hit.isDescendant(of: overlay))
        #expect(hit.isDescendant(of: page))
    }

    @Test func otherViewsStayVisible() {
        let (window, page) = page()
        defer { window.close() }
        let view = NSView(frame: page.bounds)
        page.addSubview(view)
        #expect(!view.isHidden)
    }
}
