import AppKit
import Foundation
import Testing
@testable import Elio

// The mover never reaches the Accessibility API here: a fake window stands in for PIPAgent's.
@MainActor
struct PiPMoveTests {
    final class Fake {
        var trusted = true
        var frame = CGRect(x: 100, y: 100, width: 320, height: 180)
        var moves: [CGPoint] = []
        var offers = 0
        var lookups = 0
    }

    private func mover(_ fake: Fake, bounds: CGRect? = CGRect(x: 0, y: 25, width: 1440, height: 875)) -> PiPMover {
        let mover = PiPMover()
        let window = NSObject()
        mover.defaults = UserDefaults(suiteName: "PiPMoveTests-\(UUID().uuidString)")!
        mover.access = PiPMover.Access(
            trusted: { fake.trusted },
            window: { point in fake.lookups += 1; return fake.frame.contains(point) ? window : nil },
            frame: { _ in fake.frame },
            setOrigin: { _, origin in fake.moves.append(origin); fake.frame.origin = origin },
            bounds: { _ in bounds })
        mover.offer = { fake.offers += 1 }
        return mover
    }

    private func gesture(_ mover: PiPMover, _ deltas: [CGVector], inverted: Bool = true, over: Bool = true, at point: CGPoint = CGPoint(x: 200, y: 150)) {
        mover.scroll(phase: .began, momentum: [], delta: .zero, inverted: inverted, at: point, overPiP: { over })
        for delta in deltas { mover.scroll(phase: .changed, momentum: [], delta: delta, inverted: inverted, at: point, overPiP: { over }) }
        mover.scroll(phase: .ended, momentum: [], delta: .zero, inverted: inverted, at: point, overPiP: { over })
    }

    @Test func theWindowFollowsTheFingers() {
        #expect(PiPMover.fingerMove(CGVector(dx: 5, dy: -3), inverted: true) == CGVector(dx: 5, dy: -3))
        #expect(PiPMover.fingerMove(CGVector(dx: 5, dy: -3), inverted: false) == CGVector(dx: -5, dy: 3))
        let fake = Fake()
        gesture(mover(fake), [CGVector(dx: 10, dy: 4), CGVector(dx: 6, dy: -2)])
        #expect(fake.moves == [CGPoint(x: 110, y: 104), CGPoint(x: 116, y: 102)])
        let plain = Fake()
        gesture(mover(plain), [CGVector(dx: 10, dy: 4)], inverted: false)
        #expect(plain.moves == [CGPoint(x: 90, y: 96)])
    }

    @Test func theWindowStaysOnItsScreen() {
        let bounds = CGRect(x: 0, y: 25, width: 1440, height: 875)
        let frame = CGRect(x: 100, y: 100, width: 320, height: 180)
        #expect(PiPMover.moved(frame, by: CGVector(dx: -500, dy: -500), within: bounds).origin == CGPoint(x: 0, y: 25))
        #expect(PiPMover.moved(frame, by: CGVector(dx: 5000, dy: 5000), within: bounds).origin == CGPoint(x: 1120, y: 720))
        #expect(PiPMover.moved(frame, by: CGVector(dx: 5000, dy: 0), within: nil).origin == CGPoint(x: 5100, y: 100))
        let fake = Fake()
        fake.frame.origin = CGPoint(x: 1120, y: 100)
        gesture(mover(fake), [CGVector(dx: 30, dy: 0)], at: CGPoint(x: 1200, y: 150))
        #expect(fake.moves.isEmpty)
    }

    @Test func screenPointsGoToTheTopLeftSpace() {
        #expect(PiPMover.topLeft(NSPoint(x: 10, y: 800), mainHeight: 900) == CGPoint(x: 10, y: 100))
        #expect(PiPMover.topLeft(NSRect(x: 0, y: 0, width: 1440, height: 875), mainHeight: 900) == CGRect(x: 0, y: 25, width: 1440, height: 875))
    }

    @Test func withoutThePermissionNothingMovesAndElioAsksOnce() {
        let fake = Fake()
        fake.trusted = false
        let mover = mover(fake)
        for _ in 0..<3 { gesture(mover, [CGVector(dx: 10, dy: 0)]) }
        #expect(fake.moves.isEmpty && fake.lookups == 0)
        #expect(fake.offers == 1)
        fake.trusted = true
        gesture(mover, [CGVector(dx: 10, dy: 0)])
        #expect(fake.moves == [CGPoint(x: 110, y: 100)])
        #expect(fake.offers == 1)
    }

    @Test func scrollsElsewhereMomentumAndWheelsAreLeftAlone() {
        let fake = Fake()
        fake.trusted = false
        let mover = mover(fake)
        gesture(mover, [CGVector(dx: 10, dy: 0)], over: false)
        #expect(fake.offers == 0)
        fake.trusted = true
        gesture(mover, [CGVector(dx: 10, dy: 0)], over: false)
        mover.scroll(phase: [], momentum: .changed, delta: CGVector(dx: 10, dy: 0), inverted: true, at: CGPoint(x: 200, y: 150), overPiP: { true })
        mover.scroll(phase: [], momentum: [], delta: CGVector(dx: 10, dy: 0), inverted: true, at: CGPoint(x: 200, y: 150), overPiP: { true })
        #expect(fake.moves.isEmpty && fake.lookups == 0)
    }
}
