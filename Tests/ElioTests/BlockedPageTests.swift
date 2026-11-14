import Foundation
import Testing
import WebKit
@testable import Elio

// A plain `||host^` rule blocks what a page loads from that host, never the page itself: `||t.co^` broke every X link.
@MainActor
@Suite(.serialized)
struct BlockedPageTests {
    final class Pages: NSObject, WKURLSchemeHandler {
        var requested: [String] = []
        func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
            let url = task.request.url!
            requested.append(url.absoluteString)
            let html = url.host() == "page.test" ? "<title>page</title><img src='elio-blocked://ads.test/pixel.png'>" : "<title>\(url.host() ?? "")</title>"
            task.didReceive(URLResponse(url: url, mimeType: "text/html", expectedContentLength: html.utf8.count, textEncodingName: "utf-8"))
            task.didReceive(Data(html.utf8))
            task.didFinish()
        }
        func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}
    }

    private let pages = Pages()
    private let folder = FileManager.default.temporaryDirectory.appending(path: "ElioTests-blocked-\(UUID().uuidString)", directoryHint: .isDirectory)

    private func session(allowing hosts: [String] = []) async throws -> FilSession {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = try #require(WKContentRuleListStore(url: folder))
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.setURLSchemeHandler(pages, forURLScheme: "elio-blocked")
        for chunk in FilterConverter.chunks(from: ["||ads.test^\n||evil.test^$document"]) {
            let json = hosts.isEmpty ? chunk.json : FilterConverter.appending(FilterConverter.allowRule(for: hosts), to: chunk.json)
            let list = try #require(try await store.compileContentRuleList(forIdentifier: chunk.id + UUID().uuidString, encodedContentRuleList: json))
            configuration.userContentController.add(list)
        }
        return FilSession(filID: UUID(), configuration: configuration)
    }

    private func settle(_ session: FilSession, until done: () -> Bool) async throws {
        for _ in 0..<50 where !done() { try await Task.sleep(for: .milliseconds(100)) }
        try await Task.sleep(for: .milliseconds(300))
    }

    @Test func plainHostRuleSparesThePageButNotWhatItLoads() async throws {
        let session = try await session()
        session.load(URL(string: "elio-blocked://ads.test/")!)
        try await settle(session) { session.webView.title == "ads.test" }
        #expect(session.webView.title == "ads.test")
        #expect(session.loadError == nil)

        session.load(URL(string: "elio-blocked://page.test/")!)
        try await settle(session) { session.webView.title == "page" }
        #expect(session.webView.title == "page")
        #expect(!pages.requested.contains("elio-blocked://ads.test/pixel.png"))
    }

    @Test func documentRuleStillBlocksAndShowsTheErrorPage() async throws {
        let session = try await session()
        session.load(URL(string: "elio-blocked://evil.test/")!)
        try await settle(session) { session.loadError != nil }
        #expect(session.loadError == LoadError(kind: .blocked, url: URL(string: "elio-blocked://evil.test/")!))
        #expect(!pages.requested.contains("elio-blocked://evil.test/"))
    }

    @Test func allowedSiteOpensDespiteADocumentRule() async throws {
        let session = try await session(allowing: ["evil.test"])
        session.load(URL(string: "elio-blocked://evil.test/")!)
        try await settle(session) { session.webView.title == "evil.test" }
        #expect(session.webView.title == "evil.test")
        #expect(session.loadError == nil)
    }
}
