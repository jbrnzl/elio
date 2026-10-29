// Renders the "open frame" app icon to Resources/AppIcon.icns. Run: swift scripts/make-icon.swift
import AppKit

let size: CGFloat = 1024
// The mark is designed on a 140-unit grid, centered on (70, 70).
let unit = size / 140 * 1.12
let origin = size / 2 - 70 * unit

func p(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
    NSPoint(x: origin + x * unit, y: origin + y * unit)
}

let image = NSImage(size: NSSize(width: size, height: size), flipped: true) { rect in
    NSGradient(colors: [
        NSColor(srgbRed: 0.20, green: 0.20, blue: 0.19, alpha: 1),
        NSColor(srgbRed: 0.12, green: 0.12, blue: 0.115, alpha: 1),
    ])!.draw(in: rect, angle: 90)

    let frame = NSBezierPath()
    frame.move(to: p(36, 80))
    frame.line(to: p(36, 54))
    frame.appendArc(withCenter: p(56, 54), radius: 20 * unit, startAngle: 180, endAngle: 270, clockwise: false)
    frame.line(to: p(82, 34))
    frame.move(to: p(104, 60))
    frame.line(to: p(104, 86))
    frame.appendArc(withCenter: p(84, 86), radius: 20 * unit, startAngle: 0, endAngle: 90, clockwise: false)
    frame.line(to: p(58, 106))
    frame.lineWidth = 10 * unit
    frame.lineCapStyle = .round
    frame.lineJoinStyle = .round
    NSColor.white.setStroke()
    frame.stroke()

    let dot = 7 * unit
    NSColor(srgbRed: 0.96, green: 0.52, blue: 0.37, alpha: 1).setFill()
    NSBezierPath(ovalIn: NSRect(x: p(70, 70).x - dot, y: p(70, 70).y - dot, width: dot * 2, height: dot * 2)).fill()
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
