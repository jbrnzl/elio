import AppKit
import SwiftUI

// The fil shown beside the active one; the active fil is always the focused side.
struct Split: Codable, Equatable {
    var otherID: UUID
    var otherOnLeft = false
    var fraction = 0.5

    static let fractions: ClosedRange<Double> = 0.25...0.75
    private static let key = "split"

    static func saved() -> Split? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(Split.self, from: $0) }
    }

    static func save(_ split: Split?) {
        if let split, let data = try? JSONEncoder().encode(split) {
            UserDefaults.standard.set(data, forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }
}

extension Store {
    var splitPartner: FilSession? {
        guard let split, split.otherID != activeID,
              fils.contains(where: { $0.id == split.otherID && !$0.archived }) else { return nil }
        return sessions[split.otherID]
    }

    func restoreSplit() {
        guard let split, split.otherID != activeID,
              fils.contains(where: { $0.id == split.otherID && !$0.archived }) else {
            self.split = nil
            return
        }
        _ = session(for: split.otherID)
    }

    func openBeside(_ id: UUID) {
        guard id != activeID, let i = fils.firstIndex(where: { $0.id == id }) else { return }
        if fils[i].archived { fils[i].archived = false }
        _ = session(for: id)
        withAnimation(.spring(duration: 0.35, bounce: 0.12)) {
            split = Split(otherID: id, otherOnLeft: split?.otherOnLeft ?? false, fraction: split?.fraction ?? 0.5)
        }
        save()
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
            ?? spaceItems.first { $0.id != activeID }?.id
        guard let partner else {
            showToast("Ouvre un deuxième fil pour le mettre à côté.")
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
        withAnimation(.spring(duration: 0.35, bounce: 0.12)) { split?.otherOnLeft.toggle() }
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
        guard let previous, fils.contains(where: { $0.id == previous && !$0.archived }) else {
            self.split = nil
            return
        }
        split.otherID = previous
        split.otherOnLeft.toggle()
        self.split = split
    }

    func pruneSplit() {
        guard let split, !fils.contains(where: { $0.id == split.otherID && !$0.archived }) else { return }
        self.split = nil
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
        case .visit(let visit, _): target = visit.url
        default: return run(action)
        }
        closeCouche()
        coucheQuery = ""
        coucheBang = nil
        if showFils { closeFils(to: activeID) }
        if let target { openBeside(target) }
    }

    func splitRows(_ query: String) -> [CoucheRow] {
        let words = ["diviser", "cote", "split", "partager", "ecran"]
        let folded = Self.fold(query)
        guard query.isEmpty ? split == nil && spaceItems.count > 1
                : folded.split(separator: " ").contains(where: { word in word.count >= 3 && words.contains { $0.hasPrefix(word) } })
        else { return [] }
        return [split == nil
            ? CoucheRow(id: "split", icon: "rectangle.split.2x1", title: "Diviser l’écran", detail: "Deux fils côte à côte · ⌥↩ ouvre à côté",
                        badge: "⌥⌘N", action: .split)
            : CoucheRow(id: "split", icon: "rectangle", title: "Revenir à une seule page", badge: "⌥⌘N", action: .split)]
    }
}

struct PageView: View {
    @Environment(Store.self) private var store
    let session: FilSession
    var cornerRadius: CGFloat = 0
    var focused = true

    var body: some View {
        ZStack {
            WebContainer(webView: session.webView, cornerRadius: cornerRadius)
            if session.offlineURL != nil, !store.showFils, !store.showFrise {
                OfflineView(session: session)
                    .transition(.opacity)
            }
            if focused && store.findVisible && !store.showFils && !store.showFrise {
                FindBar()
                    .padding(.top, 14)
                    .padding(.trailing, 16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
    }
}

struct SplitPages: View {
    @Environment(Store.self) private var store
    let focused: FilSession
    let partner: FilSession
    let split: Split
    let docked: Bool
    @State private var dragFraction: Double?
    @State private var monitor: Any?

    private static let gap: CGFloat = 8
    private var radius: CGFloat { docked ? 10 : 0 }

    var body: some View {
        GeometryReader { proxy in
            let fraction = dragFraction ?? split.fraction
            let available = max(proxy.size.width - Self.gap, 0)
            let leftWidth = (available * fraction).rounded()
            let (left, right) = split.otherOnLeft ? (partner, focused) : (focused, partner)
            HStack(spacing: 0) {
                pane(left).frame(width: leftWidth)
                SplitDivider()
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("split"))
                        .onChanged { value in
                            guard available > 0 else { return }
                            dragFraction = min(max(Double((value.location.x - Self.gap / 2) / available), Split.fractions.lowerBound),
                                               Split.fractions.upperBound)
                        }
                        .onEnded { _ in
                            if let dragFraction { store.split?.fraction = dragFraction }
                            dragFraction = nil
                        })
                    .onTapGesture(count: 2) { store.split?.fraction = 0.5 }
                pane(right)
            }
            .coordinateSpace(.named("split"))
        }
        .onAppear(perform: installMonitor)
        .onDisappear(perform: removeMonitor)
    }

    private func pane(_ session: FilSession) -> some View {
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
            .overlay(alignment: .top) { SplitPaneControls(filID: session.filID) }
    }

    // A click into the other page gives it the focus, and the click still reaches the page.
    private func installMonitor() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak store] event in
            MainActor.assumeIsolated {
                guard let store, let webView = store.splitPartner?.webView, let window = event.window, window === webView.window,
                      !store.coucheVisible, !store.showFils, !store.showFrise,
                      let hit = window.contentView?.hitTest(event.locationInWindow), hit === webView || hit.isDescendant(of: webView)
                else { return }
                store.focusSplitPartner()
            }
            return event
        }
    }

    private func removeMonitor() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

private struct SplitDivider: View {
    @State private var hovered = false

    var body: some View {
        Rectangle()
            .fill(.clear)
            .frame(width: 8)
            .overlay {
                Capsule()
                    .fill(.secondary.opacity(hovered ? 0.6 : 0.25))
                    .frame(width: 4, height: 36)
            }
            .contentShape(.rect)
            .onHover { inside in
                hovered = inside
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .help("Glisse pour redimensionner, double-clic pour couper en deux")
    }
}

private struct SplitPaneControls: View {
    @Environment(Store.self) private var store
    let filID: UUID
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 2) {
            button("arrow.left.arrow.right", help: "Échanger les côtés") { store.swapSplitSides() }
            button("xmark", help: "Fermer ce côté") { store.closeSide(filID) }
        }
        .padding(3)
        .glassEffect(.regular, in: .capsule)
        .opacity(hovered ? 1 : 0.001)
        .padding(.top, 6)
        .frame(width: 160, height: 44, alignment: .top)
        .contentShape(.rect)
        .onHover { hovered = $0 }
        .animation(.easeOut(duration: 0.15), value: hovered)
    }

    private func button(_ icon: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 26, height: 22)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(help)
    }
}
