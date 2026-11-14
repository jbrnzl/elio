import AppKit
import SwiftUI

private let sidebarEdge: CGFloat = 6
private let rowInset: CGFloat = 8

struct SidebarView: View {
    @Environment(Store.self) private var store
    @Namespace private var spacesNS
    @State private var drag = SidebarDrag()
    @State private var hint: SpaceHint?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        if !store.favorites.isEmpty {
                            favoritesGrid
                                .padding(.bottom, 2)
                        }
                        ForEach(store.sidebarEntries) { entry in
                            switch entry {
                            case .pin(let fil):
                                ItemRow(fil: fil).id(fil.id)
                            case .folder(let folder, let pins):
                                FolderSection(folder: folder, pins: pins).id(folder.id)
                            }
                        }
                        if store.sidebarEntries.isEmpty && !store.isPrivate {
                            Text("Glisse un onglet ici pour l’épingler")
                                .font(.system(size: 12))
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                                .padding(.horizontal, rowInset)
                                .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                                .help("⌘D épingle la page affichée")
                                .background(.primary.opacity(drag.dragged != nil && drag.hovered == .pins ? 0.07 : 0), in: .rect(cornerRadius: 7))
                                .dropZone(.pins, drag: drag)
                        }
                        Text("Fils")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, rowInset)
                            .padding(.top, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(.primary.opacity(drag.dragged != nil && drag.hovered == .threads ? 0.07 : 0), in: .rect(cornerRadius: 7))
                            .dropZone(.threads, drag: drag)
                        ForEach(store.threads) { ItemRow(fil: $0).id($0.id) }
                        Button { store.toggleCouche(.newFil) } label: {
                            Label("Nouveau fil", systemImage: "plus")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, rowInset)
                                .frame(height: 30)
                                .contentShape(.rect)
                        }
                        .buttonStyle(RowButtonStyle())
                    }
                    .padding(.horizontal, sidebarEdge)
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
            MediaBar()
            spacesBar
        }
        // The list makes room for the media bar at the bar's pace, rather than losing its bottom at once.
        .animation(.smooth(duration: 0.3), value: store.mediaBarFil(at: .now))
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
                .onChanged { drag.changed($0, store: store) }
                .onEnded { _ in drag.ended(store: store) }
        )
        .coordinateSpace(.named(SidebarDrag.space))
        .environment(drag)
        .padding(.bottom, 8)
        .frame(width: store.sidebarWidth, alignment: .leading)
        .overlay(alignment: .trailing) {
            StaysPut { SidebarResizeHandle().environment(store) }
                .offset(x: 4)
                .ignoresSafeArea()
        }
        .frame(maxHeight: .infinity)
        // Pinned, it sits on the window's own material; only the hover version floats over the page.
        .glassEffect(store.sidebarPinned ? .identity : .regular.tint(store.activeSpace?.color?.color.opacity(0.22)),
                     in: UnevenRoundedRectangle(bottomTrailingRadius: 18, topTrailingRadius: 18))
        .ignoresSafeArea()
        .onHover { store.sidebarHovered = $0 }
    }

    private func reveal(in proxy: ScrollViewProxy, anchor: UnitPoint?) {
        guard let id = store.activeID, let fil = store.fils.first(where: { $0.id == id }), !fil.isFavorite else { return }
        if let folderID = fil.folderID, store.folders.first(where: { $0.id == folderID })?.isOpen == false {
            proxy.scrollTo(folderID, anchor: anchor)
        } else {
            proxy.scrollTo(id, anchor: anchor)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 2) {
                Button { store.sidebarPinned.toggle() } label: {
                    Image(systemName: "sidebar.left")
                        .foregroundStyle(store.sidebarPinned ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                }
                .help(store.sidebarPinned ? "Laisser la barre se cacher (⌘S)" : "Garder la barre ouverte (⌘S)")
                WindowDragArea()
                    .frame(maxWidth: .infinity)
                let session = store.activeSession
                Button { session?.webView.goBack() } label: { Image(systemName: "chevron.left") }
                    .disabled(session?.canGoBack != true)
                    .help("Page précédente (⌘[)")
                Button { session?.webView.goForward() } label: { Image(systemName: "chevron.right") }
                    .disabled(session?.canGoForward != true)
                    .help("Page suivante (⌘])")
                Button { session?.webView.reload() } label: { Image(systemName: "arrow.clockwise") }
                    .disabled(session == nil)
                    .help("Recharger (⌘R)")
            }
            .buttonStyle(IconButtonStyle(width: 32, height: 28))
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(.secondary)
            .frame(height: 28)
            // Starts right after the window's close, minimize and zoom buttons, centered on them.
            .padding(.leading, store.windowButtons.trailing + 4)
            .padding(.top, max(0, store.windowButtons.center - 14))

            if store.isPrivate {
                PrivateHeader()
                    .padding(.leading, sidebarEdge)
            } else if let space = store.activeSpace {
                SpaceHeader(space: space)
                    .background {
                        // Carrying a fil, the space reached shows its colors behind its name.
                        if drag.dragged != nil {
                            SpaceFill(space: space, opacity: 0.35)
                                .clipShape(.rect(cornerRadius: 10, style: .continuous))
                                .padding(.bottom, 10)
                                .transition(.opacity)
                        }
                    }
                    .id(space.id)
                    .transition(drag.dragged != nil ? .push(from: .bottom) : .identity)
                    .padding(.leading, sidebarEdge)
            }
        }
        .padding(.trailing, sidebarEdge)
        .padding(.bottom, 12)
        .contextMenu { if !store.isPrivate { SpaceMenu(space: store.activeSpace) } }
    }

    private var favoritesGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
            ForEach(store.favorites) { fil in
                FaviconView(url: fil.homeURL ?? fil.currentURL, title: fil.title, size: 22)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background(.primary.opacity(store.activeID == fil.id ? 0 : 0.045), in: .rect(cornerRadius: 9))
                    .raised(store.activeID == fil.id, radius: 9)
                    .contentShape(.rect)
                    .onTapGesture { store.select(fil.id) }
                    .help(fil.title)
                    .contextMenu { ItemMenu(fil: fil) }
                    .reorderable(.fil(fil.id), drag: drag)
            }
        }
        .padding(.horizontal, 2)
    }

    private var spacesBar: some View {
        HStack(spacing: 4) {
            ForEach(Array(store.spaces.enumerated()).filter { _ in !store.isPrivate }, id: \.element.id) { index, space in
                SpaceButton(space: space, active: space.id == store.activeSpaceID, ns: spacesNS) {
                    hint = SpaceHint(space: space.id)
                }
                .anchorPreference(key: SpaceButtonAnchors.self, value: .bounds) { [space.id: $0] }
                .help(index < 9 ? "\(space.name) (⌃\(index + 1))" : space.name)
            }
            if !store.isPrivate {
                Button { store.newSpace() } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(IconButtonStyle(width: 30, height: 28))
                .help("Nouvel espace")
            }
            Spacer(minLength: 0)
            if !store.downloads.items.isEmpty || store.downloadsOpen {
                DownloadsButton()
            }
            Button { store.feedback = .bug } label: {
                Image(systemName: "ladybug")
                    .font(.system(size: 13))
                    .foregroundStyle(.tertiary)
            }
            .buttonStyle(IconButtonStyle(width: 32, height: 28))
            .help("Un bug, une idée ? Écris-moi")
        }
        .padding(.horizontal, sidebarEdge)
        .frame(maxWidth: .infinity)
        .animation(.spring(duration: 0.3, bounce: 0.15), value: store.activeSpaceID)
        .padding(.top, 4)
    }
}

