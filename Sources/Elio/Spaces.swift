import AppKit
import SwiftUI
import WebKit

enum SidebarEntry: Identifiable {
    case pin(Fil)
    case folder(Folder, [Fil])

    var id: UUID {
        switch self {
        case .pin(let fil): fil.id
        case .folder(let folder, _): folder.id
        }
    }
}

extension Store {
    var activeSpace: Space? { spaces.first { $0.id == activeSpaceID } }

    var favorites: [Fil] { fils.filter { $0.isFavorite && !$0.archived && ($0.everywhere || $0.spaceID == activeSpaceID) } }

    var threads: [Fil] {
        fils.filter { $0.kind == .thread && !$0.archived && $0.spaceID == activeSpaceID }
    }

    var sidebarEntries: [SidebarEntry] {
        guard let space = activeSpace else { return [] }
        return space.layout.compactMap { id in
            if let folder = folders.first(where: { $0.id == id }) {
                return .folder(folder, fils.filter { $0.folderID == folder.id && !$0.archived })
            }
            if let pin = fils.first(where: { $0.id == id && !$0.archived }) { return .pin(pin) }
            return nil
        }
    }

    // A closed folder keeps showing its open pins and the one on the page.
    func shown(_ pins: [Fil], in folder: Folder) -> [Fil] {
        folder.isOpen ? pins : pins.filter { $0.id == activeID || awake.contains($0.id) }
    }

    private func spaceItems(shownOnly: Bool) -> [Fil] {
        var items = favorites
        for entry in sidebarEntries {
            switch entry {
            case .pin(let fil): items.append(fil)
            case .folder(let folder, let pins): items += shownOnly ? shown(pins, in: folder) : pins
            }
        }
        return items + threads
    }

    // Every fil of the space: favorites, then pins in sidebar order, then threads.
    var spaceItems: [Fil] { spaceItems(shownOnly: false) }

    // The rows of the sidebar, the order ⌘1…⌘9 follow.
    var shownItems: [Fil] { spaceItems(shownOnly: true) }

    // Pinned, the sidebar holds the downloads; otherwise the bar over the page does, when it is there.
    var downloadsInBar: Bool { !sidebarPinned && !barInSidebar && !showFils && peek == nil }

    var sidebarVisible: Bool { sidebarPinned || pointerAtLeftEdge || sidebarHovered || (downloadsOpen && !downloadsInBar) }

    func toggleDownloads() {
        downloadsOpen.toggle()
    }

    func ensureSpace() {
        if spaces.isEmpty {
            spaces = [Space(name: "Perso", emoji: "🪐")]
        }
        if !spaces.contains(where: { $0.id == activeSpaceID }) { activeSpaceID = spaces[0].id }
        for i in fils.indices where fils[i].spaceID == nil && !fils[i].inEverySpace {
            fils[i].spaceID = activeSpaceID
        }
    }

    // MARK: Spaces

    func switchSpace(to id: UUID, forward: Bool? = nil) {
        guard id != activeSpaceID, let space = spaces.first(where: { $0.id == id }) else { return }
        let from = spaces.firstIndex { $0.id == activeSpaceID } ?? 0
        spaceSlidesForward = forward ?? ((spaces.firstIndex { $0.id == id } ?? 0) > from)
        closeCouche()
        showFils = false
        flipping = false
        if let current = spaces.firstIndex(where: { $0.id == activeSpaceID }) { spaces[current].lastActiveID = activeID }
        withAnimation(.spring(duration: 0.4, bounce: 0.08)) {
            activeSpaceID = id
            let target = space.lastActiveID.flatMap { last in spaceItems.first { $0.id == last } }
            if let target {
                _ = session(for: target.id)
                activeID = target.id
            } else {
                activeID = nil
            }
        }
        save()
    }

