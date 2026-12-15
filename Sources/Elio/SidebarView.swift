import AppKit
import SwiftUI

let sidebarEdge: CGFloat = 8
private let rowInset: CGFloat = 10
private let rowSpacing: CGFloat = 13
private let rowHeight: CGFloat = 36
private let rowRadius: CGFloat = 12
private let rowFont = Font.system(size: 13)

struct SidebarView: View {
    @Environment(Store.self) private var store
    @State private var drag = SidebarDrag()
    @State private var hint: SpaceHint?
    // Reset when the gesture ends and also when SwiftUI cancels it, which skips onEnded.
    @GestureState private var dragging = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            if !store.favorites.isEmpty {
                favoritesGrid
            }
            VStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 4) {
                    if !store.isPrivate, store.spaces.count > 1, let space = store.activeSpace {
                        SpaceTitle(space: space)
                    }
                    ScrollViewReader { proxy in
                        ScrollView {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(store.sidebarEntries) { entry in
                                    switch entry {
                                    case .pin(let fil):
                                        ItemRow(fil: fil).id(fil.id)
                                            .transition(.asymmetric(insertion: .opacity, removal: rowLeaving))
                                    case .folder(let folder, let pins):
                                        FolderSection(folder: folder, pins: pins).id(folder.id)
                                    }
                                }
                                if store.sidebarEntries.isEmpty && !store.isPrivate && drag.dragged != nil {
                                    Text("Glisse un onglet ici pour l’épingler")
                                        .font(.system(size: 12))
                                        .foregroundStyle(.tertiary)
                                        .lineLimit(1)
                                        .padding(.horizontal, rowInset)
                                        .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                                        .background(.primary.opacity(drag.hovered == .pins ? 0.07 : 0), in: .rect(cornerRadius: 7))
                                        .dropZone(.pins, drag: drag)
                                }
                                // The line under the pins runs from edge to edge; a space without pins starts at « Nouveau fil ».
                                Divider()
                                    .padding(.horizontal, -sidebarEdge)
                                    .opacity(store.sidebarEntries.isEmpty ? 0 : 1)
                                    .frame(height: store.sidebarEntries.isEmpty ? 0 : 13)
                                    .frame(maxWidth: .infinity)
                                    .background(.primary.opacity(drag.dragged != nil && drag.hovered == .threads ? 0.07 : 0), in: .rect(cornerRadius: 7))
                                    .dropZone(.threads, drag: drag)
                                Button { store.toggleCouche(.newFil) } label: {
                                    HStack(spacing: rowSpacing) {
                                        Image(systemName: "plus")
                                            .font(.system(size: 16, weight: .light))
                                            .frame(width: 16)
                                        Text("Nouvel onglet")
                                    }
                                    .font(rowFont)
                                    .foregroundStyle(.primary.opacity(0.78))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, rowInset)
                                    .frame(height: rowHeight)
                                    .contentShape(.rect)
                                }
                                .buttonStyle(RowButtonStyle())
                                ForEach(store.threads) {
                                    ItemRow(fil: $0).id($0.id)
                                        // A new fil slides out from under the row above it, as the glass does.
                                        .transition(.asymmetric(insertion: .offset(y: -(rowHeight + 4)), removal: rowLeaving))
                                }
                            }
                            .backgroundPreferenceValue(ActiveRowBounds.self) { rows in
                                GeometryReader { proxy in
                                    if let id = store.activeID, let anchor = rows[id] {
                                        let row = proxy[anchor]
                                        GlassPane(radius: rowRadius, tint: store.activeSpace?.tint)
                                            .frame(width: row.width, height: row.height)
                                            .offset(x: row.minX, y: row.minY)
                                            .animation(rowGlide, value: id)
                                    }
                                }
                            }
                            .animation(rowGlide, value: store.activeID)
                            .padding(.horizontal, sidebarEdge)
                            .padding(.bottom, listFade)
                        }
                        .scrollIndicators(.never)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(SidebarDrag.space)) } action: { drag.listFrame = $0 }
                        // Opening the sidebar lands on the current tab, and it stays in view as tabs change.
                        .onAppear { reveal(in: proxy, anchor: .center) }
                        .onChange(of: store.activeID) { old, _ in
                            // Closing the current tab hands over to another one: the list keeps its place.
                            if let old, !store.awake.contains(old) { return }
                            withAnimation(.snappy(duration: 0.25)) { reveal(in: proxy, anchor: nil) }
                        }
                    }
                }
                // Each space is a page: the one you leave slides out as the next one slides in.
                .id(store.activeSpaceID)
                .transition(.asymmetric(insertion: .modifier(active: SpaceSlide(store: store, entering: true), identity: SpaceSlide(store: store, entering: nil)),
                                        removal: .modifier(active: SpaceSlide(store: store, entering: false), identity: SpaceSlide(store: store, entering: nil))))
                // The rows end above the media bar and the buttons, fading out as they scroll away.
                .mask {
                    VStack(spacing: 0) {
                        Color.white
                        LinearGradient(colors: [.white, .clear], startPoint: .top, endPoint: .bottom)
                            .frame(height: listFade)
                    }
                }
                .clipped()
                MediaBar()
                bottomBar
            }
        }
        // The list makes room for the media bar at the bar's pace, rather than losing its bottom at once.
        .animation(.smooth(duration: 0.3), value: store.mediaBarFil(at: .now))
        .overlay(alignment: .bottomLeading) {
            if store.sidebarMenuOpen {
                SidebarMenu()
                    .padding(.leading, sidebarEdge)
                    .padding(.bottom, 44)
                    .transition(.scale(scale: 0.86, anchor: .bottomLeading).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.28, bounce: 0.18), value: store.sidebarMenuOpen)
        .onDisappear { store.sidebarMenuOpen = false }
        // Drawn over the whole sidebar, its point right above the space just clicked.
        .overlayPreferenceValue(SpaceButtonAnchors.self) { anchors in
            GeometryReader { proxy in
                if let hint, let anchor = anchors[hint.space] {
                    let button = proxy[anchor]
                    SpaceHintCallout(arrowX: button.midX) { self.hint = nil }
                        .id(hint.id)
                        .frame(width: proxy.size.width, height: max(button.minY - 4, 0), alignment: .bottom)
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.2), value: hint?.id)
        }
        .overlay(alignment: .topLeading) { SplitDropZone() }
        .overlay(alignment: .topLeading) { DragGhost() }
        .simultaneousGesture(
            DragGesture(minimumDistance: 4, coordinateSpace: .named(SidebarDrag.space))
                .updating($dragging) { _, state, _ in state = true }
                .onChanged { drag.changed($0, store: store) }
                .onEnded { _ in drag.ended(store: store) }
        )
        .onChange(of: dragging) { _, now in if !now { drag.ended(store: store) } }
        .coordinateSpace(.named(SidebarDrag.space))
        .environment(drag)
        .padding(.bottom, 8)
        .animation(.spring(duration: 0.4, bounce: 0.12), value: store.barInSidebar)
        .frame(width: store.sidebarWidth, alignment: .leading)
        .overlay(alignment: .trailing) {
            // Wholly on the sidebar's side of the edge: over the page, the web view would own the cursor.
            SidebarResizeHandle()
                .frame(width: SidebarResizeHandle.width)
                .ignoresSafeArea()
        }
        .frame(maxHeight: .infinity)
        // Pinned, it is the window's own dark material; only the hover version floats over the page.
        .background {
            if store.sidebarPinned {
                ZStack {
                    SidebarMaterial()
                    SpaceFill(space: store.activeSpace, opacity: 0.16, base: true)
                        .allowsHitTesting(false)
                }
            }
        }
        .glassEffect(store.sidebarPinned ? .identity : .regular.tint(store.activeSpace?.color?.color.opacity(0.22)),
                     in: UnevenRoundedRectangle(bottomTrailingRadius: 18, topTrailingRadius: 18))
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .onHover { store.sidebarHovered = $0 }
    }

    private func reveal(in proxy: ScrollViewProxy, anchor: UnitPoint?) {
        guard let id = store.activeID, let fil = store.fils.first(where: { $0.id == id }), !fil.isFavorite else { return }
        proxy.scrollTo(id, anchor: anchor)
    }

    private let listFade: CGFloat = 20

    private var header: some View {
        let session = store.activeSession
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if store.barInSidebar {
                    GlassButton(icon: "sidebar.left", help: store.sidebarPinned ? "Laisser la barre latérale se cacher (⌘S)" : "Garder la barre latérale ouverte (⌘S)") {
                        store.sidebarPinned.toggle()
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.6)))
                }
                WindowDragArea()
                    .frame(maxWidth: .infinity)
                if store.barInSidebar {
                    HStack(spacing: 8) {
                        HStack(spacing: 0) {
                            GlassButton(icon: "chevron.left", help: "Page précédente (⌘[)", plain: true) { store.navigatedSession?.goBack(via: "sidebar button") }
                                .disabled(store.navigatedSession?.canGoBack != true)
                            GlassButton(icon: "chevron.right", help: "Page suivante (⌘])", plain: true) { store.navigatedSession?.goForward(via: "sidebar button") }
                                .disabled(store.navigatedSession?.canGoForward != true)
                        }
                        .background(SidebarGlass(shape: .capsule))
                        GlassButton(icon: session?.isLoading == true ? "xmark" : "arrow.clockwise", help: session?.isLoading == true ? "Arrêter" : "Recharger (⌘R)") {
                            if session?.isLoading == true { session?.webView.stopLoading() } else { session?.webView.reload() }
                        }
                        .disabled(session == nil)
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.6)))
                }
            }
            .frame(height: 36)
            // Starts right after the window's close, minimize and zoom buttons, centered on them.
            .padding(.leading, store.windowButtons.trailing + 10)
            .padding(.trailing, sidebarEdge)
            .padding(.top, max(0, store.windowButtons.center - 18))

            if store.barInSidebar {
                SidebarAddress()
                    .padding(.horizontal, sidebarEdge)
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
            }
            if store.isPrivate {
                PrivateHeader()
                    .padding(.horizontal, sidebarEdge)
            }
        }
        .contextMenu { if !store.isPrivate { SpaceMenu(space: store.activeSpace) } }
    }

    // One favorite fills the row, two share it, and so on up to four across.
    private var favoritesGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: min(max(store.favorites.count, 1), 4)), spacing: 8) {
            ForEach(store.favorites) { fil in
                let shape = RoundedRectangle(cornerRadius: rowRadius, style: .continuous)
                FaviconView(url: fil.homeURL ?? fil.currentURL, title: fil.title, size: 18)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background {
                        if store.activeID == fil.id {
                            GlassPane(radius: rowRadius, tint: store.activeSpace?.tint)
                        } else {
                            shape.fill(.white.opacity(0.03))
                                .overlay(shape.strokeBorder(.white.opacity(0.06), lineWidth: 0.5))
                        }
                    }
                    .contentShape(.rect)
                    .onTapGesture { store.select(fil.id) }
                    .help(fil.title)
                    .contextMenu { ItemMenu(fil: fil) }
                    .reorderable(.fil(fil.id), drag: drag)
            }
        }
        .padding(.horizontal, sidebarEdge)
    }

    // The space you are in on the left, one dot per space in the middle, the downloads on the right.
    private var bottomBar: some View {
        ZStack {
            if !store.isPrivate, store.spaces.count > 1 {
                HStack(spacing: 2) {
                    ForEach(Array(store.spaces.enumerated()), id: \.element.id) { index, space in
                        SpaceButton(space: space, active: space.id == store.activeSpaceID) {
                            hint = SpaceHint(space: space.id)
                        }
                        .anchorPreference(key: SpaceButtonAnchors.self, value: .bounds) { [space.id: $0] }
                        .help(index < 9 ? "\(space.name) (⌃\(index + 1))" : space.name)
                    }
                }
                .padding(.horizontal, 7)
                .frame(height: 24)
                .background(SidebarGlass(shape: .capsule))
                .animation(.spring(duration: 0.3, bounce: 0.15), value: store.activeSpaceID)
            }
            HStack(spacing: 6) {
                if !store.isPrivate, let space = store.activeSpace {
                    Button { store.sidebarMenuOpen.toggle() } label: {
                        Text(space.emoji ?? String(space.name.prefix(1)))
                            .font(.system(size: 17, weight: .semibold))
                            .frame(width: 36, height: 36)
                            .background(SidebarGlass(shape: .circle, tint: space.color?.color))
                            .id(space.id)
                            .transition(.blurReplace)
                    }
                    .buttonStyle(.plain)
                    .contextMenu { SpaceMenu(space: space) }
                    .help(space.name)
                }
                Spacer(minLength: 0)
                if !store.downloadsInBar { DownloadsButton(inSidebar: true) }
            }
        }
        .padding(.horizontal, sidebarEdge)
        .frame(maxWidth: .infinity)
    }
}

