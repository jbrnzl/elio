import Foundation
import Testing
import WebKit
@testable import Elio

@MainActor
struct PDFInlineTests {
    static let attachment = "Content-Disposition: attachment; filename=\"rapport.pdf\"\r\n"
    static let pdf = Data("""
    %PDF-1.1
    1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj
    2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj
    3 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] >> endobj
    trailer << /Root 1 0 R >>
    %%EOF
    """.utf8)

    private func response(_ type: String, _ headers: [String: String] = [:]) -> HTTPURLResponse {
        HTTPURLResponse(url: URL(string: "https://elio.test/rapport.pdf")!, statusCode: 200, httpVersion: "HTTP/1.1",
                        headerFields: ["Content-Type": type].merging(headers) { $1 })!
    }

    @Test func aPDFShowsInTheFilEvenAsAnAttachment() {
        #expect(FilSession.policy(for: response("application/pdf"), canShow: true) == .allow)
        #expect(FilSession.policy(for: response("application/pdf", ["Content-Disposition": "attachment; filename=\"rapport.pdf\""]), canShow: true) == .allow)
        #expect(FilSession.policy(for: response("Application/PDF", ["Content-Disposition": "Attachment"]), canShow: true) == .allow)
    }

    @Test func otherAttachmentsAndWhatWebKitCannotShowStillDownload() {
        #expect(FilSession.policy(for: response("text/plain", ["Content-Disposition": "attachment; filename=\"notes.txt\""]), canShow: true) == .download)
        #expect(FilSession.policy(for: response("application/octet-stream", ["Content-Disposition": "attachment; filename=\"rapport.pdf\""]), canShow: false) == .download)
        #expect(FilSession.policy(for: response("application/pdf"), canShow: false) == .download)
        #expect(FilSession.policy(for: response("text/html"), canShow: true) == .allow)
    }

    @Test func clickingAnAttachedPDFOpensItAndDownloadsNothing() async throws {
        let server = try await OneFileServer(body: Self.pdf, type: "application/pdf", headers: Self.attachment)
        let file = URL(string: "http://127.0.0.1:\(server.port)/rapport.pdf")!
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let session = FilSession(filID: UUID(), configuration: configuration)
        let manager = DownloadManager()
        manager.folder = FileManager.default.temporaryDirectory.appending(path: "ElioTests-pdf-\(UUID().uuidString)")
        session.downloads = manager
        session.webView.load(URLRequest(url: file))
        for _ in 0..<100 where session.webView.url != file || session.webView.isLoading { try? await Task.sleep(for: .milliseconds(100)) }
        try? await Task.sleep(for: .milliseconds(300))
        #expect(session.webView.url == file)
        #expect(!session.webView.isLoading)
        #expect(manager.items.isEmpty)
        _ = server
    }

    @Test func theLinkedFileItemStillDownloadsAnAttachedPDF() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ElioTests-pdf-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let server = try await OneFileServer(body: Self.pdf, type: "application/pdf", headers: Self.attachment)
        let manager = DownloadManager()
        manager.folder = folder
        let watcher = DownloadWatcher(manager)
        manager.onEvent = { text, url in if url != nil || text.hasPrefix("Échec") { watcher.finished() } }
        Task { try? await Task.sleep(for: .seconds(10)); watcher.finished() }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let session = FilSession(filID: UUID(), configuration: configuration)
        session.downloads = manager
        session.webView.startDownload(using: URLRequest(url: URL(string: "http://127.0.0.1:\(server.port)/rapport.pdf")!)) { download in
            session._webView(session.webView, contextMenuDidCreateDownload: download)
        }
        await watcher.wait()
        #expect((try? Data(contentsOf: folder.appending(path: "rapport.pdf"))) == Self.pdf)
        _ = server
    }
}
