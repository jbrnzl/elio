import AppKit
import Testing
import WebKit
@testable import Elio

// Real mouse events on a page that is never shown: a link the user clicks, and a page that opens windows on every click.
@MainActor
struct UnaskedWindowTests {
    let session: FilSession
    let window: NSWindow
    var peeked: [String] { peeks.urls }
    var refused: [String] { refusals.urls }
    private let peeks = Seen()
    private let refusals = Seen()

    final class Seen { var urls: [String] = [] }

    init() async {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        session = FilSession(filID: UUID(), configuration: configuration)
        session.webView.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        window = NSWindow(contentRect: session.webView.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = session.webView
        session.pinHome = { URL(string: "https://films.test/") }
        session.onPeek = { [peeks] in peeks.urls.append($0.absoluteString) }
        session.onUnaskedWindow = { [refusals] url, _ in refusals.urls.append(url.absoluteString) }
        session.webView.loadHTMLString("""
        <!doctype html><body style="margin:0">
        <a href="https://other.test/page" target="_blank" style="display:block;width:400px;height:100px">link</a>
        <div style="width:400px;height:100px" onclick="window.open('https://ads.test/pop')">player</div>
        <div style="width:400px;height:100px"
             onclick="const a = document.createElement('a'); a.href = 'https://ads.test/fake'; a.target = '_blank'; document.body.appendChild(a); a.click()">player</div>
        """, baseURL: URL(string: "https://films.test/watch"))
        for _ in 0..<100 {
            if (try? await session.webView.evaluateJavaScript("document.readyState == 'complete' && document.querySelectorAll('div').length == 2")) as? Bool == true { break }
            try? await Task.sleep(for: .milliseconds(100))
        }
        try? await Task.sleep(for: .milliseconds(300))
    }

    // Clicks until the page has asked for its window: a loaded machine answers late, or drops a click made up for a page nobody sees.
    private func click(y: CGFloat) async throws {
        let before = peeked.count + refused.count
        for _ in 0..<3 where peeked.count + refused.count == before {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try #require(NSEvent.mouseEvent(with: type, location: NSPoint(x: 200, y: 300 - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                            windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
                if type == .leftMouseDown { session.webView.mouseDown(with: event) } else { session.webView.mouseUp(with: event) }
                try await Task.sleep(for: .milliseconds(80))
            }
            for _ in 0..<40 where peeked.count + refused.count == before { try await Task.sleep(for: .milliseconds(100)) }
        }
    }

    @Test func aClickedLinkStillOpensItsPreview() async throws {
        try await click(y: 50)
        #expect(Set(peeked) == ["https://other.test/page"])
        #expect(refused.isEmpty)
    }

    @Test func aWindowOpenedOnAClickOfThePlayerIsRefused() async throws {
        try await click(y: 150)
        try await click(y: 250)
        #expect(peeked.isEmpty)
        #expect(Set(refused) == ["https://ads.test/pop", "https://ads.test/fake"])
        #expect(session.webView.url?.absoluteString == "https://films.test/watch")
    }
}
