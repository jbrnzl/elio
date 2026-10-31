import AppKit
import SwiftUI
import WebKit

// Web extensions (the Chrome and Safari format) run inside Elio's own pages through WebKit,
// installed straight from the Chrome Web Store.
@MainActor
@Observable
final class WebExtensions: NSObject, WKWebExtensionControllerDelegate {
    static let folder = AppFolder.url.appending(path: "Extensions", directoryHint: .isDirectory)
    static let store = URL(string: "https://chromewebstore.google.com/category/extensions")!

    // Extensions guess their browser from the user agent; built for Chrome, many refuse to start without its name.
    @ObservationIgnored let controller: WKWebExtensionController = {
        let configuration = WKWebExtensionController.Configuration.default()
        let pages = configuration.webViewConfiguration ?? WKWebViewConfiguration()
        pages.applicationNameForUserAgent = "Chrome/140.0.0.0 Safari/605.1.15"
        configuration.webViewConfiguration = pages
        return WKWebExtensionController(configuration: configuration)
    }()
    @ObservationIgnored weak var store: Store?
    private(set) var contexts: [WKWebExtensionContext] = []
    private(set) var installing: String?
    // The extension whose popup is open: the dock stays up under it.
    private(set) var openPopup: String?
    // Bumped when an extension changes its icon or badge.
    private(set) var revision = 0
    @ObservationIgnored var anchors: [String: NSView] = [:]
    @ObservationIgnored private var ready = false
    @ObservationIgnored private var waiting: [() -> Void] = []
    @ObservationIgnored private var tabs: [UUID: ExtensionTab] = [:]
    @ObservationIgnored private lazy var window = ExtensionWindow(extensions: self)

