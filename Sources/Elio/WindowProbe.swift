import WebKit

// A window the page opens by itself, or to something that is not a web page, loads out of sight until it shows what it is:
// a file downloads, and only a page is left to the unasked-window filter.
@MainActor
final class WindowProbe: NSObject, WKNavigationDelegate {
    let webView: WKWebView
    var takesOver: (URL) async -> Bool = { _ in false }
    var onPage: (URL) -> Void = { _ in }
    var onDocument: (URL) -> Void = { _ in }
    var onDownload: (WKDownload) -> Void = { _ in }
    var onEnd: (WindowProbe) -> Void = { _ in }

    init(configuration: WKWebViewConfiguration) {
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        webView.navigationDelegate = self
        // A blank window the page writes into itself never says what it is.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(30))
            self?.end()
        }
    }

    private var asked: URL?
    private var answered = false
    private var ended = false

    private func end() {
        guard !ended else { return }
        ended = true
        webView.navigationDelegate = nil
        onEnd(self)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        if navigationAction.shouldPerformDownload { return .download }
        guard let url = navigationAction.request.url, LinkPolicy.isWeb(url) else { return .allow }
        asked = url
        guard await takesOver(url) else {
            // A server too slow to say what it sends is taken for a page: the toast can still open it.
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(3))
                guard let self, !self.ended, !self.answered else { return }
                self.end()
                self.webView.stopLoading()
                self.onPage(url)
            }
            return .allow
        }
        end()
        return .cancel
    }

    // A blob or data the page made is the file a button asked for; a PDF or an image opens, ads being pages.
    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        guard let url = navigationResponse.response.url, url.scheme?.lowercased() != "about" else { return .allow }
        answered = true
        if !LinkPolicy.isWeb(url) || FilSession.policy(for: navigationResponse.response, canShow: navigationResponse.canShowMIMEType) == .download {
            return .download
        }
        let mime = navigationResponse.response.mimeType?.lowercased() ?? ""
        if ["text/html", "application/xhtml+xml"].contains(mime) { onPage(url) } else { onDocument(url) }
        end()
        return .cancel
    }

    // A page that does not answer is still the filter's to refuse, as before it was loaded.
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        let error = error as NSError
        // The load handed over to a download, sometimes told before the download itself.
        guard !ended, !(error.domain == "WebKitErrorDomain" && error.code == 102) else { return }
        if let url = (error.userInfo[NSURLErrorFailingURLErrorKey] as? URL) ?? asked, LinkPolicy.isWeb(url) { onPage(url) }
        end()
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        onDownload(download)
        end()
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        onDownload(download)
        end()
    }
}
