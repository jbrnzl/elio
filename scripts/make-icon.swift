// Renders the "open frame" app icon.
//   swift scripts/make-icon.swift [palette]          → Resources/AppIcon.icns (default palette: indigo)
//   swift scripts/make-icon.swift --beta             → Resources/AppIcon-Beta.icns (amber, with a « BÊTA » badge)
//   swift scripts/make-icon.swift --preview out.png  → every palette side by side, large and small
import AppKit

struct Palette {
    let name: String
    let bgTop, bgBottom, glow, edge, mid, center, dotLight, dotMid, dotDark: CGColor
}

func c(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: alpha)
}

let coralDot = (light: c(0xFFD3BF), mid: c(0xF4845F), dark: c(0xA8381A))
let palettes = [
    Palette(name: "indigo", bgTop: c(0x1C2142), bgBottom: c(0x080A16), glow: c(0x3A4BB0, 0.55),
            edge: c(0x17208F), mid: c(0x4A63FF), center: c(0xC9D7FF),
            dotLight: coralDot.light, dotMid: coralDot.mid, dotDark: coralDot.dark),
    Palette(name: "corail", bgTop: c(0x2B1712), bgBottom: c(0x0F0605), glow: c(0x9A4024, 0.5),
            edge: c(0x8F2C12), mid: c(0xF26B43), center: c(0xFFDCCF),
            dotLight: c(0xFFFFFF), dotMid: c(0xF3EDE6), dotDark: c(0xA89C90)),
    Palette(name: "graphite", bgTop: c(0x2C2E35), bgBottom: c(0x101114), glow: c(0x6A7183, 0.45),
            edge: c(0x4F5562), mid: c(0xB3BAC7), center: c(0xFFFFFF),
            dotLight: coralDot.light, dotMid: coralDot.mid, dotDark: coralDot.dark),
    Palette(name: "ambre", bgTop: c(0x2A2010), bgBottom: c(0x0E0A04), glow: c(0xB07A1F, 0.5),
            edge: c(0x8A5A00), mid: c(0xF5B731), center: c(0xFFF1C9),
            dotLight: c(0xC9D7FF), dotMid: c(0x4A63FF), dotDark: c(0x17208F)),
]

let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

func mix(_ a: CGColor, _ b: CGColor, _ t: CGFloat) -> CGColor {
    let x = a.components!, y = b.components!
    return CGColor(srgbRed: x[0] + (y[0] - x[0]) * t, green: x[1] + (y[1] - x[1]) * t, blue: x[2] + (y[2] - x[2]) * t, alpha: 1)
}

func gradient(_ colors: [CGColor], _ locations: [CGFloat]) -> CGGradient {
    CGGradient(colorsSpace: sRGB, colors: colors as CFArray, locations: locations)!
}

func squircle(_ rect: CGRect, n: CGFloat = 5) -> CGPath {
    let path = CGMutablePath()
    for i in 0...720 {
        let t = CGFloat(i) * .pi / 360
        let x = rect.midX + rect.width / 2 * copysign(pow(abs(cos(t)), 2 / n), cos(t))
        let y = rect.midY + rect.height / 2 * copysign(pow(abs(sin(t)), 2 / n), sin(t))
        if i == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
    }
    path.closeSubpath()
    return path
}

// The mark is designed on a 140-unit grid centered on (70, 70), y pointing down.
func mark(unit: CGFloat, center: CGPoint) -> CGPath {
    func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: center.x + (x - 70) * unit, y: center.y + (y - 70) * unit)
    }
    let path = CGMutablePath()
    path.move(to: p(36, 80))
    path.addLine(to: p(36, 54))
    path.addArc(center: p(56, 54), radius: 20 * unit, startAngle: .pi, endAngle: 1.5 * .pi, clockwise: false)
    path.addLine(to: p(82, 34))
    path.move(to: p(104, 60))
    path.addLine(to: p(104, 86))
    path.addArc(center: p(84, 86), radius: 20 * unit, startAngle: 0, endAngle: .pi / 2, clockwise: false)
    path.addLine(to: p(58, 106))
    return path
}

