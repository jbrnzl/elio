import SwiftUI

// Reordering the sidebar by hand: the picked-up row follows the pointer and the others make room as it passes.
@MainActor
@Observable
final class SidebarDrag {
    enum Item: Hashable { case fil(UUID), folder(UUID), pins, threads, space(UUID) }

    static let space = "sidebar"

    private(set) var dragged: Item?
    private(set) var hovered: Item?
    private var location = CGPoint.zero
    private var grab = CGSize.zero
    private var lastTarget: Item?
    @ObservationIgnored private var lastMove = Date.distantPast
    @ObservationIgnored private var ignoring = false
    var frames: [Item: CGRect] = [:]
    // The visible part of the scrolling list: rows scrolled out of sight are not targets.
    var listFrame = CGRect.infinite

    // The lifted element is drawn above the sidebar from the pointer alone, so list reflows never make it jump.
    var ghost: CGRect? {
        guard let dragged, let size = frames[dragged]?.size else { return nil }
        let x = min(grab.width, size.width - 8), y = min(grab.height, size.height - 8)
        return CGRect(origin: CGPoint(x: location.x - x, y: location.y - y), size: size)
    }

    // One gesture for the whole sidebar: rows are rebuilt when a tab changes section, a gesture on a row would die with it.
    func changed(_ value: DragGesture.Value, store: Store) {
        if dragged == nil {
            guard !ignoring else { return }
            let picked = frames.first { entry in
                switch entry.key {
                case .fil, .folder: entry.value.contains(value.startLocation) && listFrame.contains(value.startLocation)
                default: false
                }
            }
            guard let picked else {
                ignoring = true
                return
            }
            grab = CGSize(width: value.startLocation.x - picked.value.minX, height: value.startLocation.y - picked.value.minY)
            store.holdSaves = true
            dragged = picked.key
        }
        guard let item = dragged else { return }
        location = value.location
        let under = frames.filter { $0.key != item && $0.value.contains(location) }.map(\.key)
        let target = under.first { if case .space = $0 { true } else { false } }
            ?? (listFrame.contains(location) ? under.first : nil)
        hovered = target
        // Right after a move the frames still describe the old order; wait for the new layout before aiming again.
        guard target != lastTarget, Date.now.timeIntervalSince(lastMove) > 0.12 else { return }
        lastTarget = target
        guard let target else { return }
        lastMove = .now
        move(item, onto: target, store: store)
    }

    func ended(store: Store) {
        ignoring = false
        guard let item = dragged else { return }
        if case .fil(let id) = item, case .space(let space) = hovered, space != store.activeSpaceID {
            store.move(id, toSpace: space)
        } else if let hovered, hovered != lastTarget {
            // The last aim may have come during the pause after a move: honour it on release.
            move(item, onto: hovered, store: store)
        }
        withAnimation(.snappy(duration: 0.2)) {
            dragged = nil
            hovered = nil
        }
        lastTarget = nil
        store.holdSaves = false
        store.save()
    }

    private func move(_ item: Item, onto target: Item, store: Store) {
        let after = isAfter(target, item)
        switch (item, target) {
        case (.fil(let id), .fil(let other)): store.moveFil(id, nextTo: other, after: after)
        case (.fil(let id), .folder(let folder)):
            // Carried back over its own folder, a pin comes out just above it.
            if store.fils.first(where: { $0.id == id })?.folderID == folder {
                store.moveFil(id, outOfFolder: folder)
            } else {
                store.moveFil(id, intoFolder: folder)
            }
        case (.fil(let id), .pins): store.moveFilToPins(id)
        case (.fil(let id), .threads): store.moveFilToThreads(id)
        case (.folder(let id), .folder(let other)): store.moveFolder(id, nextTo: other, after: after)
        case (.folder(let id), .fil(let other)): store.moveFolder(id, nextTo: other, after: after)
        default: break
        }
    }

    // Moving down drops below the row under the pointer, moving up drops above it; the favorites grid also reads across.
    private func isAfter(_ target: Item, _ item: Item) -> Bool {
        guard let t = frames[target], let d = frames[item] else { return true }
        return abs(t.midY - d.midY) < 4 ? t.midX > d.midX : t.midY > d.midY
    }
}

// Reports where an element sits. A tab can change shape (a favorite tile becoming a row), so the view that
// goes away only forgets the frame if it is still its own.
private struct FrameReporter: ViewModifier {
    let item: SidebarDrag.Item
    let drag: SidebarDrag
    @State private var reported: CGRect?

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(SidebarDrag.space)) } action: { frame in
                reported = frame
                drag.frames[item] = frame
            }
            .onDisappear { if drag.frames[item] == reported { drag.frames[item] = nil } }
    }
}

extension View {
    // A sidebar element that can be picked up; while carried, its place in the list stays as a gap.
    func reorderable(_ item: SidebarDrag.Item, drag: SidebarDrag) -> some View {
        modifier(FrameReporter(item: item, drag: drag))
            .opacity(drag.dragged == item ? 0 : 1)
    }

    // A place that accepts a dragged element without moving itself: the pins placeholder, the Fils heading, a space.
    func dropZone(_ item: SidebarDrag.Item, drag: SidebarDrag) -> some View {
        modifier(FrameReporter(item: item, drag: drag))
    }
}
