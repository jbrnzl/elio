import AppKit
import SwiftUI

enum AppIconChoice: String, CaseIterable, Identifiable {
    case auto, nuit, jour, ambre, graphite

    static let defaultsKey = "appIcon"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: "Auto"
        case .nuit: "Nuit"
        case .jour: "Jour"
        case .ambre: "Ambre"
        case .graphite: "Graphite"
        }
    }

    static var current: AppIconChoice {
        UserDefaults.standard.string(forKey: defaultsKey).flatMap(AppIconChoice.init) ?? .auto
    }
}

// Swaps the Dock icon while Trame runs; Finder and a closed app keep the bundle's own icon.
@MainActor
enum AppIconSwitcher {
    private static var observation: NSKeyValueObservation?

    static func start() {
        apply()
        observation = NSApp.observe(\.effectiveAppearance) { _, _ in
            MainActor.assumeIsolated { apply() }
        }
    }

    static func apply() {
        NSApp.applicationIconImage = image(for: AppIconChoice.current)
    }

    static func image(for choice: AppIconChoice) -> NSImage? {
        let isBeta = Bundle.main.bundleIdentifier?.hasSuffix(".beta") == true
        let name = resolved(choice).rawValue + (isBeta ? "-beta" : "")
        return Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "Icons").flatMap(NSImage.init(contentsOf:))
    }

    private static func resolved(_ choice: AppIconChoice) -> AppIconChoice {
        guard choice == .auto else { return choice }
        return NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .nuit : .jour
    }
}

struct AppIconPicker: View {
    var size: CGFloat = 52
    @AppStorage(AppIconChoice.defaultsKey) private var choice = AppIconChoice.auto

    var body: some View {
        HStack(spacing: 6) {
            ForEach(AppIconChoice.allCases) { option in
                Button { choice = option } label: {
                    VStack(spacing: 4) {
                        preview(option)
                            .frame(width: size, height: size)
                        Text(option.title)
                            .font(.system(size: 11, weight: choice == option ? .medium : .regular))
                            .foregroundStyle(choice == option ? .primary : .secondary)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 6)
                    .raised(choice == option, radius: 10)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
        .onChange(of: choice) { AppIconSwitcher.apply() }
    }

    @ViewBuilder
    private func preview(_ option: AppIconChoice) -> some View {
        if option == .auto {
            ZStack {
                icon(.jour)
                icon(.nuit).mask(DiagonalHalf())
            }
        } else {
            icon(option)
        }
    }

    private func icon(_ option: AppIconChoice) -> some View {
        Group {
            if let image = AppIconSwitcher.image(for: option) {
                Image(nsImage: image).resizable().interpolation(.high)
            } else {
                RoundedRectangle(cornerRadius: 12).fill(.quaternary)
            }
        }
    }
}

private struct DiagonalHalf: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.closeSubpath()
        }
    }
}
