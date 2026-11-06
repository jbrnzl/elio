import AppKit
import Foundation
import Testing
import WebKit
@testable import Elio

@MainActor
@Suite(.serialized)
struct FaviconTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "ElioTests-favicons-\(UUID().uuidString)", directoryHint: .isDirectory)

    final class Waiter: NSObject, WKNavigationDelegate {
        var done: CheckedContinuation<Void, Never>?
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { done?.resume(); done = nil }
    }

    private func svg(_ size: Int) -> String {
        let markup = #"<svg xmlns="http://www.w3.org/2000/svg" width="\#(size)" height="\#(size)"><rect width="\#(size)" height="\#(size)" fill="red"/></svg>"#
        return "data:image/svg+xml;base64," + Data(markup.utf8).base64EncodedString()
    }

    private func page(_ head: String, host: String) async -> (WKWebView, Waiter) {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .init(x: 0, y: 0, width: 300, height: 200), configuration: configuration)
        let waiter = Waiter()
        webView.navigationDelegate = waiter
        await withCheckedContinuation { continuation in
            waiter.done = continuation
            webView.loadHTMLString("<head>\(head)</head><p>page</p>", baseURL: URL(string: "https://\(host)/"))
        }
        return (webView, waiter)
    }

    @Test func iconNeverGoesToTheNextPage() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let favicons = Favicons(folder: folder)
        let (webView, waiter) = await page(#"<link rel="icon" href="\#(svg(32))">"#, host: "a.test")
        let finished = try #require(webView.url)
        webView.load(URLRequest(url: URL(string: "https://b.invalid/")!))
        await favicons.harvest(from: webView, expecting: finished)
        #expect(favicons.images["b.invalid"] == nil)
        #expect(!FileManager.default.fileExists(atPath: folder.appending(path: "b.invalid.page.icon").path))
        _ = waiter
    }

    @Test func nothingIsStoredWhenAnotherPageIsShown() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let favicons = Favicons(folder: folder)
        let (webView, waiter) = await page(#"<link rel="icon" href="\#(svg(32))">"#, host: "other.test")
        await favicons.harvest(from: webView, expecting: URL(string: "https://expected.test/")!)
        #expect(favicons.images.isEmpty)
        _ = waiter
    }

    @Test func largestDeclaredIconWins() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let favicons = Favicons(folder: folder)
        let head = #"<link rel="icon" sizes="16x16" href="\#(svg(16))"><link rel="apple-touch-icon" href="\#(svg(180))"><link rel="icon" sizes="64x64" href="\#(svg(64))">"#
        let (webView, waiter) = await page(head, host: "c.test")
        await favicons.harvest(from: webView, expecting: try #require(webView.url))
        #expect(favicons.images["c.test"]?.size.width == 64)
        _ = waiter
    }

    @Test func pageIconReplacesAGuessAndIsKeptAWeek() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let guess = Data(#"<svg xmlns="http://www.w3.org/2000/svg" width="8" height="8"/>"#.utf8)
        try guess.write(to: folder.appending(path: "d.test.icon"))
        let favicons = Favicons(folder: folder)
        let (webView, waiter) = await page(#"<link rel="icon" href="\#(svg(48))">"#, host: "d.test")
        await favicons.harvest(from: webView, expecting: try #require(webView.url))
        #expect(favicons.images["d.test"]?.size.width == 48)
        #expect(FileManager.default.fileExists(atPath: folder.appending(path: "d.test.page.icon").path))
        let again = await page(#"<link rel="icon" href="\#(svg(20))">"#, host: "d.test")
        await favicons.harvest(from: again.0, expecting: try #require(again.0.url))
        #expect(favicons.images["d.test"]?.size.width == 48)
        _ = waiter
    }
}