// The glass of the sidebar's own buttons: a touch lighter than a row, lit from above.
struct SidebarGlass<S: InsettableShape>: View {
    let shape: S
    var tint: Color?

    var body: some View {
        shape.fill(.white.opacity(0.11))
            .overlay { if let tint { shape.fill(tint.opacity(0.22)) } }
            .overlay(shape.strokeBorder(LinearGradient(stops: [.init(color: .white.opacity(0.24), location: 0), .init(color: .white.opacity(0.03), location: 0.45),
                                                               .init(color: .white.opacity(0.03), location: 0.7), .init(color: .white.opacity(0.14), location: 1)],
                                                       startPoint: .top, endPoint: .bottom), lineWidth: 1))
    }
}

private struct GlassButton: View {
    let icon: String
    let help: String
    var plain = false
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: icon.hasPrefix("chevron") ? 18 : 16))
                .foregroundStyle(.primary.opacity(enabled ? 0.88 : 0.32))
                .frame(width: 36, height: 36)
                .background { if !plain { SidebarGlass(shape: .circle) } }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

// The address, the extensions and the page's actions, when the bar lives in the sidebar.
private struct SidebarAddress: View {
    @Environment(Store.self) private var store
    @State private var hover = false

    var body: some View {
        let session = store.activeSession
        HStack(spacing: 0) {
            Button { session == nil ? store.toggleCouche(.newFil) : store.editURL() } label: {
                Text(session?.url?.shortHost ?? "Rechercher ou saisir une adresse")
                    .foregroundStyle(.primary.opacity(session?.url == nil ? 0.5 : 0.88))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help(store.activeFil?.title ?? "")
            .overlay(alignment: .trailing) { AddressButtons(hover: hover) }
            ForEach(store.extensions.enabled, id: \.uniqueIdentifier) { context in
                ExtensionButton(extensions: store.extensions, context: context)
                    .buttonStyle(IconButtonStyle(width: 30, height: 28))
            }
            Menu { PageActions() } label: {
                GlyphIcon(glyph: .sliders)
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(IconButtonStyle(width: 30, height: 28))
            .fixedSize()
            .help("Actions de la page")
        }
        .font(rowFont)
        .padding(.leading, 14)
        .padding(.trailing, 4)
        .frame(height: rowHeight)
        .background(.white.opacity(0.055), in: .rect(cornerRadius: 14, style: .continuous))
        .overlay(alignment: .bottom) { LoadingLine(session: session).padding(.horizontal, 14) }
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.15), value: hover)
    }
}

