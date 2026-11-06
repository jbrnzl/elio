import AppKit
import Sparkle
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var store: Store?
    private var pendingURLs: [URL] = []
    private let updateWatcher = UpdateWatcher()
    private var systemNotifications: SystemNotifications?
    // Only the release build has a feed URL; the beta and `swift run` builds never update themselves.
    private(set) lazy var updater = SPUStandardUpdaterController(
        startingUpdater: AppFolder.updatesEnabled,
        updaterDelegate: updateWatcher,
        userDriverDelegate: nil
    )

    func applicationWillFinishLaunching(_ notification: Notification) {
        AppMover.offerIfNeeded()
        if SystemNotifications.isAvailable { systemNotifications = SystemNotifications() }
        updateWatcher.updater = updater.updater
        if AppFolder.updatesEnabled { updateWatcher.watchActivation() }
        // Shows the update pill without a real release, to check how it looks.
        if let version = ProcessInfo.processInfo.environment["ELIO_FAKE_UPDATE"] {
            UpdateState.shared.ready = UpdateState.Ready(version: version) {}
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppIconSwitcher.start()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let store else {
            pendingURLs += urls
            return
        }
        urls.forEach(store.openExternal)
    }

    func attach(_ store: Store) {
        self.store = store
        store.notifications.poster = systemNotifications
        systemNotifications?.onClick = { store.notifications.clicked(fil: $0, page: $1) }
        pendingURLs.forEach(store.openExternal)
        pendingURLs = []
    }
}

@main
struct ElioApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var store = Store()

    var body: some Scene {
        Window("Elio", id: "main") {
            RootView()
                .environment(store)
                .frame(minWidth: 720, minHeight: 480)
                .onAppear { delegate.attach(store) }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 820)
        .commands { ElioCommands(fallback: store, delegate: delegate) }

        Settings {
            SettingsView()
                .environment(store)
        }
    }
}

extension FocusedValues {
    @Entry var store: Store?
}

// Menus act on the window in front.
struct ElioCommands: Commands {
    @FocusedValue(\.store) private var focused
    let fallback: Store?
    let delegate: AppDelegate

    private var store: Store? { focused ?? fallback }

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            if AppFolder.updatesEnabled {
                Button("Rechercher les mises à jour…") { delegate.updater.checkForUpdates(nil) }
            }
            if let store {
                Button("Définir comme navigateur par défaut…") { store.makeDefaultBrowser() }
            }
        }
        CommandGroup(replacing: .newItem) {
            if let store {
                Button("Nouveau fil") { store.toggleCouche(.newFil) }
                    .keyboardShortcut("t")
                Divider()
                Menu("Importer depuis") {
                    ForEach(BrowserImport.available()) { source in
                        Button(source.name) { Task { await store.importFrom(source) } }
                    }
                }
            }
        }
        CommandMenu("Espaces") {
            if let store {
                Button(store.sidebarPinned ? "Masquer la barre latérale" : "Garder la barre latérale") { store.sidebarPinned.toggle() }
                    .keyboardShortcut("s")
                Button("Épingler ou désépingler la page") { store.togglePin() }
                    .keyboardShortcut("d")
                Button("Fermer la page") { store.closeActive() }
                Button("Rouvrir le dernier fil fermé (⌘Z)") { store.reopenClosed() }
                Button("Fil ouvert suivant") { store.cycleFils(backwards: false) }
                    .keyboardShortcut(.tab, modifiers: .control)
                Button("Fil ouvert précédent") { store.cycleFils(backwards: true) }
                    .keyboardShortcut(.tab, modifiers: [.control, .shift])
                Divider()
                Button("Espace précédent") { store.stepSpace(-1) }
                    .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                Button("Espace suivant") { store.stepSpace(1) }
                    .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                Button("Nouvel espace") { store.newSpace() }
                Menu("Espace actuel") {
                    SpaceMenu(space: store.activeSpace, showsGeneral: false)
                        .environment(store)
                }
            }
        }
        CommandMenu("Extensions") {
            if let store {
                ExtensionsCommands(extensions: store.extensions, store: store)
            }
        }
        CommandMenu("Page") {
            if let store {
                Button("Rechercher dans la page") { store.toggleFind() }
                Button("Copier l’adresse") { store.copyURL() }
                    .keyboardShortcut("c", modifiers: [.command, .shift])
                Button("Mode lecture") { store.toggleReader() }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                Button("Bloquer ou autoriser les pubs sur ce site") { store.toggleBlocking() }
                if PictureInPicture.isSupported {
                    Button(PictureInPicture.shared.isActive(store.activeSession?.webView) ? "Quitter l’image dans l’image" : "Image dans l’image") {
                        store.togglePictureInPicture()
                    }
                    .keyboardShortcut("p", modifiers: [.command, .option])
                }
                Divider()
                Button("Zoom avant") { store.zoom(0.1) }
                    .keyboardShortcut("=")
                Button("Zoom arrière") { store.zoom(-0.1) }
                    .keyboardShortcut("-")
                Button("Taille réelle") { store.zoom(nil) }
                    .keyboardShortcut("0")
            }
        }
        CommandGroup(after: .sidebar) {
            if let store {
                Divider()
                Button(store.split == nil ? "Vue partagée" : "Quitter la vue partagée") { store.toggleSplit() }
                    .keyboardShortcut("n", modifiers: [.command, .option])
                Button("Passer à l’autre côté") { store.focusSplitPartner() }
                    .disabled(store.split == nil)
                Button("Échanger les côtés") { store.swapSplitSides() }
                    .disabled(store.split == nil)
            }
        }
        CommandMenu("Navigation") {
            if let store {
                Button("Couche d’intention") { store.toggleCouche() }
                    .keyboardShortcut("k")
                Button("Changer de page") { store.toggleCouche() }
                    .keyboardShortcut("l")
                Button("Vue des fils") { store.toggleFils() }
                    .keyboardShortcut("f", modifiers: [.command, .shift])
                Button("Frise du temps") { store.toggleFrise() }
                    .keyboardShortcut("y")
                Divider()
                Button("Précédent") { store.activeSession?.webView.goBack() }
                    .keyboardShortcut("[")
                Button("Suivant") { store.activeSession?.webView.goForward() }
                    .keyboardShortcut("]")
                Button("Recharger") { store.activeSession?.webView.reload() }
                    .keyboardShortcut("r")
                Button("Revenir à l’adresse épinglée") { store.activeID.map(store.resetPin) }
                    .keyboardShortcut("h", modifiers: [.command, .shift])
                    .disabled(!(store.activeFil.map(isAwayFromHome) ?? false))
            }
        }
        CommandGroup(replacing: .help) {
            if let store {
                Button("Visite guidée") { store.startOnboarding() }
                Divider()
                Button("Signaler un bug…") { store.feedback = .bug }
                Button("Proposer une idée…") { store.feedback = .idea }
            }
        }
    }
}