    // A two-finger swipe over the sidebar flips to the next or previous space, once per gesture.
    func swipeSpaces(with event: NSEvent) -> Bool {
        guard event.hasPreciseScrollingDeltas, event.momentumPhase.isEmpty, sidebarVisible, !coucheVisible,
              event.locationInWindow.x < sidebarWidth - 4 else { return false }
        let (dx, dy) = (event.scrollingDeltaX, event.scrollingDeltaY)
        if event.phase == .began { spaceSwipe = .undecided }
        if case .undecided = spaceSwipe, dx != 0 || dy != 0 {
            spaceSwipe = abs(dx) > abs(dy) ? .flipping(0) : .scrolling
        }
        let consumed: Bool
        switch spaceSwipe {
        case .undecided, .scrolling:
            consumed = false
        case .flipped:
            consumed = true
        case .flipping(let travelled):
            let total = travelled + (event.isDirectionInvertedFromDevice ? dx : -dx)
            spaceSwipe = abs(total) > 40 ? .flipped : .flipping(total)
            if abs(total) > 40 { stepSpace(total < 0 ? -1 : 1) }
            consumed = true
        }
        // A gesture whose start the sidebar did not see stays a scroll.
        if event.phase == .ended || event.phase == .cancelled { spaceSwipe = .scrolling }
        return consumed
    }

    // Picked with the mouse, a space hints at its shortcuts a few times, until one is used: true when it should.
    @discardableResult
    func switchSpaceWithMouse(to id: UUID) -> Bool {
        guard id != activeSpaceID else { return false }
        switchSpace(to: id)
        let defaults = UserDefaults.standard
        let shown = defaults.integer(forKey: "spaceShortcutHints")
        guard Self.hintsSpaceShortcuts(shown: shown, used: defaults.bool(forKey: "spaceShortcutUsed")) else { return false }
        defaults.set(shown + 1, forKey: "spaceShortcutHints")
        return true
    }

    func spaceShortcutUsed() {
        UserDefaults.standard.set(true, forKey: "spaceShortcutUsed")
    }

    static func hintsSpaceShortcuts(shown: Int, used: Bool) -> Bool {
        !used && shown < 3
    }

    func selectSpace(at index: Int, forward: Bool? = nil) {
        guard spaces.indices.contains(index) else { return }
        switchSpace(to: spaces[index].id, forward: forward)
    }

    func stepSpace(_ delta: Int) {
        guard let current = spaces.firstIndex(where: { $0.id == activeSpaceID }), !spaces.isEmpty else { return }
        selectSpace(at: (current + delta + spaces.count) % spaces.count, forward: delta > 0)
    }

    // A private window keeps only temporary fils: no pins, favorites, folders or other spaces.
    func refusedInPrivate() -> Bool {
        guard isPrivate else { return false }
        showToast("Pas d’épingles ni d’espaces en navigation privée : tout se ferme avec la fenêtre.")
        return true
    }

    func newSpace() {
        if refusedInPrivate() { return }
        let space = Space(name: "Espace \(spaces.count + 1)")
        spaces.append(space)
        switchSpace(to: space.id)
        sidebarPinned = true
        showToast("Nouvel espace créé. Renomme-le d’un clic droit sur son icône, en bas de la barre latérale.")
    }

    func setSpaceColor(_ id: UUID, to color: SpaceColor?) {
        guard let i = spaces.firstIndex(where: { $0.id == id }) else { return }
        withAnimation(.easeInOut(duration: 0.3)) { spaces[i].color = color }
        save()
    }

    func setSpaceEmoji(_ id: UUID, to emoji: String?) {
        guard let i = spaces.firstIndex(where: { $0.id == id }) else { return }
        spaces[i].emoji = emoji
        save()
    }

    func moveSpace(_ id: UUID, by offset: Int) {
        recordSidebar("Déplacer l’espace") {
            guard let i = spaces.firstIndex(where: { $0.id == id }), spaces.indices.contains(i + offset) else { return }
            withAnimation(.snappy(duration: 0.25)) { spaces.swapAt(i, i + offset) }
            save()
        }
    }

    func moveSpace(_ id: UUID, to target: UUID) {
        recordSidebar("Déplacer l’espace") {
            guard id != target, let from = spaces.firstIndex(where: { $0.id == id }),
                  let to = spaces.firstIndex(where: { $0.id == target }) else { return }
            withAnimation(.snappy(duration: 0.25)) {
                spaces.move(fromOffsets: [from], toOffset: to > from ? to + 1 : to)
            }
            save()
        }
    }

