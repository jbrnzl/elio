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
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content.background {
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            if on, scheme == .dark {
                GlassPane(radius: radius)
            } else if on {
                shape.fill(Color.raised)
                    .shadow(color: .black.opacity(0.1), radius: 1.5, y: 1)
                    .overlay(shape.strokeBorder(.primary.opacity(0.06), lineWidth: 0.5))
            } else if hover {
                shape.fill(.primary.opacity(0.05))
            }
        }
    }
}

// The selection on dark glass: a flat clear pane, lit along its top and bottom edges and not on its sides.
struct GlassPane: View {
    var radius: CGFloat
    var tint: Color?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let edges = { (color: Color, line: CGFloat) in
            shape.strokeBorder(LinearGradient(stops: [.init(color: color, location: 0), .init(color: .clear, location: 0.3),
                                                      .init(color: .clear, location: 0.7), .init(color: color, location: 1)],
                                              startPoint: .top, endPoint: .bottom), lineWidth: line)
        }
        shape.fill(.white.opacity(0.135))
            .overlay { if let tint { shape.fill(tint.opacity(0.16)) } }
            .overlay {
                ZStack {
                    edges(.white.opacity(0.05), 3)
                    edges(.white.opacity(0.23), 1)
                }
                // The light dies out before the corners.
                .mask {
                    HStack(spacing: 0) {
                        LinearGradient(colors: [.clear, .white], startPoint: .leading, endPoint: .trailing).frame(width: 22)
                        Color.white
                        LinearGradient(colors: [.white, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 22)
                    }
                }
            }
            .background {
                shape.inset(by: -0.5)
                    .stroke(LinearGradient(stops: [.init(color: .clear, location: 0.15), .init(color: .black.opacity(0.14), location: 0.5),
                                                   .init(color: .clear, location: 0.85)], startPoint: .top, endPoint: .bottom), lineWidth: 1)
            }
    }
}

// Icons the system has no symbol for, drawn as lines in a box of 24.
enum Glyph: Shape {
    case sliders, download, puzzle

    func path(in rect: CGRect) -> Path {
        var p = Path()
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        switch self {
        case .sliders:
            p.move(to: at(3, 8)); p.addLine(to: at(12.6, 8))
            p.addEllipse(in: CGRect(x: 12.6, y: 5.1, width: 5.8, height: 5.8))
            p.move(to: at(18.4, 8)); p.addLine(to: at(21, 8))
            p.move(to: at(3, 16)); p.addLine(to: at(5.6, 16))
            p.addEllipse(in: CGRect(x: 5.6, y: 13.1, width: 5.8, height: 5.8))
            p.move(to: at(11.4, 16)); p.addLine(to: at(21, 16))
        case .download:
            p.move(to: at(12, 3)); p.addLine(to: at(12, 15))
            p.move(to: at(7.5, 10.5)); p.addLine(to: at(12, 15)); p.addLine(to: at(16.5, 10.5))
            p.move(to: at(3.5, 14.5)); p.addLine(to: at(3.5, 17.5))
            p.addArc(tangent1End: at(3.5, 20.5), tangent2End: at(6.5, 20.5), radius: 3)
            p.addLine(to: at(17.5, 20.5))
            p.addArc(tangent1End: at(20.5, 20.5), tangent2End: at(20.5, 17.5), radius: 3)
            p.addLine(to: at(20.5, 14.5))
        case .puzzle:
            // A rounded piece with a bite out of its left side and a knob under it.
            p.move(to: at(7.5, 3.5)); p.addLine(to: at(17.5, 3.5))
            p.addArc(tangent1End: at(20, 3.5), tangent2End: at(20, 6), radius: 2.5)
            p.addLine(to: at(20, 14))
            p.addArc(tangent1End: at(20, 16.5), tangent2End: at(17.5, 16.5), radius: 2.5)
            p.addLine(to: at(13.38, 16.5))
            p.addArc(center: at(11.5, 18.3), radius: 2.6, startAngle: .degrees(-43.8), endAngle: .degrees(223.8), clockwise: false)
            p.addLine(to: at(7.5, 16.5))
            p.addArc(tangent1End: at(5, 16.5), tangent2End: at(5, 14), radius: 2.5)
            p.addLine(to: at(5, 12.47))
            p.addArc(center: at(4.2, 10), radius: 2.6, startAngle: .degrees(72.1), endAngle: .degrees(-72.1), clockwise: true)
            p.addLine(to: at(5, 6))
            p.addArc(tangent1End: at(5, 3.5), tangent2End: at(7.5, 3.5), radius: 2.5)
            p.closeSubpath()
        }
        return p.applying(CGAffineTransform(scaleX: rect.width / 24, y: rect.height / 24))
    }
}

struct GlyphIcon: View {
    let glyph: Glyph
    var size: CGFloat = 17

    var body: some View {
        glyph.stroke(style: StrokeStyle(lineWidth: size * 0.08, lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
    }
}

// The folder of the sidebar: two blues and the edge of a sheet between them.
struct FolderGlyph: View {
    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(Color(red: 0.13, green: 0.50, blue: 0.93))
                .frame(width: 9, height: 6)
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(Color(red: 0.13, green: 0.50, blue: 0.93))
                .frame(width: 18, height: 12.5)
                .offset(y: 2)
            RoundedRectangle(cornerRadius: 1)
                .fill(.white.opacity(0.92))
                .frame(width: 14.5, height: 3)
                .offset(x: 1.75, y: 3.6)
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 0.40, green: 0.82, blue: 1), Color(red: 0.22, green: 0.70, blue: 0.99)], startPoint: .top, endPoint: .bottom))
                .frame(width: 18, height: 10)
                .offset(y: 5)
        }
        .frame(width: 18, height: 15, alignment: .topLeading)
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
    var width: CGFloat? = 28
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
    let width: CGFloat?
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
