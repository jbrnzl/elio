import AppKit
import SwiftUI
import Testing
import WebKit
@testable import Elio

// Each space's list is an AppKit scroll view: the sidebar's clip does not hold it in, so its slide must not reach the page.
@MainActor
struct SpaceSlideTests {
    @Test(arguments: [false, true])
    func switchingSpacesKeepsTheListsOffThePage(forward: Bool) async throws {
        let store = Store(folder: FileManager.default.temporaryDirectory.appending(path: "ElioTests-missing-\(UUID().uuidString)"), live: false)
        store.sidebarPinned = true
        store.barPlace = .page
        let a = Space(name: "A", emoji: "🪐"), b = Space(name: "B", emoji: "🌿")
        store.spaces = [a, b]
        store.fils = (0..<6).map { Fil(title: "A\($0)", currentURL: nil, spaceID: a.id) } + (0..<6).map { Fil(title: "B\($0)", currentURL: nil, spaceID: b.id) }
        store.activeSpaceID = forward ? a.id : b.id
        store.library.register(store)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 700),
                              styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: RootView().environment(store))
        window.contentView = host
        func lists() -> [NSRect] {
            func walk(_ view: NSView) -> [NSRect] {
                (view is NSScrollView ? [view.convert(view.bounds, to: host)] : []) + view.subviews.flatMap(walk)
            }
            return walk(host)
        }
        for _ in 0..<4 { host.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(100)) }
        let resting = try #require(lists().first)

        store.switchSpace(to: forward ? b.id : a.id)
        var widest = resting.maxX
        for _ in 0..<15 {
            host.layoutSubtreeIfNeeded()
            widest = max(widest, lists().map(\.maxX).max() ?? 0)
            try await Task.sleep(for: .milliseconds(80))
        }
        #expect(widest <= resting.maxX + 16)
        for _ in 0..<40 where lists() != [resting] {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(lists() == [resting])
    }
}