private struct SpaceHint: Equatable {
    let id = UUID()
    let space: UUID
}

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
    let ns: Namespace.ID
    var hintShortcuts: () -> Void = {}
    @State private var hover = false

    // A tab carried over a space icon lights it up: letting go there moves the tab to that space.
    private var shortcutHelp: String {
        guard let index = store.spaces.firstIndex(where: { $0.id == space.id }), index < 9 else { return space.name }
        return "\(space.name) — ⌃\(index + 1)"
    }

    private var highlighted: Bool { hover || (drag.dragged != nil && drag.hovered == .space(space.id)) }

    // Emojis keep their colors; the spaces you are not in are only a little softer.
    static func iconOpacity(active: Bool, highlighted: Bool) -> Double { active ? 1 : highlighted ? 0.9 : 0.75 }

    var body: some View {
        Button { if store.switchSpaceWithMouse(to: space.id) { hintShortcuts() } } label: {
            Text(space.emoji ?? String(space.name.prefix(1)))
                .font(.system(size: 14))
                .opacity(Self.iconOpacity(active: active, highlighted: highlighted))
                .frame(width: 30, height: 28)
                .background {
                    if active {
                        SpaceTile(space: space)
                            .matchedGeometryEffect(id: "activeSpace", in: ns)
                    } else if highlighted {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(.primary.opacity(hover ? 0.05 : 0.1))
                    }
                }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(shortcutHelp)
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
            Divider().padding(.horizontal, 4)
        }
    }
}