    // Pins and folders go with the space; its threads are archived into the neighbour, so the timeline keeps them.
    func deleteSpace(_ id: UUID) {
        guard spaces.count > 1, let index = spaces.firstIndex(where: { $0.id == id }) else { return }
        let before = (spaces: spaces, folders: folders, fils: fils, activeSpaceID: activeSpaceID)
        let space = spaces[index]
        let heir = spaces[index == 0 ? 1 : index - 1].id
        if activeSpaceID == id { switchSpace(to: heir) }
        let gone = fils.filter { $0.spaceID == id && !$0.inEverySpace }.map(\.id)
        for filID in gone {
            sessions[filID] = nil
            awake.remove(filID)
        }
        withAnimation(.snappy(duration: 0.25)) {
            fils.removeAll { $0.spaceID == id && !$0.inEverySpace && $0.kind == .pin }
            for i in fils.indices where fils[i].spaceID == id && !fils[i].inEverySpace {
                fils[i].spaceID = heir
                fils[i].folderID = nil
                fils[i].archived = true
            }
            folders.removeAll { $0.spaceID == id }
            spaces.remove(at: index)
        }
        save()
        let restore = { @MainActor (store: Store) in
            withAnimation(.snappy(duration: 0.25)) {
                store.spaces = before.spaces
                store.folders = before.folders
                store.fils = before.fils
            }
            if before.activeSpaceID == id { store.switchSpace(to: id) }
            store.save()
        }
        let step = sidebarStepStart == nil ? registerSidebarStep("Supprimer l’espace", undo: restore, redo: { $0.deleteSpace(id) }) : nil
        showToast("Espace « \(space.name) » supprimé.", actionTitle: "Annuler", for: .seconds(8)) { [weak self] in
            guard let self else { return }
            if let step { undoSidebarStep(step) { restore(self) } } else { restore(self) }
        }
    }

    func renameSpace(_ id: UUID, to name: String) {
        recordSidebar("Renommer l’espace") {
            guard let i = spaces.firstIndex(where: { $0.id == id }), !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
            spaces[i].name = name
            save()
        }
    }

    // MARK: Sidebar reordering

    // Next to a row, a fil takes that row's kind: favorite, pin, pin in a folder or thread.
    func moveFil(_ id: UUID, nextTo target: UUID, after: Bool) {
        recordSidebar("Déplacer") {
            guard id != target, let t = fils.first(where: { $0.id == target }) else { return }
            withAnimation(.snappy(duration: 0.22)) {
                if t.isFavorite {
                    let kept = fils.first { $0.id == id }.map { $0.inEverySpace ? $0.spaceID : nil } ?? nil
                    reshape(id) { fil in
                        fil.isFavorite = true
                        fil.everywhere = kept != nil
                        fil.spaceID = kept ?? activeSpaceID
                    }
                } else if t.kind == .pin {
                    reshape(id) { $0.spaceID = t.spaceID; $0.folderID = t.folderID }
                    if t.folderID == nil, let s = spaces.firstIndex(where: { $0.id == t.spaceID }),
                       let at = spaces[s].layout.firstIndex(of: target) {
                        spaces[s].layout.insert(id, at: after ? at + 1 : at)
                    }
                } else {
                    reshape(id, kind: .thread) { $0.spaceID = t.spaceID }
                }
                place(id, nextTo: target, after: after)
            }
            save()
        }
    }

    func moveFil(_ id: UUID, intoFolder folderID: UUID) {
        recordSidebar("Déplacer") {
            guard let folder = folders.first(where: { $0.id == folderID }) else { return }
            withAnimation(.snappy(duration: 0.22)) {
                reshape(id) { $0.spaceID = folder.spaceID; $0.folderID = folderID }
                if let i = folders.firstIndex(where: { $0.id == folderID }) { folders[i].isOpen = true }
                place(id, nextTo: nil, after: true)
            }
            save()
        }
    }

    func moveFil(_ id: UUID, outOfFolder folderID: UUID) {
        recordSidebar("Déplacer") {
            guard let folder = folders.first(where: { $0.id == folderID }),
                  let s = spaces.firstIndex(where: { $0.id == folder.spaceID }) else { return }
            withAnimation(.snappy(duration: 0.22)) {
                reshape(id) { $0.spaceID = folder.spaceID }
                spaces[s].layout.insert(id, at: spaces[s].layout.firstIndex(of: folderID) ?? spaces[s].layout.endIndex)
            }
            save()
        }
    }

