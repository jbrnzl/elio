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
    @ObservationIgnored let controller: WKWebExtensionController
    @ObservationIgnored weak var library: Library?
    var store: Store? { library?.frontWindow }
    private(set) var contexts: [WKWebExtensionContext] = []
    private(set) var disabled = Set(UserDefaults.standard.stringArray(forKey: "disabledExtensions") ?? [])
    private(set) var installing: String?
    // The extension whose popup is open: the dock stays up under it.
    private(set) var openPopup: String?
    // Bumped when an extension changes its icon or badge.
    private(set) var revision = 0
    @ObservationIgnored var anchors: [String: NSView] = [:]
    @ObservationIgnored private var ready = false
    @ObservationIgnored private var waiting: [() -> Void] = []
    @ObservationIgnored private var tabs: [UUID: ExtensionTab] = [:]
    // One per Elio window, as extensions see them.
    @ObservationIgnored private var windows: [ObjectIdentifier: ExtensionWindow] = [:]
    @ObservationIgnored private var managerWindow: NSWindow?
    @ObservationIgnored private var pageWindows: [String: NSWindow] = [:]
    @ObservationIgnored private var asking: [String: Task<Bool, Never>] = [:]
    @ObservationIgnored private var refused: Set<String> = []

    init(persistent: Bool = true) {
        let configuration: WKWebExtensionController.Configuration = persistent ? .default() : .nonPersistent()
        let pages = configuration.webViewConfiguration ?? WKWebViewConfiguration()
        pages.applicationNameForUserAgent = "Chrome/140.0.0.0 Safari/605.1.15"
        configuration.webViewConfiguration = pages
        controller = WKWebExtensionController(configuration: configuration)
        // A private window never loads extensions, so its pages need not wait for them.
        ready = !persistent
        super.init()
    }

    func start(with store: Store) {
        library = store.library
        controller.delegate = self
        let changes: [Notification.Name] = [
            WKWebExtensionContext.permissionsWereGrantedNotification, WKWebExtensionContext.permissionsWereDeniedNotification,
            WKWebExtensionContext.grantedPermissionsWereRemovedNotification, WKWebExtensionContext.deniedPermissionsWereRemovedNotification,
            WKWebExtensionContext.permissionMatchPatternsWereGrantedNotification, WKWebExtensionContext.permissionMatchPatternsWereDeniedNotification,
            WKWebExtensionContext.grantedPermissionMatchPatternsWereRemovedNotification, WKWebExtensionContext.deniedPermissionMatchPatternsWereRemovedNotification,
        ]
        for name in changes {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let context = note.object as? WKWebExtensionContext
                MainActor.assumeIsolated {
                    guard let self, let context, self.contexts.contains(where: { $0 === context }) else { return }
                    self.saveAccess(context)
                    self.revision += 1
                }
            }
        }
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

    var enabled: [WKWebExtensionContext] { contexts.filter { !disabled.contains($0.uniqueIdentifier) } }

    func isEnabled(_ context: WKWebExtensionContext) -> Bool { !disabled.contains(context.uniqueIdentifier) }

    func setEnabled(_ context: WKWebExtensionContext, _ on: Bool) {
        let id = context.uniqueIdentifier
        if on {
            disabled.remove(id)
            if !context.isLoaded { try? controller.load(context) }
        } else {
            disabled.insert(id)
            pageWindows.removeValue(forKey: id)?.close()
            if context.isLoaded { try? controller.unload(context) }
        }
        UserDefaults.standard.set(disabled.sorted(), forKey: "disabledExtensions")
    }

    static func extensionID(in text: String) -> String? {
        text.firstMatch(of: /[a-p]{32}/).map { String($0.output) }
    }

    // A stable address keeps the extension's own links to its pages valid across launches.
    @discardableResult
    private func load(_ folder: URL) async throws -> WKWebExtensionContext {
        Self.addCompatibility(to: folder)
        let webExtension = try await WKWebExtension(resourceBaseURL: folder)
        let context = WKWebExtensionContext(for: webExtension)
        let id = folder.lastPathComponent
        context.uniqueIdentifier = id
        if let base = URL(string: "webkit-extension://\(id)/") { context.baseURL = base }
        context.isInspectable = true
        restoreAccess(context)
        if !disabled.contains(id) { try controller.load(context) }
        contexts.removeAll { $0.uniqueIdentifier == context.uniqueIdentifier }
        contexts.append(context)
        contexts.sort { ($0.webExtension.displayName ?? "") < ($1.webExtension.displayName ?? "") }
        return context
    }

    // MARK: Compatibility

    private static let compatFile = "elio-compat.js"
    private static let compatCode = """
        /* elio-compat */
        (() => {
            const api = globalThis.chrome ?? globalThis.browser;
            if (!api) return;
            // WebKit rebuilds these objects once nothing holds them, losing what is added below.
            globalThis.__elioCompat = [api, api.scripting, api.permissions];
            if (api.scripting && !api.scripting.ExecutionWorld) {
                try { Object.defineProperty(api.scripting, "ExecutionWorld", { value: Object.freeze({ ISOLATED: "ISOLATED", MAIN: "MAIN" }) }) } catch {}
            }
            const contains = api.permissions?.contains?.bind(api.permissions);
            if (contains) {
                api.permissions.contains = (query, callback) => {
                    let answer;
                    try { answer = Promise.resolve(contains(query)).catch(() => false) } catch { answer = Promise.resolve(false) }
                    if (!callback) return answer;
                    answer.then(callback);
                };
            }
        })();
        /* elio-compat end */

        """

    // Fills small gaps between WebKit and Chrome before the extension's own code runs.
    static func addCompatibility(to folder: URL) {
        let files = FileManager.default
        try? compatCode.write(to: folder.appending(path: compatFile), atomically: true, encoding: .utf8)
        if let data = try? Data(contentsOf: folder.appending(path: "manifest.json")),
           let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let worker = (manifest["background"] as? [String: Any])?["service_worker"] as? String {
            let url = folder.appending(path: worker.trimmingPrefix("/"))
            if var code = try? String(contentsOf: url, encoding: .utf8), !code.hasPrefix(compatCode) {
                if code.hasPrefix("/* elio-compat */"), let end = code.firstRange(of: "/* elio-compat end */\n\n") {
                    code.removeSubrange(..<end.upperBound)
                }
                try? (compatCode + code).write(to: url, atomically: true, encoding: .utf8)
            }
        }
        let pages = files.enumerator(at: folder, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL }.filter { $0.pathExtension == "html" } ?? []
        for page in pages {
            guard var html = try? String(contentsOf: page, encoding: .utf8), !html.contains(compatFile) else { continue }
            let tag = "<script src=\"/\(compatFile)\"></script>"
            if let head = html.firstRange(of: /<head[^>]*>/.ignoresCase()) {
                html.insert(contentsOf: tag, at: head.upperBound)
            } else {
                html = tag + html
            }
            try? html.write(to: page, atomically: true, encoding: .utf8)
        }
    }

    // MARK: Access

    private static func accessKey(_ id: String) -> String { "extensionAccess.\(id)" }

    static func requiredSites(of webExtension: WKWebExtension) -> Set<WKWebExtension.MatchPattern> {
        webExtension.requestedPermissionMatchPatterns.union(webExtension.allRequestedMatchPatterns)
    }

    // What the user accepted when adding the extension, then every answer given since; optional access waits to be asked.
    private func restoreAccess(_ context: WKWebExtensionContext) {
        let webExtension = context.webExtension
        for permission in webExtension.requestedPermissions { context.setPermissionStatus(.grantedExplicitly, for: permission) }
        guard let saved = UserDefaults.standard.dictionary(forKey: Self.accessKey(context.uniqueIdentifier)) as? [String: [String]] else {
            for pattern in Self.requiredSites(of: webExtension) { context.setPermissionStatus(.grantedExplicitly, for: pattern) }
            saveAccess(context)
            return
        }
        for (key, status) in [("granted", WKWebExtensionContext.PermissionStatus.grantedExplicitly), ("denied", .deniedExplicitly)] {
            for name in saved[key] ?? [] { context.setPermissionStatus(status, for: WKWebExtension.Permission(rawValue: name)) }
        }
        for (key, status) in [("grantedSites", WKWebExtensionContext.PermissionStatus.grantedExplicitly), ("deniedSites", .deniedExplicitly)] {
            for string in saved[key] ?? [] {
                if let pattern = try? WKWebExtension.MatchPattern(string: string) { context.setPermissionStatus(status, for: pattern) }
            }
        }
    }

    private func saveAccess(_ context: WKWebExtensionContext) {
        let access: [String: [String]] = [
            "granted": context.grantedPermissions.keys.map(\.rawValue).sorted(),
            "denied": context.deniedPermissions.keys.map(\.rawValue).sorted(),
            "grantedSites": context.grantedPermissionMatchPatterns.keys.map(\.string).sorted(),
            "deniedSites": context.deniedPermissionMatchPatterns.keys.map(\.string).sorted(),
        ]
        UserDefaults.standard.set(access, forKey: Self.accessKey(context.uniqueIdentifier))
    }

    struct AccessItem: Identifiable {
        let id: String
        let label: String
        let granted: Bool
        let required: Bool
        // A required API permission stays on: the extension would break without it.
        var editable = true
        let set: (Bool) -> Void
    }

    func accessItems(_ context: WKWebExtensionContext) -> [AccessItem] {
        let webExtension = context.webExtension
        let required = Self.requiredSites(of: webExtension)
        let sites = required.union(webExtension.optionalPermissionMatchPatterns).sorted { $0.string < $1.string }
        let permissions = webExtension.requestedPermissions.union(webExtension.optionalPermissions).sorted { $0.rawValue < $1.rawValue }
        let siteItems = sites.map { pattern in
            AccessItem(id: "site:" + pattern.string, label: Self.label(for: pattern),
                       granted: context.permissionStatus(for: pattern).rawValue > 1, required: required.contains(pattern)) { on in
                // Setting `.unknown` leaves a manifest pattern granted; dropping it from the dictionary does not.
                if on {
                    context.setPermissionStatus(.grantedExplicitly, for: pattern)
                } else {
                    context.grantedPermissionMatchPatterns = context.grantedPermissionMatchPatterns.filter { $0.key.string != pattern.string }
                }
                self.saveAccess(context)
                self.refused = self.refused.filter { !$0.hasPrefix(context.uniqueIdentifier + "|") }
                self.revision += 1
            }
        }
        let permissionItems = permissions.map { permission in
            let required = webExtension.requestedPermissions.contains(permission)
            return AccessItem(id: permission.rawValue, label: Self.label(for: permission),
                       granted: context.permissionStatus(for: permission).rawValue > 1,
                       required: required, editable: !required) { on in
                context.setPermissionStatus(on ? .grantedExplicitly : .unknown, for: permission)
                self.saveAccess(context)
                self.refused = self.refused.filter { !$0.hasPrefix(context.uniqueIdentifier + "|") }
                self.revision += 1
            }
        }
        return siteItems + permissionItems
    }

    func accessSummary(_ context: WKWebExtensionContext) -> String {
        if context.hasAccessToAllHosts || context.hasAccessToAllURLs { return "Peut lire et modifier tous les sites" }
        let hosts = Set(context.currentPermissionMatchPatterns.compactMap(\.host).filter { !$0.isEmpty })
        if hosts.isEmpty { return "N’agit que lorsque tu cliques sur son icône" }
        return hosts.count == 1 ? "Peut lire et modifier \(hosts.first!)" : "Peut lire et modifier \(hosts.count) sites"
    }

    static func label(for pattern: WKWebExtension.MatchPattern) -> String {
        if pattern.matchesAllURLs || pattern.matchesAllHosts || pattern.host == "*" {
            return pattern.scheme == "http" ? "Tous les sites (http)" : pattern.scheme == "https" ? "Tous les sites (https)" : "Tous les sites"
        }
        if pattern.scheme == "file" { return "Fichiers ouverts dans Elio" }
        guard let host = pattern.host, !host.isEmpty else { return pattern.string }
        return host.replacing("*.", with: "")
    }

    static func label(for permission: WKWebExtension.Permission) -> String {
        switch permission {
        case .activeTab: "La page affichée, quand tu cliques sur son icône"
        case .alarms: "Se réveiller à heure fixe"
        case .clipboardWrite: "Écrire dans le presse-papiers"
        case .contextMenus, .menus: "Ajouter des menus"
        case .cookies: "Lire et modifier les cookies"
        case .declarativeNetRequest, .declarativeNetRequestWithHostAccess: "Bloquer ou modifier des requêtes"
        case .declarativeNetRequestFeedback: "Voir les requêtes bloquées"
        case .nativeMessaging: "Parler à une app du Mac"
        case WKWebExtension.Permission(rawValue: "notifications"): "Afficher des notifications"
        case .scripting: "Ajouter du code aux pages"
        case .storage: "Garder ses données"
        case .unlimitedStorage: "Garder des données sans limite de taille"
        case .tabs: "Voir les pages ouvertes"
        case .webNavigation: "Suivre la navigation"
        case .webRequest: "Observer les requêtes"
        default: permission.rawValue
        }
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
                UserDefaults.standard.removeObject(forKey: Self.accessKey(id))
                let context = try await replace(id, with: staged)
                store?.showToast("\(context.webExtension.displayName ?? "L’extension") est ajoutée : son icône est dans la barre du haut.")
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
        let patterns = requiredSites(of: webExtension)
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
        let name = context.webExtension.displayName ?? "cette extension"
        let alert = NSAlert()
        alert.messageText = "Retirer « \(name) » ?"
        alert.informativeText = "Ses réglages et les données qu’elle garde seront effacés."
        if let icon = context.webExtension.icon(for: CGSize(width: 64, height: 64)) { alert.icon = icon }
        alert.addButton(withTitle: "Retirer").hasDestructiveAction = true
        alert.addButton(withTitle: "Annuler").keyEquivalent = "\u{1b}"
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let id = context.uniqueIdentifier
        contexts.removeAll { $0 === context }
        anchors[id] = nil
        pageWindows.removeValue(forKey: id)?.close()
        disabled.remove(id)
        UserDefaults.standard.set(disabled.sorted(), forKey: "disabledExtensions")
        UserDefaults.standard.removeObject(forKey: Self.accessKey(id))
        try? FileManager.default.removeItem(at: Self.folder.appending(path: id, directoryHint: .isDirectory))
        Task {
            let types: Set<WKWebExtension.DataType> = [.local, .session, .synchronized]
            if !context.isLoaded { try? controller.load(context) }
            if let record = await controller.dataRecord(ofTypes: types, for: context) {
                await controller.removeData(ofTypes: types, from: [record])
            }
            try? controller.unload(context)
        }
        store?.showToast("\(name) est retirée.")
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

    func closeTab(_ id: UUID) {
        guard let tab = tabs.removeValue(forKey: id) else { return }
        controller.didCloseTab(tab, windowIsClosing: false)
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

    func activeChanged(in store: Store, from previous: UUID?) {
        guard let tab = store.activeSession.map(tab(for:)) else { return }
        controller.didActivateTab(tab, previousActiveTab: previous.flatMap { tabs[$0] })
    }

    func window(for store: Store) -> ExtensionWindow {
        if let window = windows[ObjectIdentifier(store)] { return window }
        let window = ExtensionWindow(store: store, extensions: self)
        windows[ObjectIdentifier(store)] = window
        return window
    }

    func windowOpened(_ store: Store) {
        controller.didOpenWindow(window(for: store))
    }

    func windowClosed(_ store: Store) {
        guard let window = windows.removeValue(forKey: ObjectIdentifier(store)) else { return }
        controller.didCloseWindow(window)
    }

    func windowFocused(_ store: Store) {
        controller.didFocusWindow(window(for: store))
    }

    // Before a fil changes window: the returned call tells extensions once it has.
    func moving(_ id: UUID) -> (() -> Void)? {
        guard let tab = tabs[id], let old = window(of: tab) else { return nil }
        let index = index(of: tab)
        return { [weak self] in
            guard let self, window(of: tab) !== old else { return }
            controller.didMoveTab(tab, from: index, in: old)
        }
    }

    func index(of tab: ExtensionTab) -> Int {
        let window = window(of: tab)
        return openTabs.filter { self.window(of: $0) === window }.firstIndex { $0 === tab } ?? 0
    }

    // A tab belongs to the window showing it; the others to the window in front.
    func window(of tab: ExtensionTab) -> ExtensionWindow? {
        guard let library else { return nil }
        return (library.window(showing: tab.session.filID) ?? library.frontWindow).map(window(for:))
    }

    func action(for context: WKWebExtensionContext) -> WKWebExtension.Action? {
        context.action(for: activeTab)
    }

    func openOptions(_ context: WKWebExtensionContext) {
        if let url = context.optionsPageURL { openPage(url, of: context) }
    }

    // Extension pages only load in a web view built from their own context's configuration.
    func openPage(_ url: URL, of context: WKWebExtensionContext) {
        let id = context.uniqueIdentifier
        if let window = pageWindows[id], window.isVisible, let webView = window.contentView as? WKWebView {
            if webView.url != url { webView.load(URLRequest(url: url)) }
            window.makeKeyAndOrderFront(nil)
            return
        }
        guard let configuration = context.webViewConfiguration else { return }
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 900, height: 680), configuration: configuration)
        webView.isInspectable = true
        let window = NSWindow(contentRect: webView.frame, styleMask: [.titled, .closable, .resizable, .miniaturizable],
                              backing: .buffered, defer: false)
        window.title = context.webExtension.displayName ?? "Extension"
        window.contentView = webView
        window.isReleasedWhenClosed = false
        place(window)
        context.loadBackgroundContent { _ in webView.load(URLRequest(url: url)) }
        pageWindows[id] = window
        window.makeKeyAndOrderFront(nil)
    }

    private func place(_ window: NSWindow) {
        guard let main = store?.activeSession?.webView.window ?? NSApp.mainWindow else { return window.center() }
        let frame = main.frame, size = window.frame.size
        window.setFrameOrigin(CGPoint(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2))
    }

    func showManager() {
        if managerWindow == nil {
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 560, height: 480),
                                  styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            window.title = "Extensions"
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: ExtensionsManager(extensions: self))
            place(window)
            managerWindow = window
        }
        managerWindow?.makeKeyAndOrderFront(nil)
    }

    // An idle background is unloaded by WebKit, and the popup's first messages would find no one: wake it first.
    func performAction(_ context: WKWebExtensionContext) {
        let tab = activeTab
        if let tab { context.userGesturePerformed(in: tab) }
        context.loadBackgroundContent { _ in context.performAction(for: tab) }
    }

    // MARK: Delegate

    func webExtensionController(_ controller: WKWebExtensionController, openWindowsFor extensionContext: WKWebExtensionContext) -> [any WKWebExtensionWindow] {
        (library?.windows ?? []).map(window(for:))
    }

    func webExtensionController(_ controller: WKWebExtensionController, focusedWindowFor extensionContext: WKWebExtensionContext) -> (any WKWebExtensionWindow)? {
        store.map(window(for:))
    }

    func webExtensionController(_ controller: WKWebExtensionController, openNewTabUsing configuration: WKWebExtension.TabConfiguration,
                                for extensionContext: WKWebExtensionContext) async throws -> (any WKWebExtensionTab)? {
        guard let store, let url = configuration.url else { return nil }
        if url.scheme == "webkit-extension" {
            openPage(url, of: extensionContext)
            return nil
        }
        let id = store.openFil(url, inBackground: !configuration.shouldBeActive)
        return store.sessions[id].map(tab(for:))
    }

    func webExtensionController(_ controller: WKWebExtensionController, openOptionsPageFor extensionContext: WKWebExtensionContext) async throws {
        openOptions(extensionContext)
    }

    // Extra access asked for while running: a yes is kept, a no lasts until Elio quits; both can be changed in Gérer les extensions.
    func webExtensionController(_ controller: WKWebExtensionController, promptForPermissions permissions: Set<WKWebExtension.Permission>,
                                in tab: (any WKWebExtensionTab)?, for extensionContext: WKWebExtensionContext) async -> (Set<WKWebExtension.Permission>, Date?) {
        let missing = permissions.filter { extensionContext.permissionStatus(for: $0).rawValue <= 1 }
        let keys = missing.map(\.rawValue)
        guard !missing.isEmpty else { return (permissions, nil) }
        guard await ask(extensionContext, keys, missing.map(Self.label(for:))) else { return ([], nil) }
        return (permissions, nil)
    }

    func webExtensionController(_ controller: WKWebExtensionController, promptForPermissionToAccess urls: Set<URL>,
                                in tab: (any WKWebExtensionTab)?, for extensionContext: WKWebExtensionContext) async -> (Set<URL>, Date?) {
        let hosts = Set(urls.filter { !extensionContext.hasAccess(to: $0) }.compactMap { $0.host() })
        guard !hosts.isEmpty else { return (urls, nil) }
        guard await ask(extensionContext, Array(hosts), hosts.map { "Lire et modifier \($0)" }) else { return ([], nil) }
        for host in hosts {
            if let pattern = try? WKWebExtension.MatchPattern(scheme: "*", host: host, path: "/*") {
                extensionContext.setPermissionStatus(.grantedExplicitly, for: pattern)
            }
        }
        return (urls, nil)
    }

    func webExtensionController(_ controller: WKWebExtensionController, promptForPermissionMatchPatterns matchPatterns: Set<WKWebExtension.MatchPattern>,
                                in tab: (any WKWebExtensionTab)?, for extensionContext: WKWebExtensionContext) async -> (Set<WKWebExtension.MatchPattern>, Date?) {
        let missing = matchPatterns.filter { extensionContext.permissionStatus(for: $0).rawValue <= 1 }
        guard !missing.isEmpty else { return (matchPatterns, nil) }
        let asked = missing.map { "Lire et modifier : " + Self.label(for: $0) }
        guard await ask(extensionContext, missing.map(\.string), asked) else { return ([], nil) }
        return (matchPatterns, nil)
    }

    // Several requests can arrive at once: they share one dialog, and a refusal is not asked again until Elio quits.
    private func ask(_ context: WKWebExtensionContext, _ keys: [String], _ asked: [String]) async -> Bool {
        let id = context.uniqueIdentifier
        let scoped = Set(keys.map { id + "|" + $0 })
        if scoped.isSubset(of: refused) { return false }
        let key = scoped.sorted().joined(separator: ",")
        if let pending = asking[key] { return await pending.value }
        let question = Task { Self.allow(context, Set(asked).sorted()) }
        asking[key] = question
        let answer = await question.value
        asking[key] = nil
        if !answer { refused.formUnion(scoped) }
        return answer
    }

    private static func allow(_ context: WKWebExtensionContext, _ asked: [String]) -> Bool {
        let alert = NSAlert()
        alert.messageText = "« \(context.webExtension.displayName ?? "Une extension") » demande plus d’accès"
        alert.informativeText = asked.map { "• \($0)" }.joined(separator: "\n")
            + "\n\nTu pourras changer d’avis dans Extensions › Gérer les extensions."
        if let icon = context.webExtension.icon(for: CGSize(width: 64, height: 64)) { alert.icon = icon }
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
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
    }
}

