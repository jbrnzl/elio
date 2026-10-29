import AppKit
import WebKit

@MainActor
@Observable
final class FilSession: NSObject, WKNavigationDelegate, WKUIDelegate {
    let filID: UUID
    let webView: WKWebView
    var url: URL?
    var progress = 0.0
    var isLoading = false
    var canGoBack = false
    var canGoForward = false
    @ObservationIgnored var onFinish: ((FilSession) -> Void)?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []

    init(filID: UUID, configuration: WKWebViewConfiguration) {
        self.filID = filID
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsMagnification = false
        observations = [
            webView.observe(\.url) { [weak self] _, _ in MainActor.assumeIsolated { self?.sync() } },
            webView.observe(\.estimatedProgress) { [weak self] _, _ in MainActor.assumeIsolated { self?.sync() } },
            webView.observe(\.isLoading) { [weak self] _, _ in MainActor.assumeIsolated { self?.sync() } },
            webView.observe(\.canGoBack) { [weak self] _, _ in MainActor.assumeIsolated { self?.sync() } },
            webView.observe(\.canGoForward) { [weak self] _, _ in MainActor.assumeIsolated { self?.sync() } },
        ]
    }

    func load(_ url: URL) {
        webView.load(URLRequest(url: url))
    }

    private func sync() {
        url = webView.url
        progress = webView.estimatedProgress
        isLoading = webView.isLoading
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        sync()
        onFinish?(self)
    }

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if navigationAction.targetFrame == nil {
            webView.load(navigationAction.request)
        }
        return nil
    }
}
