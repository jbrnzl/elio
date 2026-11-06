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
    @ObservationIgnored lazy var extensions = WebExtensions()
    @ObservationIgnored var crashedHosts: Set<String> = []
    @ObservationIgnored var lastUsed: [UUID: Date] = [:]
    @ObservationIgnored var wakeStates: [UUID: Any] = [:]
    @ObservationIgnored var sessionCookies: [UUID?: SessionCookies] = [:]
    @ObservationIgnored var mutedFils: Set<UUID> = []
    @ObservationIgnored var profileIDs: [String: UUID] = [:]
    @ObservationIgnored var configurations: [UUID?: WKWebViewConfiguration] = [:]
    @ObservationIgnored let downloads = DownloadManager()
    @ObservationIgnored var pathMonitor: NWPathMonitor?
    @ObservationIgnored let pages: PageIndex
    @ObservationIgnored var sessions: [UUID: FilSession] = [:] {
        didSet {
            for (id, s) in oldValue where sessions[id] !== s {
                PictureInPicture.shared.release(s.webView)
                extensions.closeTab(id)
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
    @ObservationIgnored var open: (UUID) -> Void = { _ in }
    @ObservationIgnored lazy var notifications: WebNotifications = {
        let n = WebNotifications(file: folder.appending(path: "notification-sites.json"))
        n.filID = { [weak self] web in self?.sessions.first { $0.value.webView === web }?.key }
        n.open = { [weak self] in self?.open($0) }
        return n
    }()

    init(folder: URL) {
        self.folder = folder
        pages = PageIndex(folder: folder)
    }
}