@MainActor
final class ExtensionWindow: NSObject, WKWebExtensionWindow {
    weak var store: Store?
    weak var extensions: WebExtensions?

    init(store: Store, extensions: WebExtensions) {
        self.store = store
        self.extensions = extensions
    }

    func tabs(for context: WKWebExtensionContext) -> [any WKWebExtensionTab] {
        guard let extensions else { return [] }
        return extensions.openTabs.filter { extensions.window(of: $0) === self }
    }

    func activeTab(for context: WKWebExtensionContext) -> (any WKWebExtensionTab)? { store?.activeSession.flatMap { extensions?.tab(for: $0) } }
    func windowType(for context: WKWebExtensionContext) -> WKWebExtension.WindowType { .normal }
    func windowState(for context: WKWebExtensionContext) -> WKWebExtension.WindowState { .normal }
    func isPrivate(for context: WKWebExtensionContext) -> Bool { false }
    func frame(for context: WKWebExtensionContext) -> CGRect { store?.window?.frame ?? .zero }
    func screenFrame(for context: WKWebExtensionContext) -> CGRect { store?.window?.screen?.frame ?? .zero }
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
        extensions?.window(of: self)
    }

    func indexInWindow(for context: WKWebExtensionContext) -> Int { extensions?.index(of: self) ?? 0 }

    func webView(for context: WKWebExtensionContext) -> WKWebView? { session.webView }
    func title(for context: WKWebExtensionContext) -> String? { session.webView.title }
    func url(for context: WKWebExtensionContext) -> URL? { session.webView.url }
    func isLoadingComplete(for context: WKWebExtensionContext) -> Bool { !session.webView.isLoading }
    func isSelected(for context: WKWebExtensionContext) -> Bool { extensions?.activeTab === self }

    func loadURL(_ url: URL, for context: WKWebExtensionContext) async throws { session.load(url) }
    func reload(fromOrigin: Bool, for context: WKWebExtensionContext) async throws {
        if fromOrigin { session.webView.reloadFromOrigin() } else { session.webView.reload() }
    }
    func goBack(for context: WKWebExtensionContext) async throws { session.goBack(via: "extension") }
    func goForward(for context: WKWebExtensionContext) async throws { session.goForward(via: "extension") }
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
        let on = extensions.isEnabled(context)
        if on, context.optionsPageURL != nil {
            Button("Options") { extensions.openOptions(context) }
        }
        Button(on ? "Désactiver" : "Activer") { extensions.setEnabled(context, !on) }
        Button("Autorisations…") { extensions.showManager() }
        Divider()
        Button("Retirer « \(context.webExtension.displayName ?? "l’extension") »…", role: .destructive) { extensions.uninstall(context) }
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
        Button("Gérer les extensions…") { extensions.showManager() }
        Button("Trouver des extensions…") { _ = store.openFil(WebExtensions.store, inBackground: false) }
        Button("Ajouter depuis un lien…") {
            if let link = promptText("Lien de l’extension dans le Chrome Web Store", value: "") { extensions.install(from: link) }
        }
        if !extensions.contexts.isEmpty { Divider() }
        ForEach(extensions.contexts, id: \.uniqueIdentifier) { context in
            Menu(context.webExtension.displayName ?? context.uniqueIdentifier) {
                if extensions.isEnabled(context) { Button("Ouvrir") { extensions.performAction(context) } }
                ExtensionMenu(extensions: extensions, context: context)
            }
        }
    }
}
