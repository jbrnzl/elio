import AppKit
import SwiftUI

// Opened from the space's button at the bottom of the sidebar: windows, then spaces, then the rest.
struct SidebarMenu: View {
    @Environment(Store.self) private var store
    @Environment(\.openSettings) private var openSettings

    static let rowHeight: CGFloat = 34
    static let radius: CGFloat = 18

    static func width(in sidebar: CGFloat) -> CGFloat { min(222, sidebar - 2 * sidebarEdge) }

    var body: some View {
        VStack(spacing: 0) {
            row("Nouvelle fenêtre", icon: "macwindow") { WindowOpener.open("main") }
            row("Nouvelle fenêtre privée", icon: "eyeglasses") { WindowOpener.open("private") }
            separator
            ForEach(store.spaces) { space in
                SidebarMenuRow(title: space.name, checked: space.id == store.activeSpaceID) {
                    Text(space.emoji ?? String(space.name.prefix(1)))
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 22, height: 22)
                        .background(SidebarGlass(shape: .circle, tint: space.tint))
                } action: {
                    store.sidebarMenuOpen = false
                    store.switchSpace(to: space.id)
                }
                .contextMenu { SpaceMenu(space: space, showsGeneral: false) }
            }
            row("Nouvel espace", icon: "plus") { store.newSpace() }
            separator
            row("Frise du temps", icon: "clock.arrow.circlepath") { store.openFrise() }
            row("Extensions", icon: "puzzlepiece.extension") { store.extensions.showManager() }
            row("Nouveautés", icon: "newspaper") { store.whatsNewShown = true }
            row("Un bug, une idée ?", icon: "bubble.left") { store.feedback = .bug }
            row("Réglages", icon: "gearshape") { openSettings() }
        }
        .padding(.vertical, 5)
        .frame(width: Self.width(in: store.sidebarWidth))
        .glassEffect(.regular, in: .rect(cornerRadius: Self.radius))
        .shadow(color: .black.opacity(0.28), radius: 18, y: 8)
        .background(OutsideClicks { store.sidebarMenuOpen = false })
    }

    private var separator: some View {
        Rectangle()
            .fill(.primary.opacity(0.1))
            .frame(height: 1)
            .padding(.horizontal, 14)
            .padding(.vertical, 5.5)
    }

    private func row(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        SidebarMenuRow(title: title) {
            Image(systemName: icon).font(.system(size: 15))
        } action: {
            store.sidebarMenuOpen = false
            action()
        }
    }
}

private struct SidebarMenuRow<Icon: View>: View {
    let title: String
    var checked = false
    @ViewBuilder let icon: Icon
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 0) {
                icon.frame(width: 40)
                Text(title).lineLimit(1)
                Spacer(minLength: 8)
                if checked {
                    Image(systemName: "checkmark")
                        .font(.system(size: 13, weight: .medium))
                        .frame(width: 44)
                }
            }
            .font(.system(size: 13))
            .foregroundStyle(.primary.opacity(0.92))
            .frame(height: SidebarMenu.rowHeight)
            .background(.primary.opacity(hover ? 0.1 : 0), in: .rect(cornerRadius: 10, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 5)
        .onHover { hover = $0 }
    }
}

// A click anywhere else in the window closes the menu, and still does what it was meant to do.
private struct OutsideClicks: NSViewRepresentable {
    let close: () -> Void

    final class Watcher: ClickThroughView {
        var close: (() -> Void)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
                MainActor.assumeIsolated {
                    guard let self, event.window !== self.window || !self.convert(self.bounds, to: nil).contains(event.locationInWindow) else { return }
                    // After the click itself: on its own button, the menu closes once instead of closing then opening again.
                    DispatchQueue.main.async { self.close?() }
                }
                return event
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }

    func makeNSView(context: Context) -> Watcher { Watcher() }
    func updateNSView(_ watcher: Watcher, context: Context) { watcher.close = close }
    static func dismantleNSView(_ watcher: Watcher, coordinator: ()) { watcher.stop() }
}