    func moveFilToPins(_ id: UUID) {
        recordSidebar("Déplacer") {
            guard let s = spaces.firstIndex(where: { $0.id == activeSpaceID }) else { return }
            withAnimation(.snappy(duration: 0.22)) {
                reshape(id) { $0.spaceID = self.activeSpaceID }
                spaces[s].layout.append(id)
            }
            save()
        }
    }

    func moveFilToThreads(_ id: UUID) {
        recordSidebar("Déplacer") {
            withAnimation(.snappy(duration: 0.22)) {
                reshape(id, kind: .thread) { $0.spaceID = self.activeSpaceID }
                place(id, nextTo: threads.first { $0.id != id }?.id, after: false)
            }
            save()
        }
    }

    func moveFilToThreadsEnd(_ id: UUID) {
        recordSidebar("Déplacer") {
            withAnimation(.snappy(duration: 0.22)) {
                reshape(id, kind: .thread) { $0.spaceID = self.activeSpaceID }
                place(id, nextTo: threads.last { $0.id != id }?.id, after: true)
            }
            save()
        }
    }

    func moveFolder(_ id: UUID, nextTo target: UUID, after: Bool) {
        recordSidebar("Déplacer le dossier") {
            guard id != target, let s = spaces.firstIndex(where: { $0.id == activeSpaceID }),
                  spaces[s].layout.contains(target), let from = spaces[s].layout.firstIndex(of: id) else { return }
            withAnimation(.snappy(duration: 0.22)) {
                spaces[s].layout.remove(at: from)
                let at = spaces[s].layout.firstIndex(of: target) ?? spaces[s].layout.endIndex
                spaces[s].layout.insert(id, at: after ? at + 1 : at)
            }
            save()
        }
    }

    // Takes a fil out of wherever it sits, then gives it its new kind and place.
    private func reshape(_ id: UUID, kind: Fil.Kind = .pin, _ change: (inout Fil) -> Void) {
        guard let i = fils.firstIndex(where: { $0.id == id }), kind == .thread || !refusedInPrivate() else { return }
        for s in spaces.indices { spaces[s].layout.removeAll { $0 == id } }
        fils[i].kind = kind
        fils[i].isFavorite = false
        fils[i].folderID = nil
        fils[i].archived = false
        if kind == .pin, fils[i].homeURL == nil {
            fils[i].homeURL = sessions[id]?.webView.url ?? fils[i].currentURL
            fils[i].homeTitle = fils[i].title
        }
        change(&fils[i])
    }

    private func place(_ id: UUID, nextTo target: UUID?, after: Bool) {
        guard let i = fils.firstIndex(where: { $0.id == id }) else { return }
        let fil = fils.remove(at: i)
        guard let at = target.flatMap({ t in fils.firstIndex { $0.id == t } }) else {
            fils.insert(fil, at: after ? fils.endIndex : 0)
            return
        }
        fils.insert(fil, at: after ? at + 1 : at)
    }

    // MARK: Pins

    func select(_ id: UUID) {
        closeCouche()
        closeFrise()
        if showFils {
            closeFils(to: id)
        } else {
            activate(id)
        }
    }

    func pointer(_ inside: Bool, onFil id: UUID) {
        if inside { hoveredFilID = id } else if hoveredFilID == id { hoveredFilID = nil }
    }

    // The wheel button over a row: closes it, and a pin already closed leaves the sidebar, as its button does.
    func middleClick(_ id: UUID) {
        if let fil = fils.first(where: { $0.id == id }), fil.kind == .pin, !fil.isFavorite, !awake.contains(id) {
            unpin(id)
        } else {
            archive(id)
        }
    }

    func archive(_ id: UUID) {
        if let window = library.windows(including: self).first(where: { $0.activeID == id }) {
            window.closeActive()
            return
        }
        recordClose(id)
        withAnimation(Self.rowClose) {
            if let i = fils.firstIndex(where: { $0.id == id }), fils[i].kind == .thread { fils[i].archived = true }
        }
        recentlyClosed.append(id)
        rewindPin(id)
        save()
    }

    // Undone, a closed fil comes back where it was and opens, like the ⌘Z that reopened it before.
    private func recordClose(_ id: UUID) {
        guard sidebarStepStart == nil else { return }
        let before = sidebarSnapshot
        registerSidebarStep("Fermer l’onglet", undo: { store in
            store.apply(before)
            store.recentlyClosed.removeAll { $0 == id }
            store.activate(id)
        }, redo: { $0.archive(id) })
    }

