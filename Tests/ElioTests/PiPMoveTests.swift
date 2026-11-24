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
        var now: TimeInterval = 0

        // One refresh of the display: time moves on by a sixtieth of a second.
        @MainActor func frame(_ count: Int = 1) {
            for _ in 0..<count where !frames.isEmpty {
                now += 1.0 / 60
                frames.removeFirst()()
            }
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
            pipWindow: { fake.lookups += 1; return window },
            frame: { _ in fake.frame },
            bounds: { _ in fake.bounds })
        mover.send = { _, origin in fake.moves.append(origin); fake.frame.origin = origin }
        mover.prompt = { fake.prompts += 1 }
        mover.nextFrame = { fake.frames.append($0) }
        mover.now = { fake.now }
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

    @Test func whileOneMoveIsSetOnlyTheLatestWaits() async {
        final class Log: @unchecked Sendable {
            let lock = NSLock()
            var points: [CGPoint] = []
            var entered = false
            func add(_ p: CGPoint) { lock.lock(); points.append(p); lock.unlock() }
            var all: [CGPoint] { lock.withLock { points } }
            var hasEntered: Bool { lock.withLock { entered } }
        }
        let log = Log()
        let release = DispatchSemaphore(value: 0)
        let sender = LatestPosition(queue: DispatchQueue(label: "PiPMoveTests")) { @Sendable _, origin in
            if log.all.isEmpty { log.lock.withLock { log.entered = true }; release.wait() }
            log.add(origin)
        }
        let window = NSObject()
        sender.send(window, CGPoint(x: 1, y: 0))
        for _ in 0..<100 where !log.hasEntered { try? await Task.sleep(for: .milliseconds(10)) }
        for x in 2...5 { sender.send(window, CGPoint(x: CGFloat(x), y: 0)) }
        release.signal()
        for _ in 0..<100 where log.all.count < 2 { try? await Task.sleep(for: .milliseconds(10)) }
        try? await Task.sleep(for: .milliseconds(50))
        #expect(log.all == [CGPoint(x: 1, y: 0), CGPoint(x: 5, y: 0)])
        sender.send(window, CGPoint(x: 6, y: 0))
        for _ in 0..<100 where log.all.count < 3 { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(log.all.last == CGPoint(x: 6, y: 0))
    }

    @Test func fingerMovesGoOutAtOnce() {
        let fake = Fake()
        let mover = mover(fake)
        let point = CGPoint(x: fake.frame.midX, y: fake.frame.midY)
        mover.scroll(phase: .began, momentum: [], delta: .zero, inverted: true, at: point, time: 0, overPiP: { true })
        for i in 1...3 {
            mover.scroll(phase: .changed, momentum: [], delta: CGVector(dx: -10, dy: 0), inverted: true, at: point, time: Double(i) * 0.008, overPiP: { true })
        }
        #expect(fake.moves.count == 3 && fake.frames.isEmpty)
        #expect(fake.moves.last == PiPMover.followed(Self.bottomRight, travel: CGVector(dx: -30, dy: 0), in: Self.screen))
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

    @Test func theSnapOvershootsALittleWithoutLeavingTheScreenAndGoesByTime() {
        let s = Self.screen, size = Self.bottomRight.size
        let at = { (from: CGPoint, to: CGPoint) in (0...40).map { PiPMover.snapPoint(from: from, to: to, progress: Double($0) / 40, size: size, in: s) } }
        let path = at(CGPoint(x: 1050, y: 704), CGPoint(x: 16, y: 704))
        #expect(path.last == CGPoint(x: 16, y: 704))
        #expect(path.contains { $0.x < 16 })
        #expect(path.allSatisfy { $0.x >= s.minX && $0.x + 320 <= s.maxX && $0.y >= s.minY && $0.y + 180 <= s.maxY })
        let toEdge = at(CGPoint(x: 600, y: 300), CGPoint(x: 0, y: 25))
        #expect(toEdge.allSatisfy { $0.x >= 0 && $0.y >= 25 } && toEdge.last == CGPoint(x: 0, y: 25))
        // Frames that come late do not stretch the move: it ends on time.
        let fake = Fake()
        let mover = mover(fake)
        mover.nextFrame = { work in fake.frames.append { fake.now += 0.05; work() } }
        swipe(mover, fake, Self.repeated(CGVector(dx: -20, dy: 0), 3))
        let before = fake.moves.count
        fake.settle()
        #expect(fake.moves.count - before <= 9 && fake.frame.origin == CGPoint(x: 16, y: 704))
    }

    @Test func theOvershootNeverReachesTheEdge() {
        let s = Self.screen, size = Self.bottomRight.size
        let at = { (from: CGPoint, to: CGPoint) in (1...40).map { PiPMover.snapPoint(from: from, to: to, progress: Double($0) / 40, size: size, in: s) } }
        // Johann's trace: to 16 from the right, the window sat against x = 0 for a while.
        let left = at(CGPoint(x: 1104, y: 704), CGPoint(x: 16, y: 704)).map(\.x)
        #expect(left.min()! < 16 && left.min()! > s.minX)
        let bottom = left.firstIndex(of: left.min()!)!
        #expect(left[bottom...].count(where: { $0 == left.min()! }) <= 5)
        #expect(zip(left[bottom...], left[bottom...].dropFirst()).allSatisfy { $0 <= $1 })
        // A target on the edge itself leaves no room: no overshoot at all.
        let flush = at(CGPoint(x: 600, y: 300), CGPoint(x: 0, y: 25))
        #expect(flush.allSatisfy { $0.x >= 0 && $0.y >= 25 })
        #expect(zip(flush, flush.dropFirst()).allSatisfy { $0.x >= $1.x && $0.y >= $1.y })
        // The other way, towards the right and the bottom edge.
        let right = at(CGPoint(x: 16, y: 41), CGPoint(x: 1104, y: 704))
        #expect(right.last == CGPoint(x: 1104, y: 704))
        #expect(right.dropLast().allSatisfy { $0.x < s.maxX - 320 && $0.y < s.maxY - 180 })
        #expect(right.contains { $0.x > 1104 })
    }

    @Test func aMouseDragIsMeasuredOnceTheWindowSettlesWithoutAMouseUp() {
        let s = Self.screen
        let fake = Fake()
        let mover = mover(fake)
        var pending: [@MainActor () -> Void] = []
        mover.later = { _, work in pending.append(work) }
        var down = true
        mover.buttonDown = { down }
        let step = { (count: Int) in for _ in 0..<count where !pending.isEmpty { pending.removeFirst()() } }
        mover.measureWhenSettled()
        fake.frame.origin = CGPoint(x: 700, y: 400)
        step(3)
        #expect(mover.insets.isEmpty)
        down = false
        // macOS still moves it into the corner after the button is up.
        step(1)
        fake.frame.origin = CGPoint(x: 18, y: s.maxY - 180 - 22)
        step(1)
        #expect(mover.insets.isEmpty)
        step(3)
        #expect(mover.insets == ["bottomLeft": CGSize(width: 18, height: 22)])
        #expect(pending.isEmpty)
        // A second click starts over: the first wait stops.
        mover.measureWhenSettled()
        mover.measureWhenSettled()
        step(20)
        #expect(pending.isEmpty)
    }

    @Test func aSwipeLandsWhereMacOSPutsTheWindowInThatCorner() {
        let s = Self.screen
        let fake = Fake()
        let mover = mover(fake)
        // Before macOS has placed a window anywhere, the default margin.
        #expect(PiPMover.corner(start: Self.bottomRight, in: s, travel: .zero, velocity: CGVector(dx: -900, dy: 0), insets: mover.insets)
                == CGPoint(x: 16, y: 704))
        // macOS placed it bottom right, 20 and 30 points from the edges: every corner takes that until measured itself.
        fake.frame = CGRect(x: s.maxX - 320 - 20, y: s.maxY - 180 - 30, width: 320, height: 180)
        mover.measure()
        #expect(mover.insets == ["bottomRight": CGSize(width: 20, height: 30)])
        swipe(mover, fake, Self.repeated(CGVector(dx: -20, dy: 0), 3))
        fake.settle()
        #expect(fake.frame.origin == CGPoint(x: 20, y: s.maxY - 180 - 30))
        // After a mouse drag macOS left it bottom left 12 by 12: that corner keeps its own measure.
        fake.frame.origin = CGPoint(x: 12, y: s.maxY - 180 - 12)
        mover.measure()
        #expect(mover.insets["bottomLeft"] == CGSize(width: 12, height: 12) && mover.insets["bottomRight"] == CGSize(width: 20, height: 30))
        swipe(mover, fake, Self.repeated(CGVector(dx: 20, dy: 0), 3))
        fake.settle()
        #expect(fake.frame.origin == CGPoint(x: s.maxX - 320 - 20, y: s.maxY - 180 - 30))
        swipe(mover, fake, Self.repeated(CGVector(dx: -20, dy: 0), 3))
        fake.settle()
        #expect(fake.frame.origin == CGPoint(x: 12, y: s.maxY - 180 - 12))
    }

    @Test func onlyAWindowInACornerIsMeasuredAndOnlyWithThePermission() {
        let fake = Fake()
        let mover = mover(fake)
        fake.frame = CGRect(x: 500, y: 300, width: 320, height: 180)
        mover.measure()
        #expect(mover.insets.isEmpty)
        fake.trusted = false
        fake.frame = Self.bottomRight
        let lookups = fake.lookups
        mover.measure()
        #expect(mover.insets.isEmpty && fake.lookups == lookups && fake.prompts == 0)
        #expect(PiPMover.cornerInsets(CGRect(x: 30, y: 45, width: 320, height: 180), in: Self.screen)?.corner == "topLeft")
    }

    @Test func theCornerIsOnTheWindowsOwnScreen() {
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
