// Renders the woven app icon to Resources/AppIcon.icns. Run: swift scripts/make-icon.swift
import AppKit

let size: CGFloat = 1024
let strand: CGFloat = 104
let positions: [CGFloat] = [-285, -95, 95, 285].map { size / 2 + $0 }
let start: CGFloat = 90
let end = size - 90
let weft = NSColor(srgbRed: 0.60, green: 0.67, blue: 1.0, alpha: 1)
let warp = NSColor(srgbRed: 0.95, green: 0.93, blue: 0.88, alpha: 1)

func horizontal(_ y: CGFloat, _ x0: CGFloat, _ x1: CGFloat, rounded: Bool) -> NSBezierPath {
    let r = rounded ? strand / 2 : 0
    return NSBezierPath(roundedRect: NSRect(x: x0, y: y - strand / 2, width: x1 - x0, height: strand), xRadius: r, yRadius: r)
}

func vertical(_ x: CGFloat) -> NSBezierPath {
    NSBezierPath(roundedRect: NSRect(x: x - strand / 2, y: start, width: strand, height: end - start), xRadius: strand / 2, yRadius: strand / 2)
}

let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
    NSGradient(colors: [
        NSColor(srgbRed: 0.09, green: 0.10, blue: 0.25, alpha: 1),
        NSColor(srgbRed: 0.21, green: 0.28, blue: 0.80, alpha: 1),
    ])!.draw(in: rect, angle: 60)

    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
    shadow.shadowOffset = NSSize(width: 0, height: -10)
    shadow.shadowBlurRadius = 24
    shadow.set()

    weft.setFill()
    for y in positions { horizontal(y, start, end, rounded: true).fill() }
    warp.setFill()
    for x in positions { vertical(x).fill() }
    weft.setFill()
    for (i, y) in positions.enumerated() {
        for (j, x) in positions.enumerated() where (i + j) % 2 == 0 {
            NSGraphicsContext.saveGraphicsState()
            vertical(x).addClip()
            shadow.set()
            horizontal(y, x - strand / 2 - 16, x + strand / 2 + 16, rounded: false).fill()
            NSGraphicsContext.restoreGraphicsState()
            NSGraphicsContext.saveGraphicsState()
            NSShadow().set()
            horizontal(y, x - strand / 2 - 34, x + strand / 2 + 34, rounded: false).fill()
            NSGraphicsContext.restoreGraphicsState()
        }
    }
    return true
}

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let iconset = FileManager.default.temporaryDirectory.appending(path: "AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = points * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
        NSGraphicsContext.restoreGraphicsState()
        let name = scale == 1 ? "icon_\(points)x\(points).png" : "icon_\(points)x\(points)@2x.png"
        try rep.representation(using: .png, properties: [:])!.write(to: iconset.appending(path: name))
    }
}

let resources = root.appending(path: "Resources")
try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
task.arguments = ["-c", "icns", iconset.path, "-o", resources.appending(path: "AppIcon.icns").path]
try task.run()
task.waitUntilExit()
print(task.terminationStatus == 0 ? "OK → Resources/AppIcon.icns" : "iconutil failed")
