import Foundation
import Testing
import WebKit
@testable import Elio

@MainActor
struct AutoArchiveTests {
    private let hour: TimeInterval = 3600

    private func store(_ folder: URL? = nil) -> Store {
        // Without a folder the store reads nothing and its saves fail quietly.
        Store(folder: folder ?? FileManager.default.temporaryDirectory.appending(path: "ElioTests-missing-\(UUID().uuidString)"), live: false)
    }

    private func thread(_ title: String, seen hoursAgo: Double, space: Space) -> Fil {
        var fil = Fil(title: title, spaceID: space.id)
        fil.lastActiveAt = Date.now.addingTimeInterval(-hoursAgo * hour)
        return fil
    }

    @Test func closesOnlyOldUnpinnedThreads() {
        let s = store()
        var space = Space(name: "Perso")
        let old = thread("Vieux", seen: 13, space: space)
        let recent = thread("Récent", seen: 2, space: space)
        let active = thread("Actif", seen: 50, space: space)
        let kept = thread("Gardé par l’espace", seen: 50, space: space)
        var pin = thread("Épingle", seen: 50, space: space)
        pin.kind = .pin
        var favorite = thread("Favori", seen: 50, space: space)
        favorite.isFavorite = true
        var closed = thread("Déjà fermé", seen: 50, space: space)
        closed.archived = true
        var legacy = Fil(title: "Ancien format", spaceID: space.id)
        legacy.updatedAt = Date.now.addingTimeInterval(-20 * hour)
        space.lastActiveID = kept.id
        s.spaces = [space]
        s.activeSpaceID = space.id
        s.fils = [old, recent, active, kept, pin, favorite, closed, legacy]
        s.activeID = active.id

        #expect(Set(s.expiredFils(after: 12 * hour)) == [old.id, legacy.id])
        #expect(s.expiredFils(after: 0).isEmpty)
        #expect(Set(s.expiredFils(after: 7 * 24 * hour)).isEmpty)
    }

    @Test func spareFilsPlayingOrCapturing() {
        let s = store()
        let space = Space(name: "Perso")
        let playing = thread("Musique", seen: 30, space: space)
        let calling = thread("Visio", seen: 30, space: space)
        s.spaces = [space]
        s.fils = [playing, calling]
        let music = FilSession(filID: playing.id, configuration: WKWebViewConfiguration())
        music.media.playing = true
        let call = FilSession(filID: calling.id, configuration: WKWebViewConfiguration())
        call.media.microphone = .active
        s.sessions = [playing.id: music, calling.id: call]
        #expect(s.expiredFils(after: 12 * hour).isEmpty)
        call.media.microphone = .none
        #expect(s.expiredFils(after: 12 * hour) == [calling.id])
    }

    @Test func archivesThenReopens() {
        let s = store()
        let space = Space(name: "Perso")
        let old = thread("Vieux", seen: 13, space: space)
        s.spaces = [space]
        s.fils = [old]
        s.archiveExpired()
        #expect(s.fils[0].archived)
        #expect(s.canReopen)
        s.unarchive([old.id])
        #expect(!s.fils[0].archived)
    }

    @Test func leavingAFilStampsIt() {
        let s = store()
        let a = Fil(title: "A"), b = Fil(title: "B")
        s.fils = [a, b]
        s.activeID = a.id
        let before = Date.now
        s.activeID = b.id
        #expect(s.fils.allSatisfy { ($0.lastActiveAt ?? .distantPast) >= before })
    }

    @Test func lastActiveAtSurvivesSaving() throws {
        var fil = Fil(title: "A")
        fil.lastActiveAt = Date(timeIntervalSince1970: 1_000_000)
        let decoded = try JSONDecoder().decode(Fil.self, from: JSONEncoder().encode(fil))
        #expect(decoded.lastActiveAt == fil.lastActiveAt)
        #expect(try JSONDecoder().decode(Fil.self, from: Data(#"{"id":"\#(UUID())","title":"x"}"#.utf8)).lastActiveAt == nil)
    }

    @Test func quittingClosesThreadsAndTheNextLaunchOffersThem() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ElioTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let s = store(folder)
        let space = Space(name: "Perso")
        let reading = Fil(title: "Lecture", spaceID: space.id)
        let other = Fil(title: "Autre", spaceID: space.id)
        var pin = Fil(title: "Mail", spaceID: space.id)
        pin.kind = .pin
        s.spaces = [space]
        s.fils = [reading, other, pin]
        s.activeID = reading.id
        s.closeSessionOnQuit(mode: .fresh)
        #expect(s.fils.map(\.archived) == [true, true, false])
        #expect(s.activeID == nil)

        let relaunched = store(folder)
        relaunched.fils = s.fils
        relaunched.loadLastSession()
        #expect(relaunched.lastSession == Store.LastSession(ids: [reading.id, other.id], activeID: reading.id))
        #expect(relaunched.lastSessionRow?.title == "Rouvrir les 2 onglets de ma dernière session")
        relaunched.lastSession?.activeID = nil
        relaunched.reopenLastSession()
        #expect(relaunched.fils.allSatisfy { !$0.archived })
        #expect(relaunched.lastSession == nil)
        #expect(!FileManager.default.fileExists(atPath: folder.appending(path: "last-session.json").path))
    }

    @Test func keepingFilsClosesNothing() {
        let s = store()
        s.fils = [Fil(title: "A")]
        s.closeSessionOnQuit(mode: .restore)
        #expect(!s.fils[0].archived)
        #expect(s.lastSession == nil)
    }

    @Test func launchToastsWaitForTheReopenOffer() async throws {
        let s = store()
        #expect(s.launchToastDelay == .seconds(3))
        s.lastSession = Store.LastSession(ids: [UUID()], activeID: nil)
        s.offerLastSession()
        for _ in 0..<50 where s.toast == nil { try await Task.sleep(for: .milliseconds(100)) }
        #expect(s.toast?.actionTitle == "Rouvrir")
        #expect(s.launchToastDelay > Store.reopenOfferDelay + Store.reopenOfferDuration)
    }
}
