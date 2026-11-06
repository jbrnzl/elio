import CryptoKit
import Foundation
import Testing
import WebKit
@testable import Elio

@MainActor
@Suite(.serialized)
struct SessionCookiesTests {
    private let file = FileManager.default.temporaryDirectory.appending(path: "ElioTests-cookies-\(UUID().uuidString).bin")
    private let key = SymmetricKey(size: .bits256)

    // A data store only keeps cookies once a web view uses it, as in the app.
    private func liveStore() -> (WKHTTPCookieStore, WKWebView) {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.loadHTMLString("<p>page</p>", baseURL: URL(string: "https://elio.test/"))
        return (configuration.websiteDataStore.httpCookieStore, webView)
    }

    private func cookie(_ name: String, expires: Date? = nil) throws -> HTTPCookie {
        var properties: [HTTPCookiePropertyKey: Any] = [.domain: "elio.test", .path: "/", .name: name, .value: "secret-\(name)", .secure: "TRUE"]
        if let expires { properties[.expires] = expires }
        return try #require(HTTPCookie(properties: properties))
    }

    @Test func sessionCookiesComeBackSealed() async throws {
        defer { try? FileManager.default.removeItem(at: file) }
        let (before, beforeView) = liveStore()
        let saver = SessionCookies(cookies: before, file: file, key: key)
        await saver.restored?.value
        await before.setCookie(try cookie("session"))
        await before.setCookie(try cookie("kept", expires: .now.addingTimeInterval(86_400)))
        await saver.save()
        let sealed = try Data(contentsOf: file)
        #expect(sealed.range(of: Data("secret-session".utf8)) == nil)

        let (after, afterView) = liveStore()
        await SessionCookies(cookies: after, file: file, key: key).restored?.value
        let names = await after.allCookies().map(\.name)
        #expect(names == ["session"])
        #expect(await after.allCookies().first?.value == "secret-session")
        _ = (beforeView, afterView)
    }

    @Test func anotherKeyRestoresNothing() async throws {
        defer { try? FileManager.default.removeItem(at: file) }
        let (before, beforeView) = liveStore()
        let saver = SessionCookies(cookies: before, file: file, key: key)
        await saver.restored?.value
        await before.setCookie(try cookie("session"))
        await saver.save()
        let (after, afterView) = liveStore()
        await SessionCookies(cookies: after, file: file, key: SymmetricKey(size: .bits256)).restored?.value
        #expect(await after.allCookies().isEmpty)
        _ = (beforeView, afterView)
    }

    @Test func savesShortlyAfterACookieChanges() async throws {
        defer { try? FileManager.default.removeItem(at: file) }
        let (store, view) = liveStore()
        let saver = SessionCookies(cookies: store, file: file, key: key)
        await saver.restored?.value
        await store.setCookie(try cookie("session"))
        let deadline = ContinuousClock.now + .seconds(5)
        while !FileManager.default.fileExists(atPath: file.path), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(FileManager.default.fileExists(atPath: file.path))
        _ = view
    }
}