// Says which space the list below belongs to, and slides with it.
private struct SpaceTitle: View {
    let space: Space
    @State private var hover = false

    var body: some View {
        HStack(spacing: 7) {
            if let emoji = space.emoji { Text(emoji) }
            Text(space.name).lineLimit(1)
            Spacer(minLength: 4)
            Menu { SpaceMenu(space: space, showsGeneral: false) } label: {
                Image(systemName: "ellipsis")
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(IconButtonStyle(width: 24, height: 22))
            .fixedSize()
            .opacity(hover ? 1 : 0)
            .help("Configurer l’espace")
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(.primary.opacity(0.6))
        .padding(.leading, sidebarEdge + rowInset)
        .padding(.trailing, sidebarEdge + 4)
        .frame(height: 24)
        .contentShape(.rect)
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.15), value: hover)
        .contextMenu { SpaceMenu(space: space, showsGeneral: false) }
    }
}

// Fades a space's rows out to one side or in from the other, the way the switch goes.
// The list is an AppKit scroll view the sidebar's clip does not reach: a longer slide would cross the page.
private struct SpaceSlide: ViewModifier {
    static let distance: CGFloat = 16

    let store: Store
    let entering: Bool?

    func body(content: Content) -> some View {
        let way: CGFloat = entering == nil ? 0 : (store.spaceSlidesForward ? 1 : -1) * (entering == true ? 1 : -1)
        content
            .offset(x: way * Self.distance)
            .opacity(entering == nil ? 1 : 0)
    }
}

