import AppKit
import Foundation
import Testing
@testable import Elio

// The mover never reaches the Accessibility API here: a fake window stands in for PIPAgent's.
@MainActor
struct PiPMoveTests {
    nonisolated static let screen = CGRect(x: 0, y: 25, width: 1440, height: 875)

    final class Fake {
        var trusted = true
        var frame = CGRect(x: 1104, y: 704, width: 320, height: 180)
        var bounds: CGRect? = PiPMoveTests.screen
        var moves: [CGPoint] = []
        var prompts = 0
        var lookups = 0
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
        mover.run = { points, step in points.forEach(step); return nil }
        return mover
    }

    private func swipe(_ mover: PiPMover, _ fake: Fake, _ deltas: [CGVector], inverted: Bool = true, over: Bool = true) {
        let point = CGPoint(x: fake.frame.midX, y: fake.frame.midY)
        mover.scroll(phase: .began, momentum: [], delta: .zero, inverted: inverted, at: point, overPiP: { over })
        for delta in deltas { mover.scroll(phase: .changed, momentum: [], delta: delta, inverted: inverted, at: point, overPiP: { over }) }
        mover.scroll(phase: .ended, momentum: [], delta: .zero, inverted: inverted, at: point, overPiP: { over })
    }

    @Test func eachSwipePicksItsCorner() {
        let s = Self.screen
        // Bottom right, 16 points from both edges.
        let frame = CGRect(x: 1104, y: 704, width: 320, height: 180)
        let left = s.minX + 16, right = s.maxX - 320 - 16, top = s.minY + 16, bottom = s.maxY - 180 - 16
        #expect(PiPMover.corner(of: frame, in: s, swipe: CGVector(dx: -200, dy: 10)) == CGPoint(x: left, y: bottom))
        #expect(PiPMover.corner(of: frame, in: s, swipe: CGVector(dx: 15, dy: -150)) == CGPoint(x: right, y: top))
        #expect(PiPMover.corner(of: frame, in: s, swipe: CGVector(dx: -120, dy: -100)) == CGPoint(x: left, y: top))
        let topLeft = CGRect(x: left, y: top, width: 320, height: 180)
        #expect(PiPMover.corner(of: topLeft, in: s, swipe: CGVector(dx: 90, dy: 140)) == CGPoint(x: right, y: bottom))
        #expect(PiPMover.corner(of: topLeft, in: s, swipe: CGVector(dx: 0, dy: 60)) == CGPoint(x: left, y: bottom))
    }

    @Test func aSmallOrUselessSwipeDoesNothing() {
        let frame = CGRect(x: 1104, y: 704, width: 320, height: 180)
        #expect(PiPMover.corner(of: frame, in: Self.screen, swipe: CGVector(dx: 30, dy: -30)) == nil)
        #expect(PiPMover.corner(of: frame, in: Self.screen, swipe: CGVector(dx: 300, dy: 0)) == nil)
        #expect(PiPMover.corner(of: frame, in: Self.screen, swipe: CGVector(dx: 0, dy: 300)) == nil)
    }

    @Test func aWindowInACornerKeepsItsDistanceToTheEdges() {
        let s = Self.screen
        let frame = CGRect(x: s.maxX - 320 - 24, y: s.maxY - 180 - 30, width: 320, height: 180)
        #expect(PiPMover.corner(of: frame, in: s, swipe: CGVector(dx: -200, dy: 0)) == CGPoint(x: s.minX + 24, y: s.maxY - 180 - 30))
        let loose = CGRect(x: 500, y: 300, width: 320, height: 180)
        #expect(PiPMover.corner(of: loose, in: s, swipe: CGVector(dx: 200, dy: 0)) == CGPoint(x: s.maxX - 320 - 16, y: s.minY + 16))
    }

    @Test func theCornerIsOnTheWindowsOwnScreen() {
        // A second display to the left of the main one and lower down, in the top-left space.
        let second = CGRect(x: -1920, y: 200, width: 1920, height: 1055)
        let frame = CGRect(x: -1920 + 16, y: 200 + 16, width: 320, height: 180)
        #expect(PiPMover.corner(of: frame, in: second, swipe: CGVector(dx: 200, dy: 200)) == CGPoint(x: -16 - 320, y: 1255 - 16 - 180))
        let fake = Fake()
        fake.frame = frame
        fake.bounds = second
        swipe(mover(fake), fake, [CGVector(dx: 120, dy: 0), CGVector(dx: 100, dy: 5)])
        #expect(fake.frame.origin == CGPoint(x: -16 - 320, y: 216))
    }

