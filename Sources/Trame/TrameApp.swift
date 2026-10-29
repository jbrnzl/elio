import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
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
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 820)
        .commands {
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
    }
}
