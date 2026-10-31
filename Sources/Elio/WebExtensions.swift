import AppKit
import SwiftUI
import WebKit

// Web extensions (the Chrome and Safari format) run inside Elio's own pages through WebKit.
@MainActor
@Observable
final class WebExtensions: NSObject, WKWebExtensionControllerDelegate {
    static let folder = AppFolder.url.appending(path: "Extensions", directoryHint: .isDirectory)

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
        }
    }

    @discardableResult
    func load(_ folder: URL) async throws -> WKWebExtensionContext {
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
        return context
    }

    // Takes a Chrome Web Store link or extension ID, downloads the package and unpacks it next to Elio's data.
    func install(_ input: String) async throws -> String {
        guard let id = input.firstMatch(of: /[a-p]{32}/).map({ String($0.output) }) else { throw InstallError.notAnExtension }
        let source = URL(string: "https://clients2.google.com/service/update2/crx?response=redirect&prodversion=140.0&acceptformat=crx2,crx3&x=id%3D\(id)%26uc")!
        let (data, _) = try await URLSession.shared.data(from: source)
        let zip = try Self.zipPayload(of: data)
        let files = FileManager.default
        let target = Self.folder.appending(path: id, directoryHint: .isDirectory)
        try files.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        if let old = contexts.first(where: { $0.uniqueIdentifier == id }) { try? controller.unload(old) }
        try? files.removeItem(at: target)
        let archive = files.temporaryDirectory.appending(path: "\(id).zip")
        try zip.write(to: archive)
        defer { try? files.removeItem(at: archive) }
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        unzip.arguments = ["-x", "-k", archive.path, target.path]
        try unzip.run()
        unzip.waitUntilExit()
        guard unzip.terminationStatus == 0 else { throw InstallError.unreadable }
        let context = try await load(target)
        return context.webExtension.displayName ?? id
    }

    enum InstallError: Error { case notAnExtension, unreadable }

    // A .crx file is a zip archive behind a small signed header.
    private static func zipPayload(of data: Data) throws -> Data {
        let bytes = [UInt8](data)
        guard bytes.count > 16, bytes[0...3] == [0x43, 0x72, 0x32, 0x34] else {
            if bytes.starts(with: [0x50, 0x4B]) { return data }
            throw InstallError.unreadable
        }
        func uint32(_ at: Int) -> Int { Int(bytes[at]) | Int(bytes[at + 1]) << 8 | Int(bytes[at + 2]) << 16 | Int(bytes[at + 3]) << 24 }
        let version = uint32(4)
        let start = version == 3 ? 12 + uint32(8) : 16 + uint32(8) + uint32(12)
        guard start < bytes.count else { throw InstallError.unreadable }
        return Data(bytes[start...])
    }

    func uninstall(_ context: WKWebExtensionContext) {
        try? controller.unload(context)
        contexts.removeAll { $0 === context }
        try? FileManager.default.removeItem(at: Self.folder.appending(path: context.uniqueIdentifier, directoryHint: .isDirectory))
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
        return store.sessions.values.map(tab(for:)).sorted { $0.session.filID.uuidString < $1.session.filID.uuidString }
    }

    var activeTab: ExtensionTab? {
        store?.activeSession.map(tab(for:))
    }

    func activeChanged(from previous: UUID?) {
        guard let tab = activeTab else { return }
        controller.didActivateTab(tab, previousActiveTab: previous.flatMap { tabs[$0] })
    }

    func sessionClosed(_ id: UUID) {
        guard let tab = tabs.removeValue(forKey: id) else { return }
        controller.didCloseTab(tab, windowIsClosing: false)
    }

    func performAction(_ context: WKWebExtensionContext) {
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

    func webExtensionController(_ controller: WKWebExtensionController, promptForPermissions permissions: Set<WKWebExtension.Permission>,
                                in tab: (any WKWebExtensionTab)?, for extensionContext: WKWebExtensionContext) async -> (Set<WKWebExtension.Permission>, Date?) {
        (permissions, nil)
    }

    func webExtensionController(_ controller: WKWebExtensionController, promptForPermissionToAccess urls: Set<URL>,
                                in tab: (any WKWebExtensionTab)?, for extensionContext: WKWebExtensionContext) async -> (Set<URL>, Date?) {
        (urls, nil)
    }

    func webExtensionController(_ controller: WKWebExtensionController, promptForPermissionMatchPatterns matchPatterns: Set<WKWebExtension.MatchPattern>,
                                in tab: (any WKWebExtensionTab)?, for extensionContext: WKWebExtensionContext) async -> (Set<WKWebExtension.MatchPattern>, Date?) {
        (matchPatterns, nil)
    }

    func webExtensionController(_ controller: WKWebExtensionController, presentActionPopup action: WKWebExtension.Action,
                                for context: WKWebExtensionContext) async throws {
        guard let popover = action.popupPopover, let view = store?.activeSession?.webView.window?.contentView else { return }
        let anchor = NSRect(x: view.bounds.maxX - 60, y: view.bounds.maxY - 12, width: 1, height: 1)
        popover.show(relativeTo: anchor, of: view, preferredEdge: .minY)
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
    func frame(for context: WKWebExtensionContext) -> CGRect { NSApp.mainWindow?.frame ?? .zero }
    func screenFrame(for context: WKWebExtensionContext) -> CGRect { NSApp.mainWindow?.screen?.frame ?? .zero }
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

struct ExtensionsMenu: View {
    let extensions: WebExtensions
    let store: Store

    var body: some View {
        Button("Installer depuis le Chrome Web Store…") {
            guard let input = promptText("Lien ou identifiant de l’extension", value: "") else { return }
            Task {
                do {
                    let name = try await extensions.install(input)
                    store.showToast("Extension installée : \(name)")
                } catch {
                    store.showToast("Installation impossible : \(error.localizedDescription)")
                }
            }
        }
        if !extensions.contexts.isEmpty { Divider() }
        ForEach(extensions.contexts, id: \.uniqueIdentifier) { context in
            Menu(context.webExtension.displayName ?? context.uniqueIdentifier) {
                Button("Ouvrir") { extensions.performAction(context) }
                if context.optionsPageURL != nil {
                    Button("Options") { if let url = context.optionsPageURL { _ = store.openFil(url, inBackground: false) } }
                }
                Divider()
                Button("Désinstaller") { extensions.uninstall(context) }
            }
        }
    }
}