    // MARK: Closing a whole space

    func closableFils(in spaceID: UUID) -> [UUID] {
        fils.filter { $0.spaceID == spaceID && !$0.isFavorite && !$0.archived }.map(\.id)
    }

    // Everything in the space goes, pins and folders too; the space stays. « Rouvrir » brings it all back, ⌘Z one fil at a time.
    func closeSpace(_ spaceID: UUID) {
        let ids = closableFils(in: spaceID)
        guard let s = spaces.firstIndex(where: { $0.id == spaceID }), !ids.isEmpty else { return }
        let layout = spaces[s].layout
        for window in library.windows(including: self) {
            window.splits[spaceID] = nil
            if let id = window.activeID, ids.contains(id) { window.activeID = nil }
        }
        for i in fils.indices where ids.contains(fils[i].id) { fils[i].archived = true }
        spaces[s].layout.removeAll { id in folders.contains { $0.id == id } }
        spaces[s].lastActiveID = nil
        ids.forEach(rewindPin)
        recentlyClosed += ids
        save()
        let step = sidebarStepStart == nil ? registerSidebarStep("Fermer l’espace", undo: { store in
            store.reopenSpace(spaceID, ids: ids, layout: layout)
            store.recentlyClosed.removeAll(where: ids.contains)
        }, redo: { $0.closeSpace(spaceID) }) : nil
        let name = spaces[s].name
        showToast(ids.count == 1 ? "L’onglet de \(name) est fermé." : "Les \(ids.count) onglets de \(name) sont fermés.",
                  actionTitle: "Rouvrir", for: .seconds(10)) { [weak self] in
            guard let self else { return }
            if let step { undoSidebarStep(step) { reopenSpace(spaceID, ids: ids, layout: layout) } } else { reopenSpace(spaceID, ids: ids, layout: layout) }
        }
    }

    func reopenSpace(_ spaceID: UUID, ids: [UUID], layout: [UUID]) {
        unarchive(ids)
        if let s = spaces.firstIndex(where: { $0.id == spaceID }) {
            let added = spaces[s].layout.filter { !layout.contains($0) }
            spaces[s].layout = layout.filter { id in folders.contains { $0.id == id } || fils.contains { $0.id == id } } + added
        }
        save()
    }

    // A pin reopened alone from a closed space brings its folder back with it.
    func revealFolder(of id: UUID) {
        guard let folderID = fils.first(where: { $0.id == id })?.folderID, let folder = folders.first(where: { $0.id == folderID }),
              let s = spaces.firstIndex(where: { $0.id == folder.spaceID }), !spaces[s].layout.contains(folderID) else { return }
        spaces[s].layout.append(folderID)
    }

    var canReopen: Bool {
        recentlyClosed.contains { id in fils.contains { $0.id == id } }
    }

    func reopenClosed() {
        while let id = recentlyClosed.popLast() {
            guard fils.contains(where: { $0.id == id }) else { continue }
            activate(id)
            return
        }
    }

    // ⌘Z in a page form undoes the typing; anywhere else it undoes the last sidebar action, or reopens the last closed fil.
    func reopenUnlessTyping(in webView: WKWebView, redo: Bool = false) {
        let js = "(() => { const e = document.activeElement; return !!e && (e.isContentEditable || /^(INPUT|TEXTAREA|SELECT)$/.test(e.tagName)); })()"
        webView.evaluateJavaScript(js, in: nil, in: .defaultClient) { [weak self] result in
            MainActor.assumeIsolated {
                if (try? result.get()) as? Bool == true {
                    NSApp.sendAction(Selector(redo ? "redo:" : "undo:"), to: nil, from: nil)
                } else if redo {
                    self?.redoSidebar()
                } else {
                    self?.undoSidebar()
                }
            }
        }
    }

    func rename(_ id: UUID, to title: String) {
        recordSidebar("Renommer") {
            guard let i = fils.firstIndex(where: { $0.id == id }) else { return }
            fils[i].title = title
            fils[i].renamed = true
            save()
        }
    }

    func selectItem(at index: Int) {
        let items = shownItems
        guard items.indices.contains(index) else { return }
        activate(items[index].id)
    }

