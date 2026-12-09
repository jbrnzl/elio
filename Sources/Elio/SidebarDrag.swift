import AppKit
import SwiftUI

// Reordering the sidebar by hand: the picked-up row follows the pointer and the others make room as it passes.
@MainActor
@Observable
final class SidebarDrag {
    enum Item: Hashable { case fil(UUID), folder(UUID), pins, threads, threadsEnd, space(UUID) }
    enum Spot: Equatable { case item(Item), top, end, stay }
    enum Side { case left, right }
    enum Band { case before, beside, after }

    static let space = "sidebar"

    private(set) var dragged: Item?
    private(set) var hovered: Item?
    private var location = CGPoint.zero
    private var grab = CGSize.zero
    private var lastTarget: Item?
    @ObservationIgnored private var lastBand: Band?
    // Released over the middle of this fil's row, the carried fil opens beside it.
    private(set) var beside: UUID?
    @ObservationIgnored private var lastMove = Date.distantPast
    @ObservationIgnored private var ignoring = false
    @ObservationIgnored private var pickedOrder: [Fil] = []
    @ObservationIgnored private var pickedSize = CGSize.zero
    @ObservationIgnored private var pickedFrom: (space: UUID?, profile: UUID?)?
    // Held over another space for a moment, the carried fil opens that space to be dropped at a precise spot.
    @ObservationIgnored private var spring: Task<Void, Never>?
    @ObservationIgnored private var springTarget: Item?
    static let springDelay: Duration = .milliseconds(600)
    // Carried against the sidebar's left or right edge, the fil goes to the previous or next space, then on, space after space.
    static let edgeZone: CGFloat = 24
    static let edgeDwell: Duration = .milliseconds(350)
    static let edgeRepeat: Duration = .milliseconds(600)
    @ObservationIgnored private var edgeStepping: Task<Void, Never>?
    @ObservationIgnored private var edge: Int?
    @ObservationIgnored private var aimedSpace: UUID?

    static func edgeStep(at x: CGFloat, width: CGFloat, zone: CGFloat = edgeZone) -> Int? {
        if x < zone { return -1 }
        if x > width - zone && x <= width { return 1 }
        return nil
    }
    private(set) var frames: [Item: CGRect] = [:]
    // A row can be drawn twice for a moment, the one leaving and the one arriving: each view reports its own frame.
    @ObservationIgnored private var reports: [Item: [(view: UUID, frame: CGRect)]] = [:]
    @ObservationIgnored private var start: CGPoint?

    func report(_ item: Item, frame: CGRect, from view: UUID) {
        var list = reports[item, default: []]
        list.removeAll { $0.view == view }
        list.append((view, frame))
        reports[item] = list
        frames[item] = frame
    }

    func forget(_ item: Item, from view: UUID) {
        reports[item]?.removeAll { $0.view == view }
        if reports[item]?.isEmpty ?? true { reports[item] = nil }
        frames[item] = reports[item]?.last?.frame
    }
    // The visible part of the scrolling list: rows scrolled out of sight are not targets.
    var listFrame = CGRect.infinite
    // Where the sidebar sits in the window, to place the page in the sidebar's own coordinates.
    var origin = CGPoint.zero
    // A fil carried over the page: the half it would open in, and the page's frame.
    private(set) var pageSide: Side?
    private(set) var pageFrame: CGRect?

    // The lifted element is drawn above the sidebar from the pointer alone, so list reflows never make it jump.
    var ghost: CGRect? {
        guard let dragged else { return nil }
        let size = frames[dragged]?.size ?? pickedSize
        let x = min(grab.width, size.width - 8), y = min(grab.height, size.height - 8)
        return CGRect(origin: CGPoint(x: location.x - x, y: location.y - y), size: size)
    }

    // One gesture for the whole sidebar: rows are rebuilt when a tab changes section, a gesture on a row would die with it.
    func changed(_ value: DragGesture.Value, store: Store) {
        changed(start: value.startLocation, location: value.location, store: store)
    }

    func changed(start startLocation: CGPoint, location: CGPoint, store: Store) {
        // A gesture SwiftUI cancelled never ends: the next one would carry the old row, or nothing at all.
        if start != startLocation {
            if start != nil { ended(store: store) }
            start = startLocation
        }
        if dragged == nil {
            guard !ignoring else { return }
            let picked = targets(store).first { entry in
                switch entry.key {
                case .fil(let id) where id == store.renamingFilID: false
                case .fil, .folder: entry.value.contains(startLocation) && reachable(entry.key, at: startLocation, store: store)
                default: false
                }
            }
            guard let picked else {
                ignoring = true
                return
            }
            grab = CGSize(width: startLocation.x - picked.value.minX, height: startLocation.y - picked.value.minY)
            store.holdSaves = true
            store.beginSidebarStep()
            pickedOrder = store.fils
            pickedSize = picked.value.size
            // A fil picked up near an edge must leave it before that edge counts.
            edge = Self.edgeStep(at: startLocation.x, width: store.sidebarWidth)
            if case .fil(let id) = picked.key { pickedFrom = (store.fils.first { $0.id == id }?.spaceID, store.profile(of: id)) }
            dragged = picked.key
        }
        guard let item = dragged else { return }
        self.location = location
        aim(item, store: store)
    }

