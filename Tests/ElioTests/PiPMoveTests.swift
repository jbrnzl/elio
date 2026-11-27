import AppKit
import Foundation
import Testing
@testable import Elio

// The mover never reaches the Accessibility API here: a fake window stands in for PIPAgent's,
// and display frames only pass when the test says so.
@MainActor
struct PiPMoveTests {
    // Johann's display and PiP: macOS puts the window 4 points past the side edges, 17 below the top and 16 above the bottom.
    nonisolated static let screen = CGRect(x: 0, y: 33, width: 1728, height: 996)
    nonisolated static let bottomRight = CGRect(x: 1356, y: 820, width: 376, height: 193)
    nonisolated static let left: CGFloat = -4, right: CGFloat = 1356, top: CGFloat = 50, bottom: CGFloat = 820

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
        let first = fake.frame.origin
        #expect(first.x < Self.right && first.x > Self.right - 40 && first.y == Self.bottom)
        // Down and right would leave the screen: the window goes no further than its transparent border allows.
        mover.scroll(phase: .changed, momentum: [], delta: CGVector(dx: 400, dy: 400), inverted: true, at: point, time: 0.032, overPiP: { true })
        #expect(fake.frame.origin == CGPoint(x: 1364, y: 848))
        #expect(PiPMover.followed(Self.bottomRight, travel: CGVector(dx: 5000, dy: 5000), in: Self.screen) == CGPoint(x: 1364, y: 848))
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
        #expect(fake.frame.origin == CGPoint(x: Self.left, y: Self.bottom))
        let up = Fake()
        swipe(mover(up), up, Self.repeated(CGVector(dx: 2, dy: -20), 3))
        up.settle()
        #expect(up.frame.origin == CGPoint(x: Self.right, y: Self.top))
        let both = Fake()
        swipe(mover(both), both, Self.repeated(CGVector(dx: -18, dy: -15), 3))
        both.settle()
        #expect(both.frame.origin == CGPoint(x: Self.left, y: Self.top))
    }

    @Test func aSlowSmallDragFallsBackToItsCorner() {
        let fake = Fake()
        // 60 points over a second: 60 points a second.
        swipe(mover(fake), fake, Self.repeated(CGVector(dx: -1, dy: 0), 60))
        #expect(fake.frame.origin.x < Self.right)
        fake.settle()
        #expect(fake.frame.origin == Self.bottomRight.origin)
    }

    @Test func aSlowLongDragPastTheMiddleLandsOnTheOtherSide() {
        let fake = Fake()
        swipe(mover(fake), fake, Self.repeated(CGVector(dx: -10, dy: 0), 70), step: 0.05)
        fake.settle()
        #expect(fake.frame.origin == CGPoint(x: Self.left, y: Self.bottom))
    }

    @Test func theSnapGoesByTimeAndEndsOnTimeWhenFramesComeLate() {
        let fake = Fake()
        let mover = mover(fake)
        mover.nextFrame = { work in fake.frames.append { fake.now += 0.05; work() } }
        swipe(mover, fake, Self.repeated(CGVector(dx: -20, dy: 0), 3))
        let before = fake.moves.count
        fake.settle()
        #expect(fake.moves.count - before <= 9 && fake.frame.origin == CGPoint(x: Self.left, y: Self.bottom))
    }

    @Test func theOvershootNeverReachesTheEdge() {
        let s = Self.screen, size = Self.bottomRight.size
        let at = { (from: CGPoint, to: CGPoint) in (1...40).map { PiPMover.snapPoint(from: from, to: to, progress: Double($0) / 40, size: size, in: s) } }
        // Towards the bottom there are 28 points before the window may go no further: a bounce of at most half of them.
        let down = at(CGPoint(x: Self.right, y: Self.top), Self.bottomRight.origin).map(\.y)
        #expect(down.max()! > Self.bottom && down.max()! <= Self.bottom + 14)
        let peak = down.firstIndex(of: down.max()!)!
        #expect(down[peak...].count(where: { $0 == down.max()! }) <= 5)
        #expect(zip(down[peak...], down[peak...].dropFirst()).allSatisfy { $0 >= $1 })
        #expect(down.last == Self.bottom)
        // At the sides macOS leaves 8 points: too little to bounce, the window just comes to rest, never against the edge.
        let left = at(Self.bottomRight.origin, CGPoint(x: Self.left, y: Self.bottom)).map(\.x)
        #expect(left.allSatisfy { $0 >= Self.left })
        #expect(zip(left, left.dropFirst()).allSatisfy { $0 >= $1 } && left.last == Self.left)
        // A target as far as the window may go: no overshoot at all.
        let flush = at(CGPoint(x: 600, y: 300), CGPoint(x: -12, y: 21))
        #expect(flush.allSatisfy { $0.x >= -12 && $0.y >= 21 })
        #expect(zip(flush, flush.dropFirst()).allSatisfy { $0.x >= $1.x && $0.y >= $1.y })
        // On a screen with room, the earlier case: towards the left the bounce stays inside it.
        let wide = CGRect(x: 0, y: 25, width: 1440, height: 875)
        let roomy = (1...40).map { PiPMover.snapPoint(from: CGPoint(x: 1104, y: 704), to: CGPoint(x: 16, y: 704), progress: Double($0) / 40,
                                                       size: CGSize(width: 320, height: 180), in: wide).x }
        #expect(roomy.min()! < 16 && roomy.min()! > -12 && roomy.last == 16)
    }

    @Test func johannsPiPFramesAreMeasuredWithTheirNegativeSideInsets() {
        let s = Self.screen
        let measured = [
            (CGRect(x: 1356, y: 50, width: 376, height: 193), "topRight"),
            (CGRect(x: -4, y: 50, width: 376, height: 193), "topLeft"),
            (CGRect(x: 1356, y: 820, width: 376, height: 193), "bottomRight"),
            (CGRect(x: -4, y: 820, width: 376, height: 193), "bottomLeft"),
        ]
        for (frame, corner) in measured {
            let found = PiPMover.cornerInsets(frame, in: s)
            #expect(found?.corner == corner)
            #expect(found?.inset == PiPMover.macOSInsets[corner])
        }
        // A bigger PiP in the middle is in no corner.
        #expect(PiPMover.cornerInsets(CGRect(x: 515, y: 173, width: 1013, height: 550), in: s) == nil)
        #expect(PiPMover.cornerInsets(CGRect(x: -13, y: 50, width: 376, height: 193), in: s) == nil)
    }

    @Test func aSwipeLandsWhereMacOSPutsTheWindowInThatCorner() {
        let s = Self.screen
        let fake = Fake()
        let mover = mover(fake)
        // Before any measure here, where macOS put it on Johann's Mac.
        for (velocity, corner) in [(CGVector(dx: -900, dy: 0), CGPoint(x: Self.left, y: Self.bottom)),
                                   (CGVector(dx: 0, dy: -900), CGPoint(x: Self.right, y: Self.top)),
                                   (CGVector(dx: -900, dy: -900), CGPoint(x: Self.left, y: Self.top))] {
            #expect(PiPMover.corner(start: Self.bottomRight, in: s, travel: .zero, velocity: velocity, insets: mover.insets) == corner)
        }
        // Another PiP size or display: macOS left it bottom left 6 past the edge and 14 above the bottom; that corner keeps it exactly.
        fake.frame.origin = CGPoint(x: -6, y: s.maxY - 193 - 14)
        mover.measure()
        #expect(mover.insets == ["bottomLeft": CGSize(width: -6, height: 14)])
        swipe(mover, fake, Self.repeated(CGVector(dx: 20, dy: 0), 3))
        fake.settle()
        #expect(fake.frame.origin == Self.bottomRight.origin)
        swipe(mover, fake, Self.repeated(CGVector(dx: -20, dy: 0), 3))
        fake.settle()
        #expect(fake.frame.origin == CGPoint(x: -6, y: s.maxY - 193 - 14))
    }

    @Test func onlyAWindowInACornerIsMeasuredAndOnlyWithThePermission() {
        let fake = Fake()
        let mover = mover(fake)
        fake.frame = CGRect(x: 515, y: 173, width: 1013, height: 550)
        mover.measure()
        #expect(mover.insets.isEmpty)
        fake.trusted = false
        fake.frame = Self.bottomRight
        let lookups = fake.lookups
        mover.measure()
        #expect(mover.insets.isEmpty && fake.lookups == lookups && fake.prompts == 0)
    }

    @Test func aMouseDragIsMeasuredOnceTheWindowSettlesWithoutAMouseUp() {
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
        fake.frame.origin = CGPoint(x: Self.left, y: Self.bottom)
        step(1)
        #expect(mover.insets.isEmpty)
        step(3)
        #expect(mover.insets == ["bottomLeft": CGSize(width: -4, height: 16)])
        #expect(pending.isEmpty)
        // A second click starts over: the first wait stops.
        mover.measureWhenSettled()
        mover.measureWhenSettled()
        step(20)
        #expect(pending.isEmpty)
    }

    private func pressAndRelease(_ mover: PiPMover, _ fake: Fake, during change: () -> Void) {
        var pending: [@MainActor () -> Void] = []
        mover.later = { _, work in pending.append(work) }
        var down = true
        mover.buttonDown = { down }
        mover.pressed()
        for _ in 0..<2 where !pending.isEmpty { pending.removeFirst()() }
        change()
        down = false
        for _ in 0..<10 where !pending.isEmpty { pending.removeFirst()() }
    }

    @Test func aResizeIsNotMeasuredAsACorner() {
        let fake = Fake()
        let mover = mover(fake)
        // Dragged from its top-left corner: bigger, its bottom-right corner where it was.
        pressAndRelease(mover, fake) { fake.frame = CGRect(x: 1032, y: 640, width: 696, height: 373) }
        #expect(mover.insets.isEmpty && fake.moves.isEmpty)
        // A plain move keeps its size and lands where macOS puts it: that one is measured.
        pressAndRelease(mover, fake) { fake.frame.origin = CGPoint(x: Self.left, y: Self.top) }
        #expect(mover.insets == ["topLeft": CGSize(width: -4, height: 17)] && fake.moves.isEmpty)
    }

    @Test func insetsFitAWindowOfAnySize() {
        let big = CGRect(x: 1032 + 4, y: 1029 - 373 - 16, width: 696, height: 373)
        #expect(PiPMover.cornerInsets(big, in: Self.screen)?.inset == CGSize(width: -4, height: 16))
        #expect(PiPMover.corner(start: big, in: Self.screen, travel: .zero, velocity: CGVector(dx: -900, dy: -900), insets: [:])
                == CGPoint(x: Self.left, y: Self.top))
        #expect(PiPMover.corner(start: CGRect(x: Self.left, y: Self.top, width: 696, height: 373), in: Self.screen, travel: .zero,
                                velocity: CGVector(dx: 900, dy: 900), insets: [:]) == big.origin)
    }

    @Test func aPressOnThePiPStopsTheSnap() {
        let fake = Fake()
        let mover = mover(fake)
        swipe(mover, fake, Self.repeated(CGVector(dx: -20, dy: 0), 3))
        fake.frame(3)
        let caught = fake.frame.origin, count = fake.moves.count
        mover.later = { _, _ in }
        mover.pressed()
        fake.settle()
        #expect(fake.frame.origin == caught && fake.moves.count == count)
    }

    @Test func aPinchOrAResizeDuringTheGestureLeavesTheWindowToMacOS() {
        let fake = Fake()
        let mover = mover(fake)
        let point = CGPoint(x: fake.frame.midX, y: fake.frame.midY)
        mover.scroll(phase: .began, momentum: [], delta: .zero, inverted: true, at: point, time: 0, overPiP: { true })
        mover.scroll(phase: .changed, momentum: [], delta: CGVector(dx: -20, dy: 0), inverted: true, at: point, time: 0.016, overPiP: { true })
        let count = fake.moves.count
        mover.letGo("pinch on the PiP")
        mover.scroll(phase: .changed, momentum: [], delta: CGVector(dx: -20, dy: 0), inverted: true, at: point, time: 0.032, overPiP: { true })
        mover.scroll(phase: .ended, momentum: [], delta: .zero, inverted: true, at: point, time: 0.04, overPiP: { true })
        fake.settle()
        #expect(fake.moves.count == count)
        // A resize the fingers did not announce: the size changed by the time they lift.
        let other = Fake()
        let second = self.mover(other)
        second.scroll(phase: .began, momentum: [], delta: .zero, inverted: true, at: point, time: 0, overPiP: { true })
        second.scroll(phase: .changed, momentum: [], delta: CGVector(dx: -20, dy: 0), inverted: true, at: point, time: 0.016, overPiP: { true })
        let moves = other.moves.count
        other.frame.size = CGSize(width: 500, height: 257)
        second.scroll(phase: .ended, momentum: [], delta: .zero, inverted: true, at: point, time: 0.03, overPiP: { true })
        other.settle()
        #expect(other.moves.count == moves)
    }

    @Test func theCornerIsOnTheWindowsOwnScreen() {
        // A second display to the left of the main one and lower down, in the top-left space.
        let second = CGRect(x: -1920, y: 200, width: 1920, height: 1055)
        let fake = Fake()
        fake.frame = CGRect(x: -1924, y: 217, width: 376, height: 193)
        fake.bounds = second
        swipe(mover(fake), fake, Self.repeated(CGVector(dx: 20, dy: 20), 3))
        fake.settle()
        #expect(fake.frame.origin == CGPoint(x: -372, y: 1046))
    }

    @Test func theWindowGoesTheWayTheFingersGo() {
        #expect(PiPMover.fingerMove(CGVector(dx: 5, dy: -3), inverted: true) == CGVector(dx: 5, dy: -3))
        #expect(PiPMover.fingerMove(CGVector(dx: 5, dy: -3), inverted: false) == CGVector(dx: -5, dy: 3))
        let plain = Fake()
        swipe(mover(plain), plain, Self.repeated(CGVector(dx: 0, dy: 20), 3), inverted: false)
        plain.settle()
        #expect(plain.frame.origin == CGPoint(x: Self.right, y: Self.top))
    }

    @Test func aNewGestureStopsTheSnapWhereItIs() {
        let fake = Fake()
        let mover = mover(fake)
        swipe(mover, fake, Self.repeated(CGVector(dx: -20, dy: 0), 3))
        fake.frame(4)
        let caught = fake.frame.origin
        #expect(caught.x > Self.left && caught.x < Self.right)
        let point = CGPoint(x: fake.frame.midX, y: fake.frame.midY)
        mover.scroll(phase: .began, momentum: [], delta: .zero, inverted: true, at: point, time: 200, overPiP: { true })
        fake.settle()
        #expect(fake.frame.origin == caught)
        // The new gesture starts from there: a flick right sends it back.
        mover.scroll(phase: .changed, momentum: [], delta: CGVector(dx: 30, dy: 0), inverted: true, at: point, time: 200.02, overPiP: { true })
        mover.scroll(phase: .ended, momentum: [], delta: .zero, inverted: true, at: point, time: 200.025, overPiP: { true })
        fake.settle()
        #expect(fake.frame.origin == Self.bottomRight.origin)
    }

    @Test func aCancelledGestureAndMomentumPutItBack() {
        let fake = Fake()
        let mover = mover(fake)
        swipe(mover, fake, Self.repeated(CGVector(dx: -20, dy: 0), 3), end: .cancelled)
        fake.settle()
        #expect(fake.frame.origin == Self.bottomRight.origin)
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
        #expect(fake.frame.origin == CGPoint(x: Self.left, y: Self.bottom))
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
