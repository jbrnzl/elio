import AppKit
import SwiftUI

// A space's color as a fill: Arc's gradient and grain when it has one, its single color otherwise.
struct SpaceFill: View {
    let space: Space?
    var opacity: Double
    // Under the whole window, Arc's own background for the current appearance goes first.
    var base = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if let theme = space?.theme {
            // Weak themes stay visible, strong ones never drown the text.
            let strength = opacity * (0.6 + 0.4 * theme.intensity)
            ZStack {
                if base, let plain = scheme == .dark ? theme.dark : theme.light {
                    plain.color
                }
                Group {
                    if theme.colors.count > 1 {
                        LinearGradient(colors: theme.colors.map(\.color), startPoint: .topLeading, endPoint: .bottomTrailing)
                    } else {
                        theme.colors[0].color
                    }
                }
                .opacity(strength)
            }
            .overlay {
                if theme.grain > 0 {
                    Image(nsImage: Grain.texture)
                        .resizable(resizingMode: .tile)
                        .opacity(theme.grain * 0.18)
                        .blendMode(.overlay)
                }
            }
        } else if let color = space?.color {
            color.color.opacity(opacity)
        }
    }
}

enum Grain {
    // Drawn once and tiled, so the grain costs nothing while the page scrolls.
    static let texture: NSImage = {
        let side = 128
        var pixels = [UInt8](repeating: 0, count: side * side)
        var seed: UInt32 = 0x9E37_79B9
        for i in pixels.indices {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            pixels[i] = UInt8(truncatingIfNeeded: seed >> 24)
        }
        let image = pixels.withUnsafeMutableBytes { buffer -> CGImage? in
            CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)?.makeImage()
        }
        guard let image else { return NSImage() }
        return NSImage(cgImage: image, size: NSSize(width: side / 2, height: side / 2))
    }()
}
