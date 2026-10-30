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
    var frames: [Item: CGRect] = [:]
    // The visible part of the scrolling list: rows scrolled out of sight are not targets.
    var listFrame = CGRect.infinite

    func offset(of item: Item) -> CGSize {
        guard dragged == item, let frame = frames[item] else { return .zero }
        return CGSize(width: location.x - grab.width - frame.minX, height: location.y - grab.height - frame.minY)
    }

    func changed(_ item: Item, _ value: DragGesture.Value, store: Store) {
        if dragged == nil {
            guard let frame = frames[item] else { return }
            dragged = item
            grab = CGSize(width: value.startLocation.x - frame.minX, height: value.startLocation.y - frame.minY)
        }
        location = value.location
        let under = frames.filter { $0.key != item && $0.value.contains(location) }.map(\.key)
        let target = under.first { if case .space = $0 { true } else { false } }
            ?? (listFrame.contains(location) ? under.first : nil)
        hovered = target
        guard target != lastTarget else { return }
        lastTarget = target
        if let target { move(item, onto: target, store: store) }
    }

    func ended(_ item: Item, store: Store) {
        if case .fil(let id) = item, case .space(let space) = hovered, space != store.activeSpaceID {
            store.move(id, toSpace: space)
        }
        withAnimation(.snappy(duration: 0.22)) {
            dragged = nil
            hovered = nil
        }
        lastTarget = nil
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
    // Lets a sidebar element be picked up and reordered, and tells the others where it sits.
    func reorderable(_ item: SidebarDrag.Item, drag: SidebarDrag, store: Store) -> some View {
        let lifted = drag.dragged == item
        return self
            .modifier(FrameReporter(item: item, drag: drag))
            .background {
                if lifted {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.raised)
                        .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
                }
            }
            .scaleEffect(lifted ? 1.03 : 1)
            .offset(drag.offset(of: item))
            .zIndex(lifted ? 10 : 0)
            .transaction { if lifted { $0.animation = nil } }
            .gesture(
                DragGesture(minimumDistance: 4, coordinateSpace: .named(SidebarDrag.space))
                    .onChanged { drag.changed(item, $0, store: store) }
                    .onEnded { _ in drag.ended(item, store: store) }
            )
    }

    // A place that accepts a dragged element without moving itself: the pins placeholder, the Fils heading, a space.
    func dropZone(_ item: SidebarDrag.Item, drag: SidebarDrag) -> some View {
        modifier(FrameReporter(item: item, drag: drag))
    }
}