    func togglePin(_ id: UUID? = nil) {
        recordSidebar(fils.first { $0.id == (id ?? activeID) }?.kind == .pin ? "Désépingler" : "Épingler") {
            if refusedInPrivate() { return }
            guard let id = id ?? activeID, let i = fils.firstIndex(where: { $0.id == id }) else { return }
            if fils[i].kind == .pin {
                unpin(id)
                return
            }
            fils[i].kind = .pin
            fils[i].homeURL = sessions[id]?.webView.url ?? fils[i].currentURL
            if let title = sessions[id]?.webView.title, !title.isEmpty { fils[i].title = title }
            fils[i].homeTitle = fils[i].title
            if let s = spaces.firstIndex(where: { $0.id == fils[i].spaceID }) { spaces[s].layout.append(id) }
            save()
            showToast("Épinglé : \(fils[i].title)")
        }
    }

    // A pin that is open goes on as a thread; one that is not just leaves the sidebar, and stays in the timeline.
    func unpin(_ id: UUID) {
        recordSidebar("Désépingler") {
            guard let i = fils.firstIndex(where: { $0.id == id }) else { return }
            let open = awake.contains(id)
            withAnimation(Self.rowClose) {
                fils[i].kind = .thread
                fils[i].folderID = nil
                fils[i].isFavorite = false
                fils[i].archived = !open
                for s in spaces.indices { spaces[s].layout.removeAll { $0 == id } }
            }
            if !open { recentlyClosed.append(id) }
            save()
            showToast(open ? "« \(fils[i].title) » redevient un onglet." : "« \(fils[i].title) » n’est plus épinglé.")
        }
    }

    func toggleFavorite(_ id: UUID) {
        recordSidebar("Favori") {
            if refusedInPrivate() { return }
            guard let i = fils.firstIndex(where: { $0.id == id }) else { return }
            let home = fils[i].inEverySpace ? activeSpaceID : fils[i].spaceID ?? activeSpaceID
            fils[i].isFavorite.toggle()
            fils[i].everywhere = false
            if fils[i].isFavorite {
                fils[i].spaceID = home
                if fils[i].kind == .thread {
                    fils[i].kind = .pin
                    if fils[i].homeURL == nil { (fils[i].homeURL, fils[i].homeTitle) = (fils[i].currentURL, fils[i].title) }
                }
                for s in spaces.indices { spaces[s].layout.removeAll { $0 == id } }
                fils[i].folderID = nil
            } else if let s = spaces.firstIndex(where: { $0.id == home }) {
                fils[i].spaceID = spaces[s].id
                spaces[s].layout.append(id)
            }
            save()
        }
    }

    // Off, the favorite belongs to the space you are in.
    func toggleEverywhere(_ id: UUID) {
        recordSidebar("Favori") {
            guard let i = fils.firstIndex(where: { $0.id == id }), fils[i].isFavorite else { return }
            let profile = profile(of: id)
            fils[i].everywhere.toggle()
            if !fils[i].everywhere { fils[i].spaceID = activeSpaceID }
            if self.profile(of: id) != profile {
                sleep(id)
                forgetWakeState(id)
            }
            save()
        }
    }

    func resetPin(_ id: UUID) {
        guard let fil = fils.first(where: { $0.id == id }), let home = fil.homeURL else { return }
        activate(id)
        session(for: id).load(home)
    }

    func replacePinnedURL(_ id: UUID) {
        guard let i = fils.firstIndex(where: { $0.id == id }), fils[i].kind == .pin,
              let url = sessions[id]?.webView.url ?? fils[i].currentURL else { return }
        fils[i].homeURL = url
        fils[i].homeTitle = sessions[id]?.webView.title.flatMap { $0.isEmpty ? nil : $0 } ?? fils[i].title
        save()
        showToast("Adresse épinglée remplacée")
    }

    // Closed by the user, a pin goes back to the page it keeps, with no history to come back to.
    func rewindPin(_ id: UUID) {
        sleep(id)
        guard let i = fils.firstIndex(where: { $0.id == id }), fils[i].kind == .pin, let home = fils[i].homeURL else { return }
        forgetWakeState(id)
        fils[i].currentURL = home
        if !fils[i].renamed && fils[i].sourceKey == nil { fils[i].title = pinnedTitle(of: fils[i]) }
        snapshots[id] = nil
        try? FileManager.default.removeItem(at: snapshotURL(id))
    }

