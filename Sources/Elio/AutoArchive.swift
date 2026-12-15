import Foundation

enum ReopenMode: String {
    case fresh, restore
}

extension Store {
    static let autoArchiveKey = "autoArchiveAfter"
    static let reopenKey = "reopenMode"
    static let autoArchiveChoices: [(String, TimeInterval)] = [
        ("12 heures", 12 * 3600), ("24 heures", 24 * 3600), ("7 jours", 7 * 86400), ("30 jours", 30 * 86400), ("Jamais", 0),
    ]

    static var autoArchiveAfter: TimeInterval {
        UserDefaults.standard.object(forKey: autoArchiveKey) as? TimeInterval ?? 12 * 3600
    }

    static var reopenMode: ReopenMode {
        UserDefaults.standard.string(forKey: reopenKey).flatMap(ReopenMode.init) ?? .fresh
    }

    // MARK: Closing unused fils

    func stampActive(_ ids: UUID?...) {
        for id in ids.compactMap({ $0 }) {
            if let i = fils.firstIndex(where: { $0.id == id }) { fils[i].lastActiveAt = .now }
        }
    }

    // Fils on screen, kept by a space, or playing, filming or listening stay open.
    private var protectedFils: Set<UUID> {
        let windows = library.windows(including: self)
        var ids = Set(spaces.compactMap(\.lastActiveID) + windows.flatMap { $0.splits.values.map(\.otherID) })
        ids.formUnion(windows.compactMap(\.activeID))
        for (id, session) in sessions where session.media.playing || session.media.isCapturing
            || PictureInPicture.shared.isActive(session.webView) {
            ids.insert(id)
        }
        return ids
    }

    func expiredFils(now: Date = .now, after: TimeInterval = Store.autoArchiveAfter) -> [UUID] {
        guard after > 0 else { return [] }
        let kept = protectedFils
        return fils.filter { fil in
            fil.kind == .thread && !fil.isFavorite && !fil.archived && !kept.contains(fil.id)
                && now.timeIntervalSince(fil.lastActiveAt ?? fil.updatedAt) > after
        }.map(\.id)
    }

    func archiveExpired(now: Date = .now) {
        let ids = expiredFils(now: now)
        guard !ids.isEmpty else { return }
        ids.forEach(archive)
        showToast(ids.count == 1 ? "1 onglet inutilisé fermé automatiquement." : "\(ids.count) onglets inutilisés fermés automatiquement.",
                  actionTitle: "Rouvrir", for: .seconds(8)) { [weak self] in self?.unarchive(ids) }
    }

    func unarchive(_ ids: [UUID]) {
        for i in fils.indices where ids.contains(fils[i].id) { fils[i].archived = false }
        ids.forEach(revealFolder)
        recentlyClosed.removeAll(where: ids.contains)
        save()
    }

    // MARK: Starting afresh

    struct LastSession: Codable, Equatable {
        var ids: [UUID]
        var activeID: UUID?
    }

    private var lastSessionURL: URL { folder.appending(path: "last-session.json") }

    // Only a normal quit closes fils: after a crash they all come back.
    func closeSessionOnQuit(mode: ReopenMode = Store.reopenMode) {
        guard mode == .fresh else { return }
        let windows = library.windows(including: self)
        let kept = Set(windows.flatMap { $0.splits.values.map(\.otherID) })
        let closing = fils.filter { $0.kind == .thread && !$0.isFavorite && !$0.archived && !kept.contains($0.id) }.map(\.id)
        guard !closing.isEmpty else { return }
        let session = LastSession(ids: closing, activeID: activeID.flatMap { closing.contains($0) ? $0 : nil })
        for i in fils.indices where closing.contains(fils[i].id) { fils[i].archived = true }
        for window in windows where window.activeID.map(closing.contains) == true { window.activeID = nil }
        lastSession = session
        if let data = try? JSONEncoder().encode(session) { try? data.write(to: lastSessionURL, options: .atomic) }
    }

    func loadLastSession() {
        guard let data = try? Data(contentsOf: lastSessionURL),
              let session = try? JSONDecoder().decode(LastSession.self, from: data) else { return }
        let ids = session.ids.filter { id in fils.contains { $0.id == id && $0.archived } }
        guard !ids.isEmpty else { return forgetLastSession() }
        lastSession = LastSession(ids: ids, activeID: session.activeID)
    }

    static let reopenOfferDelay: Duration = .seconds(2)
    static let reopenOfferDuration: Duration = .seconds(10)

    func offerLastSession() {
        guard let count = lastSession?.ids.count else { return }
        Task {
            try? await Task.sleep(for: Self.reopenOfferDelay)
            guard onboardingStep == nil, lastSession != nil else { return }
            showToast(count == 1 ? "Rouvrir l’onglet de ta dernière session ?" : "Rouvrir les \(count) onglets de ta dernière session ?",
                      actionTitle: "Rouvrir", for: Self.reopenOfferDuration) { [weak self] in self?.reopenLastSession() }
        }
    }

    func reopenLastSession() {
        guard let session = lastSession else { return }
        unarchive(session.ids)
        forgetLastSession()
        if let id = session.activeID { activate(id) }
    }

    private func forgetLastSession() {
        lastSession = nil
        try? FileManager.default.removeItem(at: lastSessionURL)
    }

    var lastSessionRow: CoucheRow? {
        guard let count = lastSession?.ids.count else { return nil }
        return CoucheRow(id: "last-session", icon: "arrow.counterclockwise",
                         title: count == 1 ? "Rouvrir l’onglet de ma dernière session" : "Rouvrir les \(count) onglets de ma dernière session",
                         detail: "Fermés quand tu as quitté Elio", badge: "Session", action: .reopenSession)
    }
}
