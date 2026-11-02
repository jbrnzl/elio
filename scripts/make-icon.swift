// Renders the "Orbite" app icon: a holographic planet and its ring.
//   swift scripts/make-icon.swift                    → Resources/AppIcon.icns
//   swift scripts/make-icon.swift --beta             → Resources/AppIcon-Beta.icns (amber, with a « BÊTA » badge)
//   swift scripts/make-icon.swift --preview out.png  → both icons side by side, framed like the Dock shows them
//   swift scripts/make-icon.swift --variants         → Resources/Icons/*.png, the framed icons the app picks from at runtime
import AppKit

struct Theme {
    let bgTop, bgBottom, glow: CGColor
    let holo: [CGColor]
}

func c(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: alpha)
}

let release = Theme(bgTop: c(0x2A0F47), bgBottom: c(0x0C0416), glow: c(0x7B3FD1, 0.4),
                    holo: [c(0xFFF3FB), c(0xF2C6EC), c(0xC4B2FF), c(0x8E7BF2)])
let beta = Theme(bgTop: c(0x2A2010), bgBottom: c(0x0E0A04), glow: c(0xB07A1F, 0.35),
                 holo: [c(0xFFF6DC), c(0xFFE08A), c(0xF5B731), c(0xC98A12)])
let day = Theme(bgTop: c(0xFBF8FF), bgBottom: c(0xE6DDF8), glow: c(0xFFFFFF, 0.6),
                holo: [c(0xA58BFA), c(0x7A55EC), c(0x5530CF), c(0x34149A)])
let graphite = Theme(bgTop: c(0x2C2C30), bgBottom: c(0x0F0F11), glow: c(0x8C8C94, 0.25),
                     holo: [c(0xFFFFFF), c(0xE4E4E8), c(0xBDBDC4), c(0x8D8D96)])

let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

func gradient(_ colors: [CGColor], _ locations: [CGFloat]) -> CGGradient {
    CGGradient(colorsSpace: sRGB, colors: colors as CFArray, locations: locations)!
}

func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> CGPath {
    CGPath(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r), transform: nil)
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

// Pastel diagonal gradient, a soft sheen, a light rim and a fine grain, under a shadow tinted like the shape.
func holo(_ ctx: CGContext, _ shape: CGPath, _ t: Theme, _ box: CGRect, alpha: CGFloat = 1) {
    ctx.saveGState()
    ctx.setAlpha(alpha)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: 14), blur: 26, color: t.holo[3].copy(alpha: 0.4)!)
    ctx.addPath(shape)
    ctx.setFillColor(t.holo[3])
    ctx.fillPath()
    ctx.restoreGState()
    ctx.addPath(shape)
    ctx.clip()
    ctx.drawLinearGradient(gradient(t.holo, [0, 0.3, 0.65, 1]),
                           start: CGPoint(x: box.minX, y: box.minY), end: CGPoint(x: box.maxX, y: box.maxY),
                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    let sheen = CGPoint(x: box.minX + box.width * 0.3, y: box.minY + box.height * 0.22)
    ctx.drawRadialGradient(gradient([c(0xFFFFFF, 0.4), c(0xFFFFFF, 0)], [0, 1]),
                           startCenter: sheen, startRadius: 0, endCenter: sheen, endRadius: box.width * 0.55, options: [])
    ctx.addPath(shape)
    ctx.setLineWidth(10)
    ctx.setStrokeColor(c(0xFFFFFF, 0.35))
    ctx.strokePath()
    var rng = SystemRandomNumberGenerator()
    let grains = Int(box.width * box.height / 30)
    for _ in 0..<grains {
        let x = CGFloat.random(in: box.minX...box.maxX, using: &rng)
        let y = CGFloat.random(in: box.minY...box.maxY, using: &rng)
        ctx.setFillColor(Bool.random(using: &rng) ? c(0xFFFFFF, 0.10) : c(0x3A1060, 0.10))
        ctx.fill(CGRect(x: x, y: y, width: 2.2, height: 2.2))
    }
    ctx.restoreGState()
}

// The planet, on a 1024 grid with y pointing down: the ring's far half goes behind the sphere, its near half in front.
// Scaled up around the center so the glyph fills the tile and still reads at Dock sizes.
func orbit(_ ctx: CGContext, _ t: Theme) {
    ctx.saveGState()
    ctx.translateBy(x: 512, y: 500)
    ctx.scaleBy(x: 1.3, y: 1.3)
    ctx.translateBy(x: -512, y: -520)
    var transform = CGAffineTransform(translationX: 512, y: 520).rotated(by: -0.36)
    let ring = CGPath(ellipseIn: CGRect(x: -320, y: -78, width: 640, height: 156), transform: &transform)
        .copy(strokingWithWidth: 34, lineCap: .round, lineJoin: .round, miterLimit: 10)
    let sphere = circle(512, 520, 186)
    let box = CGRect(x: 190, y: 310, width: 644, height: 420)
    ctx.saveGState()
    ctx.addRect(CGRect(x: 0, y: 0, width: 1024, height: 520))
    ctx.clip()
    holo(ctx, ring, t, box, alpha: 0.8)
    ctx.restoreGState()
    holo(ctx, sphere, t, sphere.boundingBox)
    ctx.saveGState()
    ctx.addRect(CGRect(x: 0, y: 520, width: 1024, height: 504))
    ctx.clip()
    holo(ctx, ring, t, box)
    ctx.restoreGState()
    let moon = circle(756, 344, 36)
    holo(ctx, moon, t, moon.boundingBox)
    ctx.restoreGState()
}

