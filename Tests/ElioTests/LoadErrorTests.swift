import Foundation
import Testing
import WebKit
@testable import Elio

@MainActor
struct LoadErrorTests {
    private func kind(_ domain: String, _ code: Int) -> LoadError.Kind? {
        LoadError.kind(for: NSError(domain: domain, code: code))
    }

    @Test func mapsNetworkFailures() {
        #expect(kind(NSURLErrorDomain, NSURLErrorCannotFindHost) == .unknownHost)
        #expect(kind(NSURLErrorDomain, NSURLErrorDNSLookupFailed) == .unknownHost)
        #expect(kind(NSURLErrorDomain, NSURLErrorCannotConnectToHost) == .cannotConnect)
        #expect(kind(NSURLErrorDomain, NSURLErrorTimedOut) == .timedOut)
        #expect(kind(NSURLErrorDomain, NSURLErrorNotConnectedToInternet) == .offline)
        #expect(kind(NSURLErrorDomain, NSURLErrorServerCertificateUntrusted) == .insecure)
        #expect(kind(NSURLErrorDomain, NSURLErrorSecureConnectionFailed) == .insecure)
        #expect(kind(NSURLErrorDomain, NSURLErrorBadServerResponse) == .failed)
    }

    @Test func contentBlockerShowsTheBlockedPage() {
        #expect(kind("WebKitErrorDomain", 104) == .blocked)
        #expect(kind("WebKitErrorDomain", 102) == nil)
    }

    @Test func ignoresCancelledAndPolicyInterruptions() {
        #expect(kind(NSURLErrorDomain, NSURLErrorCancelled) == nil)
        #expect(kind(WKError.errorDomain, 102) == nil)
        #expect(kind(WKError.errorDomain, 204) == nil)
    }

    // A port the system just handed out and nobody listens on; WebKit refuses well-known ports like 9 outright.
    private let closedPortURL: String = {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(fd) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                _ = bind(fd, $0, length)
                _ = getsockname(fd, $0, &length)
            }
        }
        return "http://127.0.0.1:\(UInt16(bigEndian: address.sin_port))/"
    }()

    private func failure(loading url: String, online: Bool = true) async throws -> FilSession {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let session = FilSession(filID: UUID(), configuration: configuration)
        session.isOnline = { online }
        session.load(URL(string: url)!)
        for _ in 0..<150 where session.loadError == nil && session.offlineURL == nil {
            try await Task.sleep(for: .milliseconds(100))
        }
        return session
    }

    @Test func unknownHostShowsTheErrorPage() async throws {
        let session = try await failure(loading: "https://elio-test.invalid/page")
        #expect(session.loadError == LoadError(kind: .unknownHost, url: URL(string: "https://elio-test.invalid/page")!))
        #expect(session.offlineURL == nil)
    }

    @Test func closedPortShowsTheErrorPage() async throws {
        let session = try await failure(loading: closedPortURL)
        #expect(session.loadError?.kind == .cannotConnect)
        #expect(session.loadError?.host == "127.0.0.1")
    }

    @Test func failureWhileOfflineKeepsTheOfflinePage() async throws {
        let session = try await failure(loading: closedPortURL, online: false)
        #expect(session.loadError == nil)
        #expect(session.offlineURL == URL(string: closedPortURL))
    }

    @Test func newNavigationClearsTheErrorPage() async throws {
        let session = try await failure(loading: closedPortURL)
        #expect(session.loadError != nil)
        session.load(URL(string: "about:blank")!)
        for _ in 0..<50 where session.loadError != nil {
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(session.loadError == nil)
    }
}