    func start(with store: Store) {
        self.store = store
        controller.delegate = self
        let folders = (try? FileManager.default.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: nil)) ?? []
        Task {
            for folder in folders where folder.hasDirectoryPath {
                _ = try? await load(folder)
            }
            finishStartup()
            await updateIfDue()
        }
    }

    private func finishStartup() {
        guard !ready else { return }
        ready = true
        waiting.forEach { $0() }
        waiting = []
    }

    // Pages wait for the extensions to load, so their scripts reach the first page. Blocking rules still compile
    // for a few seconds after that, with no signal from WebKit: the very first page of a launch may let some ads through.
    func whenReady(_ action: @escaping () -> Void) {
        if ready { action() } else { waiting.append(action) }
    }

    func installed(_ id: String) -> Bool { contexts.contains { $0.uniqueIdentifier == id } }

    static func extensionID(in text: String) -> String? {
        text.firstMatch(of: /[a-p]{32}/).map { String($0.output) }
    }

    // Permissions were accepted when the extension was added.
    @discardableResult
    private func load(_ folder: URL) async throws -> WKWebExtensionContext {
        let webExtension = try await WKWebExtension(resourceBaseURL: folder)
        let context = WKWebExtensionContext(for: webExtension)
        context.uniqueIdentifier = folder.lastPathComponent
        context.isInspectable = true
        for permission in webExtension.requestedPermissions {
            context.setPermissionStatus(.grantedExplicitly, for: permission)
        }
        for pattern in webExtension.allRequestedMatchPatterns {
            context.setPermissionStatus(.grantedExplicitly, for: pattern)
        }
        try controller.load(context)
        contexts.removeAll { $0.uniqueIdentifier == context.uniqueIdentifier }
        contexts.append(context)
        contexts.sort { ($0.webExtension.displayName ?? "") < ($1.webExtension.displayName ?? "") }
        return context
    }

    // MARK: Installing

    func install(from text: String) {
        guard let id = Self.extensionID(in: text) else {
            store?.showToast("Ce lien ne mène pas à une extension du Chrome Web Store.")
            return
        }
        guard installing == nil else { return }
        installing = id
        Task {
            defer { installing = nil }
            do {
                let staged = try await Self.download(id)
                defer { try? FileManager.default.removeItem(at: staged) }
                let candidate = try await WKWebExtension(resourceBaseURL: staged)
                guard Self.confirm(candidate) else { return }
                let context = try await replace(id, with: staged)
                store?.showToast("\(context.webExtension.displayName ?? "L’extension") est ajoutée : son icône est dans la barre du bas.")
            } catch {
                store?.showToast("Impossible d’ajouter cette extension.")
            }
        }
    }

    private func replace(_ id: String, with staged: URL) async throws -> WKWebExtensionContext {
        let files = FileManager.default
        let target = Self.folder.appending(path: id, directoryHint: .isDirectory)
        try files.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        if let old = contexts.first(where: { $0.uniqueIdentifier == id }) { try? controller.unload(old) }
        try? files.removeItem(at: target)
        try files.moveItem(at: staged, to: target)
        return try await load(target)
    }

    private static func confirm(_ webExtension: WKWebExtension) -> Bool {
        let name = webExtension.displayName ?? "cette extension"
        let patterns = webExtension.allRequestedMatchPatterns
        let hosts = patterns.compactMap(\.host).filter { !$0.isEmpty && $0 != "*" }
        let reach: String
        if patterns.contains(where: \.matchesAllHosts) || patterns.contains(where: { $0.host == "*" }) {
            reach = "Elle pourra lire et modifier les pages de tous les sites."
        } else if !hosts.isEmpty {
            let shown = hosts.prefix(3).joined(separator: ", ")
            reach = "Elle pourra lire et modifier les pages de \(shown)\(hosts.count > 3 ? " et \(hosts.count - 3) autres sites" : "")."
        } else {
            reach = "Elle n’agit sur une page que lorsque tu cliques sur son icône."
        }
        let alert = NSAlert()
        alert.messageText = "Ajouter « \(name) » à Elio ?"
        alert.informativeText = reach + " Les extensions conçues pour Chrome marchent le plus souvent, mais pas toujours."
        if let icon = webExtension.icon(for: CGSize(width: 64, height: 64)) { alert.icon = icon }
        alert.addButton(withTitle: "Ajouter l’extension")
        alert.addButton(withTitle: "Annuler").keyEquivalent = "\u{1b}"
        return alert.runModal() == .alertFirstButtonReturn
    }

    // Downloads the package from Google's update service and unpacks it in a temporary folder.
    private static func download(_ id: String, from source: URL? = nil) async throws -> URL {
        let url = source ?? URL(string: "https://clients2.google.com/service/update2/crx?response=redirect&prodversion=140.0&acceptformat=crx2,crx3&x=id%3D\(id)%26uc")!
        let (data, _) = try await URLSession.shared.data(from: url)
        let files = FileManager.default
        let archive = files.temporaryDirectory.appending(path: "\(id)-\(UUID().uuidString).zip")
        let staged = files.temporaryDirectory.appending(path: "\(id)-\(UUID().uuidString)", directoryHint: .isDirectory)
        try zipPayload(of: data).write(to: archive)
        defer { try? files.removeItem(at: archive) }
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        unzip.arguments = ["-x", "-k", archive.path, staged.path]
        try unzip.run()
        unzip.waitUntilExit()
        guard unzip.terminationStatus == 0 else { throw InstallError.unreadable }
        return staged
    }

    enum InstallError: Error { case unreadable }

    // A .crx file is a zip archive behind a small signed header.
    private static func zipPayload(of data: Data) throws -> Data {
        let bytes = [UInt8](data)
        guard bytes.count > 16, bytes[0...3] == [0x43, 0x72, 0x32, 0x34] else {
            if bytes.starts(with: [0x50, 0x4B]) { return data }
            throw InstallError.unreadable
        }
        func uint32(_ at: Int) -> Int { Int(bytes[at]) | Int(bytes[at + 1]) << 8 | Int(bytes[at + 2]) << 16 | Int(bytes[at + 3]) << 24 }
        let start = uint32(4) == 3 ? 12 + uint32(8) : 16 + uint32(8) + uint32(12)
        guard start < bytes.count else { throw InstallError.unreadable }
        return Data(bytes[start...])
    }

    func uninstall(_ context: WKWebExtensionContext) {
        try? controller.unload(context)
        contexts.removeAll { $0 === context }
        try? FileManager.default.removeItem(at: Self.folder.appending(path: context.uniqueIdentifier, directoryHint: .isDirectory))
        store?.showToast("\(context.webExtension.displayName ?? "L’extension") est retirée.")
    }

    // MARK: Updates

    // Once a day, asks the Chrome Web Store for newer versions; one that wants more access is left for the user to re-add.
    private func updateIfDue() async {
        let defaults = UserDefaults.standard
        if let last = defaults.object(forKey: "extensionsCheckedAt") as? Date, Date.now.timeIntervalSince(last) < 86_400 { return }
        defaults.set(Date.now, forKey: "extensionsCheckedAt")
        var updated: [String] = []
        for context in contexts {
            let id = context.uniqueIdentifier
            let current = context.webExtension.version ?? "0"
            let query = URL(string: "https://clients2.google.com/service/update2/crx?response=updatecheck&prodversion=140.0&acceptformat=crx3&x=id%3D\(id)%26v%3D\(current)%26uc")!
            guard let (data, _) = try? await URLSession.shared.data(from: query), let reply = String(data: data, encoding: .utf8),
                  let match = reply.firstMatch(of: /codebase="([^"]+)"[^>]*version="([^"]+)"/),
                  let source = URL(string: String(match.output.1)),
                  String(match.output.2).compare(current, options: .numeric) == .orderedDescending,
                  let staged = try? await Self.download(id, from: source) else { continue }
            defer { try? FileManager.default.removeItem(at: staged) }
            guard let candidate = try? await WKWebExtension(resourceBaseURL: staged),
                  candidate.requestedPermissions.isSubset(of: context.webExtension.requestedPermissions),
                  candidate.allRequestedMatchPatterns.isSubset(of: context.webExtension.allRequestedMatchPatterns),
                  let fresh = try? await replace(id, with: staged) else { continue }
            updated.append(fresh.webExtension.displayName ?? id)
        }
        if !updated.isEmpty { store?.showToast("Extensions mises à jour : \(updated.joined(separator: ", ")).") }
    }

    // MARK: Tabs as extensions see them

    func tab(for session: FilSession) -> ExtensionTab {
        if let tab = tabs[session.filID] { return tab }
        let tab = ExtensionTab(session: session, extensions: self)
        tabs[session.filID] = tab
        controller.didOpenTab(tab)
        return tab
    }

    var openTabs: [ExtensionTab] {
        guard let store else { return [] }
        for (id, tab) in tabs where store.sessions[id] == nil {
            tabs[id] = nil
            controller.didCloseTab(tab, windowIsClosing: false)
        }
        return store.sessions.values.map(tab(for:)).sorted { $0.session.filID.uuidString < $1.session.filID.uuidString }
    }

    var activeTab: ExtensionTab? {
        store?.activeSession.map(tab(for:))
    }

    func activeChanged(from previous: UUID?) {
        guard let tab = activeTab else { return }
        controller.didActivateTab(tab, previousActiveTab: previous.flatMap { tabs[$0] })
    }

    func action(for context: WKWebExtensionContext) -> WKWebExtension.Action? {
        context.action(for: activeTab)
    }

    func performAction(_ context: WKWebExtensionContext) {
        if let tab = activeTab { context.userGesturePerformed(in: tab) }
        context.performAction(for: activeTab)
    }

    // MARK: Delegate

    func webExtensionController(_ controller: WKWebExtensionController, openWindowsFor extensionContext: WKWebExtensionContext) -> [any WKWebExtensionWindow] {
        [window]
    }

    func webExtensionController(_ controller: WKWebExtensionController, focusedWindowFor extensionContext: WKWebExtensionContext) -> (any WKWebExtensionWindow)? {
        window
    }

    func webExtensionController(_ controller: WKWebExtensionController, openNewTabUsing configuration: WKWebExtension.TabConfiguration,
                                for extensionContext: WKWebExtensionContext) async throws -> (any WKWebExtensionTab)? {
        guard let store, let url = configuration.url else { return nil }
        let id = store.openFil(url, inBackground: !configuration.shouldBeActive)
        return store.sessions[id].map(tab(for:))
    }

    func webExtensionController(_ controller: WKWebExtensionController, openOptionsPageFor extensionContext: WKWebExtensionContext) async throws {
        guard let store, let url = extensionContext.optionsPageURL else { return }
        _ = store.openFil(url, inBackground: false)
    }

    // Extra access asked for while running: the user decides, for this session.
    func webExtensionController(_ controller: WKWebExtensionController, promptForPermissions permissions: Set<WKWebExtension.Permission>,
                                in tab: (any WKWebExtensionTab)?, for extensionContext: WKWebExtensionContext) async -> (Set<WKWebExtension.Permission>, Date?) {
        (Self.allow(extensionContext, "de nouvelles autorisations") ? permissions : [], nil)
    }

    func webExtensionController(_ controller: WKWebExtensionController, promptForPermissionToAccess urls: Set<URL>,
                                in tab: (any WKWebExtensionTab)?, for extensionContext: WKWebExtensionContext) async -> (Set<URL>, Date?) {
        let hosts = urls.compactMap { $0.host() }.joined(separator: ", ")
        return (Self.allow(extensionContext, "l’accès à \(hosts)") ? urls : [], nil)
    }

    func webExtensionController(_ controller: WKWebExtensionController, promptForPermissionMatchPatterns matchPatterns: Set<WKWebExtension.MatchPattern>,
                                in tab: (any WKWebExtensionTab)?, for extensionContext: WKWebExtensionContext) async -> (Set<WKWebExtension.MatchPattern>, Date?) {
        (Self.allow(extensionContext, "l’accès à d’autres sites") ? matchPatterns : [], nil)
    }

    private static func allow(_ context: WKWebExtensionContext, _ what: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = "\(context.webExtension.displayName ?? "Une extension") demande \(what)."
        alert.addButton(withTitle: "Autoriser")
        alert.addButton(withTitle: "Refuser").keyEquivalent = "\u{1b}"
        return alert.runModal() == .alertFirstButtonReturn
    }

    func webExtensionController(_ controller: WKWebExtensionController, didUpdate action: WKWebExtension.Action, forExtensionContext context: WKWebExtensionContext) {
        revision += 1
    }

    func webExtensionController(_ controller: WKWebExtensionController, presentActionPopup action: WKWebExtension.Action,
                                for context: WKWebExtensionContext) async throws {
        guard let popover = action.popupPopover,
              let anchor = anchors[context.uniqueIdentifier] ?? store?.activeSession?.webView.window?.contentView else { return }
        let id = context.uniqueIdentifier
        openPopup = id
        NotificationCenter.default.addObserver(forName: NSPopover.didCloseNotification, object: popover, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if self?.openPopup == id { self?.openPopup = nil } }
        }
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .maxY)
    }
}