    private func aim(_ item: Item, store: Store) {
        aimAtPage(item, store: store)
        // Another space came up: the same spot there is a new aim.
        if aimedSpace != store.activeSpaceID {
            aimedSpace = store.activeSpaceID
            lastTarget = nil
        }
        let under = targets(store).filter { $0.key != item && $0.value.contains(location) }.map(\.key)
        let target = under.first { if case .space = $0 { true } else { false } }
            ?? under.first { reachable($0, at: location, store: store) }
            ?? landing(of: item, store: store)
        hovered = target
        springIfHeld(over: target, store: store)
        stepIfAtEdge(store: store)
        let band = band(of: item, over: target, store: store)
        if case .fil(let id) = target, band == .beside { beside = id } else { beside = nil }
        // Right after a move the frames still describe the old order; wait for the new layout before aiming again.
        guard target != lastTarget || band != lastBand, Date.now.timeIntervalSince(lastMove) > 0.12 else { return }
        lastTarget = target
        lastBand = band
        guard let target, band != .beside, !Self.waitsForDrop(item, onto: target) else { return }
        lastMove = .now
        move(item, onto: target, after: band.map { $0 == .after }, store: store)
    }

    // A fil over another fil's row: its top half goes before it, its bottom half after it, its middle opens both side by side.
    // From a gap, the side of the row it is on: coming down onto a row no longer pushes past it before its middle is reached.
    private func band(of item: Item, over target: Item?, store: Store) -> Band? {
        guard case .fil(let id) = item, case .fil = target, let target, let rect = frames[target] else { return nil }
        guard rect.contains(location) else {
            if location.y < rect.minY { return .before }
            if location.y >= rect.maxY { return .after }
            return location.x < rect.midX ? .before : .after
        }
        let tile = isFavorite(target, store: store)
        let at = tile ? (location.x - rect.minX) / rect.width : (location.y - rect.minY) / rect.height
        if Self.besideBand.contains(at), opensBeside(id, store: store) { return .beside }
        return at < 0.5 ? .before : .after
    }

    static let besideBand: ClosedRange<CGFloat> = 0.3...0.7

    // Only a fil of the space on screen, or a favorite, can share the page with another.
    private func opensBeside(_ id: UUID, store: Store) -> Bool {
        guard let fil = pickedOrder.first(where: { $0.id == id }) else { return false }
        return fil.inEverySpace || fil.spaceID == store.activeSpaceID
    }

    // A fil let go anywhere over the sidebar lands somewhere: the gaps, the header and the empty space below count too.
    private func landing(of item: Item, store: Store) -> Item? {
        guard case .fil(let id) = item, pageSide == nil, location.x <= store.sidebarWidth else { return nil }
        let rows = targets(store).filter { entry in
            if case .space = entry.key { return false }
            return entry.key != item && (entry.value.intersects(listFrame) || isFavorite(entry.key, store: store))
        }
        let isPin = store.fils.first { $0.id == id }?.kind == .pin
        switch Self.spot(at: location, rows: rows, list: listFrame, carried: frames[item]) {
        case .item(let row): return row
        case .stay: return nil
        // A pin stays a pin: it goes first among the pins.
        case .top:
            guard isPin else { return .threads }
            if case .pin(let first) = store.sidebarEntries.first { return .fil(first.id) }
            return .pins
        case .end: return isPin ? .pins : .threadsEnd
        }
    }

    // The favorites sit above the scrolling list; any other row outside it is scrolled out of sight.
    private func reachable(_ item: Item, at point: CGPoint, store: Store) -> Bool {
        isFavorite(item, store: store) || listFrame.contains(point)
    }

    private func isFavorite(_ item: Item, store: Store) -> Bool {
        if case .fil(let id) = item { store.fils.first { $0.id == id }?.isFavorite == true } else { false }
    }

    // Right after a space change the old space's rows still report frames while they fade out: only the shown space counts.
    private func targets(_ store: Store) -> [Item: CGRect] {
        frames.filter { entry in
            switch entry.key {
            case .fil(let id): store.fils.first { $0.id == id }.map { $0.inEverySpace || $0.spaceID == store.activeSpaceID } ?? false
            case .folder(let id): store.folders.first { $0.id == id }?.spaceID == store.activeSpaceID
            default: true
            }
        }
    }

