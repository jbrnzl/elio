import AppKit
import Network
import WebKit

// What every window shares: the fils and spaces, their pages, history and saved data.
@MainActor
@Observable
final class Library {
    var fils: [Fil] = []
    var snapshots: [UUID: NSImage] = [:]
    var history: [HistoryEntry] = []
    var isOnline = true
    var spaces: [Space] = []
    var folders: [Folder] = []
    var awake: Set<UUID> = []
    var recentlyClosed: [UUID] = []
    // A private window has its own library: nothing it holds is ever written, and it is gone when the window closes.
    let isPrivate: Bool
    @ObservationIgnored lazy var extensions = WebExtensions(persistent: !isPrivate)
    @ObservationIgnored var crashedHosts: Set<String> = []
    @ObservationIgnored var lastUsed: [UUID: Date] = [:]
    @ObservationIgnored var wakeStates: [UUID: Any] = [:]
    @ObservationIgnored var wakeScrolls: [UUID: [String: Double]] = [:]
    @ObservationIgnored var memoryPressure: DispatchSourceMemoryPressure?
    @ObservationIgnored var sessionCookies: [UUID?: SessionCookies] = [:]
    @ObservationIgnored var mutedFils: Set<UUID> = []
    @ObservationIgnored private weak var lastKey: NSWindow?
    @ObservationIgnored private var keyWatch: NSObjectProtocol?
    @ObservationIgnored var profileIDs: [String: UUID] = [:]
    @ObservationIgnored var configurations: [UUID?: WKWebViewConfiguration] = [:]
    @ObservationIgnored let downloads = DownloadManager()
    @ObservationIgnored var pathMonitor: NWPathMonitor?
    @ObservationIgnored let pages: PageIndex
    @ObservationIgnored var sessions: [UUID: FilSession] = [:] {
        didSet {
            for (id, s) in oldValue where sessions[id] !== s {
                PictureInPicture.shared.release(s.webView)
                if !isPrivate { extensions.closeTab(id) }
                s.stop()
            }
        }
    }
    @ObservationIgnored var historyImages: [UUID: NSImage] = [:]
    @ObservationIgnored var missingImages: Set<UUID> = []
    // While a sidebar drag reorders things live, the file is written once, when the tab is dropped.
    @ObservationIgnored var holdSaves = false
    @ObservationIgnored var pendingSave: Task<Void, Never>?
    @ObservationIgnored let folder: URL
    @ObservationIgnored var lastSession: Store.LastSession?
    @ObservationIgnored lazy var notifications: WebNotifications = {
        let n = WebNotifications(file: folder.appending(path: "notification-sites.json"))
        n.filID = { [weak self] web in self?.sessions.first { $0.value.webView === web }?.key }
        n.open = { [weak self] in self?.frontWindow?.select($0) }
        return n
    }()

    // Observed, so the menus follow the windows that open and close.
    private var windowRefs: [WeakWindow] = []
    @ObservationIgnored var started = false
    var liveFolders: [UUID: LiveFolderStatus] = [:]
    @ObservationIgnored var syncingFolders: Set<UUID> = []
    @ObservationIgnored var closedPRs: Set<UUID> = []
    @ObservationIgnored lazy var prFetcher = GitHubPRFetcher()
    // Windows open at the last quit, beyond the first, waiting to be reopened.
    @ObservationIgnored var restoringWindows: [Store.SavedWindow] = []
    @ObservationIgnored let forceOffline = ProcessInfo.processInfo.environment["ELIO_FORCE_OFFLINE"] != nil

    init(folder: URL) {
        self.folder = folder
        isPrivate = false
        pages = PageIndex(folder: folder)
    }

    // Its folder cannot exist, so even a write that slipped through lands nowhere.
    init(private: Void) {
        folder = URL(filePath: "/dev/null/elio-private", directoryHint: .isDirectory)
        isPrivate = true
        pages = PageIndex(folder: folder)
    }

    // MARK: Windows

    private struct WeakWindow {
        weak var store: Store?
    }

    var windows: [Store] { windowRefs.compactMap(\.store) }

    func register(_ store: Store) {
        if keyWatch == nil {
            keyWatch = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: nil) { [weak self] note in
                let window = note.object as? NSWindow
                MainActor.assumeIsolated { self?.windowBecameKey(window) }
            }
        }
        windowRefs.removeAll { $0.store == nil || $0.store === store }
        windowRefs.append(WeakWindow(store: store))
        if started && !isPrivate { extensions.windowOpened(store) }
    }

    func unregister(_ store: Store) {
        windowRefs.removeAll { $0.store == nil || $0.store === store }
        if started && !isPrivate { extensions.windowClosed(store) }
    }

    func windows(including store: Store) -> [Store] {
        windows.contains { $0 === store } ? windows : windows + [store]
    }

    // The window in front, which takes what has no window of its own: toasts, opened links, notifications.
    // While Elio is in the background or hidden no window is key or main: the one used last takes them.
    var frontWindow: Store? {
        windows.first { $0.window?.isKeyWindow == true } ?? windows.first { $0.window?.isMainWindow == true }
            ?? lastKey.flatMap { key in windows.first { $0.window === key } } ?? windows.first
    }

    func windowBecameKey(_ window: NSWindow?) {
        if let window, windows.contains(where: { $0.window === window }) { lastKey = window }
    }

    func window(showing id: UUID) -> Store? {
        windows.first { $0.activeID == id || $0.split?.otherID == id }
    }

    // MARK: Network

    func startNetworkMonitor() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor in self?.setOnline(online) }
        }
        monitor.start(queue: DispatchQueue(label: "elio.network"))
        pathMonitor = monitor
        isOnline = !forceOffline
    }

    private func setOnline(_ online: Bool) {
        let online = online && !forceOffline
        let cameBack = online && !isOnline
        isOnline = online
        guard cameBack else { return }
        for session in sessions.values { session.retryOffline() }
    }
}
