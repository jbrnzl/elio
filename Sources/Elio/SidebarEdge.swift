import AppKit

// What the pointer, in screen coordinates, does to the sidebar the left edge of the window reveals.
enum SidebarEdge {
    enum Action: Equatable { case reveal, revealAfterDwell, hide, keep }

    static let zone: CGFloat = 6
    static let dwell: Duration = .milliseconds(150)

    static func action(pointer: CGPoint, window: CGRect, screens: [CGRect], sidebarWidth: CGFloat, revealed: Bool) -> Action {
        let inside = pointer.x >= window.minX && pointer.x <= window.maxX && pointer.y >= window.minY && pointer.y <= window.maxY
        guard inside else { return .hide }
        let x = pointer.x - window.minX
        if x < zone {
            if revealed { return .keep }
            // Where the pointer can go on past the edge, touching it may only be the way out.
            let beyond = CGPoint(x: window.minX - 1, y: pointer.y)
            return screens.contains { $0.contains(beyond) } ? .revealAfterDwell : .reveal
        }
        return x > sidebarWidth + 36 ? .hide : .keep
    }
}

extension Store {
    func trackSidebarEdge(_ pointer: CGPoint, revealing: Bool = true) {
        guard revealing || pointerAtLeftEdge || sidebarHovered else { return }
        let action = sidebarEdgeAction(pointer)
        if action != .revealAfterDwell { edgeDwell?.cancel(); edgeDwell = nil }
        switch action {
        case .reveal where revealing: revealSidebarAtEdge()
        case .revealAfterDwell where revealing && edgeDwell == nil:
            edgeDwell = Task { [weak self] in
                try? await Task.sleep(for: SidebarEdge.dwell)
                guard let self, !Task.isCancelled else { return }
                self.edgeDwell = nil
                if [.reveal, .revealAfterDwell].contains(self.sidebarEdgeAction(NSEvent.mouseLocation)) { self.revealSidebarAtEdge() }
            }
        case .hide: leaveSidebarEdge()
        default: break
        }
    }

    func leaveSidebarEdge() {
        edgeDwell?.cancel()
        edgeDwell = nil
        if pointerAtLeftEdge { pointerAtLeftEdge = false }
        if sidebarHovered { sidebarHovered = false }
    }

    private func sidebarEdgeAction(_ pointer: CGPoint) -> SidebarEdge.Action {
        guard let window, window.isVisible else { return .keep }
        return SidebarEdge.action(pointer: pointer, window: window.frame, screens: NSScreen.screens.map(\.frame),
                                  sidebarWidth: sidebarWidth, revealed: pointerAtLeftEdge)
    }

    private func revealSidebarAtEdge() {
        guard !pointerAtLeftEdge else { return }
        pointerAtLeftEdge = true
        onboard(.sidebarRevealed)
    }
}
