import Foundation
import WebKit

// Pages you are not looking at are released after a while: the snapshot stays, the page reloads when you come back.
extension Store {
    static let sleepAfter: TimeInterval = ProcessInfo.processInfo.environment["ELIO_SLEEP_SECONDS"].flatMap(TimeInterval.init) ?? 15 * 60
    static let maxAwake = 8

    func startSleepTimer() {
        Task { [weak library] in
            while true {
                try? await Task.sleep(for: .seconds(min(60, max(5, Self.sleepAfter))))
                guard let window = library?.frontWindow else { continue }
                await window.sleepInactivePages()
                window.archiveExpired()
            }
        }
    }

    func sleepInactivePages() async {
        let candidates = sessions.keys
            .filter { !onScreen.contains($0) }
            .sorted { (lastUsed[$0] ?? .distantPast) > (lastUsed[$1] ?? .distantPast) }
        for (rank, id) in candidates.enumerated() {
            guard let session = sessions[id], !session.isLoading, !session.hasOpenPopups, !session.media.isCapturing,
                  !PictureInPicture.shared.isActive(session.webView) else { continue }
            func shouldSleep() -> Bool {
                !onScreen.contains(id) && (Date.now.timeIntervalSince(lastUsed[id] ?? .distantPast) > Self.sleepAfter || rank >= Self.maxAwake)
            }
            guard shouldSleep() else { continue }
            if await session.webView.requestMediaPlaybackState() == .playing { continue }
            // The user may have switched to this page while we were waiting.
            guard shouldSleep() else { continue }
            sleep(id)
        }
    }

    func sleep(_ id: UUID) {
        if let url = sessions[id]?.webView.url, let i = fils.firstIndex(where: { $0.id == id }) {
            fils[i].currentURL = url
        }
        wakeStates[id] = sessions[id]?.webView.interactionState
        sessions[id] = nil
        awake.remove(id)
    }
}
