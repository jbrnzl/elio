import AppKit
import Sparkle
import SwiftUI

// An update Sparkle has already downloaded, waiting for one click to install and relaunch.
@MainActor
@Observable
final class UpdateState {
    static let shared = UpdateState()

    struct Ready {
        let version: String
        let install: () -> Void
    }

    var ready: Ready?
}

// Lets Sparkle download updates silently, then hands the install to the pill instead of a dialog.
@MainActor
final class UpdateWatcher: NSObject, SPUUpdaterDelegate {
    weak var updater: SPUUpdater?
    private var lastCheck = Date.distantPast
    private var activation: NSObjectProtocol?

    // Coming back to Trame checks again, at most every ten minutes, so a release shows up within moments.
    func watchActivation() {
        activation = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkIfDue() }
        }
    }

    private func checkIfDue() {
        guard let updater, UpdateState.shared.ready == nil, updater.canCheckForUpdates,
              Date.now.timeIntervalSince(lastCheck) > 600 else { return }
        lastCheck = .now
        updater.checkForUpdatesInBackground()
    }

    nonisolated func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
                             immediateInstallationBlock immediateInstallHandler: @escaping () -> Void) -> Bool {
        let version = item.displayVersionString
        nonisolated(unsafe) let install = immediateInstallHandler
        MainActor.assumeIsolated {
            withAnimation(.spring(duration: 0.5, bounce: 0.2)) {
                UpdateState.shared.ready = UpdateState.Ready(version: version, install: install)
            }
        }
        return true
    }
}

struct UpdatePill: View {
    let ready: UpdateState.Ready
    @State private var hover = false

    var body: some View {
        Button(action: ready.install) {
            HStack(spacing: 8) {
                Circle()
                    .fill(Color(red: 0.55, green: 0.42, blue: 0.98))
                    .frame(width: 7, height: 7)
                Text("Trame \(ready.version) est prête")
                    .foregroundStyle(.secondary)
                Text("Redémarrer")
                    .fontWeight(.semibold)
            }
            .font(.system(size: 12))
            .padding(.horizontal, 12)
            .frame(height: 28)
            .glassEffect(.regular.interactive(), in: .capsule)
            .scaleEffect(hover ? 1.03 : 1)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.15), value: hover)
        .help("Installe la mise à jour et rouvre Trame là où tu en étais")
    }
}
