import Foundation
import Testing
import WebKit
@testable import Elio

@MainActor
struct SidebarUndoTests {
    private let store: Store
    private let perso = Space(name: "Perso")
    private let travail = Space(name: "Travail")
    private let ids: (pin: UUID, a: UUID, b: UUID)

    init() {
        store = Store(folder: FileManager.default.temporaryDirectory.appending(path: "ElioTests-missing-\(UUID().uuidString)"), live: false)
        var pin = Fil(title: "Agenda", currentURL: URL(string: "https://calendar.example"), kind: .pin)
        pin.spaceID = perso.id
        pin.homeURL = pin.currentURL
        var a = Fil(title: "A", currentURL: URL(string: "https://a.example"))
        a.spaceID = perso.id
        var b = Fil(title: "B", currentURL: URL(string: "https://b.example"))
        b.spaceID = perso.id
        var space = perso
        space.layout = [pin.id]
        store.spaces = [space, travail]
        store.activeSpaceID = perso.id
        store.fils = [pin, a, b]
        ids = (pin.id, a.id, b.id)
        store.activeID = b.id
        // Ready-made pages, so nothing reaches the keychain the real configuration uses.
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        store.library.configurations[nil] = configuration
        for fil in store.fils { store.sessions[fil.id] = FilSession(filID: fil.id, configuration: WKWebViewConfiguration()) }
        store.awake = Set(store.fils.map(\.id))
        store.library.register(store)
    }

    private var pin: Fil { store.fils.first { $0.id == ids.pin }! }
    private var a: Fil { store.fils.first { $0.id == ids.a }! }

    private func roundTrip(_ action: () -> Void) {
        let before = store.sidebarSnapshot
        action()
        let after = store.sidebarSnapshot
        #expect(before != after)
        store.undoSidebar()
        #expect(store.sidebarSnapshot == before)
        store.redoSidebar()
        #expect(store.sidebarSnapshot == after)
    }

    @Test func unpinAndPin() {
        roundTrip { store.unpin(pin.id) }
        store.sidebarUndo.removeAllActions()
        roundTrip { store.togglePin(a.id) }
        #expect(store.sidebarUndo.undoActionName == "Épingler")
    }

    @Test func favorite() {
        roundTrip { store.toggleFavorite(a.id) }
    }

    @Test func moves() {
        let b = store.fils.first { $0.id == ids.b }!
        roundTrip { store.moveFil(b.id, nextTo: a.id, after: false) }
        roundTrip { store.moveFilToPins(a.id) }
        roundTrip { store.moveFilToThreads(pin.id) }
        roundTrip { store.moveSpace(perso.id, by: 1) }
    }

    @Test func folders() {
        let folder = Folder(name: "Docs", spaceID: perso.id)
        store.folders = [folder]
        store.spaces[0].layout.append(folder.id)
        roundTrip { store.moveFil(a.id, intoFolder: folder.id) }
        roundTrip { store.renameFolder(folder.id, to: "Lectures") }
        roundTrip { store.moveFolder(folder.id, nextTo: pin.id, after: false) }
    }

    @Test func toAnotherSpace() {
        roundTrip { store.move(a.id, toSpace: travail.id) }
        roundTrip { store.move(pin.id, toSpace: travail.id) }
    }

    @Test func renames() {
        roundTrip { store.rename(a.id, to: "Lecture du soir") }
        roundTrip { store.renameSpace(travail.id, to: "Boulot") }
    }

    @Test func undoKeepsWhatThePageDidSince() {
        store.unpin(pin.id)
        let url = URL(string: "https://calendar.example/week")!
        let i = store.fils.firstIndex { $0.id == ids.pin }!
        store.fils[i].currentURL = url
        store.fils[i].visits.append(Visit(url: url, title: "Semaine", date: .now))
        store.undoSidebar()
        #expect(pin.kind == .pin)
        #expect(pin.currentURL == url)
        #expect(pin.visits.count == 1)
    }

    @Test func closingThenUndoReopensAndRedoClosesAgain() {
        let id = store.activeID!
        store.closeActive()
        #expect(store.fils.first { $0.id == id }?.archived == true)
        #expect(store.recentlyClosed.contains(id))
        store.undoSidebar()
        #expect(store.activeID == id)
        #expect(store.fils.first { $0.id == id }?.archived == false)
        #expect(!store.recentlyClosed.contains(id))
        store.redoSidebar()
        #expect(store.fils.first { $0.id == id }?.archived == true)
        #expect(store.activeID != id)
    }

    @Test func emptyStackStillReopensTheLastClosedFil() {
        let id = store.activeID!
        store.closeActive()
        store.sidebarUndo.removeAllActions()
        #expect(store.canUndoSidebar)
        store.undoSidebar()
        #expect(store.activeID == id)
    }

    @Test func closeSpaceToastAndUndoDoNotDoubleApply() {
        store.closeSpace(perso.id)
        #expect(store.closableFils(in: perso.id).isEmpty)
        store.toast?.action?()
        #expect(store.closableFils(in: perso.id).count == 3)
        #expect(!store.sidebarUndo.canUndo)
        #expect(store.sidebarUndo.canRedo)
    }

    @Test func deleteSpaceRoundTrip() {
        let before = store.fils.map(\.id)
        store.deleteSpace(travail.id)
        #expect(store.spaces.count == 1)
        store.undoSidebar()
        #expect(store.spaces.count == 2)
        #expect(store.fils.map(\.id) == before)
        store.redoSidebar()
        #expect(store.spaces.count == 1)
    }

    @Test func nestedActionsAreOneStep() {
        store.togglePin(pin.id)
        store.undoSidebar()
        #expect(!store.sidebarUndo.canUndo)
        #expect(pin.kind == .pin)
    }

    @Test func aDragIsOneStep() {
        let before = store.sidebarSnapshot
        let b = store.fils.first { $0.id == ids.b }!
        store.beginSidebarStep()
        store.moveFil(b.id, nextTo: a.id, after: false)
        store.moveFilToPins(b.id)
        store.endSidebarStep("Déplacer")
        store.undoSidebar()
        #expect(store.sidebarSnapshot == before)
        #expect(!store.sidebarUndo.canUndo)
    }

    @Test func fiftyStepsDeep() {
        for i in 0..<60 { store.rename(a.id, to: "Nom \(i)") }
        var steps = 0
        while store.sidebarUndo.canUndo { store.undoSidebar(); steps += 1 }
        #expect(steps == 50)
        #expect(a.title == "Nom 9")
    }

    @Test func noChangeRecordsNothing() {
        store.renameSpace(travail.id, to: "   ")
        store.moveSpace(perso.id, by: -1)
        #expect(!store.sidebarUndo.canUndo)
    }
}
