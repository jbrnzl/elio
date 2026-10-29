import AppKit
import SwiftUI
import WebKit

struct WebContainer: NSViewRepresentable {
    let webView: WKWebView

    func makeNSView(context: Context) -> WKWebView { webView }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}

struct WindowDragArea: NSViewRepresentable {
    final class DragView: NSView {
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                window?.performZoom(nil)
            } else {
                window?.performDrag(with: event)
            }
        }
    }

    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

@MainActor
final class EventMonitor {
    private var tokens: [Any] = []

    func install(_ store: Store) {
        guard tokens.isEmpty else { return }
        if let keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak store] event in
            let code = event.keyCode
            let consumed = MainActor.assumeIsolated { () -> Bool in
                guard let store else { return false }
                if store.coucheVisible {
                    switch code {
                    case 126: store.moveSelection(-1)
                    case 125: store.moveSelection(1)
                    case 53: store.closeCouche()
                    default: return false
                    }
                    return true
                }
                if store.showFils && code == 53 {
                    store.closeFils(to: store.activeID)
                    return true
                }
                return false
            }
            return consumed ? nil : event
        }) {
            tokens.append(keys)
        }
        if let pinch = NSEvent.addLocalMonitorForEvents(matching: .magnify, handler: { [weak store] event in
            let phase = event.phase
            let delta = event.magnification
            MainActor.assumeIsolated {
                guard let store else { return }
                if phase == .began {
                    store.pinch = 0
                    store.pinchHandled = false
                }
                store.pinch += delta
                guard !store.pinchHandled else { return }
                if store.pinch < -0.25 && !store.showFils {
                    store.pinchHandled = true
                    store.openFils()
                } else if store.pinch > 0.25 && store.showFils {
                    store.pinchHandled = true
                    store.closeFils(to: store.activeID)
                }
            }
            return event
        }) {
            tokens.append(pinch)
        }
    }
}
