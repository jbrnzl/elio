import AppKit
import Testing
import WebKit
@testable import Elio

@MainActor
@Suite(.serialized)
struct CoucheFocusTests {
    private static let greedyPage = """
    <input id="i" autofocus>
    <script>
      const i = document.getElementById('i');
      i.addEventListener('blur', () => setTimeout(() => i.focus(), 0));
      setInterval(() => { if (document.activeElement !== i) i.focus(); }, 30);
    </script>
    """

    // Never shown: the window is only there so the views have a responder chain.
    private func setUp(coucheOpen: @escaping () -> Bool) async throws -> (NSWindow, NSTextField, PageWebView) {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let page = PageWebView(frame: NSRect(x: 0, y: 0, width: 400, height: 250), configuration: configuration)
        page.refusesFocus = coucheOpen
        let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 400, height: 300), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let field = NSTextField(frame: NSRect(x: 0, y: 260, width: 400, height: 24))
        window.contentView?.addSubview(page)
        window.contentView?.addSubview(field)
        field.nextKeyView = page
        page.nextKeyView = field
        page.loadHTMLString(Self.greedyPage, baseURL: nil)
        for _ in 0..<50 where page.isLoading || page.url == nil { try await Task.sleep(for: .milliseconds(100)) }
        return (window, field, page)
    }

    private func pageHolds(_ window: NSWindow, _ page: NSView) -> Bool {
        guard let view = window.firstResponder as? NSView else { return false }
        return view === page || view.isDescendant(of: page)
    }

    @Test func openCoucheKeepsTheKeyboard() async throws {
        var open = false
        let (window, field, page) = try await setUp { open }
        #expect(window.makeFirstResponder(page))
        open = true
        window.makeFirstResponder(field)
        var refused = 0
        page.onRefusedFocus = { refused += 1 }
        window.makeFirstResponder(page)
        #expect(!pageHolds(window, page))
        // The page asks again through WebKit whenever it refocuses its input, so it can be refused more than once.
        for _ in 0..<50 where refused == 0 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(refused >= 1)
        window.selectKeyView(following: field)
        try await Task.sleep(for: .milliseconds(300))
        #expect(!pageHolds(window, page))
        window.close()
    }

    @Test func closedCoucheGivesThePageItsKeyboardBack() async throws {
        var open = true
        let (window, field, page) = try await setUp { open }
        window.makeFirstResponder(field)
        open = false
        #expect(window.makeFirstResponder(page))
        #expect(pageHolds(window, page))
        window.close()
    }
}
