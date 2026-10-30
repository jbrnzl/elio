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

// Small icon buttons get a comfortable hit area and a soft hover, like the space switcher.
struct IconButtonStyle: ButtonStyle {
    var width: CGFloat = 28
    var height: CGFloat = 24

    func makeBody(configuration: Configuration) -> some View {
        IconButtonBody(configuration: configuration, width: width, height: height)
    }
}

// Full-width sidebar rows that act as buttons light up on hover like the fil rows.
struct RowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { RowButtonBody(configuration: configuration) }
}

private struct RowButtonBody: View {
    let configuration: ButtonStyleConfiguration
    @State private var hover = false

    var body: some View {
        configuration.label
            .raised(configuration.isPressed, hover: hover)
            .onHover { hover = $0 }
    }
}

private struct IconButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let width: CGFloat
    let height: CGFloat
    @Environment(\.isEnabled) private var enabled
    @State private var hover = false

    var body: some View {
        configuration.label
            .opacity(enabled ? 1 : 0.35)
            .frame(width: width, height: height)
            .contentShape(.rect)
            .background(.primary.opacity(configuration.isPressed ? 0.12 : hover ? (enabled ? 0.07 : 0.035) : 0),
                        in: .rect(cornerRadius: 7, style: .continuous))
            .onHover { hover = $0 }
            .animation(.easeOut(duration: 0.12), value: hover)
            .animation(.easeOut(duration: 0.15), value: enabled)
    }
}
