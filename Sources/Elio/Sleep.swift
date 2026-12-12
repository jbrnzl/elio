import Foundation
import WebKit

// A page you opened stays loaded. Only macOS running low on memory puts hidden pages to sleep, least recent first;
// they come back with their history and scroll, behind their snapshot until they finish loading.
extension Store {
    func startSleepTimer() {
        library.watchMemoryPressure()
        Task { [weak library] in
            while true {
                try? await Task.sleep(for: .seconds(60))
                library?.frontWindow?.archiveExpired()
            }
        }
    }

    // A warning sleeps the older half of the hidden pages, a critical level all of them.
    func relieveMemory(critical: Bool) async {
        let candidates = sessions.keys
            .filter { !onScreen.contains($0) }
            .sorted { (lastUsed[$0] ?? .distantPast) < (lastUsed[$1] ?? .distantPast) }
        let count = critical ? candidates.count : (candidates.count + 1) / 2
        for id in candidates.prefix(count) {
            guard let session = sessions[id], !session.isLoading, !session.hasOpenPopups, !session.media.isCapturing,
                  !PictureInPicture.shared.isActive(session.webView) else { continue }
            if await session.webView.requestMediaPlaybackState() == .playing { continue }
            // The user may have switched to this page while we were waiting.
            guard !onScreen.contains(id) else { continue }
            sleep(id)
        }
    }

    func sleep(_ id: UUID) {
        if let webView = sessions[id]?.webView, let url = webView.url, let i = fils.firstIndex(where: { $0.id == id }),
           fils[i].currentURL != url {
            fils[i].currentURL = url
            fils[i].follow(pageTitle: Self.shownTitle(of: webView, at: url))
        }
        wakeStates[id] = sessions[id]?.webView.interactionState
        wakeScrolls[id] = sessions[id]?.scrolls
        writeWakeState(id)
        sessions[id] = nil
        awake.remove(id)
    }

    // MARK: Wake states across relaunch

    private struct SavedWakeState: Codable {
        var url: URL
        var state: Data
        var scrolls: [String: Double]?
    }

    private func wakeStateURL(_ id: UUID) -> URL {
        folder.appending(path: "wake/\(id.uuidString).plist")
    }

    func saveWakeStates() {
        for id in Set(wakeStates.keys).union(sessions.keys) { writeWakeState(id) }
    }

    private func writeWakeState(_ id: UUID) {
        guard !isPrivate, let url = sessions[id]?.webView.url ?? fils.first(where: { $0.id == id })?.currentURL,
              let state = (sessions[id]?.webView.interactionState ?? wakeStates[id]) as? Data,
              let data = try? PropertyListEncoder().encode(SavedWakeState(url: url, state: state, scrolls: sessions[id]?.scrolls ?? wakeScrolls[id])) else { return }
        try? FileManager.default.createDirectory(at: folder.appending(path: "wake"), withIntermediateDirectories: true)
        try? data.write(to: wakeStateURL(id), options: .atomic)
    }

    // Only a state taken at the page the fil last showed: after a crash it may be older than that.
    func savedWakeState(_ id: UUID) -> Any? {
        saved(id)?.state
    }

    func savedScrolls(_ id: UUID) -> [String: Double]? {
        saved(id)?.scrolls
    }

    private func saved(_ id: UUID) -> SavedWakeState? {
        guard !isPrivate, let url = fils.first(where: { $0.id == id })?.currentURL,
              let data = try? Data(contentsOf: wakeStateURL(id)),
              let saved = try? PropertyListDecoder().decode(SavedWakeState.self, from: data), saved.url == url else { return nil }
        return saved
    }

    func forgetWakeState(_ id: UUID) {
        wakeStates[id] = nil
        wakeScrolls[id] = nil
        try? FileManager.default.removeItem(at: wakeStateURL(id))
    }
}

extension Library {
    func watchMemoryPressure() {
        guard memoryPressure == nil else { return }
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak self, weak source] in
            let critical = source?.data.contains(.critical) ?? false
            MainActor.assumeIsolated {
                guard let window = self?.frontWindow else { return }
                Task { await window.relieveMemory(critical: critical) }
            }
        }
        source.activate()
        memoryPressure = source
    }
}
