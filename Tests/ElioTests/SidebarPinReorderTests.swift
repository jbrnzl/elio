import Foundation
import Testing
import WebKit
@testable import Elio

@MainActor
@Suite(.serialized)
struct SidebarPinReorderTests {
    let store: Store
    var space = Space(name: "Perso")
    let drag = SidebarDrag()
    let p1: Fil, p2: Fil, p3: Fil, t1: Fil
    let rows = (0..<4).map { CGRect(x: 8, y: 100 + CGFloat($0) * 40, width: 248, height: 36) }

    init() {
        store = Store(folder: FileManager.default.temporaryDirectory.appending(path: "ElioTests-pinreorder-\(UUID().uuidString)"), live: false)
        p1 = Fil(title: "P1", currentURL: URL(string: "https://a.example"), kind: .pin, spaceID: space.id, homeURL: URL(string: "https://a.example"))
        p2 = Fil(title: "P2", currentURL: URL(string: "https://b.example"), kind: .pin, spaceID: space.id, homeURL: URL(string: "https://b.example"))
        p3 = Fil(title: "P3", currentURL: URL(string: "https://c.example"), kind: .pin, spaceID: space.id, homeURL: URL(string: "https://c.example"))
        t1 = Fil(title: "T1", currentURL: nil, spaceID: space.id)
        space.layout = [p1.id, p2.id, p3.id]
        store.spaces = [space]
        store.activeSpaceID = space.id
        store.fils = [p1, p2, p3, t1]
        drag.listFrame = CGRect(x: 0, y: 90, width: 264, height: 400)
        for (i, fil) in [p1, p2, p3, t1].enumerated() { drag.report(.fil(fil.id), frame: rows[i], from: UUID()) }
        // Ready-made pages, so opening side by side reaches no keychain.
        for fil in store.fils { store.sessions[fil.id] = FilSession(filID: fil.id, configuration: WKWebViewConfiguration()) }
        store.awake = Set(store.fils.map(\.id))
    }

    private func carry(_ from: Int, to: Int) {
        let start = CGPoint(x: rows[from].midX, y: rows[from].midY)
        drag.changed(start: start, location: CGPoint(x: start.x, y: start.y + 5), store: store)
        // The bottom part of a row below, the top part of a row above: the middle opens both side by side.
        let y = to > from ? rows[to].minY + rows[to].height * 0.85 : rows[to].minY + rows[to].height * 0.15
        drag.changed(start: start, location: CGPoint(x: rows[to].midX, y: y), store: store)
        drag.ended(store: store)
    }

    private var layout: [UUID] { store.spaces[0].layout }

    @Test func aPinMovesDownAmongPins() {
        carry(0, to: 2)
        #expect(layout == [p2.id, p3.id, p1.id])
    }

    @Test func aPinMovesUpAmongPins() {
        carry(2, to: 0)
        #expect(layout == [p3.id, p1.id, p2.id])
    }

    @Test func aThreadStillMovesAmongPins() {
        carry(3, to: 1)
        #expect(layout.contains(t1.id))
    }

    // Lays the rows out as the sidebar does after each change, so frames follow the live reorder; a row that changes section is a new view.
    private func relayout(views: inout [String: UUID]) {
        var drawn: Set<String> = []
        func put(_ item: SidebarDrag.Item, _ section: String, _ frame: CGRect) {
            let key = "\(section)-\(item)"
            let view = views[key] ?? UUID()
            views[key] = view
            drawn.insert(key)
            drag.report(item, frame: frame, from: view)
        }
        let favorites = store.favorites
        let columns = min(max(favorites.count, 1), 4)
        let width = (248 - 8 * CGFloat(columns - 1)) / CGFloat(columns)
        for (i, fil) in favorites.enumerated() {
            put(.fil(fil.id), "grid", CGRect(x: 8 + CGFloat(i % columns) * (width + 8), y: 40 + CGFloat(i / columns) * 52, width: width, height: 44))
        }
        var y: CGFloat = 100
        func row(_ item: SidebarDrag.Item, _ section: String = "list", height: CGFloat = 36) {
            put(item, section, CGRect(x: 8, y: y, width: 248, height: height))
            y += height + 4
        }
        for entry in store.sidebarEntries {
            switch entry {
            case .pin(let fil): row(.fil(fil.id))
            case .folder(let folder, let pins):
                row(.folder(folder.id))
                for pin in store.shown(pins, in: folder) { row(.fil(pin.id), "folder") }
            }
        }
        row(.threads, height: 13)
        y += 40
        for thread in store.threads { row(.fil(thread.id), "threads") }
        for (key, view) in views where !drawn.contains(key) {
            for item in drag.frames.keys where key.hasSuffix("-\(item)") { drag.forget(item, from: view) }
            views[key] = nil
        }
    }

