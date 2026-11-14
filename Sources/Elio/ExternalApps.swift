import AppKit
import WebKit

// Links WebKit cannot load (zoommtg:, spotify:, mailto:…) go to the Mac app that handles them, once the user agrees.
@MainActor
enum ExternalApps {
    enum Decision: Equatable { case noApp, ask(String), open }

    private static let allowedKey = "externalAppsAllowed"
    static var defaults = UserDefaults.standard

    static func needsHandoff(_ url: URL, in configuration: WKWebViewConfiguration) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        return !WKWebView.handlesURLScheme(scheme) && configuration.urlSchemeHandler(forURLScheme: scheme) == nil
            && scheme != "webkit-extension"
    }

    static func decide(_ url: URL, site: String?, allowed: Set<String>, app: URL?) -> Decision {
        guard let app else { return .noApp }
        if let key = key(url, site: site), allowed.contains(key) { return .open }
        return .ask(FileManager.default.displayName(atPath: app.path).replacingOccurrences(of: ".app", with: ""))
    }

    static func key(_ url: URL, site: String?) -> String? {
        guard let site, let scheme = url.scheme?.lowercased() else { return nil }
        return "\(site)|\(scheme)"
    }

    static var allowed: Set<String> { Set(defaults.stringArray(forKey: allowedKey) ?? []) }

    static func allow(_ url: URL, site: String?) {
        guard let key = key(url, site: site) else { return }
        defaults.set(allowed.union([key]).sorted(), forKey: allowedKey)
    }
}

extension FilSession {
    // Called from the navigation callbacks: true when the URL was taken from WebKit.
    func handOffIfExternal(_ url: URL?, from webView: WKWebView) -> Bool {
        guard let url, ExternalApps.needsHandoff(url, in: webView.configuration) else { return false }
        let site = (webView.url ?? self.webView.url).flatMap(LinkPolicy.site(of:))
        switch ExternalApps.decide(url, site: site, allowed: ExternalApps.allowed, app: appFor(url)) {
        case .noApp: onNoApp?()
        case .open: openExternal(url)
        case .ask(let name): ask(name, url: url, site: site, window: webView.window ?? self.webView.window)
        }
        return true
    }

    private func ask(_ name: String, url: URL, site: String?, window: NSWindow?) {
        guard !askingExternal else { return }
        askingExternal = true
        let alert = NSAlert()
        alert.messageText = "Ouvrir “\(name)” ?"
        alert.informativeText = site.map { "\($0) veut ouvrir cette app." } ?? "Cette page veut ouvrir cette app."
        alert.addButton(withTitle: "Ouvrir")
        alert.addButton(withTitle: "Annuler")
        if let site, webView.configuration.websiteDataStore.isPersistent {
            alert.showsSuppressionButton = true
            alert.suppressionButton?.title = "Toujours autoriser pour \(site)"
        }
        let done = { [weak self] (response: NSApplication.ModalResponse) in
            self?.askingExternal = false
            guard response == .alertFirstButtonReturn else { return }
            if alert.suppressionButton?.state == .on { ExternalApps.allow(url, site: site) }
            self?.openExternal(url)
        }
        if let window { alert.beginSheetModal(for: window, completionHandler: done) } else { done(alert.runModal()) }
    }
}
