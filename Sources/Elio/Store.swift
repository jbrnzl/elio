import AppKit
import Network
import SwiftUI
import WebKit

@MainActor
@Observable
final class Store {
    @ObservationIgnored let library: Library
    var fils: [Fil] {
        get { library.fils }
        set { library.fils = newValue }
    }
    var activeID: UUID? {
        // Before the change, so extensions still see the fil in the window it leaves.
        willSet { if let newValue, newValue != activeID { takeOver(newValue) } }
        didSet {
            guard activeID != oldValue else { return }
            stampActive(oldValue, activeID)
            movedTabs.forEach { $0() }
            movedTabs = []
            switcher = nil
            if let activeID { markRecent(activeID) }
        }
    }
    var coucheVisible = false
    var coucheFocusRequests = 0
    @ObservationIgnored var prefilledQuery: String?
    @ObservationIgnored let sidebarUndo: UndoManager = {
        let manager = UndoManager()
        manager.levelsOfUndo = 50
        manager.groupsByEvent = false
        return manager
    }()
    @ObservationIgnored var sidebarStepStart: SidebarSnapshot?
    @ObservationIgnored var topSidebarStep: UUID?
    var coucheMode = CoucheMode.normal
    var coucheQuery = ""
    var coucheBang: Bang?
    var coucheCompletion: CoucheCompletion?
    var coucheSelection = 0
    var showFils = false
    var flipping = false
    var snapshots: [UUID: NSImage] {
        get { library.snapshots }
        set { library.snapshots = newValue }
    }
    var history: [HistoryEntry] {
        get { library.history }
        set { library.history = newValue }
    }
    var showFrise = false
    var friseIndex = 0
    var historyQuery = "" {
        didSet {
            guard historyQuery != oldValue else { return }
            refreshHistory()
            friseIndex = max(0, historyShown.count - 1)
        }
    }
    private(set) var historyShown: [HistoryEntry] = []
    @ObservationIgnored var historyTexts: [URL: String] = [:]
    var historyAsList = UserDefaults.standard.bool(forKey: "historyAsList") {
        didSet { if !isPrivate { UserDefaults.standard.set(historyAsList, forKey: "historyAsList") } }
    }
    var isOnline: Bool {
        get { library.isOnline }
        set { library.isOnline = newValue }
    }
    var answer: AnswerModel?
    var toast: Toast?
    var feedback: FeedbackKind?
    var whatsNewShown = false
    var confirmingClearData = false
    @ObservationIgnored var feedbackContext: FeedbackContext?
    var extensions: WebExtensions { library.extensions }
    @ObservationIgnored private(set) lazy var translation = {
        let translation = PageTranslation()
        translation.toast = { [weak self] text, title, action in self?.showToast(text, actionTitle: title, for: .seconds(6), action: action) }
        return translation
    }()
    private var crashedHosts: Set<String> {
        get { library.crashedHosts }
        set { library.crashedHosts = newValue }
    }
    var pointerNearBottom = true
    var scrolledAway = false { didSet { scrollTravel = 0 } }
    @ObservationIgnored private var scrollTravel: CGFloat = 0
    // The address and its buttons live over the page, or in the sidebar with nothing over the page.
    enum BarPlace: String, CaseIterable {
        case auto, page, sidebar

        var title: String {
            switch self {
            case .auto: "Automatique"
            case .page: "Au-dessus de la page"
            case .sidebar: "Dans la barre latérale"
            }
        }
    }

    var barPlace = BarPlace(rawValue: UserDefaults.standard.string(forKey: "barPlace") ?? "") ?? .auto {
        didSet { if !isPrivate { UserDefaults.standard.set(barPlace.rawValue, forKey: "barPlace") } }
    }

    // Automatic: in the sidebar while it stays open, over the page when it hides.
    var barInSidebar: Bool {
        switch barPlace {
        case .auto: sidebarPinned
        case .page: false
        case .sidebar: true
        }
    }
    var spaceSlidesForward = true
    var onboardingStep: OnboardingStep?
    var onboardingCompleted = false
    var introRevealed = false
    var spaces: [Space] {
        get { library.spaces }
        set { library.spaces = newValue }
    }
    var folders: [Folder] {
        get { library.folders }
        set { library.folders = newValue }
    }
    var activeSpaceID: UUID?
    var awake: Set<UUID> {
        get { library.awake }
        set { library.awake = newValue }
    }
    var peek: Peek?
    // Only the first window keeps its splits across launches.
    var splits = Split.saved() {
        didSet { if splits != oldValue && library.windows.first === self && !isPrivate { Split.save(splits) } }
    }
    // Below 224 the window buttons and the four header buttons no longer fit.
    static let sidebarWidths: ClosedRange<CGFloat> = 224...440
    static let defaultSidebarWidth: CGFloat = 280
    var sidebarWidth = (UserDefaults.standard.object(forKey: "sidebarWidth") as? Double)
        .map { min(max(CGFloat($0), Store.sidebarWidths.lowerBound), Store.sidebarWidths.upperBound) } ?? Store.defaultSidebarWidth {
        didSet { if !isPrivate { UserDefaults.standard.set(Double(sidebarWidth), forKey: "sidebarWidth") } }
    }
    var sidebarPinned = UserDefaults.standard.bool(forKey: "sidebarPinned") {
        didSet {
            if !isPrivate { UserDefaults.standard.set(sidebarPinned, forKey: "sidebarPinned") }
            // Kept open or let hide again: either way the user found the sidebar.
            onboard(.sidebarRevealed)
        }
    }
    var pointerAtLeftEdge = false
    @ObservationIgnored var edgeDwell: Task<Void, Never>?
    var pointerNearWindowControls = false
    // Where macOS draws the close, minimize and zoom buttons: vertical center and right edge, in points.
    var windowButtons = (center: CGFloat(16), trailing: CGFloat(69))
    var sidebarHovered = false
    var downloadsOpen = false
    var sidebarMenuOpen = false
    var findVisible = false
    var findQuery = ""
    var findNoMatch = false
    var findFocusRequest = 0

    var lastUsed: [UUID: Date] {
        get { library.lastUsed }
        set { library.lastUsed = newValue }
    }
    // Back/forward list and scroll position of sleeping pages, so waking one restores more than its address.
    var wakeStates: [UUID: Any] {
        get { library.wakeStates }
        set { library.wakeStates = newValue }
    }

    var wakeScrolls: [UUID: [String: Double]] {
        get { library.wakeScrolls }
        set { library.wakeScrolls = newValue }
    }
    private var sessionCookies: [UUID?: SessionCookies] {
        get { library.sessionCookies }
        set { library.sessionCookies = newValue }
    }
    var mutedFils: Set<UUID> {
        get { library.mutedFils }
        set { library.mutedFils = newValue }
    }
    @ObservationIgnored var recentFils: [UUID] = []
    // While ⌃ is held, ⌃Tab walks a frozen order; releasing ⌃ goes to the highlighted fil.
    var switcher: Switcher?
    // The fil under the pointer in the sidebar or the fils view, so a middle click closes it.
    @ObservationIgnored var hoveredFilID: UUID?
    // The sidebar row whose name is being edited in place.
    var renamingFilID: UUID?
    // The space just reached while carrying a fil, shown big for a moment.
    var spaceFlash: (id: UUID, space: Space)?

    func flashSpace() {
        guard let space = activeSpace else { return }
        let id = UUID()
        withAnimation(.spring(duration: 0.25, bounce: 0.2)) { spaceFlash = (id, space) }
        Task {
            try? await Task.sleep(for: .milliseconds(600))
            if spaceFlash?.id == id { withAnimation(.easeOut(duration: 0.2)) { spaceFlash = nil } }
        }
    }
    var profileIDs: [String: UUID] {
        get { library.profileIDs }
        set { library.profileIDs = newValue }
    }
    private var configurations: [UUID?: WKWebViewConfiguration] {
        get { library.configurations }
        set { library.configurations = newValue }
    }
    var downloads: DownloadManager { library.downloads }

    var pages: PageIndex { library.pages }

    var sessions: [UUID: FilSession] {
        get { library.sessions }
        set { library.sessions = newValue }
    }
    private var historyImages: [UUID: NSImage] {
        get { library.historyImages }
        set { library.historyImages = newValue }
    }
    private var missingImages: Set<UUID> {
        get { library.missingImages }
        set { library.missingImages = newValue }
    }
    @ObservationIgnored var scrollAccumulator: CGFloat = 0
    @ObservationIgnored var spaceSwipe = SpaceSwipe.undecided

    // A gesture over the sidebar is a scroll or a flip, decided by its first move.
    enum SpaceSwipe {
        case undecided, scrolling, flipping(CGFloat), flipped
    }
    var holdSaves: Bool {
        get { library.holdSaves }
        set { library.holdSaves = newValue }
    }
    private static let historyLimit = 400
    private var pendingSave: Task<Void, Never>? {
        get { library.pendingSave }
        set { library.pendingSave = newValue }
    }
    static let saveQueue = DispatchQueue(label: "elio.save", qos: .utility)
    var folder: URL { library.folder }
    var notifications: WebNotifications { library.notifications }

