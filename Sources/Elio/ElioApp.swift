import AppKit
import Sparkle
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var library: Library?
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
        AppIconSwitcher.apply()
        PictureInPicture.shared.watchApp()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        for (title, id) in [("Nouvelle fenêtre", "main"), ("Nouvelle fenêtre privée", "private")] {
            let item = NSMenuItem(title: title, action: #selector(openWindowFromDock(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = id
            menu.addItem(item)
        }
        return menu
    }

    @objc private func openWindowFromDock(_ item: NSMenuItem) {
        guard let id = item.representedObject as? String else { return }
        WindowOpener.open(id)
        NSApp.activate()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let window = library?.frontWindow else {
            pendingURLs += urls
            // Only private windows open: links never go there, they get a normal window.
            if library != nil { WindowOpener.open("main") }
            return
        }
        urls.forEach(window.openExternal)
    }

    func attach(_ library: Library) {
        if self.library == nil {
            self.library = library
            library.notifications.poster = systemNotifications
            systemNotifications?.onClick = { library.notifications.clicked(fil: $0, page: $1) }
        }
        if let window = library.frontWindow { pendingURLs.forEach(window.openExternal) }
        pendingURLs = []
    }
}

@main
struct ElioApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var library = Library(folder: AppFolder.url)

    var body: some Scene {
        WindowGroup("Elio", id: "main") {
            ElioWindow(library: library, delegate: delegate)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 820)
        // Elio reopens its own windows, with their space and fil.
        .restorationBehavior(.disabled)
        // Links reach the app delegate, which opens them in a window: otherwise SwiftUI also opens an empty one for each.
        .handlesExternalEvents(matching: [])
        .commands { ElioCommands(library: library, delegate: delegate) }

        WindowGroup("Navigation privée", id: "private") {
            PrivateWindow()
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 820)
        .restorationBehavior(.disabled)
        .handlesExternalEvents(matching: [])

        Settings {
            SettingsView()
                .environment(library.frontWindow)
        }
    }
}

// One window: its own Store over the shared library.
struct ElioWindow: View {
    let library: Library
    let delegate: AppDelegate
    @State private var store: Store?
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Group {
            if let store {
                RootView().environment(store)
            } else {
                Color.clear
            }
        }
        .frame(minWidth: 720, minHeight: 480)
        .onAppear {
            WindowOpener.open = { openWindow(id: $0) }
            guard store == nil else { return }
            let first = !library.started
            store = Store(library: library)
            delegate.attach(library)
            if first { library.restoringWindows.forEach { _ in openWindow(id: "main") } }
        }
        .onDisappear {
            guard let store else { return }
            library.unregister(store)
            store.save()
        }
    }
}

extension FocusedValues {
    @Entry var store: Store?
}

// A private window: its own library, dark, gone without a trace when closed.
struct PrivateWindow: View {
    @State private var store: Store?
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Group {
            if let store {
                RootView().environment(store)
            } else {
                Color.clear
            }
        }
        .frame(minWidth: 720, minHeight: 480)
        .preferredColorScheme(.dark)
        .onAppear {
            WindowOpener.open = { openWindow(id: $0) }
            if store == nil { store = Store(library: Library(private: ())) }
        }
        .onDisappear {
            store?.closePrivate()
            store = nil
        }
    }
}

// Opens windows from places SwiftUI's openWindow does not reach: the couche, the Dock menu.
@MainActor
enum WindowOpener {
    static var open: (String) -> Void = { _ in }
}

// Menus act on the window in front.
struct ElioCommands: Commands {
    @FocusedValue(\.store) private var focused
    @Environment(\.openWindow) private var openWindow
    let library: Library
    let delegate: AppDelegate

    private var store: Store? { focused ?? library.frontWindow }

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
            Button("Nouvelle fenêtre") { openWindow(id: "main") }
                .keyboardShortcut("n")
            Button("Nouvelle fenêtre privée") { openWindow(id: "private") }
                .keyboardShortcut("n", modifiers: [.command, .shift])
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
        CommandGroup(replacing: .printItem) {
            if let store {
                Button("Imprimer…") { store.printPage() }
                    .keyboardShortcut("p")
            }
        }
        CommandMenu("Espaces") {
            if let store {
                Button(store.sidebarPinned ? "Masquer la barre latérale" : "Garder la barre latérale") { store.sidebarPinned.toggle() }
                    .keyboardShortcut("s")
                BarPlaceMenu()
                    .environment(store)
                Button(store.barInSidebar ? "Mettre la barre d’adresse au-dessus de la page" : "Mettre la barre d’adresse dans la barre latérale") { store.toggleBarPlace() }
                    .keyboardShortcut("b", modifiers: [.command, .shift])
                Button("Épingler ou désépingler la page") { store.togglePin() }
                    .keyboardShortcut("d")
                Button("Dupliquer le fil") { store.duplicate() }
                    .disabled(store.activeFil == nil)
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
                Divider()
                Button("Téléchargements") { store.toggleDownloads() }
                    .keyboardShortcut("j", modifiers: [.command, .shift])
            }
        }
        CommandMenu("Navigation") {
            if let store {
                Button("Couche d’intention") { store.toggleCouche() }
                    .keyboardShortcut("k")
                Button("Changer de page") { store.editURL() }
                    .keyboardShortcut("l")
                Button("Vue des fils") { store.toggleFils() }
                    .keyboardShortcut("f", modifiers: [.command, .shift])
                Button("Frise du temps") { store.toggleFrise() }
                    .keyboardShortcut("y")
                Divider()
                Button("Précédent") { store.navigatedSession?.goBack(via: "menu or ⌘[") }
                    .keyboardShortcut("[")
                Button("Suivant") { store.navigatedSession?.goForward(via: "menu or ⌘]") }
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
                Button("Nouveautés") { store.whatsNewShown = true }
                Divider()
                Button("Signaler un bug…") { store.feedback = .bug }
                Button("Proposer une idée…") { store.feedback = .idea }
            }
        }
    }
}
