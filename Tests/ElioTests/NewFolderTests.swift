import Foundation
import Testing
import WebKit
@testable import Elio

@MainActor
struct NewFolderTests {
    let store: Store
    let home = Space(name: "Perso")
    let tools: Folder
    let first: Fil, tucked: Fil, other: Fil, last: Fil, thread: Fil

    init() {
        store = Store(folder: FileManager.default.temporaryDirectory.appending(path: "ElioTests-missing-\(UUID().uuidString)"), live: false)
        var work = Space(name: "Travail")
        tools = Folder(name: "Outils", spaceID: work.id)
        let pin = { (title: String, folderID: UUID?) in
            Fil(title: title, currentURL: URL(string: "about:blank"), kind: .pin, spaceID: work.id, folderID: folderID, homeURL: URL(string: "about:blank"))
        }
        first = pin("Premier", nil)
        tucked = pin("Rangé", tools.id)
        other = pin("Autre", tools.id)
        last = pin("Dernier", nil)
        thread = Fil(title: "Fil", currentURL: URL(string: "about:blank"), spaceID: work.id)
        work.layout = [first.id, tools.id, last.id]
        store.spaces = [home, work]
        store.folders = [tools]
        store.fils = [first, tucked, other, last, thread]
        store.activeSpaceID = work.id
        // Ready-made pages, so nothing reaches the keychain the real configuration uses.
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        store.library.configurations[nil] = configuration
        for fil in store.fils { store.sessions[fil.id] = FilSession(filID: fil.id, configuration: WKWebViewConfiguration()) }
        store.awake = Set(store.fils.map(\.id))
        store.library.register(store)
        store.activate(thread.id)
    }

    private var layout: [UUID] { store.activeSpace!.layout }
    private func fil(_ id: UUID) -> Fil { store.fils.first { $0.id == id }! }

    @Test func aThreadGoesIntoANewFolderAtTheEnd() throws {
        store.newFolder("Lectures", holding: thread.id)
        let folder = try #require(store.folders.first { $0.name == "Lectures" })
        #expect(folder.spaceID == store.activeSpaceID)
        #expect(folder.isOpen)
        #expect(layout == [first.id, tools.id, last.id, folder.id])
        #expect(fil(thread.id).kind == .pin)
        #expect(fil(thread.id).folderID == folder.id)
        #expect(store.folders(in: store.activeSpaceID).map(\.id) == [tools.id, folder.id])
        #expect(store.sidebarUndo.undoActionName == "Nouveau dossier")
        store.undoSidebar()
        #expect(layout == [first.id, tools.id, last.id])
        #expect(fil(thread.id).kind == .thread)
        #expect(fil(thread.id).folderID == nil)
        #expect(store.folders.map(\.id) == [tools.id])
        store.redoSidebar()
        #expect(layout == [first.id, tools.id, last.id, folder.id])
        #expect(fil(thread.id).folderID == folder.id)
    }

    @Test func aFilGoesIntoAnExistingFolder() {
        store.moveFil(thread.id, intoFolder: tools.id)
        store.moveFil(first.id, intoFolder: tools.id)
        #expect(layout == [tools.id, last.id])
        #expect(store.fils.filter { $0.folderID == tools.id }.map(\.id) == [tucked.id, other.id, thread.id, first.id])
        #expect(fil(thread.id).kind == .pin)
        #expect(store.folders.first?.isOpen == true)
        store.moveFil(first.id, outOfFolder: tools.id)
        #expect(layout == [first.id, tools.id, last.id])
        #expect(fil(first.id).folderID == nil)
    }

    @Test func aDeletedFolderLeavesItsPinsWhereItWas() {
        store.deleteFolder(tools.id)
        #expect(store.folders.isEmpty)
        #expect(layout == [first.id, tucked.id, other.id, last.id])
        #expect(store.fils.map(\.id) == [first.id, tucked.id, other.id, last.id, thread.id])
        #expect(store.fils.allSatisfy { $0.folderID == nil })
        #expect(store.shownItems.map(\.id) == [first.id, tucked.id, other.id, last.id, thread.id])
    }

    @Test func undoBringsADeletedFolderBackWithItsPins() {
        let before = store.sidebarSnapshot
        store.deleteFolder(tools.id)
        let after = store.sidebarSnapshot
        #expect(store.sidebarUndo.undoActionName == "Supprimer le dossier")
        store.undoSidebar()
        #expect(store.sidebarSnapshot == before)
        #expect(store.fils.filter { $0.folderID == tools.id }.map(\.id) == [tucked.id, other.id])
        store.redoSidebar()
        #expect(store.sidebarSnapshot == after)
    }

    @Test func aLiveFolderStopsBeingFedBeforeItGoes() {
        store.folders[0].source = .githubPRs(scope: "acme")
        store.fils[1].sourceKey = "https://github.com/acme/web/pull/1"
        store.library.liveFolders[tools.id] = LiveFolderStatus(lastSync: .now)
        store.deleteFolder(tools.id)
        #expect(store.fils.allSatisfy { $0.sourceKey == nil })
        #expect(store.library.liveFolders[tools.id] == nil)
        #expect(layout == [first.id, tucked.id, other.id, last.id])
    }
}