func badge(_ ctx: CGContext, _ t: Theme, _ text: String) {
    let pill = CGRect(x: 322, y: 846, width: 380, height: 96)
    ctx.addPath(CGPath(roundedRect: pill, cornerWidth: 48, cornerHeight: 48, transform: nil))
    ctx.setFillColor(t.holo[0])
    ctx.fillPath()
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
    let label = NSAttributedString(string: text, attributes: [
        .font: NSFont.systemFont(ofSize: 62, weight: .heavy),
        .foregroundColor: NSColor(cgColor: t.holo[3])!,
        .kern: 6,
    ])
    let size = label.size()
    label.draw(at: CGPoint(x: pill.midX - size.width / 2 + 3, y: pill.midY - size.height / 2))
    NSGraphicsContext.restoreGraphicsState()
}

// Not framed: full-bleed square, the shape macOS 26 expects so it applies its own mask instead of a gray plate.
// Framed: draws its own squircle and drop shadow, for previews only.
func render(_ t: Theme, pixels: Int, badgeText: String? = nil, framed: Bool = false) -> CGImage {
    let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .high
    let scale = CGFloat(pixels) / 1024
    ctx.translateBy(x: 0, y: CGFloat(pixels))
    ctx.scaleBy(x: scale, y: -scale)

    let body = framed ? CGRect(x: 100, y: 92, width: 824, height: 824) : CGRect(x: 0, y: 0, width: 1024, height: 1024)
    let shape = framed ? squircle(body) : CGPath(rect: body, transform: nil)
    if framed {
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 34, color: c(0x000000, 0.4))
        ctx.addPath(shape)
        ctx.setFillColor(t.bgBottom)
        ctx.fillPath()
        ctx.restoreGState()
    }
    ctx.saveGState()
    ctx.addPath(shape)
    ctx.clip()
    ctx.translateBy(x: body.minX, y: body.minY)
    ctx.scaleBy(x: body.width / 1024, y: body.height / 1024)
    ctx.drawLinearGradient(gradient([t.bgTop, t.bgBottom], [0, 1]),
                           start: CGPoint(x: 512, y: 0), end: CGPoint(x: 512, y: 1024), options: [])
    ctx.drawRadialGradient(gradient([t.glow, t.glow.copy(alpha: 0)!], [0, 1]),
                           startCenter: CGPoint(x: 512, y: 470), startRadius: 0,
                           endCenter: CGPoint(x: 512, y: 470), endRadius: 580, options: [])
    orbit(ctx, t)
    // Unreadable below 64 px, where the amber colors alone tell the builds apart.
    if let badgeText, pixels >= 64 { badge(ctx, t, badgeText) }
    ctx.restoreGState()
    return ctx.makeImage()!
}

func png(_ image: CGImage) -> Data {
    NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
}

let arguments = Array(CommandLine.arguments.dropFirst())
let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

if arguments.first == "--preview", arguments.count > 1 {
    let ctx = CGContext(data: nil, width: 1200, height: 620, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(c(0xECECEF))
    ctx.fill(CGRect(x: 0, y: 0, width: 1200, height: 620))
    ctx.draw(render(release, pixels: 512, framed: true), in: CGRect(x: 40, y: 80, width: 512, height: 512))
    ctx.draw(render(beta, pixels: 512, badgeText: "BÊTA", framed: true), in: CGRect(x: 600, y: 80, width: 512, height: 512))
    for (i, px) in [128, 64, 32].enumerated() {
        let x = CGFloat(60 + i * 160), side = CGFloat(px) / 2
        ctx.draw(render(release, pixels: px, framed: true), in: CGRect(x: x, y: 20, width: side, height: side))
        ctx.draw(render(beta, pixels: px, badgeText: "BÊTA", framed: true), in: CGRect(x: x + 600, y: 20, width: side, height: side))
    }
    try png(ctx.makeImage()!).write(to: URL(fileURLWithPath: arguments[1]))
    print("OK → \(arguments[1])")
    exit(0)
}

if arguments.first == "--variants" {
    let folder = root.appending(path: "Resources/Icons")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    for (name, theme) in [("nuit", release), ("jour", day), ("ambre", beta), ("graphite", graphite)] {
        try png(render(theme, pixels: 512, framed: true)).write(to: folder.appending(path: "\(name).png"))
        try png(render(theme, pixels: 512, badgeText: "BÊTA", framed: true)).write(to: folder.appending(path: "\(name)-beta.png"))
    }
    print("OK → Resources/Icons")
    exit(0)
}

let isBeta = arguments.first == "--beta"
let output = isBeta ? "AppIcon-Beta.icns" : "AppIcon.icns"
let iconset = FileManager.default.temporaryDirectory.appending(path: "AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    for factor in [1, 2] {
        let name = factor == 1 ? "icon_\(points)x\(points).png" : "icon_\(points)x\(points)@2x.png"
        let image = render(isBeta ? beta : release, pixels: points * factor, badgeText: isBeta ? "BÊTA" : nil)
        try png(image).write(to: iconset.appending(path: name))
    }
}
let resources = root.appending(path: "Resources")
try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
task.arguments = ["-c", "icns", iconset.path, "-o", resources.appending(path: output).path]
try task.run()
task.waitUntilExit()
print(task.terminationStatus == 0 ? "OK → Resources/\(output)" : "iconutil failed")