    // The row under the point, else the nearest one across a gap; above the list is the top, below its last row the end.
    // The carried row's own gap is where it already lands: aiming at a neighbour from there pushed it one row too far.
    // Above the list sit the favorites: a lifted tile stays put, and a gap between tiles aims at the nearest one.
    static func spot(at point: CGPoint, rows: [Item: CGRect], list: CGRect, carried: CGRect? = nil) -> Spot {
        if carried?.contains(point) == true { return .stay }
        func distance(_ rect: CGRect) -> CGFloat {
            hypot(max(rect.minX - point.x, 0, point.x - rect.maxX), max(rect.minY - point.y, 0, point.y - rect.maxY))
        }
        if point.y < list.minY {
            let tiles = rows.filter { $0.value.maxY <= list.minY }
            guard tiles.values.reduce(CGRect.null, { $0.union($1) }).contains(point) else { return .top }
            return tiles.min { distance($0.value) < distance($1.value) }.map { .item($0.key) } ?? .top
        }
        let visible = rows.filter { $0.value.intersects(list) }
        guard let last = visible.values.map(\.maxY).max(), point.y <= last else { return .end }
        if let hit = visible.first(where: { $0.value.contains(point) }) { return .item(hit.key) }
        return visible.min { distance($0.value) < distance($1.value) }.map { .item($0.key) } ?? .end
    }

    private func springIfHeld(over target: Item?, store: Store) {
        guard target != springTarget else { return }
        springTarget = target
        spring?.cancel()
        guard case .fil = dragged, case .space(let space) = target, space != store.activeSpaceID else { return }
        spring = Task { [weak self] in
            try? await Task.sleep(for: Self.springDelay)
            guard let self, !Task.isCancelled, dragged != nil, hovered == .space(space) else { return }
            store.switchSpace(to: space)
            store.flashSpace()
        }
    }

    private func stepIfAtEdge(store: Store) {
        let step = Self.edgeStep(at: location.x, width: store.sidebarWidth)
        guard step != edge else { return }
        edge = step
        edgeStepping?.cancel()
        guard case .fil = dragged, let step, store.spaces.count > 1 else { return }
        edgeStepping = Task { [weak self] in
            try? await Task.sleep(for: Self.edgeDwell)
            while !Task.isCancelled, let self, dragged != nil, edge == step {
                store.stepSpace(step)
                store.flashSpace()
                try? await Task.sleep(for: Self.edgeRepeat)
            }
        }
    }

    func ended(store: Store) {
        ignoring = false
        start = nil
        spring?.cancel()
        springTarget = nil
        edgeStepping?.cancel()
        edge = nil
        guard let item = dragged else { return }
        if case .fil(let id) = item, let pageSide {
            undoPath(of: id, store: store)
            store.openBeside(id, onLeft: pageSide == .left)
        } else if case .fil(let id) = item, let beside {
            undoPath(of: id, store: store)
            store.openSideBySide(beside, id)
        } else if case .fil(let id) = item, case .space(let space) = hovered {
            store.move(id, toSpace: space)
        } else {
            if let hovered, hovered != lastTarget || Self.waitsForDrop(item, onto: hovered) {
                // The last aim may have come during the pause after a move: honour it on release.
                move(item, onto: hovered, after: lastBand.map { $0 == .after }, store: store)
            }
            // Dropped at a spot of the space it opened on the way.
            if case .fil(let id) = item, let pickedFrom { store.arrived(id, from: pickedFrom.space, profile: pickedFrom.profile) }
        }
        pickedFrom = nil
        store.spaceFlash = nil
        withAnimation(.snappy(duration: 0.2)) {
            dragged = nil
            hovered = nil
            pageSide = nil
            pageFrame = nil
            beside = nil
        }
        lastTarget = nil
        lastBand = nil
        pickedOrder = []
        store.endSidebarStep("Déplacer")
        store.holdSaves = false
        store.save()
    }

    private func aimAtPage(_ item: Item, store: Store) {
        let page = pageRect(store)
        if case .fil(let id) = item, id != store.activeID, let page, location.x > store.sidebarWidth, page.contains(location) {
            pageFrame = page
            pageSide = Self.side(at: location.x, in: page)
        } else {
            pageSide = nil
        }
    }

    // The pins and folders it passed on the way were only its path too: they go back where they were.
    private func undoPath(of id: UUID, store: Store) {
        store.fils = Self.undoMoves(of: id, in: store.fils, before: pickedOrder)
        guard let start = store.sidebarStepStart else { return }
        for i in store.spaces.indices {
            if let layout = start.spaces.first(where: { $0.id == store.spaces[i].id })?.layout { store.spaces[i].layout = layout }
        }
        for i in store.folders.indices {
            if let open = start.folders.first(where: { $0.id == store.folders[i].id })?.isOpen { store.folders[i].isOpen = open }
        }
    }

