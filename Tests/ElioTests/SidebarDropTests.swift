import Foundation
import Testing
@testable import Elio

@MainActor
@Suite(.serialized)
struct SidebarDropTests {
    let store: Store
    let space = Space(name: "Perso")

    init() {
        store = Store(folder: FileManager.default.temporaryDirectory.appending(path: "ElioTests-drop-\(UUID().uuidString)"), live: false)
        store.spaces = [space]
        store.activeSpaceID = space.id
    }

    private func threads(_ names: [String]) -> [UUID] {
        store.fils = names.map { Fil(title: $0, currentURL: nil, spaceID: space.id) }
        return store.fils.map(\.id)
    }

    private func pins(_ names: [String]) -> [UUID] {
        let pins = names.map { Fil(title: $0, currentURL: nil, kind: .pin, spaceID: space.id) }
        store.fils = pins
        store.spaces[0].layout = pins.map(\.id)
        return pins.map(\.id)
    }

    private var order: [String] { store.fils.map(\.title) }
    private func layout(_ names: [UUID: String]) -> [String] { store.spaces[0].layout.map { names[$0] ?? "?" } }

    @Test func threadsMoveByOneEitherWay() {
        let ids = threads(["A", "B", "C", "D"])
        store.moveFil(ids[1], nextTo: ids[2], after: true)
        #expect(order == ["A", "C", "B", "D"])
        store.moveFil(ids[1], nextTo: ids[2], after: false)
        #expect(order == ["A", "B", "C", "D"])
    }

    @Test func threadsMoveToTheEnds() {
        let ids = threads(["A", "B", "C", "D"])
        store.moveFil(ids[0], nextTo: ids[3], after: true)
        #expect(order == ["B", "C", "D", "A"])
        store.moveFil(ids[0], nextTo: ids[1], after: false)
        #expect(order == ["A", "B", "C", "D"])
    }

    @Test func pinsMoveByOneEitherWay() {
        let ids = pins(["P1", "P2", "P3", "P4"])
        let names = Dictionary(uniqueKeysWithValues: zip(ids, ["P1", "P2", "P3", "P4"]))
        store.moveFil(ids[1], nextTo: ids[2], after: true)
        #expect(layout(names) == ["P1", "P3", "P2", "P4"])
        store.moveFil(ids[1], nextTo: ids[2], after: false)
        #expect(layout(names) == ["P1", "P2", "P3", "P4"])
        store.moveFil(ids[3], nextTo: ids[0], after: false)
        #expect(layout(names) == ["P4", "P1", "P2", "P3"])
    }

    @Test func pinsAndFoldersMoveAcrossEachOther() {
        let ids = pins(["P1", "P2"])
        let folder = Folder(name: "Dossier", spaceID: space.id)
        store.folders = [folder]
        store.spaces[0].layout = [ids[0], folder.id, ids[1]]
        let names = [ids[0]: "P1", ids[1]: "P2", folder.id: "F"]
        store.moveFil(ids[0], nextTo: ids[1], after: true)
        #expect(layout(names) == ["F", "P2", "P1"])
        store.moveFolder(folder.id, nextTo: ids[0], after: true)
        #expect(layout(names) == ["P2", "P1", "F"])
        store.moveFolder(folder.id, nextTo: ids[1], after: false)
        #expect(layout(names) == ["F", "P2", "P1"])
    }

    // The live reordering as the pointer goes down: rows are 30 points tall and re-laid out after each move.
    private func carry(_ name: String, through ys: [CGFloat], gapIsAim: Bool) -> [String] {
        let ids = threads(["A", "B", "C", "D"])
        let carried = ids[["A", "B", "C", "D"].firstIndex(of: name)!]
        let list = CGRect(x: 0, y: 0, width: 200, height: 300)
        var last: SidebarDrag.Item?
        for y in ys {
            let frames = Dictionary(uniqueKeysWithValues: store.fils.enumerated().map {
                (SidebarDrag.Item.fil($1.id), CGRect(x: 0, y: CGFloat($0) * 30, width: 200, height: 30))
            })
            let rows = frames.filter { $0.key != .fil(carried) }
            let own = frames[.fil(carried)]!
            let point = CGPoint(x: 100, y: y)
            var target: SidebarDrag.Item?
            switch SidebarDrag.spot(at: point, rows: rows, list: list, carried: gapIsAim ? nil : own) {
            case .item(let row): target = row
            default: target = nil
            }
            guard target != last else { continue }
            last = target
            guard case .fil(let other) = target else { continue }
            store.moveFil(carried, nextTo: other, after: frames[target!]!.midY > own.midY)
        }
        return order
    }

    @Test func carryingDownOneRowMovesOneRow() {
        let ys = Array(stride(from: CGFloat(50), through: 80, by: 5))
        // Before the fix the carried row's own gap aimed at the nearest neighbour: the same gesture moved B two rows.
        #expect(carry("B", through: ys, gapIsAim: true) == ["A", "C", "D", "B"])
        #expect(carry("B", through: ys, gapIsAim: false) == ["A", "C", "B", "D"])
    }

    @Test func carryingUpOneRowMovesOneRow() {
        let ys = Array(stride(from: CGFloat(70), through: 40, by: -5))
        #expect(carry("C", through: ys, gapIsAim: false) == ["A", "C", "B", "D"])
    }

    @Test func holdingStillInItsGapMovesNothing() {
        #expect(carry("B", through: [35, 45, 55, 58], gapIsAim: false) == ["A", "B", "C", "D"])
        let rows: [SidebarDrag.Item: CGRect] = [.fil(UUID()): CGRect(x: 0, y: 0, width: 200, height: 30)]
        #expect(SidebarDrag.spot(at: CGPoint(x: 100, y: 45), rows: rows, list: .infinite, carried: CGRect(x: 0, y: 30, width: 200, height: 30)) == .stay)
    }
}