@MainActor
final class ExtensionWindow: NSObject, WKWebExtensionWindow {
    weak var extensions: WebExtensions?

    init(extensions: WebExtensions) { self.extensions = extensions }

    func tabs(for context: WKWebExtensionContext) -> [any WKWebExtensionTab] { extensions?.openTabs ?? [] }
    func activeTab(for context: WKWebExtensionContext) -> (any WKWebExtensionTab)? { extensions?.activeTab }
    func windowType(for context: WKWebExtensionContext) -> WKWebExtension.WindowType { .normal }
    func windowState(for context: WKWebExtensionContext) -> WKWebExtension.WindowState { .normal }
    func isPrivate(for context: WKWebExtensionContext) -> Bool { false }
    func frame(for context: WKWebExtensionContext) -> CGRect { extensions?.activeTab?.session.webView.window?.frame ?? .zero }
    func screenFrame(for context: WKWebExtensionContext) -> CGRect { extensions?.activeTab?.session.webView.window?.screen?.frame ?? .zero }
}

@MainActor
final class ExtensionTab: NSObject, WKWebExtensionTab {
    let session: FilSession
    weak var extensions: WebExtensions?

    init(session: FilSession, extensions: WebExtensions) {
        self.session = session
        self.extensions = extensions
    }

    func window(for context: WKWebExtensionContext) -> (any WKWebExtensionWindow)? {
        extensions.flatMap { $0.controller.delegate?.webExtensionController?($0.controller, focusedWindowFor: context) }
    }