    private func glide(from start: CGPoint, to end: CGPoint) async {
        var views: [String: UUID] = [:]
        relayout(views: &views)
        let steps = Int(max(abs(end.y - start.y), abs(end.x - start.x)) / 8) + 1
        for step in 0...steps {
            let t = CGFloat(step) / CGFloat(steps)
            drag.changed(start: start, location: CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t), store: store)
            relayout(views: &views)
            try? await Task.sleep(for: .milliseconds(140))
        }
        drag.ended(store: store)
    }

    @Test func aPinGlidesDownPastTwoPins() async {
        await glide(from: CGPoint(x: 100, y: 118), to: CGPoint(x: 100, y: 212))
        #expect(layout == [p2.id, p3.id, p1.id])
    }

    @Test func aPinGlidesUpPastTwoPins() async {
        await glide(from: CGPoint(x: 100, y: 198), to: CGPoint(x: 100, y: 104))
        #expect(layout == [p3.id, p1.id, p2.id])
    }

    private func favorites(_ count: Int) -> [Fil] {
        (0..<count).map { i in
            let fil = Fil(title: "F\(i)", currentURL: URL(string: "https://f\(i).example"), kind: .pin, homeURL: URL(string: "https://f\(i).example"), isFavorite: true, everywhere: true)
            store.fils.append(fil)
            store.sessions[fil.id] = FilSession(filID: fil.id, configuration: WKWebViewConfiguration())
            return fil
        }
    }

    // Before the fix, a lifted tile was over the header, so it dropped among the pins at once and flipped back at each gap.
    @Test func aFavoriteGlidesAcrossTheGrid() async {
        let f = favorites(3)
        // Three tiles of 77 points: the first is centred at x 46, the third spans x 178 to 255.
        await glide(from: CGPoint(x: 46, y: 62), to: CGPoint(x: 250, y: 62))
        #expect(store.favorites.map(\.id) == [f[1].id, f[2].id, f[0].id])
        #expect(layout == [p1.id, p2.id, p3.id])
    }

    @Test func aFavoriteGlidesDownAmongThePins() async {
        let f = favorites(2)
        await glide(from: CGPoint(x: 66, y: 62), to: CGPoint(x: 100, y: 172))
        #expect(store.favorites.map(\.id) == [f[1].id])
        #expect(layout.contains(f[0].id))
    }

    @Test func aPinGlidesUpIntoTheFavorites() async {
        let f = favorites(2)
        await glide(from: CGPoint(x: 100, y: 158), to: CGPoint(x: 20, y: 62))
        #expect(store.favorites.map(\.id).contains(p2.id))
        #expect(store.favorites.count == 3 && store.favorites.contains { $0.id == f[0].id })
        #expect(layout == [p1.id, p3.id])
    }

    @Test func aPinGoesIntoAFolderAndOutAgain() async {
        let folder = Folder(name: "Dossier", spaceID: space.id, isOpen: true)
        store.folders = [folder]
        store.spaces[0].layout.append(folder.id)
        // P1 P2 P3 then the folder row at y 220.
        await glide(from: CGPoint(x: 100, y: 118), to: CGPoint(x: 100, y: 238))
        #expect(store.fils.first { $0.id == p1.id }?.folderID == folder.id)
        #expect(layout == [p2.id, p3.id, folder.id])
        // P2 P3, the folder at y 180, P1 inside it at y 220: carried back over its folder, it comes out above it.
        await glide(from: CGPoint(x: 100, y: 238), to: CGPoint(x: 100, y: 198))
        #expect(store.fils.first { $0.id == p1.id }?.folderID == nil)
        #expect(layout == [p2.id, p3.id, p1.id, folder.id])
    }

    @Test func threadsStillReorder() async {
        let t2 = Fil(title: "T2", currentURL: nil, spaceID: space.id)
        store.fils.append(t2)
        // Below the pins, the Fils line and « Nouvel onglet »: T1 at y 273, T2 at y 313.
        await glide(from: CGPoint(x: 100, y: 331), to: CGPoint(x: 100, y: 277))
        #expect(store.threads.map(\.id) == [t2.id, t1.id])
    }

    @Test func aThreadReleasedOnTheMiddleOfAPinOpensBoth() {
        let start = CGPoint(x: rows[3].midX, y: rows[3].midY)
        drag.changed(start: start, location: CGPoint(x: start.x, y: start.y - 5), store: store)
        drag.changed(start: start, location: CGPoint(x: rows[1].midX, y: rows[1].midY), store: store)
        #expect(drag.beside == p2.id)
        drag.ended(store: store)
        #expect(store.activeID == p2.id)
        #expect(store.split?.otherID == t1.id && store.split?.otherOnLeft == false)
        #expect(layout == [p1.id, p2.id, p3.id])
        #expect(store.fils.first { $0.id == t1.id }?.kind == .thread)
        #expect(drag.beside == nil)
    }

    // Passing P2's bottom part moved P1 after it; released on P3's middle, that path is undone.
    @Test func thePathToTheMiddleIsUndone() async {
        await glide(from: CGPoint(x: 100, y: 118), to: CGPoint(x: 100, y: 198))
        #expect(layout == [p1.id, p2.id, p3.id])
        #expect(store.activeID == p3.id && store.split?.otherID == p1.id)
    }

    @Test func aFavoriteTileSplitsAcrossItsMiddle() async {
        let f = favorites(2)
        await glide(from: CGPoint(x: 188, y: 118), to: CGPoint(x: 188, y: 62))
        #expect(store.activeID == f[1].id && store.split?.otherID == p1.id)
        #expect(store.favorites.map(\.id) == [f[0].id, f[1].id])
    }

    @Test func aFolderDroppedOnTheMiddleOfAPinStillMoves() {
        let folder = Folder(name: "Dossier", spaceID: space.id)
        store.folders = [folder]
        store.spaces[0].layout.append(folder.id)
        let folderRow = CGRect(x: 8, y: 300, width: 248, height: 36)
        drag.report(.folder(folder.id), frame: folderRow, from: UUID())
        let start = CGPoint(x: folderRow.midX, y: folderRow.midY)
        drag.changed(start: start, location: CGPoint(x: start.x, y: start.y - 5), store: store)
        drag.changed(start: start, location: CGPoint(x: rows[0].midX, y: rows[0].midY), store: store)
        #expect(drag.beside == nil)
        drag.ended(store: store)
        #expect(layout == [folder.id, p1.id, p2.id, p3.id])
        #expect(store.split == nil)
    }

    @Test func aPinDroppedOnTheMiddleOfAFolderGoesIn() {
        let folder = Folder(name: "Dossier", spaceID: space.id)
        store.folders = [folder]
        store.spaces[0].layout.append(folder.id)
        let folderRow = CGRect(x: 8, y: 300, width: 248, height: 36)
        drag.report(.folder(folder.id), frame: folderRow, from: UUID())
        let start = CGPoint(x: rows[0].midX, y: rows[0].midY)
        drag.changed(start: start, location: CGPoint(x: start.x, y: start.y + 5), store: store)
        drag.changed(start: start, location: CGPoint(x: folderRow.midX, y: folderRow.midY), store: store)
        #expect(drag.beside == nil)
        drag.ended(store: store)
        #expect(store.fils.first { $0.id == p1.id }?.folderID == folder.id)
        #expect(store.split == nil)
    }

    // A thread carried through the pins became one on the way; released on a row's middle, it is a thread again, listed once.
    @Test func aThreadThroughThePinsComesBackAThread() async {
        await glide(from: CGPoint(x: 100, y: 291), to: CGPoint(x: 100, y: 118))
        #expect(layout == [p1.id, p2.id, p3.id])
        #expect(store.fils.first { $0.id == t1.id }?.kind == .thread)
        #expect(store.activeID == p1.id && store.split?.otherID == t1.id)
    }
}