// A space's icon tile, in the switcher and beside the space's name: a light card tinted with the space's colors.
struct SpaceTile: View {
    let space: Space

    var body: some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(Color.raised)
            .overlay(SpaceFill(space: space, opacity: 0.3).clipShape(.rect(cornerRadius: 8, style: .continuous)))
            .shadow(color: .black.opacity(0.1), radius: 1.5, y: 1)
    }
}

private struct SpaceHeader: View {
    @Environment(Store.self) private var store
    let space: Space
    @State private var hover = false
    @State private var headerHover = false
    @State private var picking = false
    @State private var name = ""
    @State private var renaming = false
    @State private var clickMonitor: Any?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button { picking = true } label: { chip }
                    .buttonStyle(.plain)
                    .help("Changer l’icône")

                if renaming {
                    TextField("Nom de l’espace", text: $name)
                        .textFieldStyle(.plain)
                        .focused($focused)
                        .onSubmit(commit)
                        .onExitCommand { renaming = false }
                        .onAppear {
                            watchClicks()
                            DispatchQueue.main.async { focused = true }
                        }
                        .onDisappear(perform: stopWatchingClicks)
                        .onChange(of: focused) { _, now in if !now { commit() } }
                } else {
                    HStack(spacing: 6) {
                        Text(space.name).lineLimit(1)
                        Image(systemName: "pencil")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.tertiary)
                            .opacity(hover ? 1 : 0)
                    }
                    .contentShape(.rect)
                    .pointerStyle(.horizontalText)
                    .onTapGesture(perform: startRename)
                    .onHover { hover = $0 }
                    .help("Renommer l’espace")
                }
                Spacer(minLength: 4)
                if headerHover && !renaming && !store.closableFils(in: space.id).isEmpty {
                    Button { confirmCloseSpace(space, store: store) } label: {
                        Image(systemName: "xmark.circle")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(IconButtonStyle(width: 24, height: 24))
                    .help("Tout fermer dans cet espace")
                    .transition(.opacity)
                }
                Menu { SpaceMenu(space: space) } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .menuStyle(.button)
                .menuIndicator(.hidden)
                .buttonStyle(IconButtonStyle(width: 24, height: 24))
                .fixedSize()
                .help("Configurer l’espace")
            }
            .font(.system(size: 17, weight: .bold))
            .frame(height: 30)
            .contentShape(.rect)
            .onHover { inside in withAnimation(.easeOut(duration: 0.15)) { headerHover = inside } }
            .padding(.leading, rowInset - 4)
            .padding(.trailing, 4)
            .popover(isPresented: $picking, arrowEdge: .bottom) {
                SpaceIconPicker(space: space) { picking = false }
            }

            Divider().padding(.horizontal, 4)
        }
    }

    // The same tile as the space's icon in the switcher below.
    private var chip: some View {
        Text(space.emoji ?? String(space.name.prefix(1)))
            .font(.system(size: 15, weight: space.emoji == nil ? .semibold : .regular))
            .frame(width: 28, height: 28)
            .background(SpaceTile(space: space))
            .contentShape(.rect)
    }

    private func startRename() {
        name = space.name
        renaming = true
    }

    private func commit() {
        guard renaming else { return }
        renaming = false
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty && trimmed != space.name { store.renameSpace(space.id, to: trimmed) }
    }

    // A click on something that takes no focus (a row, the page) leaves the field focused, so end the rename here.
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

@MainActor
func isInTextField(_ view: NSView?) -> Bool {
    var view = view
    while let current = view {
        if current is NSText || current is NSTextField { return true }
        view = current.superview
    }
    return false
}