// framed: draws its own squircle, rim and drop shadow (previews only).
// Not framed: full-bleed square, the shape macOS 26 expects so it applies its own mask instead of a gray plate.
func render(_ palette: Palette, pixels: Int, framed: Bool = false, badge: String? = nil) -> CGImage {
    let scale = CGFloat(pixels) / 1024
    let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .high
    ctx.translateBy(x: 0, y: CGFloat(pixels))
    ctx.scaleBy(x: scale, y: -scale)

    let body = framed ? CGRect(x: 100, y: 92, width: 824, height: 824) : CGRect(x: 0, y: 0, width: 1024, height: 1024)
    let shape = framed ? squircle(body) : CGPath(rect: body, transform: nil)
    let k = body.width / 824
    func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: body.minX + (x - 100) * k, y: body.minY + (y - 92) * k) }
    let center = at(512, 500)

    if framed {
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -14 * scale), blur: 34 * scale, color: c(0x000000, 0.45))
        ctx.addPath(shape)
        ctx.setFillColor(palette.bgBottom)
        ctx.fillPath()
        ctx.restoreGState()
    }

    ctx.saveGState()
    ctx.addPath(shape)
    ctx.clip()
    ctx.drawLinearGradient(gradient([palette.bgTop, palette.bgBottom], [0, 1]),
                           start: CGPoint(x: 512, y: body.minY), end: CGPoint(x: 512, y: body.maxY), options: [])
    ctx.drawRadialGradient(gradient([palette.glow, palette.glow.copy(alpha: 0)!], [0, 1]),
                           startCenter: at(380, 300), startRadius: 0,
                           endCenter: at(380, 300), endRadius: 560 * k, options: [])

    let width: CGFloat = 94 * k
    let frame = mark(unit: 6.1 * k, center: center)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -24 * scale * k), blur: 44 * scale * k, color: c(0x000000, 0.6))
    ctx.addPath(frame)
    ctx.setLineWidth(width)
    ctx.setLineCap(.round)
    ctx.setStrokeColor(palette.edge)
    ctx.strokePath()
    ctx.restoreGState()

    // A stack of ever thinner strokes, nudged toward the light, reads as a rounded tube.
    ctx.saveGState()
    ctx.addPath(frame.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 10))
    ctx.clip()
    let layers = 40
    for i in 0..<layers {
        let t = CGFloat(i) / CGFloat(layers - 1)
        let color = t < 0.55 ? mix(palette.edge, palette.mid, t / 0.55) : mix(palette.mid, palette.center, (t - 0.55) / 0.45)
        ctx.saveGState()
        ctx.translateBy(x: -width * 0.17 * t, y: -width * 0.17 * t)
        ctx.addPath(frame)
        ctx.setLineWidth(width * (1 - 0.86 * t))
        ctx.setLineCap(.round)
        ctx.setStrokeColor(color)
        ctx.strokePath()
        ctx.restoreGState()
    }
    ctx.restoreGState()

    let radius: CGFloat = 50 * k
    let dotRect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 60 * scale * k, color: palette.dotMid.copy(alpha: 0.75))
    ctx.setFillColor(palette.dotMid)
    ctx.fillEllipse(in: dotRect)
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addEllipse(in: dotRect)
    ctx.clip()
    let light = CGPoint(x: center.x - radius * 0.38, y: center.y - radius * 0.38)
    ctx.drawRadialGradient(gradient([palette.dotLight, palette.dotMid, palette.dotDark], [0, 0.45, 1]),
                           startCenter: light, startRadius: 0, endCenter: center, endRadius: radius * 1.05,
                           options: [.drawsAfterEndLocation])
    ctx.restoreGState()

    // Unreadable below 64 px, where the amber palette alone tells the builds apart.
    if let badge, pixels >= 64 {
        let pill = CGRect(x: at(342, 0).x, y: at(0, 800).y, width: 340 * k, height: 84 * k)
        ctx.addPath(CGPath(roundedRect: pill, cornerWidth: 42 * k, cornerHeight: 42 * k, transform: nil))
        ctx.setFillColor(palette.center)
        ctx.fillPath()
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        let text = NSAttributedString(string: badge, attributes: [
            .font: NSFont.systemFont(ofSize: 54 * k, weight: .heavy),
            .foregroundColor: NSColor(cgColor: palette.edge)!,
            .kern: 6 * k,
        ])
        let size = text.size()
        text.draw(at: CGPoint(x: pill.midX - size.width / 2 + 3 * k, y: pill.midY - size.height / 2))
        NSGraphicsContext.restoreGraphicsState()
    }

    if framed {
        ctx.addPath(shape)
        ctx.setLineWidth(6)
        ctx.replacePathWithStrokedPath()
        ctx.clip()
        ctx.drawLinearGradient(gradient([c(0xFFFFFF, 0.30), c(0xFFFFFF, 0), c(0xFFFFFF, 0.07)], [0, 0.45, 1]),
                               start: CGPoint(x: 512, y: body.minY), end: CGPoint(x: 512, y: body.maxY), options: [])
    }
    ctx.restoreGState()
    return ctx.makeImage()!
}

