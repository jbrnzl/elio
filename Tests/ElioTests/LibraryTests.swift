import AppKit
import Foundation
import Testing
import WebKit
@testable import Elio

@MainActor
struct LibraryTests {
    private func library() -> Library {
        Library(folder: FileManager.default.temporaryDirectory.appending(path: "ElioTests-missing-\(UUID().uuidString)"))
    }

    @Test func windowsShareFilsButNotTheActiveOne() {
        let library = library()
        let a = Store(library: library, live: false)
        let b = Store(library: library, live: false)
        let first = Fil(title: "Un", currentURL: URL(string: "https://example.com/1"))
        let second = Fil(title: "Deux", currentURL: URL(string: "https://example.com/2"))
        a.fils = [first, second]
        a.activeID = first.id
        b.activeID = second.id
        #expect(b.fils.map(\.id) == [first.id, second.id])
        #expect(a.activeID == first.id)
        #expect(b.activeID == second.id)
    }

    // In the background or hidden no window is key or main: the window used last takes the link.
    @Test func theWindowUsedLastTakesWhatHasNoWindowWhileElioIsInTheBackground() {
        let library = library()
        let a = Store(library: library, live: false), b = Store(library: library, live: false)
        library.register(a)
        library.register(b)
        let first = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        let second = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        a.window = first
        b.window = second
        #expect(library.frontWindow === a)

        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: second)
        #expect(library.frontWindow === b)

        let elsewhere = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: elsewhere)
        #expect(library.frontWindow === b)

        library.unregister(b)
        #expect(library.frontWindow === a)
    }

    private func twoWindows() -> (Store, Store, Fil, Fil) {
        let library = library()
        let a = Store(library: library, live: false), b = Store(library: library, live: false)
        library.register(a)
        library.register(b)
        let space = Space(name: "Perso")
        let first = Fil(title: "Un", currentURL: URL(string: "about:blank"), spaceID: space.id)
        let second = Fil(title: "Deux", currentURL: URL(string: "about:blank"), spaceID: space.id)
        a.spaces = [space]
        a.fils = [first, second]
        a.activeSpaceID = space.id
        b.activeSpaceID = space.id
        // Ready-made pages, so nothing reaches the keychain the real configuration uses.
        for fil in [first, second] { a.sessions[fil.id] = FilSession(filID: fil.id, configuration: WKWebViewConfiguration()) }
        a.awake = [first.id, second.id]
        a.activate(second.id)
        a.activate(first.id)
        return (a, b, first, second)
    }

    @Test func showingAFilTakesItFromTheOtherWindow() {
        let (a, b, first, second) = twoWindows()
        b.activate(first.id)
        #expect(b.activeID == first.id)
        #expect(a.activeID == second.id)
        #expect(a.toast?.actionTitle == "Ramener")
        #expect(a.onScreen == [first.id, second.id])
    }

    @Test func closingAFilShownInTheOtherWindowClosesItThere() {
        let (a, b, first, second) = twoWindows()
        b.archive(first.id)
        #expect(a.activeID == second.id)
        #expect(a.fils.first { $0.id == first.id }?.archived == true)
        #expect(b.activeID == nil)
    }

    @Test func otherWindowsComeBackAfterRelaunch() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ElioTests-windows-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = Library(folder: folder)
        let a = Store(library: library, live: false), b = Store(library: library, live: false)
        library.register(a)
        library.register(b)
        let space = Space(name: "Perso")
        let first = Fil(title: "Un", currentURL: nil, spaceID: space.id), second = Fil(title: "Deux", currentURL: nil, spaceID: space.id)
        a.spaces = [space]
        a.fils = [first, second]
        a.activeSpaceID = space.id
        a.activeID = first.id
        b.activeSpaceID = space.id
        b.activeID = second.id
        a.saveNow()

        let relaunched = Store(folder: folder, live: false)
        relaunched.load()
        #expect(relaunched.activeID == first.id)
        #expect(relaunched.library.restoringWindows.map(\.activeID) == [second.id])
        #expect(relaunched.library.restoringWindows.map(\.activeSpaceID) == [space.id])
    }

    @Test func extensionsSeeEachTabInTheWindowShowingIt() {
        let (a, b, first, second) = twoWindows()
        b.activate(first.id)
        let extensions = WebExtensions(persistent: false)
        extensions.library = a.library
        let firstTab = extensions.tab(for: a.sessions[first.id]!), secondTab = extensions.tab(for: a.sessions[second.id]!)
        #expect(extensions.window(of: firstTab) === extensions.window(for: b))
        #expect(extensions.window(of: secondTab) === extensions.window(for: a))
    }

    @Test func aWindowLosingItsOnlyFilFallsBackToAnotherOfItsSpace() {
        let (a, b, first, second) = twoWindows()
        let third = Fil(title: "Trois", currentURL: URL(string: "about:blank"), spaceID: a.activeSpaceID)
        a.fils.append(third)
        a.sessions[third.id] = FilSession(filID: third.id, configuration: WKWebViewConfiguration())
        a.lastUsed[second.id] = nil
        a.lastUsed[third.id] = .now
        b.activate(first.id)
        #expect(a.activeID == third.id)
        #expect(a.toast?.actionTitle == "Ramener")
    }

    @Test func aWindowWithNothingElseInItsSpaceGoesEmpty() {
        let (a, b, first, second) = twoWindows()
        a.fils.removeAll { $0.id == second.id }
        b.activate(first.id)
        #expect(a.activeID == nil)
        #expect(a.toast?.actionTitle == "Ramener")
    }

    @Test func extensionsHearOfATabChangingWindow() {
        let (a, b, first, _) = twoWindows()
        let extensions = a.library.extensions
        extensions.library = a.library
        let tab = extensions.tab(for: a.sessions[first.id]!)
        #expect(extensions.window(of: tab) === extensions.window(for: a))
        #expect(extensions.moving(first.id) != nil)
        b.activate(first.id)
        #expect(extensions.window(of: tab) === extensions.window(for: b))
        #expect(extensions.index(of: tab) == 0)
    }
}