private struct SpaceHint: Equatable {
    let id = UUID()
    let space: UUID
}

// Where the row of the fil on screen sits, so one pane of glass can glide from row to row.
private struct ActiveRowBounds: PreferenceKey {
    static let defaultValue: [UUID: Anchor<CGRect>] = [:]
    static func reduce(value: inout [UUID: Anchor<CGRect>], nextValue: () -> [UUID: Anchor<CGRect>]) {
        value.merge(nextValue()) { $1 }
    }
}

private let rowGlide = Animation.spring(duration: 0.38, bounce: 0.16)
// A closed row slips out to the left as the rows below close the gap.
@MainActor private let rowLeaving = AnyTransition.opacity.combined(with: .offset(x: -24)).combined(with: .scale(scale: 0.96, anchor: .leading))

private struct SpaceButtonAnchors: PreferenceKey {
    static let defaultValue: [UUID: Anchor<CGRect>] = [:]
    static func reduce(value: inout [UUID: Anchor<CGRect>], nextValue: () -> [UUID: Anchor<CGRect>]) {
        value.merge(nextValue()) { $1 }
    }
}

// Says the shortcuts right above the space just clicked; goes away on its own or at the next click.
struct SpaceHintCallout: View {
    let arrowX: CGFloat
    let dismiss: () -> Void
    @State private var monitor: Any?

    var body: some View {
        // The system font draws ⌃ like a caret; the symbol is the real control key.
        let control = Image(systemName: "control")
        Text("Astuce : ⌥⌘← → ou \(control)1…\(control)9 pour changer d’espace")
            .font(.system(size: 12, weight: .medium))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            // Edge to edge, so the point is measured from where the bubble really starts.
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, CalloutShape.notch)
            .background {
                let shape = CalloutShape(tipX: arrowX - sidebarEdge)
                shape.fill(Color.raised)
                    .overlay(shape.stroke(.primary.opacity(0.12), lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.15), radius: 8, y: 3)
            }
            .padding(.horizontal, sidebarEdge)
            .allowsHitTesting(false)
            .task {
                try? await Task.sleep(for: .seconds(4))
                dismiss()
            }
            .onAppear {
                monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { event in
                    DispatchQueue.main.async { dismiss() }
                    return event
                }
            }
            .onDisappear {
                if let monitor { NSEvent.removeMonitor(monitor) }
                monitor = nil
            }
    }
}

// A rounded bubble whose bottom edge folds into a small point, all one outline.
struct CalloutShape: Shape {
    static let notch: CGFloat = 6
    let tipX: CGFloat
    var radius: CGFloat = 10

    func path(in rect: CGRect) -> Path {
        let body = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height - Self.notch)
        let half = Self.notch
        let x = min(max(tipX, body.minX + radius + half), body.maxX - radius - half)
        var path = Path()
        path.move(to: CGPoint(x: body.minX + radius, y: body.minY))
        path.addLine(to: CGPoint(x: body.maxX - radius, y: body.minY))
        path.addArc(tangent1End: CGPoint(x: body.maxX, y: body.minY), tangent2End: CGPoint(x: body.maxX, y: body.maxY), radius: radius)
        path.addArc(tangent1End: CGPoint(x: body.maxX, y: body.maxY), tangent2End: CGPoint(x: body.minX, y: body.maxY), radius: radius)
        path.addLine(to: CGPoint(x: x + half, y: body.maxY))
        path.addLine(to: CGPoint(x: x, y: rect.maxY))
        path.addLine(to: CGPoint(x: x - half, y: body.maxY))
        path.addArc(tangent1End: CGPoint(x: body.minX, y: body.maxY), tangent2End: CGPoint(x: body.minX, y: body.minY), radius: radius)
        path.addArc(tangent1End: CGPoint(x: body.minX, y: body.minY), tangent2End: CGPoint(x: body.maxX, y: body.minY), radius: radius)
        path.closeSubpath()
        return path
    }
}

struct SpaceButton: View {
    static let dragPrefix = "elio-space:"
    @Environment(Store.self) private var store
    @Environment(SidebarDrag.self) private var drag
    let space: Space
    let active: Bool
    var hintShortcuts: () -> Void = {}
    @State private var hover = false

    // A tab carried over a space's dot lights it up: letting go there moves the tab to that space.
    private var highlighted: Bool { hover || (drag.dragged != nil && drag.hovered == .space(space.id)) }

    // The spaces you are not in stay readable dots, never specks.
    static func dotOpacity(active: Bool, highlighted: Bool) -> Double { active ? 1 : highlighted ? 0.7 : 0.38 }

    var body: some View {
        Button { if store.switchSpaceWithMouse(to: space.id) { hintShortcuts() } } label: {
            Circle()
                .fill(.white.opacity(Self.dotOpacity(active: active, highlighted: highlighted)))
                .frame(width: active || highlighted ? 7 : 6, height: active || highlighted ? 7 : 6)
                .frame(width: 14, height: 24)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.15), value: hover)
        .contextMenu { SpaceMenu(space: space) }
        .dropZone(.space(space.id), drag: drag)
        .draggable(Self.dragPrefix + space.id.uuidString)
        .dropDestination(for: String.self) { items, _ in
            guard let item = items.first, item.hasPrefix(Self.dragPrefix),
                  let id = UUID(uuidString: String(item.dropFirst(Self.dragPrefix.count))) else { return false }
            store.moveSpace(id, to: space.id)
            return true
        }
    }
}

private let spaceEmojis = Array("🪐🏠💼📚🎨🎮🎵🎬✈️🌍🍳🛒💡🧪🔬💻📷⚽️🏃🌱🐶❤️⭐️🔥🚀🎓💰🗂️🧘🎉☕️🌙").map(String.init)

