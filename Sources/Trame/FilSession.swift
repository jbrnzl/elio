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
    var offlineURL: URL?
    @ObservationIgnored var onFinish: ((FilSession) -> Void)?
    @ObservationIgnored var isOnline: () -> Bool = { true }
    @ObservationIgnored var onOpenInNewFil: ((URL) -> Void)?
    @ObservationIgnored private var popups: [NSWindow] = []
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
        if url.isFileURL {
            webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        } else {
            webView.load(URLRequest(url: url))
        }
    }

    private func sync() {
        url = webView.url
        progress = webView.estimatedProgress
        isLoading = webView.isLoading
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
    }

    func retryOffline() {
        if let offlineURL { load(offlineURL) }
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        offlineURL = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        sync()
        onFinish?(self)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        handleFailure(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        handleFailure(error)
    }

    private func handleFailure(_ error: any Error) {
        let error = error as NSError
        guard error.domain == NSURLErrorDomain else { return }
        let offline = [NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost, NSURLErrorDataNotAllowed]
        let maybeOffline = [NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost, NSURLErrorTimedOut, NSURLErrorDNSLookupFailed]
        guard offline.contains(error.code) || (maybeOffline.contains(error.code) && !isOnline()) else { return }
        offlineURL = (error.userInfo[NSURLErrorFailingURLErrorKey] as? URL) ?? webView.url
        sync()
    }

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if navigationAction.modifierFlags.contains(.command), let url = navigationAction.request.url {
            onOpenInNewFil?(url)
            return nil
        }
        if windowFeatures.width != nil || windowFeatures.height != nil {
            return openPopup(configuration, windowFeatures)
        }
        webView.load(navigationAction.request)
        return nil
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        if navigationAction.navigationType == .linkActivated,
           navigationAction.modifierFlags.contains(.command),
           let url = navigationAction.request.url {
            onOpenInNewFil?(url)
            return .cancel
        }
        return .allow
    }

    func webViewDidClose(_ webView: WKWebView) {
        popups.removeAll { window in
            guard window.contentView === webView else { return false }
            window.close()
            return true
        }
    }

    // Sign-in popups (OAuth) need a real window that keeps its link to the opener page.
    private func openPopup(_ configuration: WKWebViewConfiguration, _ features: WKWindowFeatures) -> WKWebView {
        let size = NSSize(width: features.width?.doubleValue ?? 520, height: features.height?.doubleValue ?? 640)
        let popup = WKWebView(frame: NSRect(origin: .zero, size: size), configuration: configuration)
        popup.uiDelegate = self
        let window = NSWindow(contentRect: popup.frame, styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.contentView = popup
        window.isReleasedWhenClosed = false
        window.center()
        window.makeKeyAndOrderFront(nil)
        popups.append(window)
        return popup
    }
}
