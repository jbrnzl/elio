import AppKit
import Foundation
import Testing
@testable import Elio

// The mover never reaches the Accessibility API here: a fake window stands in for PIPAgent's,
// and display frames only pass when the test says so.
@MainActor
struct PiPMoveTests {
    nonisolated static let screen = CGRect(x: 0, y: 25, width: 1440, height: 875)
    nonisolated static let bottomRight = CGRect(x: 1104, y: 704, width: 320, height: 180)

    final class Fake {
        var trusted = true
        var frame = PiPMoveTests.bottomRight
        var bounds: CGRect? = PiPMoveTests.screen
        var moves: [CGPoint] = []
        var prompts = 0
        var lookups = 0
        var frames: [@MainActor () -> Void] = []
        var mover: PiPMover?

        @MainActor func frame(_ count: Int = 1) {
            for _ in 0..<count where !frames.isEmpty { frames.removeFirst()() }
        }

        @MainActor func settle() { frame(100) }
    }

    private func mover(_ fake: Fake) -> PiPMover {
        let mover = PiPMover()
        let window = NSObject()
        mover.defaults = UserDefaults(suiteName: "PiPMoveTests-\(UUID().uuidString)")!
        mover.access = PiPMover.Access(
            trusted: { fake.trusted },
            window: { point in fake.lookups += 1; return fake.frame.contains(point) ? window : nil },
            frame: { _ in fake.frame },
            setOrigin: { _, origin in fake.moves.append(origin); fake.frame.origin = origin },
            bounds: { _ in fake.bounds })
        mover.prompt = { fake.prompts += 1 }
        mover.nextFrame = { fake.frames.append($0) }
        fake.mover = mover
        return mover
    }

    // One scroll event per display frame, `step` apart in time, then the fingers lift.
    private func swipe(_ mover: PiPMover, _ fake: Fake, _ deltas: [CGVector], step: TimeInterval = 1.0 / 60,
                       inverted: Bool = true, over: Bool = true, end: NSEvent.Phase = .ended) {
        let point = CGPoint(x: fake.frame.midX, y: fake.frame.midY)
        var time = 100.0
        mover.scroll(phase: .began, momentum: [], delta: .zero, inverted: inverted, at: point, time: time, overPiP: { over })
        for delta in deltas {
            time += step
            mover.scroll(phase: .changed, momentum: [], delta: delta, inverted: inverted, at: point, time: time, overPiP: { over })
            fake.frame()
        }
        mover.scroll(phase: end, momentum: [], delta: .zero, inverted: inverted, at: point, time: time + 0.005, overPiP: { over })
    }

    private static func repeated(_ delta: CGVector, _ count: Int) -> [CGVector] { Array(repeating: delta, count: count) }

    @Test func theRubberBandGivesWayLessAndLess() {
        #expect(PiPMover.rubber(0) == 0)
        #expect(abs(PiPMover.rubber(10) - 5.2) < 0.2)
        #expect(PiPMover.rubber(-10) == -PiPMover.rubber(10))
        let steps = [50, 100, 200, 400, 800].map { PiPMover.rubber(CGFloat($0)) }
        #expect(zip(steps, steps.dropFirst()).allSatisfy { $0 < $1 })
        #expect(steps[1] - steps[0] > steps[4] - steps[3])
        #expect(PiPMover.rubber(100_000) < PiPMover.stretch)
    }

    @Test func theWindowFollowsTheFingersDampedAndOnScreen() {
        let fake = Fake()
        let mover = mover(fake)
        let point = CGPoint(x: fake.frame.midX, y: fake.frame.midY)
        mover.scroll(phase: .began, momentum: [], delta: .zero, inverted: true, at: point, time: 0, overPiP: { true })
        mover.scroll(phase: .changed, momentum: [], delta: CGVector(dx: -40, dy: 0), inverted: true, at: point, time: 0.016, overPiP: { true })
        fake.frame()
        let first = fake.frame.origin
        #expect(first.x < 1104 && first.x > 1104 - 40 && first.y == 704)
        // Down and right would leave the screen: the window stays on it.
        mover.scroll(phase: .changed, momentum: [], delta: CGVector(dx: 400, dy: 400), inverted: true, at: point, time: 0.032, overPiP: { true })
        fake.frame()
        #expect(fake.frame.origin == CGPoint(x: 1120, y: 720))
        #expect(PiPMover.followed(Self.bottomRight, travel: CGVector(dx: 5000, dy: 5000), in: Self.screen) == CGPoint(x: 1120, y: 720))
    }

