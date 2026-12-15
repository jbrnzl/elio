import AppKit
import SwiftUI

// The fil shown beside the active one; the active fil is always the focused side.
struct Split: Codable, Equatable {
    var otherID: UUID
    var otherOnLeft = false
    var fraction = 0.5

    static let fractions: ClosedRange<Double> = 0.25...0.75
    static let gap: CGFloat = 8

    private static let key = "splits"

    static func saved() -> [UUID: Split] {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([UUID: Split].self, from: $0) } ?? [:]
    }

    static func save(_ splits: [UUID: Split]) {
        if let data = try? JSONEncoder().encode(splits) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

extension Store {
    // Each space keeps its own split; leaving a space hides it, coming back shows it again.
    var split: Split? {
        get { activeSpaceID.flatMap { splits[$0] } }
        set { if let activeSpaceID { splits[activeSpaceID] = newValue } }
    }

    var splitPartner: FilSession? {
        guard let split, split.otherID != activeID, fitsSplit(split.otherID, in: activeSpaceID) else { return nil }
        return sessions[split.otherID]
    }

    private func fitsSplit(_ id: UUID, in spaceID: UUID?) -> Bool {
        fils.contains { $0.id == id && !$0.archived && ($0.inEverySpace || $0.spaceID == spaceID) }
    }

    // At launch and on each space change: drop splits whose other fil is gone, and wake the one on screen.
    func restoreSplit() {
        pruneSplit()
        guard let split else { return }
        if split.otherID == activeID {
            self.split = nil
        } else {
            _ = session(for: split.otherID)
        }
    }

    func openBeside(_ id: UUID, onLeft: Bool? = nil) {
        guard id != activeID, let i = fils.firstIndex(where: { $0.id == id }) else { return }
        if fils[i].archived { fils[i].archived = false }
        guard fitsSplit(id, in: activeSpaceID) else { return activate(id) }
        _ = session(for: id)
        withAnimation(.spring(duration: 0.35, bounce: 0.12)) {
            split = Split(otherID: id, otherOnLeft: onLeft ?? split?.otherOnLeft ?? false, fraction: split?.fraction ?? 0.5)
        }
        save()
    }

    // The target on the left as the focused side, the dropped fil on the right.
    func openSideBySide(_ left: UUID, _ right: UUID) {
        guard left != right else { return }
        activate(left)
        openBeside(right, onLeft: false)
    }

    func openBeside(_ url: URL) {
        let fil = Fil(title: url.host() ?? url.absoluteString, currentURL: url, spaceID: activeSpaceID)
        let index = fils.firstIndex { $0.id == activeID }.map { $0 + 1 } ?? 0
        fils.insert(fil, at: index)
        openBeside(fil.id)
    }

    // Without a split, splits with the last page used in this space.
    func toggleSplit() {
        if split != nil {
            closeSide(split?.otherID)
            return
        }
        let candidates = Set(spaceItems.map(\.id))
        let partner = lastUsed
            .filter { entry in entry.key != activeID && candidates.contains(entry.key) && fils.contains { $0.id == entry.key && !$0.archived } }
            .max { $0.value < $1.value }?.key
            ?? shownItems.first { $0.id != activeID }?.id
        guard let partner else {
            showToast("Ouvre un deuxième onglet pour le mettre à côté.")
            return
        }
        openBeside(partner)
    }

    func focusSplitPartner() {
        guard var split, let active = activeID, splitPartner != nil else { return }
        let other = split.otherID
        split.otherID = active
        split.otherOnLeft.toggle()
        self.split = split
        activate(other)
    }

    func swapSplitSides() {
        guard var split else { return }
        split.otherOnLeft.toggle()
        split.fraction = 1 - split.fraction
        withAnimation(.spring(duration: 0.35, bounce: 0.12)) { self.split = split }
    }

    func closeSide(_ id: UUID?) {
        guard let other = split?.otherID else { return }
        withAnimation(.spring(duration: 0.35, bounce: 0.12)) {
            split = nil
            if id == activeID { activate(other) }
        }
    }

    // Picking the other side's fil elsewhere moves the focus there instead of showing one page twice.
    func splitActiveChanged(from previous: UUID?) {
        guard var split, split.otherID == activeID else { return }
        guard let previous, fitsSplit(previous, in: activeSpaceID) else {
            self.split = nil
            return
        }
        split.otherID = previous
        split.otherOnLeft.toggle()
        self.split = split
    }

    func pruneSplit() {
        let kept = splits.filter { space, split in spaces.contains { $0.id == space } && fitsSplit(split.otherID, in: space) }
        if kept != splits { splits = kept }
    }

    func runSelectedBeside() {
        let rows = coucheRows
        guard rows.indices.contains(coucheSelection) else { return }
        let action = rows[coucheSelection].action
        let target: URL?
        switch action {
        case .fil(let id):
            closeCouche()
            if showFils { closeFils(to: activeID) }
            return openBeside(id)
        case .open(let text), .newFil(let text): target = Self.url(from: text)
        case .visit(let visit, _), .visitInNewFil(let visit): target = visit.url
        default: return run(action)
        }
        closeCouche()
        coucheQuery = ""
        coucheBang = nil
        if showFils { closeFils(to: activeID) }
        if let target { openBeside(target) }
    }

    func splitRows(_ query: String) -> [CoucheRow] {
        let words = ["diviser", "cote", "split", "partager", "partagee", "ecran", "vue", "quitter"]
        let folded = Self.fold(query)
        guard query.isEmpty ? split == nil && spaceItems.count > 1
                : folded.split(separator: " ").contains(where: { word in word.count >= 3 && words.contains { $0.hasPrefix(word) } })
        else { return [] }
        return [split == nil
            ? CoucheRow(id: "split", icon: "rectangle.split.2x1", title: "Vue partagée", detail: "Deux onglets côte à côte · ⌥↩ ouvre à côté",
                        badge: "⌥⌘N", action: .split)
            : CoucheRow(id: "split", icon: "rectangle", title: "Quitter la vue partagée", badge: "⌥⌘N", action: .split)]
    }
}

struct PageView: View {
    @Environment(Store.self) private var store
    let session: FilSession
    var cornerRadius: CGFloat = 0
    var focused = true
    // Alone on screen, the page runs under the bar and to the window's edges.
    var underBar = false

    private var shape: UnevenRoundedRectangle { TopDock.pageShape(radius: cornerRadius, leadingOnly: underBar) }
    private var barHeight: CGFloat { underBar ? store.barHeight : 0 }

    // A picture taken at another size, or read back small from the disk, would show the page stretched and blurred while it loads.
    static func standsIn(_ picture: CGSize, for page: CGSize) -> Bool {
        abs(picture.width - page.width) < 2 && abs(picture.height - page.height) < 2
    }

    var body: some View {
        ZStack {
            WebContainer(webView: session.webView, cornerRadius: cornerRadius, leadingCornersOnly: underBar, topInset: barHeight)
            if session.waking, let image = store.snapshots[session.filID] {
                GeometryReader { proxy in
                    if Self.standsIn(image.size, for: proxy.size) {
                        Image(nsImage: image)
                            .resizable()
                            .clipShape(shape)
                    }
                }
                .allowsHitTesting(false)
                .transition(.opacity)
            }
            if session.offlineURL != nil, !store.showFils, !store.showFrise {
                OfflineView(session: session)
                    .transition(.opacity)
            }
            if let error = session.loadError, session.offlineURL == nil, !store.showFils, !store.showFrise {
                LoadErrorView(session: session, error: error).transition(.opacity)
            }
            ReaderOverlay(session: session)
                .clipShape(shape)
            if focused && store.findVisible && store.peek?.sourceID != session.filID && !store.showFils && !store.showFrise {
                StaysPut { FindBar().environment(store) }
                    .padding(.top, barHeight + 14)
                    .padding(.trailing, 16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            if let peek = store.peek, peek.sourceID == session.filID, !store.showFils, !store.showFrise {
                PeekView(peek: peek)
                    // Another window asked for meanwhile is another page: the view must not keep the first one.
                    .id(peek.session.filID)
                    .transition(.opacity.combined(with: .offset(y: 14)))
                    .zIndex(2)
            }
        }
        .animation(.easeOut(duration: 0.25), value: session.waking)
    }
}

struct SplitPages: View {
    @Environment(Store.self) private var store
    let focused: FilSession
    let partner: FilSession
    let split: Split
    let docked: Bool
    @State private var dragFraction: Double?
    @State private var pointer: CGPoint?
    @State private var monitors: [Any] = []

    private static let gap = Split.gap
    private var radius: CGFloat { 10 }

    var body: some View {
        GeometryReader { proxy in
            let fraction = dragFraction ?? split.fraction
            let available = max(proxy.size.width - Self.gap, 0)
            let leftWidth = (available * fraction).rounded()
            let (left, right) = split.otherOnLeft ? (partner, focused) : (focused, partner)
            let frame = proxy.frame(in: .global)
            HStack(spacing: 0) {
                pane(left, closeHovered: closeHovered(maxX: frame.minX + leftWidth, top: frame.minY))
                    .frame(width: leftWidth)
                Color.clear.frame(width: Self.gap)
                pane(right, closeHovered: closeHovered(maxX: frame.maxX, top: frame.minY))
            }
            .overlay(alignment: .leading) {
                SplitDivider()
                    .offset(x: leftWidth + Self.gap / 2 - SplitDivider.width / 2)
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("split"))
                        .onChanged { value in
                            guard available > 0 else { return }
                            dragFraction = min(max(Double((value.location.x - Self.gap / 2) / available), Split.fractions.lowerBound),
                                               Split.fractions.upperBound)
                        }
                        .onEnded { value in
                            if let dragFraction {
                                store.split?.fraction = dragFraction
                                let divider = (available * dragFraction).rounded() + Self.gap / 2
                                if abs(value.location.x - divider) > SplitDivider.width / 2 { NSCursor.arrow.set() }
                            }
                            dragFraction = nil
                        })
                    .simultaneousGesture(TapGesture(count: 2).onEnded { store.split?.fraction = 0.5 })
            }
            .coordinateSpace(.named("split"))
        }
        .onAppear(perform: installMonitors)
        .onDisappear(perform: removeMonitors)
    }

    // Hover is tracked by hand: over a web view, SwiftUI never sees the pointer.
    private func closeHovered(maxX: CGFloat, top: CGFloat) -> Bool {
        guard let pointer, dragFraction == nil else { return false }
        return pointer.x > maxX - 60 && pointer.x <= maxX && pointer.y >= top && pointer.y < top + 44
    }

    private func pane(_ session: FilSession, closeHovered: Bool) -> some View {
        let isFocused = session === focused
        return PageView(session: session, cornerRadius: radius, focused: isFocused)
            .id(session.filID)
            .background {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(Color(nsColor: .windowBackgroundColor))
                    .shadow(color: .black.opacity(docked ? 0.16 : 0), radius: 5, y: 1)
            }
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Color.accentColor.opacity(isFocused ? 0.55 : 0), lineWidth: 2)
                    .allowsHitTesting(false)
            }
            .overlay(alignment: .topTrailing) {
                if !(isFocused && store.findVisible) {
                    SplitCloseButton(filID: session.filID, hovered: closeHovered)
                }
            }
    }

    // A click into the other page gives it the focus, and the click still reaches the page.
    private func installMonitors() {
        guard monitors.isEmpty else { return }
        if let moves = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved], handler: { event in
            MainActor.assumeIsolated {
                guard let content = event.window?.contentView else { return }
                pointer = CGPoint(x: event.locationInWindow.x, y: content.bounds.height - event.locationInWindow.y)
            }
            return event
        }) {
            monitors.append(moves)
        }
        if let clicks = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak store] event in
            MainActor.assumeIsolated {
                guard let store, let webView = store.splitPartner?.webView, let window = event.window, window === webView.window,
                      !store.coucheVisible, !store.showFils, !store.showFrise,
                      let hit = window.contentView?.hitTest(event.locationInWindow), hit === webView || hit.isDescendant(of: webView)
                else { return }
                store.focusSplitPartner()
            }
            return event
        }) {
            monitors.append(clicks)
        }
    }

    private func removeMonitors() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
    }
}

private struct SplitDivider: View {
    static let width: CGFloat = 20
    @State private var hovered = false

    var body: some View {
        Rectangle()
            .fill(.clear)
            .frame(width: Self.width)
            .overlay {
                Capsule()
                    .fill(.secondary.opacity(hovered ? 0.6 : 0.25))
                    .frame(width: 4, height: 36)
            }
            .contentShape(.rect)
            .pointerStyle(.columnResize)
            .onHover { hovered = $0 }
            .help("Glisse pour redimensionner, double-clic pour couper en deux")
    }
}

// Always on screen, so leaving the split never depends on finding a hover area.
private struct SplitCloseButton: View {
    @Environment(Store.self) private var store
    let filID: UUID
    let hovered: Bool

    var body: some View {
        Button { store.closeSide(filID) } label: {
            Image(systemName: "xmark")
                .font(.system(size: 10, weight: .bold))
                .frame(width: 22, height: 22)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .help("Fermer ce côté (⌥⌘N quitte la vue partagée)")
        .glassEffect(.regular, in: .circle)
        .opacity(hovered ? 1 : 0.5)
        .padding(8)
        .animation(.easeOut(duration: 0.15), value: hovered)
    }
}