func png(_ image: CGImage) -> Data {
    NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
}

let arguments = Array(CommandLine.arguments.dropFirst())
let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

if arguments.first == "--preview-beta", arguments.count > 1 {
    let beta = palettes.first { $0.name == "ambre" }!
    let ctx = CGContext(data: nil, width: 1200, height: 620, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(c(0xECECEF))
    ctx.fill(CGRect(x: 0, y: 0, width: 1200, height: 620))
    ctx.draw(render(palettes[0], pixels: 512, framed: true), in: CGRect(x: 40, y: 80, width: 512, height: 512))
    ctx.draw(render(beta, pixels: 512, framed: true, badge: "BÊTA"), in: CGRect(x: 600, y: 80, width: 512, height: 512))
    for (i, px) in [128, 64, 32].enumerated() {
        let x = CGFloat(60 + i * 160)
        ctx.draw(render(palettes[0], pixels: px, framed: true), in: CGRect(x: x, y: 20, width: CGFloat(px) / 2, height: CGFloat(px) / 2))
        ctx.draw(render(beta, pixels: px, framed: true, badge: "BÊTA"), in: CGRect(x: x + 600, y: 20, width: CGFloat(px) / 2, height: CGFloat(px) / 2))
    }
    try png(ctx.makeImage()!).write(to: URL(fileURLWithPath: arguments[1]))
    exit(0)
}

if arguments.first == "--preview", arguments.count > 1 {
    let cell = 560, width = cell * palettes.count, height = 760
    let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(c(0xECECEF))
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    for (i, palette) in palettes.enumerated() {
        let x = CGFloat(i * cell)
        ctx.draw(render(palette, pixels: 512, framed: true), in: CGRect(x: x + 24, y: 224, width: 512, height: 512))
        ctx.draw(render(palette, pixels: 128, framed: true), in: CGRect(x: x + 150, y: 70, width: 128, height: 128))
        ctx.draw(render(palette, pixels: 64, framed: true), in: CGRect(x: x + 300, y: 102, width: 64, height: 64))
        ctx.draw(render(palette, pixels: 32, framed: true), in: CGRect(x: x + 388, y: 118, width: 32, height: 32))
    }
    try png(ctx.makeImage()!).write(to: URL(fileURLWithPath: arguments[1]))
    print("OK → \(arguments[1]) (\(palettes.map(\.name).joined(separator: ", ")))")
    exit(0)
}

let isBeta = arguments.first == "--beta"
let palette = palettes.first { $0.name == (isBeta ? "ambre" : arguments.first ?? "indigo") } ?? palettes[0]
let output = isBeta ? "AppIcon-Beta.icns" : "AppIcon.icns"
let iconset = FileManager.default.temporaryDirectory.appending(path: "AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    for factor in [1, 2] {
        let name = factor == 1 ? "icon_\(points)x\(points).png" : "icon_\(points)x\(points)@2x.png"
        try png(render(palette, pixels: points * factor, badge: isBeta ? "BÊTA" : nil)).write(to: iconset.appending(path: name))
    }
}
let resources = root.appending(path: "Resources")
try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
task.arguments = ["-c", "icns", iconset.path, "-o", resources.appending(path: output).path]
try task.run()
task.waitUntilExit()
print(task.terminationStatus == 0 ? "OK → Resources/\(output) (\(palette.name))" : "iconutil failed")