    @Test func movesWaitForTheNextDisplayFrameAndOnlyTheLatestCounts() {
        let fake = Fake()
        let mover = mover(fake)
        let point = CGPoint(x: fake.frame.midX, y: fake.frame.midY)
        mover.scroll(phase: .began, momentum: [], delta: .zero, inverted: true, at: point, time: 0, overPiP: { true })
        for i in 1...5 {
            mover.scroll(phase: .changed, momentum: [], delta: CGVector(dx: -10, dy: 0), inverted: true, at: point, time: Double(i) * 0.004, overPiP: { true })
        }
        #expect(fake.moves.isEmpty)
        fake.frame()
        #expect(fake.moves == [PiPMover.followed(Self.bottomRight, travel: CGVector(dx: -50, dy: 0), in: Self.screen)])
        fake.frame()
        #expect(fake.moves.count == 1 && fake.frames.isEmpty)
    }

    @Test func aFlickThrowsTheWindowEvenFromAShortDistance() {
        let fake = Fake()
        // 60 points in 50 ms: 1200 points a second to the left.
        swipe(mover(fake), fake, Self.repeated(CGVector(dx: -20, dy: 0), 3))
        fake.settle()
        #expect(fake.frame.origin == CGPoint(x: 16, y: 704))
        let up = Fake()
        swipe(mover(up), up, Self.repeated(CGVector(dx: 2, dy: -20), 3))
        up.settle()
        #expect(up.frame.origin == CGPoint(x: 1104, y: 41))
        let both = Fake()
        swipe(mover(both), both, Self.repeated(CGVector(dx: -18, dy: -15), 3))
        both.settle()
        #expect(both.frame.origin == CGPoint(x: 16, y: 41))
    }

    @Test func aSlowSmallDragFallsBackToItsCorner() {
        let fake = Fake()
        // 60 points over a second: 60 points a second.
        swipe(mover(fake), fake, Self.repeated(CGVector(dx: -1, dy: 0), 60))
        #expect(fake.frame.origin.x < 1104)
        fake.settle()
        #expect(fake.frame.origin == CGPoint(x: 1104, y: 704))
    }

    @Test func aSlowLongDragPastTheMiddleLandsOnTheOtherSide() {
        let fake = Fake()
        swipe(mover(fake), fake, Self.repeated(CGVector(dx: -10, dy: 0), 70), step: 0.05)
        fake.settle()
        #expect(fake.frame.origin == CGPoint(x: 16, y: 704))
    }

    @Test func theSnapOvershootsALittleWithoutLeavingTheScreen() {
        let s = Self.screen
        let path = PiPMover.snap(from: CGPoint(x: 1050, y: 704), to: CGPoint(x: 16, y: 704), size: Self.bottomRight.size, in: s)
        #expect(path.last == CGPoint(x: 16, y: 704))
        #expect(path.contains { $0.x < 16 })
        #expect(path.allSatisfy { $0.x >= s.minX && $0.x + 320 <= s.maxX && $0.y >= s.minY && $0.y + 180 <= s.maxY })
        let toEdge = PiPMover.snap(from: CGPoint(x: 600, y: 300), to: CGPoint(x: 0, y: 25), size: Self.bottomRight.size, in: s)
        #expect(toEdge.allSatisfy { $0.x >= 0 && $0.y >= 25 } && toEdge.last == CGPoint(x: 0, y: 25))
    }

