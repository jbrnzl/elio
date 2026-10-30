import SwiftUI

// The Orbite artwork, laid out like the framed icon so the drawing lands exactly where the icon then appears.
private struct OrbitGeometry {
    let size: CGFloat

    // make-icon.swift draws a 1024 artwork inside a squircle at (100, 92), 824 wide.
    private var unit: CGFloat { size * 824 / 1024 / 1024 }
    private func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: size * 100 / 1024 + x * unit, y: size * 92 / 1024 + y * unit)
    }

    var planet: CGPoint { point(512, 520) }
    var planetRadius: CGFloat { 186 * unit }
    var moon: CGPoint { point(760, 330) }
    var moonRadius: CGFloat { 34 * unit }
    var ringWidth: CGFloat { 24 * unit }

    func ringPoint(_ fraction: CGFloat) -> CGPoint {
        // Starts behind the planet's top-left and sweeps around, like the moon would.
        let angle = (fraction + 0.62) * 2 * .pi
        let x = 320 * cos(angle) * unit
        let y = 78 * sin(angle) * unit
        let tilt: CGFloat = -0.36
        return CGPoint(x: planet.x + x * cos(tilt) - y * sin(tilt), y: planet.y + x * sin(tilt) + y * cos(tilt))
    }
}

private struct RingArc: Shape {
    var progress: CGFloat
    let geometry: OrbitGeometry

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        Path { path in
            let steps = max(2, Int(progress * 160))
            for i in 0...steps {
                let p = geometry.ringPoint(progress * CGFloat(i) / CGFloat(steps))
                if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
            }
        }
    }
}

private struct RingHead: Shape {
    var progress: CGFloat
    let geometry: OrbitGeometry

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let p = geometry.ringPoint(progress)
        let r = geometry.ringWidth * 1.4
        return Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
    }
}

struct OrbitDrawing: View {
    let size: CGFloat
    let ring: CGFloat
    let planet: Bool
    let moon: Bool
    @Environment(\.colorScheme) private var scheme

    private var palette: [Color] {
        scheme == .dark
            ? [Color(red: 1, green: 0.95, blue: 0.98), Color(red: 0.77, green: 0.70, blue: 1), Color(red: 0.56, green: 0.48, blue: 0.95)]
            : [Color(red: 0.85, green: 0.80, blue: 1), Color(red: 0.52, green: 0.39, blue: 0.91), Color(red: 0.36, green: 0.22, blue: 0.79)]
    }

    var body: some View {
        let geometry = OrbitGeometry(size: size)
        let gradient = LinearGradient(colors: palette, startPoint: .topLeading, endPoint: .bottomTrailing)
        ZStack {
            Circle()
                .fill(RadialGradient(colors: [palette[1].opacity(0.35), .clear], center: .center, startRadius: 0, endRadius: geometry.planetRadius * 2.4))
                .frame(width: geometry.planetRadius * 5, height: geometry.planetRadius * 5)
                .position(geometry.planet)
                .opacity(planet ? 1 : 0)
            RingArc(progress: ring, geometry: geometry)
                .stroke(palette[1], style: StrokeStyle(lineWidth: geometry.ringWidth * 3, lineCap: .round))
                .blur(radius: 5)
                .opacity(0.55)
            RingArc(progress: ring, geometry: geometry)
                .stroke(gradient, style: StrokeStyle(lineWidth: geometry.ringWidth, lineCap: .round))
                .opacity(0.9)
            Circle()
                .fill(RadialGradient(colors: [.white.opacity(0.9), palette[1], palette[2]],
                                     center: UnitPoint(x: 0.32, y: 0.28), startRadius: 0, endRadius: geometry.planetRadius * 2))
                .frame(width: geometry.planetRadius * 2, height: geometry.planetRadius * 2)
                .shadow(color: palette[2].opacity(0.45), radius: 10, y: 4)
                .scaleEffect(planet ? 1 : 0.2)
                .blur(radius: planet ? 0 : 6)
                .opacity(planet ? 1 : 0)
                .position(geometry.planet)
            RingHead(progress: ring, geometry: geometry)
                .fill(.white)
                .shadow(color: palette[1], radius: 6)
                .opacity(ring > 0 && ring < 1 ? 1 : 0)
            Circle()
                .fill(gradient)
                .frame(width: geometry.moonRadius * 2, height: geometry.moonRadius * 2)
                .scaleEffect(moon ? 1 : 0.1)
                .opacity(moon ? 1 : 0)
                .position(geometry.moon)
        }
        .frame(width: size, height: size)
    }
}