// Stands where the space would be: says the window keeps nothing.
private struct PrivateHeader: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "eyeglasses")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .background(Store.privateSpaceColor.color, in: .rect(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Navigation privée")
                        .font(.system(size: 15, weight: .bold))
                    Text("Rien n’est gardé à la fermeture")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
            }
            .padding(.leading, rowInset - 4)
        }
    }
}

@MainActor
func isInTextField(_ view: NSView?) -> Bool {
    var view = view
    while let current = view {
        if current is NSText || current is NSTextField { return true }
        view = current.superview
    }
    return false
}

struct SpaceMenu: View {
    @Environment(Store.self) private var store
    let space: Space?
    var showsGeneral = true

    var body: some View {
        if let space {
            let index = store.spaces.firstIndex { $0.id == space.id } ?? 0
            Button("Renommer l’espace…") {
                if let name = promptText("Renommer l’espace", value: space.name) { store.renameSpace(space.id, to: name) }
            }
            Menu("Icône") {
                ForEach(spaceEmojis, id: \.self) { emoji in
                    Button(emoji) { store.setSpaceEmoji(space.id, to: emoji) }
                }
                Divider()
                Button("Aucune") { store.setSpaceEmoji(space.id, to: nil) }
            }
            Menu("Couleur") {
                ForEach(SpaceColor.presets, id: \.0) { name, color in
                    Button {
                        clearTheme(space.id)
                        store.setSpaceColor(space.id, to: color)
                    } label: {
                        Label { Text(name) } icon: { Image(nsImage: Self.swatch(color)) }
                    }
                }
                Divider()
                Button("Aucune") {
                    clearTheme(space.id)
                    store.setSpaceColor(space.id, to: nil)
                }
            }
            Divider()
            Button("Tout fermer…") { confirmCloseSpace(space, store: store) }
                .disabled(store.closableFils(in: space.id).isEmpty)
            Divider()
            Button("Déplacer à gauche") { store.moveSpace(space.id, by: -1) }
                .disabled(index == 0)
            Button("Déplacer à droite") { store.moveSpace(space.id, by: 1) }
                .disabled(index == store.spaces.count - 1)
            Divider()
        }
        if showsGeneral {
            Button("Nouvel espace") { store.newSpace() }
            Button("Importer depuis Arc") { Task { await store.importArc() } }
        }
        if let space {
            if showsGeneral { Divider() }
            Button("Supprimer l’espace…", role: .destructive) {
                if confirmDelete(space) { store.deleteSpace(space.id) }
            }
            .disabled(store.spaces.count < 2)
        }
    }

    // A color picked by hand replaces the gradient brought from Arc.
    private func clearTheme(_ id: UUID) {
        if let i = store.spaces.firstIndex(where: { $0.id == id }) { store.spaces[i].theme = nil }
    }

    private func confirmDelete(_ space: Space) -> Bool {
        let pins = store.fils.filter { $0.spaceID == space.id && $0.kind == .pin && !$0.isFavorite }.count
        let threads = store.fils.filter { $0.spaceID == space.id && $0.kind == .thread && !$0.archived }.count
        let alert = NSAlert()
        alert.messageText = "Supprimer l’espace « \(space.name) » ?"
        var details: [String] = []
        let folders = store.folders.filter { $0.spaceID == space.id }.count
        var kept: [String] = []
        if pins > 0 { kept.append(pins == 1 ? "sa page épinglée" : "ses \(pins) pages épinglées") }
        if folders > 0 { kept.append(folders == 1 ? "son dossier" : "ses \(folders) dossiers") }
        if !kept.isEmpty {
            let list = kept.joined(separator: " et ")
            let ending = (folders > 0 ? "supprimé" : "supprimée") + (pins + folders > 1 ? "s" : "")
            details.append(list.prefix(1).uppercased() + list.dropFirst() + (pins + folders > 1 ? " seront " : " sera ") + ending + ".")
        }
        if threads > 0 { details.append(threads == 1 ? "Son onglet ouvert sera fermé, mais restera dans l’historique." : "Ses \(threads) onglets ouverts seront fermés, mais resteront dans l’historique.") }
        alert.informativeText = details.isEmpty ? "Cet espace est vide." : details.joined(separator: " ")
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Supprimer").hasDestructiveAction = true
        alert.addButton(withTitle: "Annuler").keyEquivalent = "\u{1b}"
        return alert.runModal() == .alertFirstButtonReturn
    }

    // Menus drop SwiftUI colors from their icons, so each swatch is drawn as a small image.
    private static func swatch(_ color: SpaceColor) -> NSImage {
        NSImage(size: NSSize(width: 12, height: 12), flipped: false) { rect in
            NSColor(red: color.red, green: color.green, blue: color.blue, alpha: 1).setFill()
            NSBezierPath(ovalIn: rect).fill()
            return true
        }
    }
}

private struct FolderSection: View {
    @Environment(Store.self) private var store
    @Environment(SidebarDrag.self) private var drag
    let folder: Folder
    let pins: [Fil]
    @State private var hover = false

    private var liveHelp: String {
        let status = store.library.liveFolders[folder.id]
        let when = status?.lastSync.map { "Mis à jour \(store.relativeDate($0))" }
        return ["Tes PR ouvertes et celles à relire, depuis GitHub", status?.signedOut == true ? "Non connecté à GitHub" : nil,
                status?.failed == true ? "Dernière mise à jour impossible" : when].compactMap { $0 }.joined(separator: " · ")
    }