private struct SpaceIconPicker: View {
    @Environment(Store.self) private var store
    let space: Space
    let done: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(30), spacing: 2), count: 7), spacing: 2) {
                ForEach(spaceEmojis, id: \.self) { emoji in
                    Button { choose(emoji) } label: {
                        Text(emoji).font(.system(size: 18)).frame(width: 30, height: 30)
                    }
                    .buttonStyle(IconButtonStyle(width: 30, height: 30))
                    .background(.primary.opacity(space.emoji == emoji ? 0.1 : 0), in: .rect(cornerRadius: 7))
                }
            }
            Button("Aucune icône") { choose(nil) }
                .buttonStyle(.borderless)
                .font(.system(size: 12))
                .disabled(space.emoji == nil)
        }
        .padding(10)
    }

    private func choose(_ emoji: String?) {
        store.setSpaceEmoji(space.id, to: emoji)
        done()
    }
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
        if threads > 0 { details.append(threads == 1 ? "Son fil ouvert sera fermé, mais restera dans la frise du temps." : "Ses \(threads) fils ouverts seront fermés, mais resteront dans la frise du temps.") }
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
            HStack(spacing: 8) {
                Image(systemName: folder.isOpen ? "folder" : "folder.fill")
                    .font(.system(size: 13))
                    .frame(width: 16)
                Text(folder.name)
                    .lineLimit(1)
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
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(folder.isOpen ? 90 : 0))
                    .frame(width: 16)
            }
            .font(.system(size: 13))
            .foregroundStyle(.secondary)
            .padding(.horizontal, rowInset)
            .frame(height: 30)
            .background(.primary.opacity(receiving ? 0.1 : 0), in: .rect(cornerRadius: 7))
            .raised(false, hover: hover)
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
                ForEach(pins) { ItemRow(fil: $0, indent: 24).id($0.id) }
            }
        }
    }
}

// The sidebar's right edge: drag to resize, double-click to go back to the usual width.
private struct SidebarResizeHandle: View {
    @Environment(Store.self) private var store
    @State private var start: CGFloat?

    var body: some View {
        Color.clear
            .frame(width: 8)
            .contentShape(.rect)
            .pointerStyle(.frameResize(position: .trailing))
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        let from = start ?? store.sidebarWidth
                        start = from
                        let width = from + value.translation.width
                        store.sidebarWidth = min(max(width, Store.sidebarWidths.lowerBound), Store.sidebarWidths.upperBound)
                    }
                    .onEnded { value in
                        start = nil
                        // Released past a width limit, the pointer has left the handle while pressed: no exit puts the arrow back.
                        if abs(value.location.x - store.sidebarWidth) > 4 { NSCursor.arrow.set() }
                    }
            )
            .onTapGesture(count: 2) {
                withAnimation(.snappy(duration: 0.25)) { store.sidebarWidth = Store.defaultSidebarWidth }
            }
            .help("Glisse pour élargir la barre, double-clique pour revenir à la taille habituelle")
    }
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
        HStack(spacing: 8) {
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
                .foregroundStyle(.primary.opacity(asleep && !active ? 0.8 : 1))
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
            } else if !asleep && !hover {
                Image(systemName: "circle.fill")
                    .font(.system(size: 5))
                    .frame(width: 24)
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
                .help(fil.kind == .pin ? "Mettre en veille" : "Fermer le fil")
            }
        }
        .font(.system(size: 13))
        .padding(.leading, rowInset + indent)
        .padding(.trailing, 4)
        .frame(height: 30)
        .background {
            if !asleep && !active && !hover {
                RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.primary.opacity(0.025))
            }
        }
        .raised(active, hover: hover)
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
        TextField("Nom du fil", text: $name)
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
        Divider()
        if fil.kind == .pin {
            Button("Revenir à l’adresse épinglée") { store.resetPin(fil.id) }
                .disabled(!isAwayFromHome(fil))
            if isAwayFromHome(fil) {
                Button("Remplacer l’adresse épinglée par la page actuelle") { store.replacePinnedURL(fil.id) }
            }
            Button(fil.isFavorite ? "Retirer des favoris" : "Ajouter aux favoris") { store.toggleFavorite(fil.id) }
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
                ForEach(store.spaces.filter { $0.id != fil.spaceID }) { space in
                    Button("\(space.emoji ?? "") \(space.name)") { store.move(fil.id, toSpace: space.id) }
                }
            }
        }
        if let session = store.sessions[fil.id], session.media.playing || session.media.muted {
            Button(session.media.muted ? "Réactiver le son" : "Couper le son") { store.toggleSound(fil.id) }
        }
        Divider()
        Button(fil.kind == .pin ? "Mettre en veille" : "Fermer le fil") { store.archive(fil.id) }
        Button("Supprimer", role: .destructive) { store.delete(fil.id) }
    }
}

// It also takes the pins: always asked first, with the count.
@MainActor
func confirmCloseSpace(_ space: Space, store: Store) {
    let count = store.closableFils(in: space.id).count
    guard count > 0 else { return }
    let alert = NSAlert()
    alert.messageText = count == 1 ? "Fermer le fil de \(space.name) ?" : "Fermer les \(count) fils de \(space.name) ?"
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
