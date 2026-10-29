import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var store: Store?
    private var pendingURLs: [URL] = []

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
        pendingURLs.forEach(store.openExternal)
        pendingURLs = []
    }
}

@main
struct TrameApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var store = Store()

    var body: some Scene {
        Window("Trame", id: "main") {
            RootView()
                .environment(store)
                .frame(minWidth: 720, minHeight: 480)
                .onAppear { delegate.attach(store) }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 820)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Définir comme navigateur par défaut…") { store.makeDefaultBrowser() }
            }
            CommandGroup(replacing: .newItem) {
                Button("Nouveau fil") { store.toggleCouche(.newFil) }
                    .keyboardShortcut("n")
            }
            CommandMenu("Navigation") {
                Button("Couche d’intention") { store.toggleCouche() }
                    .keyboardShortcut("k")
                Button("Ouvrir une adresse") { store.toggleCouche() }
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
            }
            CommandGroup(replacing: .help) {
                Button("Visite guidée") { store.startOnboarding() }
            }
        }

        Settings {
            SettingsView()
        }
    }
}