    // Pins saved before homeTitle existed: the title last seen on the pinned page, or its host.
    func pinnedTitle(of fil: Fil) -> String {
        if let title = fil.homeTitle, !title.isEmpty { return title }
        guard let home = fil.homeURL else { return fil.title }
        let key = homeKey(home)
        if let visit = fil.visits.last(where: { homeKey($0.url) == key && !$0.title.isEmpty }) { return visit.title }
        if let entry = history.last(where: { $0.filID == fil.id && homeKey($0.url) == key && !$0.title.isEmpty }) { return entry.title }
        if fil.currentURL.map(homeKey) == key { return fil.title }
        return home.host() ?? fil.title
    }

    func toggleFolder(_ id: UUID) {
        guard let i = folders.firstIndex(where: { $0.id == id }) else { return }
        withAnimation(.snappy(duration: 0.25)) { folders[i].isOpen.toggle() }
        if folders[i].isOpen && folders[i].source != nil { refreshLiveFolderIfStale(id) }
        save()
    }

    func renameFolder(_ id: UUID, to name: String) {
        recordSidebar("Renommer le dossier") {
            guard let i = folders.firstIndex(where: { $0.id == id }), !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
            folders[i].name = name
            save()
        }
    }

    // In sidebar order, without the folders a closed space put away.
    func folders(in spaceID: UUID?) -> [Folder] {
        spaces.first { $0.id == spaceID ?? activeSpaceID }?.layout.compactMap { id in folders.first { $0.id == id } } ?? []
    }

    func newFolder(_ name: String, holding id: UUID) {
        if refusedInPrivate() { return }
        guard let fil = fils.first(where: { $0.id == id }), !name.trimmingCharacters(in: .whitespaces).isEmpty,
              let s = spaces.firstIndex(where: { $0.id == fil.spaceID ?? activeSpaceID }) else { return }
        recordSidebar("Nouveau dossier") {
            let folder = Folder(name: name, spaceID: spaces[s].id)
            withAnimation(.snappy(duration: 0.22)) {
                folders.append(folder)
                spaces[s].layout.append(folder.id)
                moveFil(id, intoFolder: folder.id)
            }
        }
    }

    // Its pins stay, where it was.
    func deleteFolder(_ id: UUID) {
        recordSidebar("Supprimer le dossier") {
            guard let folder = folders.first(where: { $0.id == id }) else { return }
            if folder.source != nil { stopFeeding(id) }
            let pins = fils.filter { $0.folderID == id }.map(\.id)
            withAnimation(.snappy(duration: 0.22)) {
                for i in fils.indices where fils[i].folderID == id { fils[i].folderID = nil }
                if let s = spaces.firstIndex(where: { $0.id == folder.spaceID }) {
                    let at = spaces[s].layout.firstIndex(of: id) ?? spaces[s].layout.endIndex
                    spaces[s].layout.removeAll { $0 == id }
                    spaces[s].layout.insert(contentsOf: pins, at: at)
                }
                folders.removeAll { $0.id == id }
            }
            save()
        }
    }

    // To another space: a pin goes to the end of its pins, a thread to the top of its fils, a favorite stays one there.
    func move(_ id: UUID, toSpace spaceID: UUID) {
        recordSidebar("Changer d’espace") {
            guard let i = fils.firstIndex(where: { $0.id == id }), spaces.contains(where: { $0.id == spaceID }),
                  fils[i].spaceID != spaceID || fils[i].inEverySpace else { return }
            let from = (space: fils[i].spaceID, profile: profile(of: id))
            for s in spaces.indices { spaces[s].layout.removeAll { $0 == id } }
            fils[i].spaceID = spaceID
            fils[i].folderID = nil
            fils[i].everywhere = false
            if fils[i].kind == .pin, let s = spaces.firstIndex(where: { $0.id == spaceID }) {
                if !fils[i].isFavorite { spaces[s].layout.append(id) }
            } else {
                fils.insert(fils.remove(at: i), at: 0)
            }
            if from.space == spaceID { save() }
            arrived(id, from: from.space, profile: from.profile)
        }
    }

