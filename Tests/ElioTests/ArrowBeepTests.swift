import AppKit
import Testing
import WebKit
@testable import Elio

// A key the page leaves unhandled comes back through the window, and an unhandled keyDown: at its end is the system beep.
@MainActor
@Suite(.serialized)
struct ArrowBeepTests {
    final class BeepCountingWindow: NSWindow {
        var beeps = 0
        override var canBecomeKey: Bool { true }
        override func noResponder(for eventSelector: Selector) { beeps += 1 }
    }

    private func page(_ html: String) async throws -> (BeepCountingWindow, PageWebView) {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let page = PageWebView(frame: NSRect(x: 0, y: 0, width: 400, height: 300), configuration: configuration)
        let window = BeepCountingWindow(contentRect: NSRect(x: -20000, y: -20000, width: 400, height: 300), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(page)
        page.loadHTMLString(html, baseURL: nil)
        for _ in 0..<50 where page.isLoading || page.url == nil { try await Task.sleep(for: .milliseconds(100)) }
        // WebKit only answers key events in a window that can be key, here far off screen.
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(page)
        try await Task.sleep(for: .milliseconds(300))
        return (window, page)
    }

    private func press(_ code: UInt16, _ character: Int, _ flags: NSEvent.ModifierFlags = [], asKeyEquivalent: Bool = false, in window: NSWindow) async throws {
        let text = String(UnicodeScalar(UInt32(character))!)
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                         windowNumber: window.windowNumber, context: nil, characters: text,
                                         charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!
            // In an active app AppKit offers a key to the key window as a key equivalent first, and WebKit takes it there.
            if type == .keyDown, asKeyEquivalent, window.performKeyEquivalent(with: event) { continue }
            window.sendEvent(event)
        }
        try await Task.sleep(for: .milliseconds(400))
    }

    @Test func arrowsAPageCannotUseDoNotBeep() async throws {
        let (window, page) = try await page("<body style='overflow:hidden'><script>let seen=0;addEventListener('keydown',()=>seen++)</script></body>")
        try await press(124, NSRightArrowFunctionKey, in: window)
        try await press(123, NSLeftArrowFunctionKey, in: window)
        try await press(125, NSDownArrowFunctionKey, .command, in: window)
        #expect(try await page.evaluateJavaScript("seen") as? Int == 3)
        #expect(window.beeps == 0)
        window.close()
    }

    @Test func arrowsTakenAsKeyEquivalentsDoNotBeep() async throws {
        let (window, page) = try await page("<body style='overflow:hidden'><script>let seen=0;addEventListener('keydown',()=>seen++)</script></body>")
        try await press(124, NSRightArrowFunctionKey, [.function, .numericPad], asKeyEquivalent: true, in: window)
        try await press(123, NSLeftArrowFunctionKey, [.function, .numericPad], asKeyEquivalent: true, in: window)
        try await press(53, 0x1B, asKeyEquivalent: true, in: window)
        #expect(try await page.evaluateJavaScript("seen") as? Int == 3)
        #expect(window.beeps == 0)
        window.close()
    }

    @Test func lettersAPageIgnoresDoNotBeep() async throws {
        let (window, _) = try await page("<body style='overflow:hidden'></body>")
        try await press(0, Int(Character("a").asciiValue!), in: window)
        try await press(0, Int(Character("A").asciiValue!), .shift, in: window)
        #expect(window.beeps == 0)
        window.close()
    }

    @Test func unknownShortcutsStillBeep() async throws {
        let (window, _) = try await page("<body style='overflow:hidden'></body>")
        try await press(38, Int(Character("j").asciiValue!), .command, in: window)
        try await press(38, Int(Character("j").asciiValue!), .command, asKeyEquivalent: true, in: window)
        #expect(window.beeps == 2)
        window.close()
    }
}
