import AppKit
import SwiftUI

// Where each fil sits in the sidebar, and how the sidebar is laid out: never the pages, their history or their visits.
struct SidebarSnapshot: Equatable {
    struct Place: Equatable {
        var kind: Fil.Kind
        var isFavorite: Bool
        var everywhere: Bool
        var spaceID: UUID?
        var folderID: UUID?
        var archived: Bool
        var homeURL: URL?
        var homeTitle: String?
        var title: String
        var renamed: Bool
    }

    var order: [UUID]
    var places: [UUID: Place]
    var spaces: [Space]
    var folders: [Folder]
}

@MainActor
extension Store {
    var sidebarSnapshot: SidebarSnapshot {
        SidebarSnapshot(
            order: fils.map(\.id),
            places: Dictionary(uniqueKeysWithValues: fils.map { fil in
                (fil.id, .init(kind: fil.kind, isFavorite: fil.isFavorite, everywhere: fil.everywhere, spaceID: fil.spaceID, folderID: fil.folderID, archived: fil.archived,
                               homeURL: fil.homeURL, homeTitle: fil.homeTitle, title: fil.title, renamed: fil.renamed))
            }),
            spaces: spaces, folders: folders)
    }

    // Fils deleted since are skipped; fils, spaces and folders added since stay, after the restored ones.
    // `from` is the other end of the step: a folder only it holds was made by the step, and goes with it.
    func apply(_ snapshot: SidebarSnapshot, from: SidebarSnapshot? = nil) {
        let rank = Dictionary(uniqueKeysWithValues: snapshot.order.enumerated().map { ($1, $0) })
        var restored = fils
        for i in restored.indices {
            guard let place = snapshot.places[restored[i].id] else { continue }
            restored[i].kind = place.kind
            restored[i].isFavorite = place.isFavorite
            restored[i].everywhere = place.everywhere
            restored[i].spaceID = place.spaceID
            restored[i].folderID = place.folderID
            restored[i].archived = place.archived
            restored[i].homeURL = place.homeURL
            restored[i].homeTitle = place.homeTitle
            restored[i].title = place.title
            restored[i].renamed = place.renamed
        }
        let profiles = Dictionary(uniqueKeysWithValues: fils.map { ($0.id, profile(of: $0.id)) })
        let known = restored.filter { rank[$0.id] != nil }.sorted { rank[$0.id]! < rank[$1.id]! }
        let current = spaces
        withAnimation(.snappy(duration: 0.22)) {
            fils = known + restored.filter { rank[$0.id] == nil }
            spaces = snapshot.spaces.map { space in
                var space = space
                space.lastActiveID = current.first { $0.id == space.id }?.lastActiveID
                return space
            } + current.filter { space in !snapshot.spaces.contains { $0.id == space.id } }
            folders = snapshot.folders + folders.filter { folder in !(snapshot.folders + (from?.folders ?? [])).contains { $0.id == folder.id } }
        }
        // Back in a space with another profile, a page reloads with that profile's cookies, as when it was moved there.
        for fil in fils where profiles[fil.id].map({ $0 != profile(of: fil.id) }) == true {
            sleep(fil.id)
            forgetWakeState(fil.id)
        }
        for window in library.windows(including: self) {
            guard let id = window.activeID else { continue }
            if let fil = fils.first(where: { $0.id == id }), !fil.archived,
               fil.inEverySpace || fil.spaceID == nil || fil.spaceID == window.activeSpaceID { continue }
            window.activeID = nil
            if let next = window.fallback(excluding: window.onScreen) { window.activate(next) }
        }
        save()
    }

    // One undo step for whatever `change` does to the sidebar; the actions it calls in turn are not recorded again.
    func recordSidebar(_ name: String, _ change: () -> Void) {
        guard sidebarStepStart == nil else { return change() }
        beginSidebarStep()
        change()
        endSidebarStep(name)
    }

    func beginSidebarStep() {
        if sidebarStepStart == nil { sidebarStepStart = sidebarSnapshot }
    }

    func endSidebarStep(_ name: String) {
        guard let before = sidebarStepStart else { return }
        sidebarStepStart = nil
        let after = sidebarSnapshot
        guard before != after else { return }
        registerSidebarStep(name, undo: { $0.apply(before, from: after) }, redo: { $0.apply(after, from: before) })
    }

    // Undoing registers the redo, and the other way round, so ⌘Z and ⌘⇧Z walk the same steps.
    @discardableResult
    func registerSidebarStep(_ name: String, undo: @escaping @MainActor (Store) -> Void, redo: @escaping @MainActor (Store) -> Void) -> UUID {
        let step = UUID()
        let grouping = !sidebarUndo.isUndoing && !sidebarUndo.isRedoing
        if grouping { sidebarUndo.beginUndoGrouping() }
        defer { if grouping { sidebarUndo.endUndoGrouping() } }
        sidebarUndo.registerUndo(withTarget: self) { store in
            MainActor.assumeIsolated {
                store.topSidebarStep = nil
                store.unrecorded { undo(store) }
                store.registerSidebarStep(name, undo: redo, redo: undo)
                store.topSidebarStep = nil
            }
        }
        sidebarUndo.setActionName(name)
        topSidebarStep = step
        return step
    }

    // A toast's own « Rouvrir » or « Annuler » goes through the undo stack while its step is the last one.
    func undoSidebarStep(_ step: UUID, otherwise: () -> Void) {
        if topSidebarStep == step, sidebarUndo.canUndo { undoSidebar() } else { otherwise() }
    }

    func unrecorded(_ change: () -> Void) {
        let held = sidebarStepStart
        sidebarStepStart = sidebarSnapshot
        change()
        sidebarStepStart = held
    }

    var canUndoSidebar: Bool { sidebarUndo.canUndo || canReopen }

    func undoSidebar() {
        guard sidebarUndo.canUndo else { return reopenClosed() }
        let name = sidebarUndo.undoActionName
        sidebarUndo.undo()
        showToast("Annulé : \(name)")
    }

    func redoSidebar() {
        guard sidebarUndo.canRedo else { return }
        let name = sidebarUndo.redoActionName
        sidebarUndo.redo()
        showToast("Rétabli : \(name)")
    }
}