    private func statusRow(_ text: String, icon: String, help: String, actionTitle: String? = nil, action: (() -> Void)?) -> some View {
        Button { action?() } label: {
            HStack(spacing: 6) {
                Label(text, systemImage: icon)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if let actionTitle {
                    Text(actionTitle)
                        .foregroundStyle(.tint)
                        .fixedSize()
                        .padding(.trailing, rowInset)
                }
            }
            .font(.system(size: 12))
            .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, rowInset + 24)
                .frame(height: 28)
                .contentShape(.rect)
        }
        .buttonStyle(RowButtonStyle())
        .disabled(action == nil)
        .help(help)
    }

    private func askScope(_ current: String) {
        if let scope = promptText("Dépôts ou organisation GitHub : « acme », ou « acme/web, acme/api ». Tes PR ouvertes et celles à relire, sans les brouillons.",
                                  value: current) {
            store.feedWithPRs(folder.id, scope: scope)
        }
    }

    var body: some View {
        let receiving = drag.hovered == .folder(folder.id) && { if case .fil = drag.dragged { true } else { false } }()
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: rowSpacing) {
                FolderGlyph()
                    .frame(width: 16)
                HStack(spacing: 6) {
                    Text(folder.name)
                        .fontWeight(.semibold)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .rotationEffect(.degrees(folder.isOpen ? 90 : 0))
                }
                if folder.source != nil {
                    Image(systemName: "arrow.triangle.pull")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .help(liveHelp)
                }
                Spacer()
                if !folder.isOpen, let media = MediaIndicator.strongest(pins.map { store.media($0.id) }) {
                    MediaIcon(indicator: media).help(media.label)
                }
                Text("\(pins.count)")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
            .font(rowFont)
            .foregroundStyle(.secondary)
            .padding(.horizontal, rowInset)
            .frame(height: rowHeight)
            .background(.primary.opacity(receiving ? 0.1 : 0), in: .rect(cornerRadius: rowRadius, style: .continuous))
            .raised(false, hover: hover, radius: rowRadius)
            .contentShape(.rect)
            .onTapGesture { store.toggleFolder(folder.id) }
            .onHover { hover = $0 }
            .contextMenu {
                Button("Renommer le dossier…") {
                    if let name = promptText("Renommer le dossier", value: folder.name) { store.renameFolder(folder.id, to: name) }
                }
                Divider()
                if case .githubPRs(let scope) = folder.source {
                    Button("Actualiser") { Task { await store.refreshLiveFolder(folder.id) } }
                    Button("Modifier les dépôts…") { askScope(scope) }
                    Button("Ne plus alimenter") { store.stopFeeding(folder.id) }
                } else {
                    Button("Alimenter avec mes PR GitHub…") { askScope("") }
                }
                Divider()
                Button("Supprimer le dossier", role: .destructive) { store.deleteFolder(folder.id) }
            }
            .reorderable(.folder(folder.id), drag: drag)
            if folder.isOpen {
                let status = store.library.liveFolders[folder.id]
                if status?.signedOut == true {
                    statusRow("Connecte-toi à GitHub", icon: "person.crop.circle.badge.questionmark", help: "Pour voir tes PR ouvertes et celles à relire") {
                        _ = store.openFil(URL(string: "https://github.com/login")!, inBackground: false)
                    }
                } else if status?.failed == true {
                    statusRow("Erreur GitHub", icon: "exclamationmark.triangle", help: "Impossible de charger les PR : GitHub n’a pas répondu comme prévu",
                              actionTitle: "Réessayer") {
                        Task { await store.refreshLiveFolder(folder.id) }
                    }
                } else if status?.lastSync != nil, !pins.contains(where: { $0.sourceKey != nil }) {
                    statusRow("Aucune PR ouverte", icon: "checkmark.circle", help: liveHelp, action: nil)
                }
            }
            ForEach(store.shown(pins, in: folder)) {
                ItemRow(fil: $0, indent: 24).id($0.id)
                    .transition(.asymmetric(insertion: .opacity, removal: rowLeaving))
            }
        }
    }
}

// The sidebar's right edge: drag to resize, double-click to go back to the usual width.
// An AppKit view of its own: only the view under the pointer gets to choose the cursor.
private struct SidebarResizeHandle: NSViewRepresentable {
    @Environment(Store.self) private var store

    static let width: CGFloat = 8

    final class Handle: NSView {
        var store: Store?
        private var start: (x: CGFloat, width: CGFloat)?
        private var tracking: NSTrackingArea?
        private let cursor = NSCursor.frameResize(position: .right, directions: .all)

        override var mouseDownCanMoveWindow: Bool { false }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: cursor)
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let tracking { removeTrackingArea(tracking) }
            let area = NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeInKeyWindow], owner: self)
            addTrackingArea(area)
            tracking = area
        }

        // A page the pointer just left may still put its own cursor back: every move over the edge sets ours again.
        override func cursorUpdate(with event: NSEvent) { cursor.set() }
        override func mouseEntered(with event: NSEvent) { cursor.set() }
        override func mouseMoved(with event: NSEvent) { cursor.set() }
        override func mouseExited(with event: NSEvent) { NSCursor.arrow.set() }

        override func mouseDown(with event: NSEvent) {
            guard let store else { return }
            if event.clickCount == 2 {
                withAnimation(.snappy(duration: 0.25)) { store.sidebarWidth = Store.defaultSidebarWidth }
            } else {
                start = (event.locationInWindow.x, store.sidebarWidth)
            }
        }

        override func mouseDragged(with event: NSEvent) {
            guard let store, let start else { return }
            let width = start.width + event.locationInWindow.x - start.x
            store.sidebarWidth = min(max(width, Store.sidebarWidths.lowerBound), Store.sidebarWidths.upperBound)
        }

        override func mouseUp(with event: NSEvent) {
            start = nil
            // Released past a width limit, the pointer has left the handle while pressed: no exit puts the arrow back.
            if !bounds.contains(convert(event.locationInWindow, from: nil)) { NSCursor.arrow.set() }
        }
    }

    func makeNSView(context: Context) -> Handle {
        let handle = Handle()
        handle.toolTip = "Glisse pour élargir la barre, double-clique pour revenir à la taille habituelle"
        return handle
    }

    func updateNSView(_ handle: Handle, context: Context) { handle.store = store }
}