    // Rows a fil passed on its way to the page were only in its path: put it back, keep what changed meanwhile in the others.
    static func undoMoves(of id: UUID, in fils: [Fil], before: [Fil]) -> [Fil] {
        let rank = Dictionary(uniqueKeysWithValues: before.enumerated().map { ($1.id, $0) })
        return fils
            .map { fil in fil.id == id ? before.first { $0.id == id } ?? fil : fil }
            .enumerated()
            .sorted { (rank[$0.element.id] ?? before.count + $0.offset, $0.offset) < (rank[$1.element.id] ?? before.count + $1.offset, $1.offset) }
            .map(\.element)
    }

    // Passing over a folder only highlights it: the fil goes in, and the folder opens, on release.
    static func waitsForDrop(_ item: Item, onto target: Item) -> Bool {
        if case .fil = item, case .folder = target { true } else { false }
    }

    static func side(at x: CGFloat, in page: CGRect) -> Side {
        x < page.midX ? .left : .right
    }

    // The page on screen, both halves when split, in the sidebar's coordinates.
    private func pageRect(_ store: Store) -> CGRect? {
        let rects = [store.activeSession?.webView, store.splitPartner?.webView].compactMap { view -> CGRect? in
            guard let view, let content = view.window?.contentView else { return nil }
            var rect = view.convert(view.bounds, to: content)
            if !content.isFlipped { rect.origin.y = content.bounds.height - rect.maxY }
            return rect.offsetBy(dx: -origin.x, dy: -origin.y)
        }
        return rects.dropFirst().reduce(rects.first) { $0?.union($1) }
    }

    private func move(_ item: Item, onto target: Item, after placed: Bool? = nil, store: Store) {
        let after = placed ?? isAfter(target, item)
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
        case (.fil(let id), .threadsEnd): store.moveFilToThreadsEnd(id)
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

// Reports where an element sits. A tab can change shape or section (a thread becoming a pin), so two views may hold it for a moment.
private struct FrameReporter: ViewModifier {
    let item: SidebarDrag.Item
    let drag: SidebarDrag
    @State private var view = UUID()

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(SidebarDrag.space)) } action: { frame in
                drag.report(item, frame: frame, from: view)
            }
            .onDisappear { drag.forget(item, from: view) }
    }
}

extension View {
    // A sidebar element that can be picked up; while carried, its place in the list stays as a gap.
    func reorderable(_ item: SidebarDrag.Item, drag: SidebarDrag) -> some View {
        modifier(FrameReporter(item: item, drag: drag))
            .opacity(drag.dragged == item ? 0 : 1)
            .overlay {
                if case .fil(let id) = item, drag.beside == id { BesideCue() }
            }
            .animation(.snappy(duration: 0.18), value: drag.beside)
    }

    // A place that accepts a dragged element without moving itself: the pins placeholder, the Fils heading, a space.
    func dropZone(_ item: SidebarDrag.Item, drag: SidebarDrag) -> some View {
        modifier(FrameReporter(item: item, drag: drag))
    }
}

// A fil held over the middle of another one's row: released, the two open side by side.
private struct BesideCue: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color.accentColor.opacity(0.14))
            .strokeBorder(Color.accentColor.opacity(0.6), lineWidth: 2)
            .overlay(alignment: .trailing) {
                Image(systemName: "rectangle.split.2x1")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .padding(.trailing, 10)
            }
            .allowsHitTesting(false)
            .transition(.opacity)
    }
}

// The half of the page a carried fil would open in.
struct SplitDropZone: View {
    @Environment(SidebarDrag.self) private var drag

    var body: some View {
        Color.clear
            .onGeometryChange(for: CGPoint.self) { $0.frame(in: .global).origin } action: { drag.origin = $0 }
            .overlay(alignment: .topLeading) {
                if let page = drag.pageFrame, let side = drag.pageSide {
                    let half = CGRect(x: side == .left ? page.minX : page.midX, y: page.minY, width: page.width / 2, height: page.height)
                        .insetBy(dx: 8, dy: 8)
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.accentColor.opacity(0.14))
                        .strokeBorder(Color.accentColor.opacity(0.6), lineWidth: 2)
                        .overlay {
                            Label("Ouvrir à côté", systemImage: side == .left ? "rectangle.lefthalf.filled" : "rectangle.righthalf.filled")
                                .font(.system(size: 13, weight: .semibold))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .glassEffect(.regular, in: .capsule)
                        }
                        .frame(width: half.width, height: half.height)
                        .offset(x: half.minX, y: half.minY)
                        .transition(.opacity)
                }
            }
            .animation(.snappy(duration: 0.18), value: drag.pageSide)
            .allowsHitTesting(false)
    }
}
