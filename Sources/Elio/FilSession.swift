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
    var onlySecure = true
    var trusted = true
    @ObservationIgnored var serverTrust: SecTrust?
    var canGoBack = false
    var canGoForward = false
    var pageColor: NSColor = .windowBackgroundColor
    var offlineURL: URL?
    var loadError: LoadError?
    // Woken from sleep: its snapshot covers the page until it has loaded.
    var waking = false {
        didSet {
            guard waking, !oldValue else { return }
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(10))
                self?.waking = false
            }
        }
    }
    var reader: ReaderPage? { didSet { readerHit = nil } }
    var readerHit: Int?
    var media = MediaActivity() {
        didSet { if media.playing != oldValue.playing { mediaHeardAt = .now } }
    }
    var nowPlaying: NowPlaying?
    @ObservationIgnored var mediaHeardAt: Date?
    @ObservationIgnored var nowPlayingFrame: WKFrameInfo?
    @ObservationIgnored var nowPlayingFrames: [String: (info: WKFrameInfo, state: NowPlaying, at: Date)] = [:]
    @ObservationIgnored var mediaFrames: [String: (info: WKFrameInfo, playing: Bool)] = [:]
    @ObservationIgnored var onFinish: ((FilSession) -> Void)?
    @ObservationIgnored var onTitle: ((FilSession) -> Void)?
    @ObservationIgnored var onSettledURL: ((FilSession) -> Void)?
    @ObservationIgnored private var settledURL: URL?
    @ObservationIgnored private var pendingTitle: Task<Void, Never>?
    @ObservationIgnored var isOnline: () -> Bool = { true }
    @ObservationIgnored var onOpenInNewFil: ((URL) -> Void)?
    @ObservationIgnored var onCrash: ((FilSession) -> Void)?
    @ObservationIgnored var onOpenBeside: ((URL) -> Void)?
    @ObservationIgnored var onPeek: ((URL) -> Void)?
    @ObservationIgnored var onUnaskedWindow: ((URL, @escaping @MainActor () -> Void) -> Void)?
    @ObservationIgnored var onDownloadWithoutPage: ((FilSession) -> Void)?
    @ObservationIgnored private var hasPage = false
    @ObservationIgnored private var probes: [WindowProbe] = []
    @ObservationIgnored var printPage: (WKWebView, Any?, @escaping () -> Void) -> Void = { PagePrinter.run($0, frame: $1, then: $2) }
    @ObservationIgnored var onNoApp: (() -> Void)?
    @ObservationIgnored var appFor: (URL) -> URL? = { NSWorkspace.shared.urlForApplication(toOpen: $0) }
    @ObservationIgnored var openExternal: (URL) -> Void = { NSWorkspace.shared.open($0) }
    @ObservationIgnored var askingExternal = false
    @ObservationIgnored var pinHome: () -> URL? = { nil }
    @ObservationIgnored weak var downloads: DownloadManager?
    @ObservationIgnored private var popups: [NSWindow] = []
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored var scrolls: [String: Double] = [:]
    @ObservationIgnored var backForwardTrigger: String?
    @ObservationIgnored var arrivingBy: String?
    @ObservationIgnored var pendingScroll: (url: String, y: Double?)?

    init(filID: UUID, configuration: WKWebViewConfiguration) {
        self.filID = filID
        webView = PageWebView(frame: .zero, configuration: configuration)
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsMagnification = true
        (webView as? PageWebView)?.onOpenLink = { [weak self] url, target in
            target == .beside ? self?.onOpenBeside?(url) : self?.onOpenInNewFil?(url)
        }
        observations = [
            webView.observe(\.url) { [weak self] _, _ in MainActor.assumeIsolated { self?.sync() } },
            webView.observe(\.estimatedProgress) { [weak self] _, _ in MainActor.assumeIsolated { self?.sync() } },
            webView.observe(\.isLoading) { [weak self] _, _ in MainActor.assumeIsolated { self?.sync() } },
            webView.observe(\.canGoBack) { [weak self] _, _ in MainActor.assumeIsolated { self?.sync() } },
            webView.observe(\.canGoForward) { [weak self] _, _ in MainActor.assumeIsolated { self?.sync() } },
            webView.observe(\.hasOnlySecureContent) { [weak self] _, _ in MainActor.assumeIsolated { self?.sync() } },
            webView.observe(\.serverTrust) { [weak self] _, _ in MainActor.assumeIsolated { self?.syncTrust() } },
            webView.observe(\.underPageBackgroundColor, options: .initial) { [weak self] webView, _ in
                MainActor.assumeIsolated { self?.pageColor = webView.underPageBackgroundColor }
            },
            webView.observe(\.title) { [weak self] _, _ in MainActor.assumeIsolated { self?.titleChanged() } },
            webView.observe(\.cameraCaptureState) { [weak self] _, _ in MainActor.assumeIsolated { self?.syncCapture() } },
            webView.observe(\.microphoneCaptureState) { [weak self] _, _ in MainActor.assumeIsolated { self?.syncCapture() } },
        ]
        MediaWatch.shared.register(self)
        BackScroll.shared.register(self)
    }

    var security: SiteSecurity {
        .of(url: url, onlySecure: onlySecure, trusted: trusted, loading: isLoading)
    }

    private func syncTrust() {
        serverTrust = webView.serverTrust
        trusted = true
        guard let trust = serverTrust else { return }
        Self.evaluate(trust) { [weak self] valid in
            if self?.serverTrust === trust { self?.trusted = valid }
        }
    }

    private static let trustQueue = DispatchQueue(label: "fr.johann.elio.trust")

    // SecTrustEvaluateAsyncWithError traps unless it is called on the queue it is given.
    static func evaluate(_ trust: SecTrust, then done: @escaping @MainActor (Bool) -> Void) {
        nonisolated(unsafe) let trust = trust
        trustQueue.async {
            SecTrustEvaluateAsyncWithError(trust, trustQueue) { _, valid, _ in
                Task { @MainActor in done(valid) }
            }
        }
    }

    var hasOpenPopups: Bool { popups.contains(where: \.isVisible) }

    // Closing a fil must silence it now, even if something still holds the web view.
    func stop() {
        webView.pauseAllMediaPlayback()
        webView.closeAllMediaPresentations()
        webView.setCameraCaptureState(.none)
        webView.setMicrophoneCaptureState(.none)
        webView.stopLoading()
        webView.removeFromSuperview()
        popups.forEach { $0.close() }
        popups = []
        probes = []
    }

    func load(_ url: URL) {
        if url.isFileURL {
            webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        } else {
            webView.load(Self.request(url))
        }
    }

    // WebKit replays a redirect cached by a page's fetch without the cookies: youtube.com asked for consent again.
    static func request(_ url: URL) -> URLRequest {
        URLRequest(url: url, cachePolicy: .reloadRevalidatingCacheData)
    }

    // Pages often set their title several times while loading: wait for it to settle so the sidebar does not flicker.
    private func titleChanged() {
        pendingTitle?.cancel()
        pendingTitle = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let self else { return }
            onTitle?(self)
        }
    }

    private func sync() {
        url = webView.url
        progress = webView.estimatedProgress
        isLoading = webView.isLoading
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
        onlySecure = webView.hasOnlySecureContent
        // pushState, hash changes and going back between them move the URL with no navigation to finish.
        if !webView.isLoading, let url, url != settledURL {
            settledURL = url
            onSettledURL?(self)
        }
    }

    func retryOffline() {
        if let offlineURL { load(offlineURL) }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        waking = false
        onCrash?(self)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        loadError = nil
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        hasPage = true
        offlineURL = nil
        loadError = nil
        reader = nil
        forgetMediaFrames()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        scrollBack()
        waking = false
        sync()
        onFinish?(self)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        handleFailure(error, provisional: true)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        handleFailure(error, provisional: false)
    }

    private func handleFailure(_ error: any Error, provisional: Bool) {
        waking = false
        let error = error as NSError
        guard let kind = LoadError.kind(for: error) else { return }
        let failingURL = (error.userInfo[NSURLErrorFailingURLErrorKey] as? URL) ?? webView.url
        let maybeOffline: [LoadError.Kind] = [.unknownHost, .cannotConnect, .timedOut]
        if kind == .offline || (maybeOffline.contains(kind) && !isOnline()) {
            offlineURL = failingURL
        } else if provisional, let failingURL {
            loadError = LoadError(kind: kind, url: failingURL)
        }
        sync()
    }

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if handOffIfExternal(navigationAction.request.url, from: webView) { return nil }
        let fromMenu = (webView as? PageWebView)?.takeMenuTarget()
        if navigationAction.modifierFlags.isSuperset(of: [.command, .option]) || fromMenu == .beside, let url = navigationAction.request.url {
            onOpenBeside?(url)
            return nil
        }
        if navigationAction.modifierFlags.contains(.command) || fromMenu == .newFil, let url = navigationAction.request.url {
            onOpenInNewFil?(url)
            return nil
        }
        if windowFeatures.width != nil || windowFeatures.height != nil {
            return openPopup(configuration, windowFeatures)
        }
        let request = navigationAction.request
        let open = { @MainActor [weak self, weak webView] (request: URLRequest) in
            guard let self, let webView else { return }
            if let url = request.url, LinkPolicy.target(pinHome: self.pinHome(), current: webView.url, url: url, modifiers: [], isNewWindow: true) == .peek {
                self.onPeek?(url)
            } else {
                webView.load(request)
            }
        }
        let blocker = ContentBlocker.shared
        let filtered = blocker.enabled && !blocker.isAllowed(webView.url)
        let (type, button, page) = (navigationAction.navigationType, navigationAction.buttonNumber, webView.url)
        let unasked = { (url: URL) in filtered && LinkPolicy.opensUnasked(type: type, button: button, from: page, to: url) }
        if let url = request.url, LinkPolicy.isWeb(url), !unasked(url) {
            open(request)
            return nil
        }
        let frame = navigationAction.sourceFrame
        let clicked = Task { [weak webView] in
            guard let webView else { return URL?.none }
            return await LinkPolicy.clickedLink(in: webView, frame: frame)
        }
        let probe = WindowProbe(configuration: configuration)
        probe.takesOver = { url in
            if unasked(url) {
                guard LinkPolicy.isClicked(url, clicked: await clicked.value) else { return false }
            }
            open(url == request.url ? request : URLRequest(url: url))
            return true
        }
        probe.onPage = { [weak self] url in self?.onUnaskedWindow?(url) { open(URLRequest(url: url)) } }
        probe.onDocument = { open(URLRequest(url: $0)) }
        probe.onDownload = { [weak self, weak probe] in if let probe { self?.downloads?.adopt($0, from: probe.webView) } }
        probe.onEnd = { [weak self] probe in self?.probes.removeAll { $0 === probe } }
        probes.append(probe)
        return probe.webView
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        Self.policy(for: navigationResponse.response, canShow: navigationResponse.canShowMIMEType)
    }

    // A PDF opens in the fil like in other browsers, even sent as an attachment; « Télécharger le fichier lié » still downloads it.
    static func policy(for response: URLResponse, canShow: Bool) -> WKNavigationResponsePolicy {
        guard canShow else { return .download }
        if response.mimeType?.lowercased() == "application/pdf" { return .allow }
        let disposition = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition")
        return disposition?.lowercased().hasPrefix("attachment") == true ? .download : .allow
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        downloadStarted(download)
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        downloadStarted(download)
    }

    private func downloadStarted(_ download: WKDownload) {
        downloads?.adopt(download, from: webView)
        guard !hasPage else { return }
        Task { [weak self] in
            guard let self else { return }
            self.onDownloadWithoutPage?(self)
        }
    }

    // « Télécharger le fichier lié » and « Télécharger l’image » hand their download here, not to the public callbacks.
    @objc(_webView:contextMenuDidCreateDownload:)
    func _webView(_ webView: WKWebView, contextMenuDidCreateDownload download: WKDownload) {
        download.delegate = downloads
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo) async -> [URL]? {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.canChooseFiles = true
        return panel.runModal() == .OK ? panel.urls : nil
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async {
        _ = alert(message, frame: frame, buttons: ["OK"]).runModal()
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async -> Bool {
        alert(message, frame: frame, buttons: ["OK", "Annuler"]).runModal() == .alertFirstButtonReturn
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo) async -> String? {
        let panel = alert(prompt, frame: frame, buttons: ["OK", "Annuler"])
        let field = NSTextField(string: defaultText ?? "")
        field.frame = NSRect(x: 0, y: 0, width: 280, height: 24)
        panel.accessoryView = field
        panel.window.initialFirstResponder = field
        return panel.runModal() == .alertFirstButtonReturn ? field.stringValue : nil
    }

    private func alert(_ message: String, frame: WKFrameInfo, buttons: [String]) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = frame.securityOrigin.host.isEmpty ? "Cette page dit" : "\(frame.securityOrigin.host) dit"
        alert.informativeText = message
        buttons.forEach { alert.addButton(withTitle: $0) }
        return alert
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        if handOffIfExternal(navigationAction.request.url, from: webView) { return .cancel }
        if navigationAction.navigationType == .backForward, navigationAction.targetFrame?.isMainFrame == true {
            arrivingBy = backForwardTrigger ?? "swipe, page or wake"
            backForwardTrigger = nil
        }
        if navigationAction.navigationType == .linkActivated,
           navigationAction.modifierFlags.isSuperset(of: [.command, .option]),
           let url = navigationAction.request.url {
            onOpenBeside?(url)
            return .cancel
        }
        if navigationAction.shouldPerformDownload { return .download }
        if navigationAction.navigationType == .linkActivated,
           navigationAction.modifierFlags.contains(.command),
           let url = navigationAction.request.url {
            onOpenInNewFil?(url)
            return .cancel
        }
        if navigationAction.navigationType == .linkActivated, navigationAction.targetFrame?.isMainFrame == true,
           let url = navigationAction.request.url,
           LinkPolicy.target(pinHome: pinHome(), current: webView.url, url: url, modifiers: navigationAction.modifierFlags, isNewWindow: false) == .peek {
            onPeek?(url)
            return .cancel
        }
        return .allow
    }

    // A page's own print button: window.print() waits for the dialog to close.
    @objc(_webView:printFrame:pdfFirstPageSize:completionHandler:)
    func _webView(_ webView: WKWebView, printFrame frame: Any, pdfFirstPageSize size: CGSize, completionHandler: @escaping () -> Void) {
        printPage(webView, frame, completionHandler)
    }

    @objc func _webViewFullscreenMayReturnToInline(_ webView: WKWebView) {
        PictureInPicture.shared.mayReturnToInline(webView)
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

// Adds Elio's own entries to a page's right-click menu.
final class PageWebView: WKWebView {
    static let newWindowItems: Set<String> = ["WKMenuItemIdentifierOpenLinkInNewWindow", "WKMenuItemIdentifierOpenImageInNewWindow",
                                              "WKMenuItemIdentifierOpenMediaInNewWindow", "WKMenuItemIdentifierOpenFrameInNewWindow"]
    private var menuTarget: (target: LinkPolicy.Target, until: Date)?
    var onOpenLink: (URL, LinkPolicy.Target) -> Void = { _, _ in }
    // The link under the last right-click as the page sees it, for what WebKit does not take for a link.
    var contextLink: (url: URL, at: Date)?
    // While the couche is open the page cannot take the keyboard back, even if it refocuses its own field.
    var refusesFocus: () -> Bool = { false }
    var onRefusedFocus: () -> Void = {}
    var onTranslate: (String) -> Void = { _ in }
    // The address whose text Elio translated: the menu offers the original back while the page stays there.
    var translatedURL: URL?

    override var acceptsFirstResponder: Bool { !refusesFocus() && super.acceptsFirstResponder }

    // WebKit lays Live Text over a paused fullscreen video: it would take every click from the player's controls.
    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        if let overlay = NSClassFromString("VKCImageAnalysisOverlayView"), subview.isKind(of: overlay) { subview.isHidden = true }
    }

    override func becomeFirstResponder() -> Bool {
        guard refusesFocus() else { return super.becomeFirstResponder() }
        // AppKit has already taken the keyboard from the couche: hand it back.
        DispatchQueue.main.async { [weak self] in self?.onRefusedFocus() }
        return false
    }
    private let sentKeyDowns = NSHashTable<NSEvent>.weakObjects()

    // WebKit sends a key the page left unhandled through the window again, where it would end in a beep.
    // Only unknown ⌘ and ⌃ shortcuts keep it.
    override func keyDown(with event: NSEvent) {
        if sentKeyDowns.contains(event) {
            sentKeyDowns.remove(event)
            if Self.scrollKeys.contains(event.keyCode) || event.modifierFlags.isDisjoint(with: [.command, .control]) { return }
        } else {
            sentKeyDowns.add(event)
        }
        super.keyDown(with: event)
    }

    // In the key window AppKit first offers the key as a key equivalent, and WebKit sends it to the page from there.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let taken = super.performKeyEquivalent(with: event)
        if taken, event.type == .keyDown { sentKeyDowns.add(event) }
        return taken
    }

    // Arrows, page up and down, home, end and space.
    static let scrollKeys: Set<UInt16> = [123, 124, 125, 126, 116, 121, 115, 119, 49]

    // WebKit's own target reads the item's representedObject, so the original target and action are kept here instead.
    private var forwards: [ObjectIdentifier: (target: AnyObject?, action: Selector)] = [:]

    static let openLinkItem = "WKMenuItemIdentifierOpenLinkInNewWindow"
    static let newFilItem = "ElioOpenLinkInNewFil"
    static let besideItem = "ElioOpenLinkBeside"

    // Elio has one window: WebKit's « new window » items open a new fil in the background instead, like ⌘-click.
    func adapt(_ menu: NSMenu) {
        forwards = [:]
        defer { contextLink = nil }
        for item in menu.items where item.identifier.map({ Self.newWindowItems.contains($0.rawValue) }) == true {
            guard let action = item.action else { continue }
            item.title = item.identifier?.rawValue == Self.openLinkItem ? "Ouvrir le lien dans un nouvel onglet"
                : item.identifier?.rawValue == "WKMenuItemIdentifierOpenImageInNewWindow" ? "Ouvrir l’image dans un nouvel onglet"
                : item.identifier?.rawValue == "WKMenuItemIdentifierOpenMediaInNewWindow" ? "Ouvrir la vidéo dans un nouvel onglet"
                : "Ouvrir le cadre dans un nouvel onglet"
            forwards[ObjectIdentifier(item)] = (item.target, action)
            item.target = self
            item.action = #selector(openInNewFilFromMenu(_:))
        }
        if let link = menu.items.first(where: { $0.identifier?.rawValue == Self.openLinkItem }), let forward = forwards[ObjectIdentifier(link)] {
            let beside = NSMenuItem(title: "Ouvrir le lien en vue partagée", action: #selector(openBesideFromMenu(_:)), keyEquivalent: "")
            beside.identifier = NSUserInterfaceItemIdentifier(Self.besideItem)
            beside.target = self
            beside.tag = link.tag
            beside.representedObject = link.representedObject
            forwards[ObjectIdentifier(beside)] = forward
            menu.insertItem(beside, at: menu.index(of: link) + 1)
        } else if let link = contextLink, link.at.timeIntervalSinceNow > -2 {
            for (title, id) in [("Ouvrir le lien dans un nouvel onglet", Self.newFilItem), ("Ouvrir le lien en vue partagée", Self.besideItem)] {
                let item = NSMenuItem(title: title, action: #selector(openFoundLink(_:)), keyEquivalent: "")
                item.identifier = NSUserInterfaceItemIdentifier(id)
                item.target = self
                item.representedObject = link.url
                menu.addItem(item)
            }
        }
    }

    @objc func openInNewFilFromMenu(_ sender: NSMenuItem) { forward(sender, as: .newFil) }

    @objc func openBesideFromMenu(_ sender: NSMenuItem) { forward(sender, as: .beside) }

    private func forward(_ sender: NSMenuItem, as target: LinkPolicy.Target) {
        guard let forward = forwards[ObjectIdentifier(sender)] else { return }
        menuTarget = (target, .now + 2)
        NSApp.sendAction(forward.action, to: forward.target, from: sender)
    }

    @objc func openFoundLink(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        onOpenLink(url, sender.identifier?.rawValue == Self.besideItem ? .beside : .newFil)
    }

    func takeMenuTarget() -> LinkPolicy.Target? {
        defer { menuTarget = nil }
        return menuTarget.flatMap { $0.until > .now ? $0.target : nil }
    }

    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        adapt(menu)
        defer { order(menu) }
        guard let url, url.scheme?.hasPrefix("http") == true else { return }
        let language = Locale.current.language.languageCode?.identifier ?? "fr"
        let name = Locale.current.localizedString(forLanguageCode: language) ?? language
        let item = translatedURL == url
            ? NSMenuItem(title: "Afficher la page d’origine", action: #selector(showOriginal), keyEquivalent: "")
            : NSMenuItem(title: "Traduire la page en \(name)", action: #selector(translatePage(_:)), keyEquivalent: "")
        item.identifier = NSUserInterfaceItemIdentifier(Self.translatePageItem)
        item.target = self
        item.representedObject = language
        menu.addItem(item)
    }

    static let translatePageItem = "ElioTranslatePage"
    static let tail = [translatePageItem, "Translate", "LookUp", "RevealImage", "SearchWeb", "ShareMenu"]

    static let head = ["OpenLinkInNewWindow", newFilItem, besideItem, "OpenLink"]

    // Open the link in a new fil first, then download and copy, then the rest, with translate, search and share last.
    static func section(of name: String) -> Int {
        switch name {
        case _ where head.contains(name): return 0
        case "OpenImageInNewWindow", "OpenMediaInNewWindow", "OpenFrameInNewWindow": return 0
        case _ where name.hasPrefix("Download") || name.hasPrefix("Copy"): return 1
        case _ where tail.contains(name): return 3
        case "InspectElement": return 4
        default: return 2
        }
    }

    // Item indices in their new order, nil for a separator between sections; WebKit's own separators are dropped.
    static func order(_ identifiers: [String?]) -> [Int?] {
        let names = identifiers.map { $0?.replacingOccurrences(of: "WKMenuItemIdentifier", with: "") }
        let sections = Dictionary(grouping: names.indices.filter { names[$0] != nil }) { section(of: names[$0] ?? "") }
        let rank = { (index: Int) in ((head + tail).firstIndex(of: names[index] ?? "") ?? head.count, index) }
        return sections.keys.sorted().map { sections[$0, default: []].sorted { rank($0) < rank($1) } }.reduce(into: []) { result, indices in
            if !result.isEmpty { result.append(nil) }
            result += indices.map(Optional.some)
        }
    }

    func order(_ menu: NSMenu) {
        let items = menu.items
        let ids = items.map { $0.isSeparatorItem ? nil : ($0.identifier?.rawValue ?? "") }
        menu.removeAllItems()
        Self.order(ids).forEach { menu.addItem($0.map { items[$0] } ?? .separator()) }
    }

    @objc private func translatePage(_ sender: NSMenuItem) {
        if let language = sender.representedObject as? String { onTranslate(language) }
    }

    @objc func showOriginal() {
        PageTranslation.revert(self)
        translatedURL = nil
    }
}

@MainActor
final class ContextLinkWatch: NSObject, WKScriptMessageHandler {
    static let shared = ContextLinkWatch()
    static let name = "elioContextLink"

    nonisolated func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        MainActor.assumeIsolated {
            guard let page = message.webView as? PageWebView else { return }
            page.contextLink = (message.body as? String).flatMap(URL.init(string:)).map { ($0, .now) }
        }
    }
}

// Where a link goes. In a pin, links that leave its site open in a peek, so the pin stays on its own app.
enum LinkPolicy {
    enum Target: Equatable { case stay, peek, newFil, beside }

    static func target(pinHome: URL?, current: URL?, url: URL, modifiers: NSEvent.ModifierFlags, isNewWindow: Bool) -> Target {
        if modifiers.isSuperset(of: [.command, .option]) { return .beside }
        if modifiers.contains(.command) { return .newFil }
        guard let pinHome, ["http", "https"].contains(url.scheme?.lowercased()), let site = site(of: url) else { return .stay }
        if isNewWindow { return .peek }
        return [pinHome, current].contains { $0.flatMap(site(of:)) == site } ? .stay : .peek
    }

    static func isWeb(_ url: URL) -> Bool { ["http", "https"].contains(url.scheme?.lowercased()) }

    // A window the page opens by itself, or with a click it made up, to another site: what ad scripts do on every click.
    // A link or a form the user really clicked carries its mouse button.
    static func opensUnasked(type: WKNavigationType, button: Int, from page: URL?, to url: URL?) -> Bool {
        if [.linkActivated, .formSubmitted].contains(type) && button != 0 { return false }
        guard let url, isWeb(url), let target = site(of: url) else { return true }
        return page.flatMap(site(of:)) != target
    }

    // A link the page opens itself from the user's click on it, like `window.open(this.href)`, still goes where the link said.
    static func isClicked(_ url: URL?, clicked: URL?) -> Bool {
        guard let url, let clicked, let target = site(of: url) else { return false }
        return site(of: clicked) == target
    }

    @MainActor static let world = WKContentWorld.world(name: "elio-links")

    @MainActor static func install(in controller: WKUserContentController) {
        controller.addUserScript(WKUserScript(source: clickScript, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: world))
        controller.addUserScript(WKUserScript(source: contextMenuScript, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: world))
        controller.add(ContextLinkWatch.shared, contentWorld: world, name: ContextLinkWatch.name)
        StillWatching.install(in: controller)
    }

    // Posted before WebKit shows its menu: a link it misses, under an overlay or behind role=link, still gets « Ouvrir le lien… ».
    @MainActor static let contextMenuScript = """
    (() => {
      const web = u => { try { const url = new URL(u, document.baseURI); return /^https?:$/.test(url.protocol) ? url.href : null; } catch { return null; } };
      const anchor = n => (n instanceof HTMLAnchorElement || n instanceof HTMLAreaElement) && n.href ? web(n.href) : null;
      const role = n => n instanceof Element && n.getAttribute('role') === 'link'
        ? web(n.getAttribute('href') || n.getAttribute('data-href') || n.getAttribute('data-url') || '') : null;
      const find = e => {
        const path = e.composedPath();
        for (const n of path) { const href = anchor(n) || role(n); if (href) return href; }
        for (const el of document.elementsFromPoint(e.clientX, e.clientY)) {
          const a = el.closest('a[href], area[href]');
          if (a && anchor(a)) return anchor(a);
        }
        return null;
      };
      addEventListener('contextmenu', e => {
        if (e.isTrusted) webkit.messageHandlers.\(ContextLinkWatch.name).postMessage(find(e));
      }, true);
    })();
    """

    @MainActor static func clickedLink(in webView: WKWebView, frame: WKFrameInfo) async -> URL? {
        let href = try? await webView.callAsyncJavaScript(
            "const c = window.elioClickedLink; return c && Date.now() - c.at < 1000 ? c.href : null", in: frame, contentWorld: world)
        return (href as? String).flatMap(URL.init(string:))
    }

    // In its own world, so the page cannot pretend the user clicked a link.
    private static let clickScript = """
    (() => {
      const note = e => {
        if (!e.isTrusted || (e.type === 'keydown' && e.key !== 'Enter')) return;
        const link = e.composedPath().find(n => n instanceof HTMLAnchorElement || n instanceof HTMLAreaElement);
        window.elioClickedLink = link && link.href ? { href: link.href, at: Date.now() } : null;
      };
      for (const type of ['click', 'auxclick', 'keydown']) addEventListener(type, note, true);
    })();
    """

    // The registrable domain, close enough without the public suffix list: mail.google.com → google.com, news.bbc.co.uk → bbc.co.uk.
    static func site(of url: URL) -> String? {
        guard let host = url.host()?.lowercased(), !host.isEmpty else { return nil }
        if host.allSatisfy({ $0.isNumber || $0 == "." || $0 == ":" }) { return host }
        let labels = host.split(separator: ".").map(String.init)
        guard labels.count > 2 else { return host }
        let secondLevel = ["co", "com", "org", "net", "gov", "ac", "edu", "gouv", "ne", "or"]
        let keep = labels.last!.count == 2 && secondLevel.contains(labels[labels.count - 2]) ? 3 : 2
        return labels.suffix(keep).joined(separator: ".")
    }
}