    private static let springy = Animation.spring(duration: 0.5, bounce: 0.15)
    private static let relative: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.unitsStyle = .short
        return f
    }()

    // `live: false` builds a bare store over `folder`, for tests: no saved data, extensions or monitors.
    convenience init(folder: URL = AppFolder.url, live: Bool = true) {
        self.init(library: Library(folder: folder), live: live)
    }

    init(library: Library, live: Bool = true) {
        self.library = library
        guard live else { return }
        let first = !library.started
        library.register(self)
        if library.isPrivate {
            startPrivate()
        } else if first {
            startLibrary()
        } else {
            splits = [:]
            let saved = library.restoringWindows.isEmpty ? nil : library.restoringWindows.removeFirst()
            activeSpaceID = saved?.activeSpaceID.flatMap { id in spaces.contains { $0.id == id } ? id : nil }
                ?? library.windows.first { $0 !== self }?.activeSpaceID ?? spaces.first?.id
            activeID = saved?.activeID.flatMap { id in fils.contains { $0.id == id && !$0.archived } ? id : nil }
        }
        if let id = activeID { _ = session(for: id) }
        if first && !isPrivate && !UserDefaults.standard.bool(forKey: Self.onboardingKey) {
            onboardingStep = .welcome
        } else if fils.isEmpty || activeID == nil && !first {
            coucheMode = .newFil
            coucheVisible = true
        }
    }

    // Once per library, by its first window.
    private func startLibrary() {
        library.started = true
        for dir in ["snapshots", "history", "text"] {
            try? FileManager.default.createDirectory(at: folder.appending(path: dir), withIntermediateDirectories: true)
        }
        load()
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak library] _ in
            MainActor.assumeIsolated {
                guard let window = library?.frontWindow else { return }
                window.closeSessionOnQuit()
                window.saveWakeStates()
                window.saveNow()
            }
        }
        extensions.start(with: self)
        ContentBlocker.shared.start()
        library.startNetworkMonitor()
        startSleepTimer()
        startLiveFolders()
        loadLastSession()
        offerLastSession()
        downloads.restore(from: folder.appending(path: "downloads.json"))
        downloads.onEvent = { [weak library] text, file in
            library?.frontWindow?.showToast(text, actionTitle: file == nil ? nil : "Afficher") {
                if let file { NSWorkspace.shared.activateFileViewerSelecting([file]) }
            }
        }
    }

    var isPrivate: Bool { library.isPrivate }
    static let privateSpaceColor = SpaceColor(red: 0.42, green: 0.32, blue: 0.62)

    // A private window: one space of its own, no saved data, no extensions.
    private func startPrivate() {
        library.started = true
        spaces = [Space(name: "Navigation privée", emoji: "🕶️", color: Self.privateSpaceColor)]
        activeSpaceID = spaces[0].id
        library.startNetworkMonitor()
        startSleepTimer()
        downloads.onEvent = { [weak self] text, file in
            self?.showToast(text, actionTitle: file == nil ? nil : "Afficher") {
                if let file { NSWorkspace.shared.activateFileViewerSelecting([file]) }
            }
        }
    }

    // Closing a private window drops its pages and their data store with it.
    func closePrivate() {
        library.unregister(self)
        sessions = [:]
        library.configurations = [:]
        fils = []
        history = []
        snapshots = [:]
    }

    @ObservationIgnored weak var window: NSWindow?

    // On screen in any window: never put to sleep, and taken from the other window when shown here.
    var onScreen: Set<UUID> {
        Set(library.windows(including: self).flatMap { [$0.activeID, $0.split?.otherID].compactMap { $0 } })
    }

    // A page lives in one window at a time: showing it here takes it from the other one.
    @ObservationIgnored private var movedTabs: [() -> Void] = []

    private func takeOver(_ id: UUID) {
        for other in library.windows where other !== self && (other.activeID == id || other.split?.otherID == id) {
            if !isPrivate, let moved = extensions.moving(id) { movedTabs.append(moved) }
            if other.split?.otherID == id { other.split = nil }
            guard other.activeID == id else { continue }
            let title = other.filTitle(id) ?? "Ce fil"
            let shown = onScreen.union([id])
            if let next = other.fallback(excluding: shown.union([id])) { other.activate(next) } else { other.activeID = nil }
            other.showToast("« \(title) » est passé dans l’autre fenêtre.", actionTitle: "Ramener") { [weak other] in other?.activate(id) }
        }
    }

    // The most recently used fil of this window's space, awake or asleep, as ⌘W picks one.
    func fallback(excluding ids: Set<UUID>) -> UUID? {
        spaceItems.map(\.id).filter { !ids.contains($0) }.enumerated()
            .max { a, b in (lastUsed[a.element] ?? .distantPast, -a.offset) < (lastUsed[b.element] ?? .distantPast, -b.offset) }?.element
    }

    // MARK: Onboarding

    private static let onboardingKey = "onboardingDone"
    @ObservationIgnored private var pendingOnboardingEvents: [OnboardingEvent] = []
    var recentlyClosed: [UUID] {
        get { library.recentlyClosed }
        set { library.recentlyClosed = newValue }
    }
    var lastSession: LastSession? {
        get { library.lastSession }
        set { library.lastSession = newValue }
    }

    func startOnboarding() {
        closeCouche()
        closeAnswer()
        showFils = false
        showFrise = false
        onboardingCompleted = false
        pendingOnboardingEvents = []
        withAnimation(.easeOut(duration: 0.3)) { onboardingStep = .welcome }
        OpeningIntro.replay(store: self)
    }

    func beginOnboardingTasks() {
        OpeningIntro.dismiss()
        withAnimation(.spring(duration: 0.5, bounce: 0.15)) { onboardingStep = .newTab }
    }

    func finishOnboarding() {
        OpeningIntro.dismiss()
        UserDefaults.standard.set(true, forKey: Self.onboardingKey)
        withAnimation(.easeOut(duration: 0.3)) { onboardingStep = nil }
        onboardingCompleted = false
        if fils.isEmpty { toggleCouche(.newFil) }
    }

    func onboard(_ event: OnboardingEvent) {
        guard let step = onboardingStep else { return }
        if onboardingCompleted {
            pendingOnboardingEvents.append(event)
            return
        }
        guard step.expects == event else { return }
        withAnimation(.spring(duration: 0.35, bounce: 0.4)) { onboardingCompleted = true }
        Task {
            try? await Task.sleep(for: .milliseconds(650))
            if step == .ask {
                for _ in 0..<60 {
                    guard let state = answer?.state, state == .thinking || state == .streaming else { break }
                    try? await Task.sleep(for: .milliseconds(250))
                }
                try? await Task.sleep(for: .seconds(2))
            }
            withAnimation(.spring(duration: 0.45, bounce: 0.2)) {
                onboardingCompleted = false
                onboardingStep = step.next(aiAvailable: OnboardingStep.aiReady)
            }
            let queued = pendingOnboardingEvents
            pendingOnboardingEvents = []
            queued.forEach(onboard)
        }
    }

    var activeFil: Fil? { fils.first { $0.id == activeID } }
    var activeSession: FilSession? { activeID.flatMap { sessions[$0] } }

    func configuration(for profile: UUID?) -> WKWebViewConfiguration {
        if let existing = configurations[profile] { return existing }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = isPrivate ? .nonPersistent() : profile.map { WKWebsiteDataStore(forIdentifier: $0) } ?? .default()
        configuration.preferences.isElementFullscreenEnabled = true
        // Without Safari's token, sites like Google take Elio for an unknown browser and serve their basic pages.
        configuration.applicationNameForUserAgent = "Version/\(ProcessInfo.processInfo.operatingSystemVersion.majorVersion).0 Safari/605.1.15"
        LoginAssistant.shared.install(in: configuration.userContentController, saving: !isPrivate)
        MediaWatch.shared.install(in: configuration.userContentController)
        BackScroll.shared.install(in: configuration.userContentController)
        ContentBlocker.shared.install(in: configuration.userContentController)
        LinkPolicy.install(in: configuration.userContentController)
        PictureInPicture.shared.install(in: configuration, store: self)
        configurations[profile] = configuration
        guard !isPrivate else { return configuration }
        notifications.install(in: configuration.userContentController)
        configuration.webExtensionController = extensions.controller
        let name = profile.map { "session-cookies-\($0.uuidString).bin" } ?? "session-cookies.bin"
        sessionCookies[profile] = SessionCookies(cookies: configuration.websiteDataStore.httpCookieStore, file: folder.appending(path: name))
        return configuration
    }

    func session(for id: UUID) -> FilSession {
        lastUsed[id] = .now
        if let s = sessions[id] { return s }
        let s = makeSession(id, profile: profile(of: id))
        awake.insert(id)
        sessions[id] = s
        let state = wakeStates.removeValue(forKey: id) ?? savedWakeState(id)
        s.scrolls = wakeScrolls.removeValue(forKey: id) ?? savedScrolls(id) ?? [:]
        let cookies = sessionCookies[profile(of: id)]?.restored
        if let url = fils.first(where: { $0.id == id })?.currentURL {
            s.waking = snapshots[id] != nil
            extensions.whenReady { ContentBlocker.shared.whenReady { Task {
                await cookies?.value
                if let state { s.webView.interactionState = state } else { s.load(url) }
            } } }
        }
        return s
    }

    func makeSession(_ id: UUID, profile: UUID?) -> FilSession {
        let s = FilSession(filID: id, configuration: configuration(for: profile))
        s.downloads = downloads
        s.media.muted = mutedFils.contains(id)
        s.onFinish = { [weak library] s in library?.frontWindow?.didFinish(s) }
        (s.webView as? PageWebView)?.refusesFocus = { [weak self] in self?.owner(of: id)?.coucheVisible ?? false }
        (s.webView as? PageWebView)?.onRefusedFocus = { [weak self] in self?.owner(of: id)?.coucheFocusRequests += 1 }
        (s.webView as? PageWebView)?.onTranslate = { [weak self, weak s] language in
            guard let page = s?.webView as? PageWebView else { return }
            self?.owner(of: id)?.translation.translate(page, to: language)
        }
        s.onTitle = { [weak library] s in library?.frontWindow?.pageTitleChanged(s) }
        s.onSettledURL = { [weak library] s in library?.frontWindow?.followURL(s) }
        s.isOnline = { [weak library] in library?.isOnline ?? true }
        s.onOpenInNewFil = { [weak self] url in self?.owner(of: id)?.openInBackgroundFil(url) }
        s.onCrash = { [weak self] s in self?.owner(of: id)?.pageCrashed(s) }
        s.onOpenBeside = { [weak self] url in self?.owner(of: id)?.openBeside(url) }
        s.pinHome = { [weak self] in self?.owner(of: id)?.pinHome(of: id) }
        s.onPeek = { [weak self] url in self?.owner(of: id)?.openPeek(url, from: id) }
        s.onUnaskedWindow = { [weak self] url, open in
            self?.owner(of: id)?.showToast("Fenêtre bloquée : \(url.shortHost)", actionTitle: "Ouvrir", action: open)
        }
        s.onNoApp = { [weak self] in self?.owner(of: id)?.showToast("Aucune app ne peut ouvrir ce lien") }
        s.onDownloadWithoutPage = { [weak self] s in self?.dropEmpty(s) }
        return s
    }

    // A link whose only answer is a file leaves its new fil or preview empty: it goes, back to where the user was.
    func dropEmpty(_ s: FilSession) {
        let windows = library.windows(including: self)
        if let window = windows.first(where: { $0.peek?.session === s }) {
            window.closePeek()
            return
        }
        guard let fil = fils.first(where: { $0.id == s.filID }), fil.kind == .thread, fil.visits.isEmpty else { return }
        for window in windows where window.activeID == fil.id {
            if let previous = window.lastUsedFil(besides: fil.id) { window.activate(previous) }
        }
        delete(fil.id)
    }

    // The window a page's own requests go to, even after it moved to another window or this one closed.
    private func owner(of id: UUID) -> Store? {
        library.window(showing: id) ?? (library.windows.isEmpty ? self : library.frontWindow)
    }

    // MARK: Fils

    func newFil(_ input: String) {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = Self.url(from: text) else { return }
        addFil(title: Self.isAddress(text) ? (url.host() ?? text) : text.prefix(1).uppercased() + text.dropFirst(), url: url)
        onboard(.filCreated)
    }

    private func addFil(title: String, url: URL) {
        let fil = Fil(title: title, currentURL: url, spaceID: activeSpaceID)
        fils.insert(fil, at: 0)
        _ = session(for: fil.id)
        activeID = fil.id
        save()
    }

    func openExternal(_ url: URL) {
        closeCouche()
        closeAnswer()
        showFrise = false
        showFils = false
        flipping = false
        addFil(title: url.host() ?? url.lastPathComponent, url: url)
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    // MARK: Default browser

    var isDefaultBrowser: Bool {
        guard let handler = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.com")!) else { return false }
        return Bundle(url: handler)?.bundleIdentifier == Bundle.main.bundleIdentifier
    }

    func makeDefaultBrowser() {
        guard !isDefaultBrowser else {
            showToast("Elio est déjà ton navigateur par défaut.")
            return
        }
        Task {
            do {
                try await NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpenURLsWithScheme: "http")
                showToast(isDefaultBrowser ? "Elio est maintenant ton navigateur par défaut." : "Navigateur par défaut inchangé.")
            } catch {
                showToast("Navigateur par défaut inchangé : \(error.localizedDescription)")
            }
        }
    }

    func openFil(_ url: URL, inBackground: Bool) -> UUID {
        let fil = Fil(title: url.host() ?? url.absoluteString, currentURL: url, spaceID: activeSpaceID)
        let index = fils.firstIndex { $0.id == activeID }.map { $0 + 1 } ?? 0
        fils.insert(fil, at: index)
        _ = session(for: fil.id)
        if !inBackground { activate(fil.id) }
        save()
        return fil.id
    }

    // A pin's copy is a thread, so it goes first among the threads; a thread's goes right under it. Back and forward come along.
    @discardableResult
    func duplicate(_ id: UUID? = nil) -> UUID? {
        guard let copy = duplicateFil(id ?? activeID) else { return nil }
        activate(copy)
        return copy
    }

    func duplicateFil(_ id: UUID?) -> UUID? {
        guard let id, let i = fils.firstIndex(where: { $0.id == id }),
              let url = sessions[id]?.webView.url ?? fils[i].currentURL ?? fils[i].homeURL else { return nil }
        let source = fils[i]
        let title = sessions[id]?.webView.title.flatMap { $0.isEmpty ? nil : $0 } ?? source.title
        let copy = Fil(title: title, currentURL: url, spaceID: source.spaceID)
        if let state = sessions[id]?.webView.interactionState ?? wakeStates[id] ?? savedWakeState(id) { wakeStates[copy.id] = state }
        fils.insert(copy, at: source.kind == .pin ? 0 : i + 1)
        return copy.id
    }

    func openInBackgroundFil(_ url: URL) {
        let fil = Fil(title: url.host() ?? url.absoluteString, currentURL: url, spaceID: activeSpaceID)
        let index = fils.firstIndex { $0.id == activeID }.map { $0 + 1 } ?? 0
        fils.insert(fil, at: index)
        _ = session(for: fil.id)
        save()
        showToast("Ouvert dans un nouveau fil : \(fil.title)", actionTitle: "Y aller") { [weak self] in
            self?.activate(fil.id)
        }
    }

    func report(_ prompt: String, diagnostic: String) {
        feedbackContext = FeedbackContext(prompt: prompt, diagnostic: diagnostic)
        feedback = .bug
    }

    // After a crash, offers to tell what happened; otherwise says once that the feedback ladybug exists.
    func checkLaunch() {
        guard library.windows.first === self, !isPrivate else { return }
        let crash = Diagnostics.crashSinceLastLaunch()
        let announced = UserDefaults.standard.bool(forKey: "feedbackAnnounced")
        guard crash != nil || !announced else { return }
        Task {
            try? await Task.sleep(for: launchToastDelay)
            guard onboardingStep == nil else { return }
            if let crash {
                showToast("Elio s’est fermé tout seul la dernière fois. Tu me racontes ?", actionTitle: "Signaler", for: .seconds(12)) { [weak self] in
                    self?.report("Elio s’est fermé tout seul. Que faisais-tu juste avant ?", diagnostic: crash)
                }
                return
            }
            UserDefaults.standard.set(true, forKey: "feedbackAnnounced")
            showToast("Un bug, une idée ? Écris-moi depuis le menu en bas de la barre latérale.", actionTitle: "Essayer",
                      for: .seconds(10)) { [weak self] in self?.feedback = .bug }
        }
    }

    // Waits for the offer to reopen the last session to go instead of covering it.
    var launchToastDelay: Duration {
        lastSession == nil ? .seconds(3) : Self.reopenOfferDelay + Self.reopenOfferDuration + .seconds(1)
    }

    // A page whose web process died: shown, it is reloaded and the crash offered for reporting once per site;
    // hidden (often macOS reclaiming memory), it sleeps and comes back with its history the next time it is opened.
    func pageCrashed(_ session: FilSession) {
        guard onScreen.contains(session.filID) else { return sleep(session.filID) }
        session.webView.reload()
        let host = session.url?.host() ?? "?"
        guard crashedHosts.insert(host).inserted else { return }
        let memory = ByteCountFormatter.string(fromByteCount: Int64(ProcessInfo.processInfo.physicalMemory), countStyle: .memory)
        showToast("Cette page s’est arrêtée, je l’ai rechargée.", actionTitle: "Signaler", for: .seconds(8)) { [weak self] in
            guard let self else { return }
            report("La page s’est arrêtée. Que faisais-tu dessus ?",
                   diagnostic: "Page arrêtée (processus web terminé)\nSite : \(host)\nPages chargées : \(awake.count)\nMémoire du Mac : \(memory)")
        }
    }

    func showToast(_ text: String, actionTitle: String? = nil, for duration: Duration = .seconds(4), action: (@MainActor () -> Void)? = nil) {
        let toast = Toast(text: text, actionTitle: actionTitle, action: action)
        withAnimation(.spring(duration: 0.35, bounce: 0.25)) { self.toast = toast }
        Task {
            try? await Task.sleep(for: duration)
            if self.toast?.id == toast.id {
                withAnimation(.easeOut(duration: 0.25)) { self.toast = nil }
            }
        }
    }

    var dockShown: Bool {
        guard let session = activeSession, !showFils else { return true }
        return !scrolledAway || pointerNearBottom || session.offlineURL != nil || toast != nil || extensions.openPopup != nil
    }

    var barHeight: CGFloat { barInSidebar ? 0 : dockShown ? TopDock.height : TopDock.compactHeight }

    func setBarPlace(_ place: BarPlace) {
        withAnimation(.spring(duration: 0.4, bounce: 0.12)) { barPlace = place }
    }

    func toggleBarPlace() {
        setBarPlace(barInSidebar ? .page : .sidebar)
    }

    // How far a scroll goes one way before the bar follows: a finger's tremor does not flip it,
    // and the page has left its top by the time the bar folds over it.
    static let foldTravel: CGFloat = 40
    static let unfoldTravel: CGFloat = 12

    static func scrollFold(travel: CGFloat, delta: CGFloat, away: Bool) -> (travel: CGFloat, away: Bool) {
        let travel = (travel < 0) == (delta < 0) ? travel + delta : delta
        if travel <= -foldTravel { return (travel, true) }
        if travel >= unfoldTravel { return (travel, false) }
        return (travel, away)
    }

    // Scrolling down a page folds the bar; scrolling back up brings it back.
    func noteScroll(_ event: NSEvent) {
        let delta = event.scrollingDeltaY
        guard delta != 0, abs(delta) > abs(event.scrollingDeltaX), peek == nil, !coucheVisible, !showFils,
              !(sidebarVisible && event.locationInWindow.x < sidebarWidth) else { return }
        // A mouse wheel counts lines, not points.
        let next = Self.scrollFold(travel: scrollTravel, delta: event.hasPreciseScrollingDeltas ? delta : delta * 16, away: scrolledAway)
        if scrolledAway != next.away { scrolledAway = next.away } else { scrollTravel = next.travel }
    }

    func open(_ input: String) {
        guard let id = activeID else { return newFil(input) }
        guard let url = Self.url(from: input) else { return }
        session(for: id).load(url)
    }

    func openVisit(_ visit: Visit, in filID: UUID) {
        activate(filID)
        let s = session(for: filID)
        if s.webView.url != visit.url { s.load(visit.url) }
    }

    func activate(_ id: UUID) {
        guard let index = fils.firstIndex(where: { $0.id == id }) else { return }
        if fils[index].archived {
            fils[index].archived = false
            revealFolder(of: id)
        }
        if let spaceID = fils[index].spaceID, !fils[index].inEverySpace, spaceID != activeSpaceID {
            activeSpaceID = spaceID
        }
        _ = session(for: id)
        activeID = id
        if let s = spaces.firstIndex(where: { $0.id == activeSpaceID }) { spaces[s].lastActiveID = id }
        save()
    }

    // MARK: ⌃Tab

    static func cycleOrder(_ candidates: [UUID], recent: [UUID]) -> [UUID] {
        recent.filter(candidates.contains) + candidates.filter { !recent.contains($0) }
    }

    struct Switcher: Equatable {
        var order: [UUID]
        var index: Int
        var shown = false
        var highlighted: UUID { order[index] }
    }

    func cycleFils(backwards: Bool, holding: Bool = NSEvent.modifierFlags.contains(.control)) {
        guard !showFils, !showFrise else { return }
        if switcher == nil {
            let here = spaceItems.map(\.id)
            let elsewhere = fils.filter { !$0.archived && !here.contains($0.id) }.map(\.id)
            let order = Self.cycleOrder((here + elsewhere).filter(awake.contains), recent: recentFils)
            guard order.contains(where: { $0 != activeID }) else { return }
            switcher = Switcher(order: order, index: order.firstIndex { $0 == activeID } ?? -1)
            if holding { revealSwitcherSoon() }
        }
        stepSwitcher(backwards ? -1 : 1)
        if !holding { endCycle() }
    }

    func stepSwitcher(_ delta: Int) {
        guard var next = switcher else { return }
        let count = next.order.count
        next.index = ((next.index + delta) % count + count) % count
        switcher = next
    }

    func highlight(_ id: UUID) {
        guard let index = switcher?.order.firstIndex(of: id) else { return }
        switcher?.index = index
    }

    // A quick ⌃Tab switches without the preview flashing up.
    private func revealSwitcherSoon() {
        Task {
            try? await Task.sleep(for: .milliseconds(150))
            guard switcher != nil, switcher?.shown == false else { return }
            withAnimation(.snappy(duration: 0.18)) { switcher?.shown = true }
            if let activeID { await snapshot(activeID) }
        }
    }

    func endCycle() {
        guard let target = switcher?.highlighted else { return }
        switcher = nil
        if target != activeID { activate(target) }
    }

    func cancelCycle() {
        switcher = nil
    }

    private func markRecent(_ id: UUID) {
        recentFils.removeAll { $0 == id }
        recentFils.insert(id, at: 0)
        if recentFils.count > 100 { recentFils.removeLast() }
    }

    // MARK: Media

    func media(_ id: UUID) -> MediaIndicator? {
        sessions[id]?.media.indicator
    }

    func toggleMedia(_ id: UUID) {
        guard let session = sessions[id] else { return }
        if session.media.isCapturing { session.toggleCaptureMute() } else { toggleSound(id) }
    }

    func toggleSound(_ id: UUID) {
        guard let session = sessions[id] else { return }
        let muted = !session.media.muted
        if muted { mutedFils.insert(id) } else { mutedFils.remove(id) }
        session.setMuted(muted)
    }

    func delete(_ id: UUID) {
        fils.removeAll { $0.id == id }
        forgetWakeState(id)
        for i in spaces.indices { spaces[i].layout.removeAll { $0 == id } }
        awake.remove(id)
        for entry in history where entry.filID == id { forgetHistoryImage(entry.id) }
        history.removeAll { $0.filID == id }
        pages.forget(filID: id)
        sessions[id] = nil
        snapshots[id] = nil
        try? FileManager.default.removeItem(at: snapshotURL(id))
        for window in library.windows(including: self) where window.activeID == id {
            window.activeID = nil
            if let next = window.shownItems.first(where: { !onScreen.contains($0.id) })?.id { window.activate(next) }
        }
        save()
    }

    func didFinish(_ s: FilSession) {
        guard let url = s.webView.url, let i = fils.firstIndex(where: { $0.id == s.filID }) else { return }
        let title = s.webView.title.flatMap { $0.isEmpty ? nil : $0 } ?? url.host() ?? url.absoluteString
        fils[i].currentURL = url
        fils[i].updatedAt = .now
        fils[i].follow(pageTitle: title)
        fils[i].visits.removeAll { $0.url == url }
        fils[i].visits.append(Visit(url: url, title: title, date: .now))
        let entryID = logHistory(filID: s.filID, url: url, title: title)
        save()
        Task {
            try? await Task.sleep(for: .milliseconds(700))
            await snapshot(s.filID, entry: entryID, expecting: url)
        }
        guard !isPrivate else { return }
        Task { await Favicons.shared.harvest(from: s.webView, expecting: url) }
        Task {
            guard let text = await pageText(of: s), !text.isEmpty, s.webView.url == url else { return }
            pages.record(HistoryEntry(id: entryID, filID: s.filID, url: url, title: title, date: .now), text: text)
        }
    }

    func followURL(_ s: FilSession) {
        guard let url = s.webView.url, let i = fils.firstIndex(where: { $0.id == s.filID }),
              fils[i].currentURL != url else { return }
        fils[i].currentURL = url
        fils[i].follow(pageTitle: Self.shownTitle(of: s.webView, at: url))
        save()
    }

    // A page left before it finished, or one without a title, must not keep the last page's title.
    static func shownTitle(of webView: WKWebView, at url: URL) -> String {
        if !webView.isLoading, let title = webView.title, !title.isEmpty { return title }
        return url.host() ?? url.absoluteString
    }

    // Single-page sites like GitHub change document.title without a new navigation.
    func pageTitleChanged(_ s: FilSession) {
        guard let title = s.webView.title, !title.isEmpty, let url = s.webView.url,
              let i = fils.firstIndex(where: { $0.id == s.filID }) else { return }
        let before = fils[i]
        fils[i].follow(pageTitle: title)
        if let v = fils[i].visits.lastIndex(where: { $0.url == url }) { fils[i].visits[v].title = title }
        if let last = history.last, last.filID == s.filID, last.url == url { history[history.count - 1].title = title }
        if fils[i] != before { save() }
    }

    private func logHistory(filID: UUID, url: URL, title: String) -> UUID {
        if let last = history.last, last.filID == filID, last.url == url {
            history[history.count - 1].title = title
            return last.id
        }
        let entry = HistoryEntry(filID: filID, url: url, title: title, date: .now)
        history.append(entry)
        if history.count > Self.historyLimit {
            let overflow = history.count - Self.historyLimit
            for old in history.prefix(overflow) { forgetHistoryImage(old.id) }
            history.removeFirst(overflow)
        }
        return entry.id
    }

    // MARK: Frise

    func toggleFrise() {
        if showFrise { closeFrise() } else { openFrise() }
    }

    func openFrise(at entryID: UUID? = nil) {
        closeCouche()
        closeAnswer()
        showFils = false
        flipping = false
        historyQuery = ""
        refreshHistory()
        friseIndex = entryID.flatMap { id in historyShown.firstIndex { $0.id == id } } ?? max(0, historyShown.count - 1)
        withAnimation(.spring(duration: 0.45, bounce: 0.12)) { showFrise = true }
        onboard(.friseOpened)
        Task { [weak self] in
            guard let texts = await self?.library.pages.foldedTexts(), let self, self.showFrise else { return }
            self.historyTexts = texts
            if !self.historyQuery.isEmpty { self.refreshHistory() }
        }
    }

    func closeFrise() {
        guard showFrise else { return }
        withAnimation(.spring(duration: 0.4, bounce: 0.1)) { showFrise = false }
        historyQuery = ""
        historyTexts = [:]
        onboard(.friseClosed)
    }

    func refreshHistory() {
        let selected = historyShown.indices.contains(friseIndex) ? historyShown[friseIndex].id : nil
        historyShown = HistorySearch.filter(history, query: historyQuery, texts: historyTexts)
        if let selected, let index = historyShown.firstIndex(where: { $0.id == selected }) { friseIndex = index }
        friseIndex = min(friseIndex, max(0, historyShown.count - 1))
    }

    func stepFrise(_ delta: Int) {
        guard !historyShown.isEmpty else { return }
        friseIndex = min(max(friseIndex + delta, 0), historyShown.count - 1)
    }

    // Escape first empties the search, then leaves.
    func escapeHistory() {
        if historyQuery.isEmpty { closeFrise() } else { historyQuery = "" }
    }

    func openHistory(_ entry: HistoryEntry) {
        guard fils.contains(where: { $0.id == entry.filID }) else {
            showToast("Le fil de cette page a été supprimé.")
            return
        }
        activate(entry.filID)
        let s = session(for: entry.filID)
        if s.webView.url != entry.url { s.load(entry.url) }
        closeFrise()
    }

    func openFriseSelection() {
        guard historyShown.indices.contains(friseIndex) else { return }
        openHistory(historyShown[friseIndex])
    }

    func filTitle(_ id: UUID) -> String? {
        fils.first { $0.id == id }?.title
    }

    func historyImage(_ id: UUID) -> NSImage? {
        if let image = historyImages[id] { return image }
        guard !missingImages.contains(id) else { return nil }
        guard let image = NSImage(contentsOf: historyURL(id)) else {
            missingImages.insert(id)
            return nil
        }
        historyImages[id] = image
        return image
    }

    private func forgetHistoryImage(_ id: UUID) {
        historyImages[id] = nil
        try? FileManager.default.removeItem(at: historyURL(id))
    }

    // MARK: Local AI

    func pageText(of s: FilSession) async -> String? {
        let js = """
        (() => {
          const root = document.querySelector('article') || document.querySelector('main') || document.body;
          return root ? root.innerText.replace(/\\n{3,}/g, '\\n\\n').slice(0, 12000) : '';
        })()
        """
        return await withCheckedContinuation { continuation in
            s.webView.evaluateJavaScript(js, in: nil, in: .defaultClient) { result in
                continuation.resume(returning: try? result.get() as? String)
            }
        }
    }

    func offlineIntent(_ url: URL) -> (heading: String, question: String, host: String?, isSearch: Bool) {
        if let query = SearchEngine.query(in: url) {
            return ("Tu voulais chercher « \(query) »", query, nil, true)
        }
        let host = url.host() ?? url.absoluteString
        let title = history.last { $0.url == url }?.title ?? host
        return ("Tu voulais ouvrir \(host)", "Que disait la page « \(title) » lors de ma dernière visite ?", url.host(), false)
    }

    func ask(_ question: String, summarize: Bool = false) {
        guard let s = activeSession else { return }
        answer?.cancel()
        let model = AnswerModel(title: summarize ? "Résumé de cette page" : question)
        withAnimation(.spring(duration: 0.32, bounce: 0.2)) { answer = model }
        onboard(.answerShown)
        Task {
            var current: (entry: HistoryEntry, text: String)?
            if let text = await pageText(of: s), !text.isEmpty, let url = s.webView.url {
                let entry = history.last { $0.url == url }
                    ?? HistoryEntry(filID: s.filID, url: url, title: s.webView.title ?? url.host() ?? "", date: .now)
                current = (entry, text)
            }
            if summarize {
                guard let current else { return model.fail("Je n’arrive pas à lire le texte de cette page.") }
                model.run(question: "Résume la page [1] en 3 points courts.") { budget in
                    [Source(number: 1, entry: current.entry, excerpt: String(current.text.prefix(budget)))]
                }
            } else {
                model.run(question: question) { [pages] budget in
                    await pages.search(question, current: current, budget: budget)
                }
            }
        }
    }

    func openSource(_ entry: HistoryEntry) {
        closeAnswer()
        if fils.contains(where: { $0.id == entry.filID }) {
            activate(entry.filID)
            let s = session(for: entry.filID)
            if s.webView.url != entry.url { s.load(entry.url) }
        } else {
            addFil(title: entry.title.isEmpty ? (entry.url.host() ?? "") : entry.title, url: entry.url)
        }
    }

    func toggleReader() {
        guard let s = activeSession, s.url != nil else { return }
        guard s.reader == nil else {
            withAnimation(.spring(duration: 0.3, bounce: 0.1)) { s.reader = nil }
            return
        }
        Task {
            guard let page = await Reader.extract(from: s.webView) else {
                return showToast("Pas assez de texte sur cette page pour le mode lecture.")
            }
            withAnimation(.spring(duration: 0.35, bounce: 0.1)) { s.reader = page }
        }
    }

    func closeAnswer() {
        answer?.cancel()
        withAnimation(.spring(duration: 0.28, bounce: 0.1)) { answer = nil }
    }

    // MARK: Couche

    func toggleCouche(_ mode: CoucheMode = .normal) {
        guard onboardingStep != .welcome && onboardingStep != .done else { return }
        if coucheVisible && coucheMode == mode {
            closeCouche()
            return
        }
        withAnimation(.spring(duration: 0.32, bounce: 0.2)) {
            coucheMode = mode
            coucheQuery = ""
            prefilledQuery = nil
            coucheCompletion = nil
            coucheBang = nil
            coucheSelection = 0
            coucheVisible = true
        }
        onboard(.coucheOpened)
    }

    // ⌘L and a click on the address: the page's own URL, all selected, so typing replaces it and an arrow edits it.
    func editURL() {
        guard let url = activeSession?.url ?? activeFil?.currentURL else { return toggleCouche() }
        guard onboardingStep != .welcome && onboardingStep != .done else { return }
        if coucheVisible && coucheMode == .normal {
            closeCouche()
            return
        }
        withAnimation(.spring(duration: 0.32, bounce: 0.2)) {
            coucheMode = .normal
            coucheQuery = url.absoluteString
            prefilledQuery = coucheQuery
            coucheCompletion = nil
            coucheBang = nil
            coucheSelection = 0
            coucheVisible = true
        }
        onboard(.coucheOpened)
    }

    func closeCouche() {
        guard coucheVisible else { return }
        withAnimation(.spring(duration: 0.28, bounce: 0.1)) { coucheVisible = false }
        onboard(.coucheClosed)
        Task { returnKeyboardToPage() }
    }

    func returnKeyboardToPage() {
        guard !coucheVisible, let webView = activeSession?.webView, let window = webView.window,
              window.firstResponder === window || window.firstResponder is NSTextView else { return }
        window.makeFirstResponder(webView)
    }

    func moveSelection(_ delta: Int) {
        let count = coucheRows.count
        guard count > 0 else { return }
        coucheSelection = min(max(coucheSelection + delta, 0), count - 1)
    }

    // What the user typed, without the completed part shown selected after it.
    var coucheTyped: String {
        guard let c = coucheCompletion, coucheQuery == c.full else { return coucheQuery }
        return c.typed
    }

    // Called on each edit; returns the text to add, selected, after the caret. Deleting never completes.
    func completeCouche(after old: String, typing: Bool) -> String? {
        if let c = coucheCompletion, coucheQuery == c.full { return nil }
        let oldTyped = coucheCompletion.flatMap { old == $0.full ? $0.typed : nil } ?? old
        coucheCompletion = nil
        let new = coucheQuery
        guard typing, coucheVisible, coucheBang == nil, new != prefilledQuery,
              old == prefilledQuery || !oldTyped.hasPrefix(new),
              let suffix = completion(for: new) else { return nil }
        coucheCompletion = CoucheCompletion(typed: new, suffix: suffix)
        return suffix
    }

    // An open fil ranked first decides the completion, so the field never shows another site than Enter opens.
    private func completion(for typed: String) -> String? {
        guard let fil = Self.openFilsFirst(typed: typed, in: fils, except: activeID, awake: awake).first else {
            return SiteRanking(history: history, fils: fils).completion(for: typed)
        }
        let text = typed.lowercased()
        guard let host = (fil.currentURL ?? fil.homeURL).flatMap(SiteRanking.site),
              host.hasPrefix(text), host.count > text.count else { return nil }
        return String(host.dropFirst(text.count))
    }

    func acceptCompletion() {
        coucheCompletion = nil
    }

    func runSelected() {
        let rows = coucheRows
        guard rows.indices.contains(coucheSelection) else { return }
        run(rows[coucheSelection].action)
    }

    func activateBang(_ bang: Bang) {
        withAnimation(.snappy(duration: 0.2)) {
            coucheBang = bang
            coucheCompletion = nil
            coucheQuery = ""
            coucheSelection = 0
        }
    }

    func run(_ action: CoucheAction) {
        if case .bang(let bang) = action {
            activateBang(bang)
            return
        }
        closeCouche()
        coucheBang = nil
        coucheCompletion = nil
        coucheQuery = ""
        switch action {
        case .open(let text):
            closeFils(to: activeID)
            // Without a tab, open makes one: that is the new tab step, not a page changed in place.
            let inPlace = activeID != nil
            open(text)
            if inPlace { onboard(.pageOpened) }
        case .newFil(let text):
            closeFils(to: nil)
            newFil(text)
        case .visit(let visit, let id):
            closeFils(to: id)
            openVisit(visit, in: id)
            onboard(.pageOpened)
        case .visitInNewFil(let visit):
            closeFils(to: nil)
            addFil(title: visit.title.isEmpty ? (visit.url.host() ?? visit.url.absoluteString) : visit.title, url: visit.url)
            onboard(.filCreated)
        case .fil(let id):
            if showFils { closeFils(to: id) } else { activate(id) }
        case .fils:
            openFils()
        case .frise:
            openFrise()
        case .ask(let question):
            ask(question)
        case .summarize:
            ask("Résume cette page", summarize: true)
        case .reader:
            toggleReader()
        case .tour:
            startOnboarding()
        case .feedback(let kind):
            feedback = kind
        case .defaultBrowser:
            makeDefaultBrowser()
        case .searchEngine(let id):
            SearchEngine.select(id)
            showToast("Tes recherches passent maintenant par \(SearchEngine.current.name).")
        case .importArc:
            Task { await importArc() }
        case .toggleBlocking:
            toggleBlocking()
        case .clearSiteData:
            clearSiteData()
        case .clearCache:
            clearCache()
        case .clearBrowsingData:
            confirmingClearData = true
        case .bang:
            break
        case .split:
            toggleSplit()
        case .duplicate:
            duplicate()
        case .reopenSession:
            reopenLastSession()
        case .privateWindow:
            WindowOpener.open("private")
        case .pictureInPicture:
            togglePictureInPicture()
        }
    }

    private var readerRow: CoucheRow? {
        guard let s = activeSession, s.url != nil else { return nil }
        return s.reader == nil
            ? CoucheRow(id: "reader", icon: "doc.plaintext", title: "Mode lecture", detail: "Le texte de la page, sans le reste", badge: "⇧⌘R", action: .reader)
            : CoucheRow(id: "reader", icon: "doc.plaintext", title: "Quitter le mode lecture", badge: "⇧⌘R", action: .reader)
    }

    func printPage() {
        if let webView = activeSession?.webView { PagePrinter.run(webView) }
    }

    func toggleBlocking() {
        guard let session = activeSession, let site = ContentBlocker.site(of: session.url) else { return }
        let wasAllowed = ContentBlocker.shared.isAllowed(session.url)
        ContentBlocker.shared.toggle(session.url) { [weak self] in
            session.webView.reload()
            self?.showToast(wasAllowed ? "Pubs bloquées à nouveau sur \(site)." : "Pubs autorisées sur \(site).")
        }
    }

    // ⌘T shows ⌘L's rows, minus « Nouveau fil » which its direct row already does; there, whatever navigates opens a new fil.
    var coucheRows: [CoucheRow] {
        let inNewFil = coucheMode == .newFil
        return rows(inNewFil: inNewFil).map { row in
            CoucheRow(id: row.id, icon: row.icon, title: row.title, detail: row.detail, badge: row.badge,
                      action: Self.target(row.action, inNewFil: inNewFil), site: row.site)
        }
    }

    private var historyRow: CoucheRow {
        CoucheRow(id: "frise", icon: "clock", title: "Ouvrir l’historique", detail: "Chercher dans les pages déjà vues", badge: "⌘Y", action: .frise)
    }

    static func target(_ action: CoucheAction, inNewFil: Bool) -> CoucheAction {
        guard inNewFil else { return action }
        switch action {
        case .open(let text): return .newFil(text)
        case .visit(let visit, _): return .visitInNewFil(visit)
        default: return action
        }
    }

    private func rows(inNewFil: Bool) -> [CoucheRow] {
        let q = coucheQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let typed = coucheTyped.trimmingCharacters(in: .whitespacesAndNewlines)
        let address = Self.isAddress(q)
        let targetFil = inNewFil ? "dans un nouveau fil" : activeFil.map { "dans le fil « \($0.title) »" }
        if let bang = coucheBang {
            return [CoucheRow(id: "bang", icon: "magnifyingglass", title: q.isEmpty ? "Ouvrir \(bang.name)" : "Chercher « \(q) » sur \(bang.name)",
                              detail: inNewFil ? "Dans un nouveau fil" : nil, badge: "↩", action: .open(bang.address(for: q)))]
        }
        // « yt », « you », « wik »… offer their site search, reached with Tab; Enter still searches the words themselves.
        let bangHint = Bang.matching(typed).map {
            CoucheRow(id: "bang-\($0.id)", icon: "arrow.right.to.line", title: "Chercher sur \($0.name)",
                      detail: "Tab, puis tape ta recherche", badge: "Tab", action: .bang($0))
        }
        let words = Self.fold(q).split(separator: " ").map(String.init)
        let open = q.isEmpty ? [] : Self.openFils(matching: words, in: fils, except: activeID, awake: awake)
        var rows: [CoucheRow] = []
        let canAsk = LocalAI.canOffer && activeSession?.url != nil
        let aiStatus = LocalAI.shortStatus
        if q.isEmpty {
            if let row = lastSessionRow { rows.append(row) }
            if canAsk {
                rows.append(CoucheRow(id: "summary", icon: "sparkles", title: "Résumer cette page", detail: aiStatus ?? "Sur ton Mac, sans connexion", badge: "Local", action: .summarize))
            }
            if let row = readerRow { rows.append(row) }
            if let fil = activeFil {
                let current = activeSession?.url
                rows += fil.visits.reversed().filter { $0.url != current }.prefix(5).map { visitRow($0, in: fil) }
            }
            rows += threads.filter { $0.id != activeID }.prefix(3).map(filRow)
            rows.append(CoucheRow(id: "fils", icon: "square.grid.2x2", title: "Voir tous mes fils", badge: "⇧⌘F", action: .fils))
            if !history.isEmpty { rows.append(historyRow) }
            rows += splitRows(q) + pipRows(q)
            return rows
        }
        let ranking = SiteRanking(history: history, fils: fils)
        var sites = ranking.matching(typed)
        // The completed site is the direct row itself: Enter and the highlighted row open the same page.
        let completed = coucheCompletion != nil && q == coucheCompletion?.full
            ? sites.first { $0.site == URL(string: "https://" + q).flatMap(SiteRanking.site) } : nil
        if let completed, URL(string: "https://" + q).flatMap(SiteRanking.key) == SiteRanking.key(completed.url) {
            sites.removeAll { $0 == completed }
        }
        rows.append(CoucheRow(id: "direct", icon: address ? "arrow.right" : "magnifyingglass",
                              title: address ? "Ouvrir \(q)" : "Chercher « \(q) »",
                              detail: [address ? completed?.title : "Avec \(SearchEngine.current.name)", targetFil]
                                .compactMap { $0 }.joined(separator: " · "), badge: "Direct", action: .open(q)))
        if let bangHint { rows.append(bangHint) }
        if canAsk && !address {
            let askRow = CoucheRow(id: "ask", icon: "sparkles", title: "Demander à Elio « \(q) »",
                                   detail: aiStatus ?? "Répond avec cette page et tes pages déjà vues", badge: "Local", action: .ask(q))
            rows.insert(askRow, at: q.hasSuffix("?") ? 0 : 1)
        }
        rows.insert(contentsOf: open.map(filRow), at: 1)
        let suggested = Set(open.map(\.id))
        let matches = { (text: String) in words.allSatisfy(Self.fold(text).contains) }
        var found = 0
        for fil in fils {
            for visit in fil.visits.reversed() where found < 6 && matches(visit.title + " " + visit.url.absoluteString)
                && !(suggested.contains(fil.id) && visit.url == fil.currentURL) {
                rows.append(visitRow(visit, in: fil))
                found += 1
            }
        }
        rows += fils.filter { $0.id != activeID && !$0.archived && !suggested.contains($0.id) && matches($0.title) }.prefix(8).map(filRow)
        let siteRows = sites.map { site in
            CoucheRow(id: "site-\(site.site)", icon: "clock", title: site.title.isEmpty ? site.site : site.title,
                      detail: site.site, badge: nil, action: .open(site.url.absoluteString), site: site.url)
        }
        rows.removeAll { row in
            guard case .visit(let visit, _) = row.action else { return false }
            return sites.contains { SiteRanking.key($0.url) == SiteRanking.key(visit.url) }
        }
        rows.insert(contentsOf: siteRows, at: (rows.firstIndex { $0.id == bangHint?.id } ?? 0) + 1)
        let first = Self.openFilsFirst(typed: typed, in: fils, except: activeID, awake: awake)
        let firstRows = first.map { fil in rows.first { $0.id == "f-\(fil.id)" } ?? filRow(fil) }
        rows.removeAll { row in firstRows.contains { $0.id == row.id } }
        rows.insert(contentsOf: firstRows, at: 0)
        if Self.isCommand(words, ["importer", "import", "arc", "espaces", "epingles"]) {
            rows.insert(CoucheRow(id: "import-arc", icon: "square.and.arrow.down", title: "Importer mes espaces et épingles depuis Arc",
                                  detail: "Ne modifie rien dans Arc", badge: "Import", action: .importArc), at: 0)
        }
        let historyWords = words.flatMap { $0.split { "'’".contains($0) }.map(String.init) }.filter { !["ouvrir", "voir", "afficher"].contains($0) }
        if !historyWords.isEmpty, Self.isCommand(historyWords, ["historique", "history", "frise"]) {
            rows.insert(historyRow, at: 0)
        }
        if let row = readerRow, Self.isCommand(words, ["lecture", "lire", "lecteur", "reader", "view"]) {
            rows.insert(row, at: 0)
        }
        let helpWords = ["aide", "visite", "guidee", "tuto", "tutoriel", "raccourci", "raccourcis", "onboarding", "help", "guide"]
        if Self.isCommand(words, helpWords) {
            rows.insert(CoucheRow(id: "tour", icon: "graduationcap", title: "Revoir la visite guidée",
                                  detail: "Gestes et raccourcis, dont ⌃1…⌃9 pour les espaces", badge: "Aide", action: .tour), at: 0)
        }
        let feedbackWords = ["bug", "bugs", "probleme", "souci", "idee", "retour", "suggestion", "amelioration", "feedback", "signaler", "report"]
        if Self.isCommand(words, feedbackWords) {
            rows.insert(contentsOf: FeedbackKind.allCases.map { kind in
                CoucheRow(id: "feedback-\(kind.rawValue)", icon: kind == .bug ? "ladybug" : "lightbulb", title: kind.title,
                          detail: "Envoyé directement à Johann", badge: "Retour", action: .feedback(kind))
            }, at: 0)
        }
        if Self.isCommand(words, ["prive", "privee", "incognito", "private", "fenetre", "window"]) {
            rows.insert(CoucheRow(id: "private-window", icon: "eyeglasses", title: "Nouvelle fenêtre privée",
                                  detail: "Rien n’est gardé quand tu la fermes", badge: "⇧⌘N", action: .privateWindow), at: 0)
        }
        if Self.isCommand(words, ["moteur", "moteurs", "engine"]) {
            let currentID = SearchEngine.current.id
            let engineRows = SearchEngine.all.map { engine in
                CoucheRow(id: "engine-\(engine.id)", icon: "magnifyingglass.circle", title: "Chercher avec \(engine.name)",
                          detail: engine.id == currentID ? "Moteur actuel" : nil,
                          badge: engine.id == currentID ? "Actuel" : "Moteur", action: .searchEngine(engine.id))
            }
            rows.insert(contentsOf: engineRows, at: 0)
        }
        let browserWords = ["defaut", "navigateur", "default", "browser"]
        let isBrowserWord = { (word: String) in word.count >= 4 && browserWords.contains { $0.hasPrefix(word) || word.hasPrefix($0) } }
        if words.contains(where: isBrowserWord) {
            let row = CoucheRow(id: "default-browser", icon: "safari", title: "Faire d’Elio mon navigateur par défaut",
                                detail: isDefaultBrowser ? "C’est déjà le cas" : "macOS te demandera de confirmer",
                                badge: "Réglage", action: .defaultBrowser)
            let onlyKeywords = words.allSatisfy { $0.count < 4 || isBrowserWord($0) }
            if onlyKeywords { rows.insert(row, at: 0) } else { rows.append(row) }
        }
        let blockWords = ["pub", "publicite", "bloqueur", "blocage", "adblock", "traqueur", "tracker", "ublock"]
        if let site = ContentBlocker.site(of: activeSession?.url),
           Self.isCommand(words, blockWords + ["pubs", "traqueurs", "trackers", "ads"]) {
            let allowed = ContentBlocker.shared.isAllowed(activeSession?.url)
            rows.insert(CoucheRow(id: "blocking", icon: allowed ? "shield" : "shield.slash",
                                  title: allowed ? "Bloquer les pubs sur \(site)" : "Ne plus bloquer les pubs sur \(site)",
                                  detail: ContentBlocker.shared.enabled ? "Recharge la page" : "Le blocage est coupé dans les Réglages",
                                  badge: "Réglage", action: .toggleBlocking), at: 0)
        }
        rows.insert(contentsOf: clearDataRows(words), at: 0)
        if !inNewFil { rows.append(CoucheRow(id: "new", icon: "plus", title: "Nouveau fil « \(q) »", badge: "Créer", action: .newFil(q))) }
        rows.insert(contentsOf: splitRows(q) + duplicateRows(q), at: 0)
        return rows
    }

    func duplicateRows(_ query: String) -> [CoucheRow] {
        let words = ["dupliquer", "duplicate", "cloner", "copie", "doubler"]
        guard activeFil != nil, Self.fold(query).split(separator: " ").contains(where: { word in word.count >= 3 && words.contains { $0.hasPrefix(word) } })
        else { return [] }
        return [CoucheRow(id: "duplicate", icon: "plus.square.on.square", title: "Dupliquer le fil", detail: "Même page, même historique", action: .duplicate)]
    }

    private func visitRow(_ visit: Visit, in fil: Fil) -> CoucheRow {
        let host = visit.url.host() ?? ""
        let when = Self.relative.localizedString(for: visit.date, relativeTo: .now)
        let detail = fil.id == activeID ? "\(host) · \(when)" : "\(fil.title) · \(host)"
        return CoucheRow(id: "v-\(visit.id)", icon: "clock.arrow.circlepath", title: visit.title, detail: detail,
                         badge: fil.id == activeID ? nil : "Autre fil", action: .visit(visit, fil.id), site: visit.url)
    }

    private func filRow(_ fil: Fil) -> CoucheRow {
        if fil.kind == .pin {
            let space = fil.inEverySpace ? nil : spaces.first { $0.id == fil.spaceID }
            // The title follows the page the pin shows, so its address and icon do too.
            let page = fil.currentURL ?? fil.homeURL
            return CoucheRow(id: "f-\(fil.id)", icon: "pin", title: fil.title,
                             detail: [page?.host(), space.map { "\($0.emoji ?? "") \($0.name)" }]
                                .compactMap { $0 }.joined(separator: " · "),
                             badge: fil.isFavorite ? "Favori" : "Épingle", action: .fil(fil.id), site: page)
        }
        return CoucheRow(id: "f-\(fil.id)", icon: "square.stack", title: fil.title,
                         detail: "\(Self.count(fil.visits.count, "page")) · \(Self.relative.localizedString(for: fil.updatedAt, relativeTo: .now))",
                         badge: awake.contains(fil.id) ? "Ouvert" : "Fil", action: .fil(fil.id), site: fil.currentURL ?? fil.homeURL)
    }

    private static let commandFillers: Set = ["un", "une", "le", "la", "les", "l", "de", "des", "du", "d", "mon", "ma", "mes",
                                              "en", "mode", "nouvelle", "nouveau", "depuis", "sur", "ce", "cette", "site", "a",
                                              "revoir", "clavier", "envoyer", "proposer", "navigation", "changer", "recherche",
                                              "bloquer", "debloquer"]

    // The whole query must be the command: known words or fillers, at least one known word; the last word may still be typed.
    static func isCommand(_ words: [String], _ vocabulary: [String], minPrefix: Int = 4) -> Bool {
        guard let last = words.last else { return false }
        var known = false
        for word in words.dropLast() {
            if vocabulary.contains(word) { known = true } else if !commandFillers.contains(word) { return false }
        }
        if vocabulary.contains(where: { $0 == last || (last.count >= minPrefix && $0.hasPrefix(last)) }) { return true }
        return known && commandFillers.contains { $0.hasPrefix(last) }
    }

    // « À suggestion égale »: one word of 2 letters or more that starts the fil's title or its site; the fil then beats a new search.
    static func openFilsFirst(typed: String, in fils: [Fil], except activeID: UUID?, awake: Set<UUID>) -> [Fil] {
        var word = fold(typed.trimmingCharacters(in: .whitespaces)).lowercased()
        if word.hasPrefix("www.") { word.removeFirst(4) }
        guard word.count >= 2, !word.contains(" "), !word.contains("/") else { return [] }
        return openFils(matching: [word], in: fils, except: activeID, awake: awake).filter { fil in
            fold(fil.title).lowercased().hasPrefix(word) || (fil.currentURL ?? fil.homeURL).flatMap(SiteRanking.site)?.hasPrefix(word) == true
        }
    }

    // Already open fils whose title or address matches, the loaded ones first, so typing switches instead of duplicating.
    static func openFils(matching words: [String], in fils: [Fil], except activeID: UUID?, awake: Set<UUID>, limit: Int = 4) -> [Fil] {
        let found = fils.filter { fil in
            guard fil.id != activeID, !fil.archived else { return false }
            let url = fil.currentURL ?? fil.homeURL
            let text = fold([fil.title, url?.host() ?? "", url?.path() ?? ""].joined(separator: " "))
            return words.allSatisfy(text.contains)
        }
        return Array((found.filter { awake.contains($0.id) } + found.filter { !awake.contains($0.id) }).prefix(limit))
    }

    func relativeDate(_ date: Date) -> String {
        Self.relative.localizedString(for: date, relativeTo: .now)
    }

    static func count(_ n: Int, _ word: String) -> String {
        "\(n) \(word)\(n > 1 ? "s" : "")"
    }

    // MARK: Vue des fils

    func toggleFils() {
        if showFils { closeFils(to: activeID) } else { openFils() }
    }

    func openFils() {
        guard !showFils else { return }
        closeCouche()
        showFrise = false
        onboard(.filsOpened)
        Task {
            if let id = activeID { await snapshot(id) }
            flipping = true
            try? await Task.sleep(for: .milliseconds(20))
            withAnimation(Self.springy) {
                showFils = true
                flipping = false
            }
        }
    }

    func closeFils(to id: UUID?) {
        guard showFils else { return }
        onboard(.filsClosed)
        if let id { activate(id) }
        withAnimation(Self.springy) {
            showFils = false
            flipping = id.flatMap { snapshots[$0] } != nil
        }
        Task {
            try? await Task.sleep(for: .milliseconds(560))
            flipping = false
        }
    }

    // MARK: Snapshots

    func snapshot(_ id: UUID, entry: UUID? = nil, expecting url: URL? = nil) async {
        guard let s = sessions[id], s.webView.window != nil,
              let image = try? await s.webView.takeSnapshot(configuration: nil) else { return }
        snapshots[id] = image
        writeJPEG(image, to: snapshotURL(id), width: 1000)
        if let entry, s.webView.url == url,
           let data = writeJPEG(image, to: historyURL(entry), width: 900),
           let small = NSImage(data: data) {
            historyImages[entry] = small
            missingImages.remove(entry)
        }
    }

    func snapshotURL(_ id: UUID) -> URL {
        folder.appending(path: "snapshots/\(id.uuidString).jpg")
    }

    private func historyURL(_ id: UUID) -> URL {
        folder.appending(path: "history/\(id.uuidString).jpg")
    }

    @discardableResult
    private func writeJPEG(_ image: NSImage, to url: URL, width: CGFloat) -> Data? {
        guard image.size.width > 0 else { return nil }
        let height = (image.size.height * width / image.size.width).rounded()
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(width), pixelsHigh: Int(height),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: 0, y: 0, width: width, height: height))
        NSGraphicsContext.restoreGraphicsState()
        let data = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.8])
        if !isPrivate { try? data?.write(to: url) }
        return data
    }

    // MARK: Persistence

    private struct Saved: Codable {
        var fils: [Fil]
        var activeID: UUID?
        var history: [HistoryEntry]?
        var spaces: [Space]?
        var folders: [Folder]?
        var activeSpaceID: UUID?
        var profileIDs: [String: UUID]?
        var windows: [SavedWindow]?
    }

    struct SavedWindow: Codable {
        var activeSpaceID: UUID?
        var activeID: UUID?
    }

    private var dataURL: URL { folder.appending(path: "fils.json") }

    func load() {
        defer { ensureSpace() }
        guard let data = try? Data(contentsOf: dataURL),
              let saved = try? JSONDecoder().decode(Saved.self, from: data) else { return }
        fils = saved.fils
        spaces = saved.spaces ?? []
        folders = saved.folders ?? []
        // Folders used to start open; they now stay closed until opened by hand.
        if !UserDefaults.standard.bool(forKey: "foldersClosedOnce") {
            for i in folders.indices { folders[i].isOpen = false }
            UserDefaults.standard.set(true, forKey: "foldersClosedOnce")
        }
        activeSpaceID = saved.activeSpaceID
        profileIDs = saved.profileIDs ?? [:]
        library.restoringWindows = saved.windows ?? []
        activeID = saved.activeID.flatMap { id in fils.contains { $0.id == id } ? id : nil }
        history = saved.history ?? fils
            .flatMap { fil in fil.visits.map { HistoryEntry(filID: fil.id, url: $0.url, title: $0.title, date: $0.date) } }
            .sorted { $0.date < $1.date }
        pages.adopt(history)
        for fil in fils {
            if let image = NSImage(contentsOf: snapshotURL(fil.id)) { snapshots[fil.id] = image }
        }
    }

    // Changes come in bursts (a page load saves several times): write once they settle, in order, off the main thread.
    func save() {
        guard !holdSaves, !isPrivate else { return }
        pendingSave?.cancel()
        pendingSave = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            self?.write(wait: false)
        }
    }

    func saveNow() {
        pendingSave?.cancel()
        pendingSave = nil
        write(wait: true)
    }

    private func write(wait: Bool) {
        guard !isPrivate else { return }
        let main = library.windows.first ?? self
        let saved = Saved(fils: fils, activeID: main.activeID, history: history, spaces: spaces, folders: folders,
                          activeSpaceID: main.activeSpaceID, profileIDs: profileIDs,
                          windows: library.windows.dropFirst().map { SavedWindow(activeSpaceID: $0.activeSpaceID, activeID: $0.activeID) })
        let url = dataURL
        let work = {
            guard let data = try? JSONEncoder().encode(saved) else { return }
            try? data.write(to: url, options: .atomic)
        }
        if wait { Self.saveQueue.sync(execute: work) } else { Self.saveQueue.async(execute: work) }
    }

    // MARK: Input

    static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    }

    static func isAddress(_ s: String) -> Bool {
        !s.isEmpty && !s.contains(" ") && (s.contains("://") || s.contains(".") || s.hasPrefix("localhost"))
    }

    static func url(from input: String) -> URL? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if isAddress(text) {
            return URL(string: text.contains("://") ? text : (text.hasPrefix("localhost") ? "http://" : "https://") + text)
        }
        return SearchEngine.current.url(for: text)
    }
}