    func indexInWindow(for context: WKWebExtensionContext) -> Int {
        extensions?.openTabs.firstIndex { $0 === self } ?? 0
    }

    func webView(for context: WKWebExtensionContext) -> WKWebView? { session.webView }
    func title(for context: WKWebExtensionContext) -> String? { session.webView.title }
    func url(for context: WKWebExtensionContext) -> URL? { session.webView.url }
    func isLoadingComplete(for context: WKWebExtensionContext) -> Bool { !session.webView.isLoading }
    func isSelected(for context: WKWebExtensionContext) -> Bool { extensions?.activeTab === self }

    func loadURL(_ url: URL, for context: WKWebExtensionContext) async throws { session.load(url) }
    func reload(fromOrigin: Bool, for context: WKWebExtensionContext) async throws {
        if fromOrigin { session.webView.reloadFromOrigin() } else { session.webView.reload() }
    }
    func goBack(for context: WKWebExtensionContext) async throws { session.webView.goBack() }
    func goForward(for context: WKWebExtensionContext) async throws { session.webView.goForward() }
    func activate(for context: WKWebExtensionContext) async throws { extensions?.store?.select(session.filID) }
    func close(for context: WKWebExtensionContext) async throws { extensions?.store?.archive(session.filID) }
}

// MARK: Views