    // After a fil changed space, by the menu or by dropping it there: the windows that showed it and its page follow.
    func arrived(_ id: UUID, from oldSpace: UUID?, profile oldProfile: UUID?) {
        guard let fil = fils.first(where: { $0.id == id }), fil.spaceID != oldSpace,
              let space = spaces.first(where: { $0.id == fil.spaceID }) else { return }
        // Another profile keeps other cookies: the page reloads in it.
        if profile(of: id) != oldProfile {
            sleep(id)
            forgetWakeState(id)
        }
        for window in library.windows(including: self) where window.activeID == id && window.activeSpaceID != space.id {
            if let next = window.fallback(excluding: window.onScreen) { window.activate(next) } else { window.activeID = nil }
        }
        save()
        showToast("Déplacé vers \(space.emoji.map { "\($0) " } ?? "")\(space.name)")
    }

    // ⌘W: a thread is archived (still reachable from the timeline), a pin goes back to sleep.
    static let rowClose = Animation.snappy(duration: 0.22)

    func closeActive() {
        guard let id = activeID, let i = fils.firstIndex(where: { $0.id == id }) else { return }
        recordClose(id)
        let partner = splitPartner?.filID
        let previous = partner ?? lastUsedFil(besides: id)
        split = nil
        if fils[i].kind == .thread {
            withAnimation(Self.rowClose) { fils[i].archived = true }
            showToast("Onglet fermé. ⌘Z pour le rouvrir.")
        }
        recentlyClosed.append(id)
        rewindPin(id)
        if let previous {
            activate(previous)
        } else {
            activeID = nil
            save()
        }
    }

    func lastUsedFil(besides id: UUID) -> UUID? {
        let candidates = Set(spaceItems.map(\.id))
        return lastUsed
            .filter { entry in entry.key != id && awake.contains(entry.key) && candidates.contains(entry.key) }
            .max { $0.value < $1.value }?.key
    }

    // MARK: Page tools

    func zoom(_ step: CGFloat?) {
        guard let webView = activeSession?.webView else { return }
        webView.pageZoom = step.map { min(max(webView.pageZoom + $0, 0.5), 3) } ?? 1
        showToast("Zoom \(Int((webView.pageZoom * 100).rounded())) %")
    }

    func copyURL(_ id: UUID? = nil) {
        guard let id = id ?? activeID, let fil = fils.first(where: { $0.id == id }),
              let url = sessions[id]?.webView.url ?? fil.currentURL ?? fil.homeURL else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.absoluteString, forType: .string)
        showToast("Lien copié")
    }

    var findShown: Bool { findVisible && navigatedSession != nil && !showFils && !showFrise }

    // ⌘F never closes the bar: pressed again, it takes the focus back and selects the query.
    // Over the fils, the frise or an empty fil it shows nothing, so it must not leave the bar marked open.
    func openFind() {
        guard navigatedSession != nil, !showFils, !showFrise else { return }
        if !findVisible { withAnimation(.snappy(duration: 0.25)) { findVisible = true } }
        findFocusRequest += 1
    }

    func closeFind() {
        guard findVisible else { return }
        if let page = navigatedSession?.webView, let window = page.window,
           (window.firstResponder as? NSTextView)?.delegate is FindField.Field {
            window.makeFirstResponder(page)
        }
        withAnimation(.snappy(duration: 0.25)) { findVisible = false }
        findNoMatch = false
    }

    func find(backwards: Bool = false, fromCurrent: Bool = false) {
        if let s = navigatedSession, let page = s.reader {
            return findInReader(s, page, backwards: backwards, fromCurrent: fromCurrent)
        }
        guard let webView = navigatedSession?.webView, !findQuery.isEmpty else { return }
        let configuration = WKFindConfiguration()
        configuration.backwards = backwards
        configuration.wraps = true
        Task {
            let result = try? await webView.find(findQuery, configuration: configuration)
            findNoMatch = !(result?.matchFound ?? false)
        }
    }

    private func findInReader(_ s: FilSession, _ page: ReaderPage, backwards: Bool, fromCurrent: Bool) {
        let hits = findQuery.isEmpty ? [] : page.blocks.indices.filter { page.blocks[$0].contains(findQuery) }
        findNoMatch = !findQuery.isEmpty && hits.isEmpty
        guard !hits.isEmpty else { s.readerHit = nil; return }
        let current = s.readerHit.map { fromCurrent ? $0 - 1 : $0 }
        s.readerHit = backwards
            ? hits.last { $0 < (current ?? .max) } ?? hits.last
            : hits.first { $0 > (current ?? -1) } ?? hits.first
    }
}