    @Test func aWindowInACornerKeepsItsDistanceToTheEdgesOnItsOwnScreen() {
        let s = Self.screen
        let snug = CGRect(x: s.maxX - 320 - 24, y: s.maxY - 180 - 30, width: 320, height: 180)
        #expect(PiPMover.corner(start: snug, in: s, travel: CGVector(dx: -20, dy: 0), velocity: CGVector(dx: -900, dy: 0))
                == CGPoint(x: 24, y: s.maxY - 180 - 30))
        let loose = CGRect(x: 500, y: 300, width: 320, height: 180)
        #expect(PiPMover.corner(start: loose, in: s, travel: .zero, velocity: .zero) == CGPoint(x: 16, y: 41))
        // A second display to the left of the main one and lower down, in the top-left space.
        let second = CGRect(x: -1920, y: 200, width: 1920, height: 1055)
        let fake = Fake()
        fake.frame = CGRect(x: -1904, y: 216, width: 320, height: 180)
        fake.bounds = second
        swipe(mover(fake), fake, Self.repeated(CGVector(dx: 20, dy: 20), 3))
        fake.settle()
        #expect(fake.frame.origin == CGPoint(x: -336, y: 1059))
    }

    @Test func theWindowGoesTheWayTheFingersGo() {
        #expect(PiPMover.fingerMove(CGVector(dx: 5, dy: -3), inverted: true) == CGVector(dx: 5, dy: -3))
        #expect(PiPMover.fingerMove(CGVector(dx: 5, dy: -3), inverted: false) == CGVector(dx: -5, dy: 3))
        let plain = Fake()
        swipe(mover(plain), plain, Self.repeated(CGVector(dx: 0, dy: 20), 3), inverted: false)
        plain.settle()
        #expect(plain.frame.origin == CGPoint(x: 1104, y: 41))
    }

    @Test func aNewGestureStopsTheSnapWhereItIs() {
        let fake = Fake()
        let mover = mover(fake)
        swipe(mover, fake, Self.repeated(CGVector(dx: -20, dy: 0), 3))
        fake.frame(4)
        let caught = fake.frame.origin
        #expect(caught.x > 16 && caught.x < 1104)
        let point = CGPoint(x: fake.frame.midX, y: fake.frame.midY)
        mover.scroll(phase: .began, momentum: [], delta: .zero, inverted: true, at: point, time: 200, overPiP: { true })
        fake.settle()
        #expect(fake.frame.origin == caught)
        // The new gesture starts from there: a flick right sends it back.
        mover.scroll(phase: .changed, momentum: [], delta: CGVector(dx: 30, dy: 0), inverted: true, at: point, time: 200.02, overPiP: { true })
        mover.scroll(phase: .ended, momentum: [], delta: .zero, inverted: true, at: point, time: 200.025, overPiP: { true })
        fake.settle()
        #expect(fake.frame.origin == CGPoint(x: 1104, y: 704))
    }

    @Test func aCancelledGestureAndMomentumPutItBack() {
        let fake = Fake()
        let mover = mover(fake)
        swipe(mover, fake, Self.repeated(CGVector(dx: -20, dy: 0), 3), end: .cancelled)
        fake.settle()
        #expect(fake.frame.origin == CGPoint(x: 1104, y: 704))
        let count = fake.moves.count
        let point = CGPoint(x: fake.frame.midX, y: fake.frame.midY)
        mover.scroll(phase: [], momentum: .changed, delta: CGVector(dx: -300, dy: 0), inverted: true, at: point, time: 300, overPiP: { true })
        mover.scroll(phase: [], momentum: .ended, delta: .zero, inverted: true, at: point, time: 300.1, overPiP: { true })
        fake.settle()
        #expect(fake.moves.count == count)
    }

    @Test func withoutThePermissionMacOSAsksOnceAndNothingMoves() {
        let fake = Fake()
        fake.trusted = false
        let mover = mover(fake)
        for _ in 0..<3 { swipe(mover, fake, Self.repeated(CGVector(dx: -20, dy: 0), 3)) }
        fake.settle()
        #expect(fake.moves.isEmpty && fake.lookups == 0)
        #expect(fake.prompts == 1)
        fake.trusted = true
        swipe(mover, fake, Self.repeated(CGVector(dx: -20, dy: 0), 3))
        fake.settle()
        #expect(fake.frame.origin == CGPoint(x: 16, y: 704))
        #expect(fake.prompts == 1)
    }

    @Test func scrollsElsewhereAreLeftAlone() {
        let fake = Fake()
        fake.trusted = false
        let mover = mover(fake)
        swipe(mover, fake, Self.repeated(CGVector(dx: -20, dy: 0), 3), over: false)
        #expect(fake.prompts == 0)
        fake.trusted = true
        swipe(mover, fake, Self.repeated(CGVector(dx: -20, dy: 0), 3), over: false)
        fake.settle()
        #expect(fake.moves.isEmpty && fake.lookups == 0)
    }

    @Test func screenPointsGoToTheTopLeftSpace() {
        #expect(PiPMover.topLeft(NSPoint(x: 10, y: 800), mainHeight: 900) == CGPoint(x: 10, y: 100))
        #expect(PiPMover.topLeft(NSRect(x: 0, y: 0, width: 1440, height: 875), mainHeight: 900) == CGRect(x: 0, y: 25, width: 1440, height: 875))
    }
}