// An extension's icon in the dock: a click opens its popup right above it.
struct ExtensionButton: View {
    let extensions: WebExtensions
    let context: WKWebExtensionContext

    var body: some View {
        let _ = extensions.revision
        let action = extensions.action(for: context)
        let size = CGSize(width: 16, height: 16)
        Button { extensions.performAction(context) } label: {
            Group {
                if let icon = action?.icon(for: size) ?? context.webExtension.icon(for: size) {
                    Image(nsImage: icon).resizable().frame(width: 16, height: 16)
                } else {
                    Image(systemName: "puzzlepiece.extension").font(.system(size: 14))
                }
            }
            .overlay(alignment: .topTrailing) {
                if let badge = action?.badgeText, !badge.isEmpty {
                    Text(badge)
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 3)
                        .background(.red, in: .capsule)
                        .offset(x: 7, y: -6)
                        .fixedSize()
                }
            }
        }
        .buttonStyle(IconButtonStyle(width: 30, height: 26))
        .background(ViewAnchor { extensions.anchors[context.uniqueIdentifier] = $0 })
        .help(action?.label ?? context.webExtension.displayName ?? "Extension")
        .accessibilityLabel(context.webExtension.displayName ?? "Extension")
        .contextMenu { ExtensionMenu(extensions: extensions, context: context) }
    }
}

struct ExtensionMenu: View {
    let extensions: WebExtensions
    let context: WKWebExtensionContext

    var body: some View {
        if context.optionsPageURL != nil {
            Button("Options") { if let url = context.optionsPageURL { _ = extensions.store?.openFil(url, inBackground: false) } }
        }
        Button("Retirer « \(context.webExtension.displayName ?? "l’extension") »", role: .destructive) { extensions.uninstall(context) }
    }
}

private struct ViewAnchor: NSViewRepresentable {
    let found: (NSView) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = ClickThroughView()
        DispatchQueue.main.async { found(view) }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

// On a Chrome Web Store page, offers what Chrome's own button would do.
struct ChromeStorePill: View {
    let extensions: WebExtensions
    let url: URL

    var body: some View {
        let id = WebExtensions.extensionID(in: url.path()) ?? ""
        let installed = extensions.installed(id)
        Button { if !installed { extensions.install(from: url.absoluteString) } } label: {
            HStack(spacing: 8) {
                Image(systemName: installed ? "checkmark.circle.fill" : "puzzlepiece.extension.fill")
                    .foregroundStyle(installed ? AnyShapeStyle(.green) : AnyShapeStyle(.tint))
                Text(installed ? "Déjà dans Elio" : extensions.installing == id ? "Ajout en cours…" : "Ajouter à Elio")
                    .fontWeight(.semibold)
            }
            .font(.system(size: 13))
            .padding(.horizontal, 16)
            .frame(height: 36)
            .glassEffect(.regular.interactive(), in: .capsule)
        }
        .buttonStyle(.plain)
        .disabled(installed || extensions.installing != nil)
    }
}

struct ExtensionsCommands: View {
    let extensions: WebExtensions
    let store: Store

    var body: some View {
        Button("Trouver des extensions…") { _ = store.openFil(WebExtensions.store, inBackground: false) }
        Button("Ajouter depuis un lien…") {
            if let link = promptText("Lien de l’extension dans le Chrome Web Store", value: "") { extensions.install(from: link) }
        }
        if !extensions.contexts.isEmpty { Divider() }
        ForEach(extensions.contexts, id: \.uniqueIdentifier) { context in
            Menu(context.webExtension.displayName ?? context.uniqueIdentifier) {
                Button("Ouvrir") { extensions.performAction(context) }
                ExtensionMenu(extensions: extensions, context: context)
            }
        }
    }
}
