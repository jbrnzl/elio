import AppKit
import Testing
import WebKit
@testable import Elio

@MainActor
@Suite(.serialized)
struct FindFieldFocusTests {
    // Never shown: the window is only there so the views have a responder chain.
    private func setUp() async throws -> (NSWindow, FindField.Field, PageWebView) {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let page = PageWebView(frame: NSRect(x: 0, y: 0, width: 400, height: 250), configuration: configuration)
        let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 400, height: 300), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(page)
        page.loadHTMLString("<p>Swift</p>", baseURL: nil)
        for _ in 0..<50 where page.isLoading || page.url == nil { try await Task.sleep(for: .milliseconds(100)) }
        #expect(window.makeFirstResponder(page))
        let field = FindField.Field(frame: NSRect(x: 0, y: 260, width: 200, height: 24))
        field.stringValue = "swift"
        return (window, field, page)
    }

    private func fieldHolds(_ window: NSWindow, _ field: NSTextField) -> Bool {
        (window.firstResponder as? NSTextView)?.delegate === field
    }

    @Test func appearingTakesTheKeyboardFromThePage() async throws {
        let (window, field, _) = try await setUp()
        window.contentView?.addSubview(field)
        #expect(fieldHolds(window, field))
        #expect(field.currentEditor()?.selectedRange == NSRange(location: 0, length: 5))
        field.currentEditor()?.selectedRange = NSRange(location: 5, length: 0)
        field.wantsFocus = true
        field.takeFocusIfWanted()
        #expect(field.currentEditor()?.selectedRange == NSRange(location: 0, length: 5))
        window.close()
    }

    @Test func anotherRequestTakesItBackAndSelectsTheQuery() async throws {
        let (window, field, page) = try await setUp()
        window.contentView?.addSubview(field)
        window.makeFirstResponder(page)
        field.wantsFocus = true
        field.takeFocusIfWanted()
        #expect(fieldHolds(window, field))
        #expect(field.currentEditor()?.selectedRange == NSRange(location: 0, length: 5))
        window.close()
    }
}