// The carried element, drawn where the pointer holds it.
private struct DragGhost: View {
    @Environment(Store.self) private var store
    @Environment(SidebarDrag.self) private var drag

    var body: some View {
        if let rect = drag.ghost {
            Group {
                switch drag.dragged {
                case .fil(let id):
                    if let fil = store.fils.first(where: { $0.id == id }) {
                        if fil.isFavorite {
                            FaviconView(url: fil.homeURL ?? fil.currentURL, title: fil.title, size: 22)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else {
                            HStack(spacing: 8) {
                                FaviconView(url: fil.homeURL ?? fil.currentURL, title: fil.title)
                                Text(fil.title).lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(.leading, rowInset)
                        }
                    }
                case .folder(let id):
                    if let folder = store.folders.first(where: { $0.id == id }) {
                        HStack(spacing: 8) {
                            Image(systemName: "folder").font(.system(size: 12)).frame(width: 16)
                            Text(folder.name).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(.secondary)
                        .padding(.leading, rowInset)
                    }
                default:
                    EmptyView()
                }
            }
            .font(.system(size: 13))
            .frame(width: rect.width, height: rect.height)
            .background(Color.raised, in: .rect(cornerRadius: 8, style: .continuous))
            .shadow(color: .black.opacity(0.2), radius: 10, y: 4)
            .scaleEffect(1.03)
            .offset(x: rect.minX, y: rect.minY)
            .allowsHitTesting(false)
        }
    }
}

private struct ItemRow: View {
    @Environment(Store.self) private var store
    let fil: Fil
    var indent: CGFloat = 0
    @Environment(SidebarDrag.self) private var drag
    @State private var hover = false

    var body: some View {
        let active = store.activeID == fil.id
        let asleep = !store.awake.contains(fil.id)
        let away = isAwayFromHome(fil)
        HStack(spacing: rowSpacing) {
            if away && hover {
                Button { store.resetPin(fil.id) } label: {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(IconButtonStyle(width: 16, height: 16))
                .help("Revenir à l’adresse épinglée (⇧⌘H)")
            } else {
                FaviconView(url: fil.homeURL ?? fil.currentURL, title: fil.title)
            }
            if store.renamingFilID == fil.id {
                FilNameField(fil: fil)
            } else {
                Group {
                    if away, fil.renamed, let page = awayTitle {
                        Text(fil.title) + Text("  /  ").foregroundStyle(.tertiary) + Text(page).foregroundStyle(.secondary)
                    } else {
                        Text(fil.title)
                    }
                }
                .lineLimit(1)
                .fontWeight(active ? .medium : .regular)
                .foregroundStyle(.primary.opacity(active ? 1 : asleep ? 0.68 : 0.8))
                .onTapGesture { tappedName(active: active) }
            }
            Spacer(minLength: 4)
            if let media = store.media(fil.id) {
                if hover {
                    Button { store.toggleMedia(fil.id) } label: { MediaIcon(indicator: media) }
                        .buttonStyle(IconButtonStyle(width: 24, height: 24))
                        .help(media.action)
                } else {
                    MediaIcon(indicator: media).frame(width: 24)
                }
            }
            if hover && fil.kind == .pin && asleep {
                Button { store.unpin(fil.id) } label: {
                    Image(systemName: "pin.slash")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(IconButtonStyle(width: 24, height: 24))
                .help("Ne plus épingler")
            } else if hover {
                Button { store.archive(fil.id) } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(IconButtonStyle(width: 24, height: 24))
                .help(fil.kind == .pin ? "Mettre en veille" : "Fermer l’onglet")
            }
        }
        .font(rowFont)
        .padding(.leading, rowInset + indent)
        .padding(.trailing, 5)
        .frame(height: rowHeight)
        .raised(false, hover: hover && !active, radius: rowRadius)
        .anchorPreference(key: ActiveRowBounds.self, value: .bounds) { active ? [fil.id: $0] : [:] }
        .contentShape(.rect)
        .onTapGesture { store.select(fil.id) }
        .onHover { inside in
            hover = inside
            store.pointer(inside, onFil: fil.id)
        }
        .onDisappear { store.pointer(false, onFil: fil.id) }
        .contextMenu { ItemMenu(fil: fil) }
        .reorderable(.fil(fil.id), drag: drag)
    }

    private var awayTitle: String? {
        let visit = fil.visits.last { $0.url == fil.currentURL }
        return visit?.title ?? fil.currentURL?.host()
    }

    // Only the fil on screen is renamed from its name; on any other row the name selects it like the rest of the row.
    private func tappedName(active: Bool) {
        if active {
            store.renamingFilID = fil.id
        } else {
            store.select(fil.id)
        }
    }
}

// The name of a fil edited in place: Return or a click elsewhere keeps it, Escape leaves it as it was.
private struct FilNameField: View {
    @Environment(Store.self) private var store
    let fil: Fil
    @State private var name = ""
    @State private var clickMonitor: Any?
    @FocusState private var focused: Bool

    var body: some View {
        TextField("Nom de l’onglet", text: $name)
            .textFieldStyle(.plain)
            .fontWeight(.medium)
            .focused($focused)
            .onSubmit(commit)
            .onExitCommand { store.renamingFilID = nil }
            .onAppear {
                name = fil.title
                watchClicks()
                DispatchQueue.main.async { focused = true }
            }
            .onDisappear(perform: stopWatchingClicks)
            .onChange(of: focused) { _, now in if !now { commit() } }
    }

    private func commit() {
        guard store.renamingFilID == fil.id else { return }
        store.renamingFilID = nil
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty && trimmed != fil.title { store.rename(fil.id, to: trimmed) }
    }

    private func watchClicks() {
        stopWatchingClicks()
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { event in
            let root = event.window?.contentView?.superview ?? event.window?.contentView
            if !isInTextField(root?.hitTest(event.locationInWindow)) { DispatchQueue.main.async { commit() } }
            return event
        }
    }

    private func stopWatchingClicks() {
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
    }
}

// A pin that has left the page it keeps. Scheme, "www.", a trailing slash and the #fragment don't count.
func isAwayFromHome(_ fil: Fil) -> Bool {
    guard fil.kind == .pin, let home = fil.homeURL, let current = fil.currentURL else { return false }
    return homeKey(home) != homeKey(current)
}

func homeKey(_ url: URL) -> String {
    let parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
    var host = (parts?.host ?? "").lowercased()
    if host.hasPrefix("www.") { host.removeFirst(4) }
    var path = parts?.path ?? ""
    while path.hasSuffix("/") { path.removeLast() }
    return host + path + (parts?.query.map { "?" + $0 } ?? "")
}

private struct ItemMenu: View {
    @Environment(Store.self) private var store
    let fil: Fil

    var body: some View {
        Button("Copier l’adresse") { store.copyURL(fil.id) }
        if fil.id != store.activeID {
            Button("Ouvrir en vue partagée") { store.openBeside(fil.id) }
        }
        Button("Dupliquer") { store.duplicate(fil.id) }
        Divider()
        if fil.kind == .pin {
            Button("Revenir à l’adresse épinglée") { store.resetPin(fil.id) }
                .disabled(!isAwayFromHome(fil))
            if isAwayFromHome(fil) {
                Button("Remplacer l’adresse épinglée par la page actuelle") { store.replacePinnedURL(fil.id) }
            }
            Button(fil.isFavorite ? "Retirer des favoris" : "Ajouter aux favoris") { store.toggleFavorite(fil.id) }
            if fil.isFavorite, store.spaces.count > 1 {
                Toggle("Dans tous les espaces", isOn: Binding(get: { fil.everywhere }, set: { _ in store.toggleEverywhere(fil.id) }))
            }
            Button("Ne plus épingler") { store.unpin(fil.id) }
        } else {
            Button("Épingler") { store.togglePin(fil.id) }
            Button("Ajouter aux favoris") { store.toggleFavorite(fil.id) }
        }
        Button("Renommer…") {
            if let name = promptText("Renommer", value: fil.title) { store.rename(fil.id, to: name) }
        }
        if store.spaces.count > 1 {
            Menu("Déplacer vers") {
                ForEach(store.spaces.filter { fil.inEverySpace || $0.id != fil.spaceID }) { space in
                    Button("\(space.emoji ?? "") \(space.name)") { store.move(fil.id, toSpace: space.id) }
                }
            }
        }
        if !fil.isFavorite && !store.isPrivate {
            let folders = store.folders(in: fil.spaceID).filter { $0.id != fil.folderID }
            Menu("Mettre dans un dossier") {
                ForEach(folders) { folder in
                    Button(folder.name) { store.moveFil(fil.id, intoFolder: folder.id) }
                }
                if !folders.isEmpty { Divider() }
                Button("Nouveau dossier…") {
                    if let name = promptText("Nouveau dossier", value: "") { store.newFolder(name, holding: fil.id) }
                }
            }
            if let folderID = fil.folderID {
                Button("Sortir du dossier") { store.moveFil(fil.id, outOfFolder: folderID) }
            }
        }
        if let session = store.sessions[fil.id], session.media.playing || session.media.muted {
            Button(session.media.muted ? "Réactiver le son" : "Couper le son") { store.toggleSound(fil.id) }
        }
        Divider()
        Button(fil.kind == .pin ? "Mettre en veille" : "Fermer l’onglet") { store.archive(fil.id) }
        Button("Supprimer", role: .destructive) { store.delete(fil.id) }
    }
}

// It also takes the pins: always asked first, with the count.
@MainActor
func confirmCloseSpace(_ space: Space, store: Store) {
    let count = store.closableFils(in: space.id).count
    guard count > 0 else { return }
    let alert = NSAlert()
    alert.messageText = count == 1 ? "Fermer l’onglet de \(space.name) ?" : "Fermer les \(count) onglets de \(space.name) ?"
    alert.informativeText = "Épingles et dossiers compris. L’espace reste. « Rouvrir » ou ⌘Z les ramène."
    alert.addButton(withTitle: "Tout fermer")
    alert.addButton(withTitle: "Annuler").keyEquivalent = "\u{1b}"
    if alert.runModal() == .alertFirstButtonReturn { store.closeSpace(space.id) }
}

@MainActor
func promptText(_ title: String, value: String) -> String? {
    let alert = NSAlert()
    alert.messageText = title
    alert.addButton(withTitle: "OK")
    alert.addButton(withTitle: "Annuler").keyEquivalent = "\u{1b}"
    let field = NSTextField(string: value)
    field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
    alert.accessoryView = field
    alert.window.initialFirstResponder = field
    guard alert.runModal() == .alertFirstButtonReturn else { return nil }
    let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    return text.isEmpty ? nil : text
}
