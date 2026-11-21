import AppKit
import SwiftUI
import Testing
import WebKit
@testable import Elio

private final class FullscreenWebView: WKWebView {
    var state = FullscreenState.notInFullscreen {
        willSet { willChangeValue(forKey: "fullscreenState") }
        didSet { didChangeValue(forKey: "fullscreenState") }
    }
    override var fullscreenState: FullscreenState { state }

    // What WebKit does on entering: the page moves into its own window.
    func enter(_ window: NSView) {
        removeFromSuperview()
        window.addSubview(self)
        state = .inFullscreen
    }
}

@Observable @MainActor
private final class Shown {
    var page = true
}

private struct Page: View {
    let shown: Shown
    let webView: WKWebView
    var body: some View {
        ZStack {
            Color.clear
            if shown.page { WebContainer(webView: webView) }
        }
        .frame(width: 800, height: 600)
    }
}

@MainActor
struct FullscreenHostTests {
    @Test func aHostMadeDuringFullscreenWaitsForTheExit() {
        let webView = FullscreenWebView(), fullscreen = NSView()
        webView.enter(fullscreen)
        let host = PageHost(webView)
        #expect(webView.superview === fullscreen)
        webView.state = .notInFullscreen
        #expect(webView.superview === host)
    }

    @Test func theBarInsetGoesInFullscreenAndComesBackAfter() {
        let webView = FullscreenWebView(), fullscreen = NSView()
        let host = PageHost(webView)
        host.topInset = 52
        host.cornerRadius = 12
        host.adopt()
        #expect(webView.obscuredContentInsets.top == 52)
        webView.enter(fullscreen)
        #expect(webView.obscuredContentInsets.top == 0)
        #expect(webView.layer?.cornerRadius == 0)
        webView.state = .notInFullscreen
        #expect(webView.obscuredContentInsets.top == 52)
        #expect(webView.layer?.cornerRadius == 12)
    }

    @Test func aDismantledHostNeverTakesThePageBack() {
        let webView = FullscreenWebView(), fullscreen = NSView()
        let host = PageHost(webView)
        host.release()
        webView.enter(fullscreen)
        webView.state = .notInFullscreen
        #expect(webView.superview === fullscreen)
    }

    @Test func switchingAwayAndBackLeavesTheFullscreenPageAlone() {
        let webView = FullscreenWebView(), shown = Shown()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let hosting = NSHostingView(rootView: Page(shown: shown, webView: webView))
        window.contentView = hosting
        func settle() {
            for _ in 0..<5 { RunLoop.main.run(until: .now + 0.02); hosting.layoutSubtreeIfNeeded() }
        }
        settle()
        #expect(webView.window === window)

        let fullscreen = NSView()
        webView.enter(fullscreen)
        shown.page = false
        settle()
        shown.page = true
        settle()
        #expect(webView.superview === fullscreen)

        webView.state = .notInFullscreen
        settle()
        #expect(webView.window === window)
        #expect(webView.frame.size == CGSize(width: 800, height: 600))
    }
}

@MainActor
struct PageHostOwnerTests {
    private func window() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        return window
    }

    @Test func anOlderHostNeverTakesThePageFromANewerOne() {
        let webView = WKWebView()
        let old = PageHost(webView), new = PageHost(webView)
        #expect(webView.superview === new)
        old.adopt()
        #expect(webView.superview === new)
    }

    @Test func theOlderHostTakesThePageBackWhenTheNewerOneLeavesTheWindow() {
        let webView = WKWebView(), content = window().contentView!
        let old = PageHost(webView)
        content.addSubview(old)
        let new = PageHost(webView)
        content.addSubview(new)
        #expect(webView.superview === new)
        new.removeFromSuperview()
        #expect(webView.superview === old)
    }

    @Test func theOlderHostTakesThePageBackWhenTheNewerOneIsDismantled() {
        let webView = WKWebView(), content = window().contentView!
        let old = PageHost(webView)
        content.addSubview(old)
        let new = PageHost(webView)
        content.addSubview(new)
        new.release()
        #expect(webView.superview === old)
    }

    @Test func aNewHostOutsideAnyWindowWaitsUntilItIsShown() {
        let webView = WKWebView(), content = window().contentView!
        let old = PageHost(webView)
        content.addSubview(old)
        let new = PageHost(webView)
        #expect(webView.superview === old)
        content.addSubview(new)
        #expect(webView.superview === new)
    }
}
