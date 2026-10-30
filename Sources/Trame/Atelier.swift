import AppKit
import SwiftUI

extension Color {
    static let raised = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 1, alpha: 0.13) : .white
    })
}

// The one selection style of the app: a white chip lifted off the chrome, like a Safari tab.
struct Raised: ViewModifier {
    let on: Bool
    var hover = false
    var radius: CGFloat = 7

    func body(content: Content) -> some View {
        content.background {
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            if on {
                shape.fill(Color.raised)
                    .shadow(color: .black.opacity(0.1), radius: 1.5, y: 1)
                    .overlay(shape.strokeBorder(.primary.opacity(0.06), lineWidth: 0.5))
            } else if hover {
                shape.fill(.primary.opacity(0.05))
            }
        }
    }
}

extension View {
    func raised(_ on: Bool, hover: Bool = false, radius: CGFloat = 7) -> some View {
        modifier(Raised(on: on, hover: hover, radius: radius))
    }
}

struct Badge: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(.primary.opacity(0.05), in: .rect(cornerRadius: 5))
    }
}