    @Test func theWindowGoesTheWayTheFingersGo() {
        #expect(PiPMover.fingerMove(CGVector(dx: 5, dy: -3), inverted: true) == CGVector(dx: 5, dy: -3))
        #expect(PiPMover.fingerMove(CGVector(dx: 5, dy: -3), inverted: false) == CGVector(dx: -5, dy: 3))
        let natural = Fake()
        swipe(mover(natural), natural, [CGVector(dx: -60, dy: 0), CGVector(dx: -60, dy: 0)])
        #expect(natural.frame.origin == CGPoint(x: 16, y: 704))
        let plain = Fake()
        swipe(mover(plain), plain, [CGVector(dx: 0, dy: 60), CGVector(dx: 0, dy: 60)], inverted: false)
        #expect(plain.frame.origin == CGPoint(x: 1104, y: 41))
    }

    @Test func nothingMovesWhileTheFingersDoAndTheMoveEasesIn() {
        let fake = Fake()
        let mover = mover(fake)
        let point = CGPoint(x: fake.frame.midX, y: fake.frame.midY)
        mover.scroll(phase: .began, momentum: [], delta: .zero, inverted: true, at: point, overPiP: { true })
        mover.scroll(phase: .changed, momentum: [], delta: CGVector(dx: -300, dy: 0), inverted: true, at: point, overPiP: { true })
        #expect(fake.moves.isEmpty && fake.lookups == 0)
        mover.scroll(phase: .ended, momentum: [], delta: .zero, inverted: true, at: point, overPiP: { true })
        #expect(fake.moves.count == 12 && fake.moves.last == CGPoint(x: 16, y: 704))
        let xs = fake.moves.map(\.x)
        #expect(zip(xs, xs.dropFirst()).allSatisfy { $0 >= $1 })
        // Momentum after the fingers lift moves nothing more.
        mover.scroll(phase: [], momentum: .changed, delta: CGVector(dx: 300, dy: 0), inverted: true, at: point, overPiP: { true })
        mover.scroll(phase: [], momentum: .ended, delta: .zero, inverted: true, at: point, overPiP: { true })
        #expect(fake.moves.count == 12)
    }

    @Test func withoutThePermissionMacOSAsksOnceAndNothingMoves() {
        let fake = Fake()
        fake.trusted = false
        let mover = mover(fake)
        for _ in 0..<3 { swipe(mover, fake, [CGVector(dx: -300, dy: 0)]) }
        #expect(fake.moves.isEmpty && fake.lookups == 0)
        #expect(fake.prompts == 1)
        fake.trusted = true
        swipe(mover, fake, [CGVector(dx: -300, dy: 0)])
        #expect(fake.frame.origin == CGPoint(x: 16, y: 704))
        #expect(fake.prompts == 1)
    }

    @Test func scrollsElsewhereAndCancelledSwipesAreLeftAlone() {
        let fake = Fake()
        fake.trusted = false
        let mover = mover(fake)
        swipe(mover, fake, [CGVector(dx: -300, dy: 0)], over: false)
        #expect(fake.prompts == 0)
        fake.trusted = true
        swipe(mover, fake, [CGVector(dx: -300, dy: 0)], over: false)
        let point = CGPoint(x: fake.frame.midX, y: fake.frame.midY)
        mover.scroll(phase: .began, momentum: [], delta: .zero, inverted: true, at: point, overPiP: { true })
        mover.scroll(phase: .changed, momentum: [], delta: CGVector(dx: -300, dy: 0), inverted: true, at: point, overPiP: { true })
        mover.scroll(phase: .cancelled, momentum: [], delta: .zero, inverted: true, at: point, overPiP: { true })
        #expect(fake.moves.isEmpty && fake.lookups == 0)
    }

    @Test func screenPointsGoToTheTopLeftSpace() {
        #expect(PiPMover.topLeft(NSPoint(x: 10, y: 800), mainHeight: 900) == CGPoint(x: 10, y: 100))
        #expect(PiPMover.topLeft(NSRect(x: 0, y: 0, width: 1440, height: 875), mainHeight: 900) == CGRect(x: 0, y: 25, width: 1440, height: 875))
    }
}
