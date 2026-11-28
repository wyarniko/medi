import XCTest
@testable import MediCore

/// Drives an engine with synthetic frames, ~100 Hz like the real hardware.
private final class Rig {
    let engine = EdgeGestureEngine()
    var config = GestureConfig()
    let width: Double
    let height: Double
    var time: Double = 100
    var modifiers = ModifierState()
    private(set) var events: [GestureEvent] = []

    /// Built-in 16" MacBook Pro trackpad by default.
    init(width: Double = 157.8, height: Double = 97.8) {
        self.width = width
        self.height = height
    }

    @discardableResult
    func frame(_ touches: [TouchPoint], dt: Double = 0.01) -> [GestureEvent] {
        time += dt
        let out = engine.process(TouchFrame(time: time, width: width, height: height, touches: touches, modifiers: modifiers),
                                 config: config)
        events += out
        return out
    }

    /// One finger from `from` to `to` in `frames` steps, then lift.
    func drag(from: (Double, Double), to: (Double, Double), frames: Int = 40, id: Int32 = 1, lift: Bool = true) {
        for i in 0...frames {
            let t = Double(i) / Double(frames)
            frame([TouchPoint(id: id, x: from.0 + (to.0 - from.0) * t, y: from.1 + (to.1 - from.1) * t)])
        }
        if lift { frame([]) }
    }

    func tap(at point: (Double, Double), id: Int32 = 1) {
        frame([TouchPoint(id: id, x: point.0, y: point.1)])
        frame([TouchPoint(id: id, x: point.0, y: point.1)], dt: 0.05)
        frame([], dt: 0.05)
    }

    func steps(_ control: EdgeControl) -> [Int] {
        events.compactMap { event in
            if case let .step(c, direction, _) = event, c == control { return direction }
            return nil
        }
    }

    var hasSlide: Bool {
        events.contains { if case .slideBegan = $0 { return true } else { return false } }
    }
}

final class EdgeGestureEngineTests: XCTestCase {
    func testRightEdgeSlideUpRaisesVolume() {
        let rig = Rig()
        rig.drag(from: (155, 30), to: (155, 50.5))
        XCTAssertEqual(rig.steps(.volume), [1, 1, 1, 1])
        XCTAssertEqual(rig.events.first, .candidateBegan(tapZone: nil))
        XCTAssertTrue(rig.events.contains(.slideBegan(.volume)))
        XCTAssertEqual(rig.events.last, .slideEnded(.volume))
    }

    func testLeftEdgeSlideDownLowersBrightness() {
        let rig = Rig()
        rig.drag(from: (2, 70), to: (2, 45))
        XCTAssertEqual(rig.steps(.brightness), [-1, -1, -1, -1, -1])
    }

    func testSwapSides() {
        let rig = Rig()
        rig.config.swapSides = true
        rig.drag(from: (155, 30), to: (155, 41))
        XCTAssertEqual(rig.steps(.brightness), [1, 1])
        XCTAssertTrue(rig.steps(.volume).isEmpty)
    }

    func testTopEdgeSlidesKeyLightSideways() {
        let rig = Rig()
        rig.drag(from: (60, 95), to: (80, 95))
        XCTAssertEqual(rig.steps(.keyLight), [1, 1, 1, 1])
        let other = Rig()
        other.drag(from: (80, 95), to: (65, 95))
        XCTAssertEqual(other.steps(.keyLight), [-1, -1, -1])
    }

    func testMovingInwardIsLeftAlone() {
        let rig = Rig()
        rig.drag(from: (155, 30), to: (140, 31))
        XCTAssertFalse(rig.hasSlide)
        XCTAssertEqual(rig.events, [.candidateBegan(tapZone: nil), .candidateEnded(tapped: false)])
    }

    func testInwardMoveIsReleasedEarly() {
        let rig = Rig()
        // 2 mm straight inward: already handed back to the pointer.
        rig.drag(from: (155, 30), to: (153, 30), frames: 10, lift: false)
        XCTAssertEqual(rig.events, [.candidateBegan(tapZone: nil), .candidateEnded(tapped: false)])
    }

    func testSlightlyWobblySlideIsNotCancelledEarly() {
        let rig = Rig()
        rig.drag(from: (155, 30), to: (154, 41))
        XCTAssertEqual(rig.steps(.volume), [1, 1])
    }

    func testWobblyCornerTapStillCounts() {
        let rig = Rig()
        for _ in 0..<2 {
            rig.frame([TouchPoint(id: 1, x: 3, y: 95)])
            rig.frame([TouchPoint(id: 1, x: 3.9, y: 95.8)], dt: 0.04)
            rig.frame([], dt: 0.04)
        }
        XCTAssertTrue(rig.events.contains(.cornerDoubleTap(.topLeft)))
    }

    func testDiagonalMoveIsLeftAlone() {
        let rig = Rig()
        rig.drag(from: (155, 30), to: (148, 37))
        XCTAssertFalse(rig.hasSlide)
    }

    func testTouchStartingInTheMiddleIsIgnoredEvenIfItReachesTheEdge() {
        let rig = Rig()
        rig.drag(from: (80, 30), to: (155, 30), lift: false)
        rig.drag(from: (155, 30), to: (155, 60))
        XCTAssertTrue(rig.events.isEmpty, "unexpected \(rig.events)")
        // A fresh touch at the edge works.
        rig.drag(from: (155, 30), to: (155, 60))
        XCTAssertEqual(rig.steps(.volume).count, 6)
    }

    func testSecondFingerEndsSlide() {
        let rig = Rig()
        rig.drag(from: (155, 20), to: (155, 32), lift: false)
        let before = rig.steps(.volume).count
        XCTAssertEqual(before, 2)
        rig.frame([TouchPoint(id: 1, x: 155, y: 33), TouchPoint(id: 2, x: 80, y: 40)])
        XCTAssertEqual(rig.events.last, .slideEnded(.volume))
        rig.frame([TouchPoint(id: 1, x: 155, y: 60), TouchPoint(id: 2, x: 80, y: 40)])
        rig.frame([TouchPoint(id: 1, x: 155, y: 70)])
        XCTAssertEqual(rig.steps(.volume).count, before)
        rig.frame([])
        XCTAssertTrue(rig.engine.isIdle)
    }

    func testTwoFingersLandingAtTheEdgeAreIgnored() {
        let rig = Rig()
        rig.frame([TouchPoint(id: 1, x: 155, y: 20), TouchPoint(id: 2, x: 140, y: 20)])
        rig.frame([TouchPoint(id: 1, x: 155, y: 40), TouchPoint(id: 2, x: 140, y: 40)])
        rig.frame([])
        XCTAssertTrue(rig.events.isEmpty)
    }

    func testBottomSwipeSkipsOnce() {
        let rig = Rig()
        rig.drag(from: (50, 2), to: (110, 2))
        XCTAssertEqual(rig.events.filter { $0 == .skipTrack(forward: true) }.count, 1)
        XCTAssertTrue(rig.events.contains(.swipeBegan))
        XCTAssertEqual(rig.events.last, .swipeEnded)

        let back = Rig()
        back.drag(from: (110, 2), to: (80, 2))
        XCTAssertTrue(back.events.contains(.skipTrack(forward: false)))
    }

    func testShortBottomSwipeDoesNothing() {
        let rig = Rig()
        rig.drag(from: (50, 2), to: (60, 2))
        XCTAssertFalse(rig.events.contains { if case .skipTrack = $0 { return true } else { return false } })
    }

    func testMediaStripCanBeDisabled() {
        let rig = Rig()
        rig.config.mediaStripEnabled = false
        rig.drag(from: (50, 2), to: (110, 2))
        XCTAssertTrue(rig.events.isEmpty)
    }

    func testSeekModeScrubsInSteps() {
        let rig = Rig()
        rig.config.bottomMode = .seek
        rig.drag(from: (50, 2), to: (70.5, 2), lift: false)
        XCTAssertEqual(rig.engine.activeControl, .seek)
        rig.frame([])
        XCTAssertEqual(rig.steps(.seek), [1, 1, 1, 1])
        XCTAssertEqual(rig.events.first, .candidateBegan(tapZone: nil))
        XCTAssertTrue(rig.events.contains(.slideBegan(.seek)))
        XCTAssertEqual(rig.events.last, .slideEnded(.seek))
        XCTAssertFalse(rig.events.contains { if case .skipTrack = $0 { return true } else { return false } })
        XCTAssertFalse(rig.events.contains(.swipeBegan))

        let back = Rig()
        back.config.bottomMode = .seek
        back.drag(from: (110, 2), to: (89.5, 2))
        XCTAssertEqual(back.steps(.seek), [-1, -1, -1, -1])
    }

    func testSeekReportsEveryMillimetreOfTravel() {
        let rig = Rig()
        rig.config.bottomMode = .seek
        rig.drag(from: (60, 2), to: (90, 2), lift: false)
        rig.drag(from: (90, 2), to: (75, 2))
        let moves = rig.events.compactMap { event -> (Double, Double)? in
            if case let .seekMoved(delta, dt) = event { return (delta, dt) }
            return nil
        }
        // Nothing lost before the slide was recognised: net travel is exactly 30 - 15.
        XCTAssertEqual(moves.map(\.0).reduce(0, +), 15, accuracy: 1e-9)
        XCTAssertEqual(moves.map { abs($0.0) }.reduce(0, +), 45, accuracy: 1e-9)
        XCTAssertTrue(moves.allSatisfy { $0.1 > 0 })
    }

    func testOnlySeekSlidesReportMoves() {
        let rig = Rig()
        rig.drag(from: (155, 30), to: (155, 60))
        XCTAssertFalse(rig.events.contains { if case .seekMoved = $0 { return true } else { return false } })
    }

    func testSeekCanGoBothWaysInOneSlide() {
        let rig = Rig()
        rig.config.bottomMode = .seek
        rig.drag(from: (60, 2), to: (80.5, 2), lift: false)
        rig.drag(from: (80.5, 2), to: (60, 2))
        XCTAssertEqual(rig.steps(.seek), [1, 1, 1, 1, -1, -1, -1, -1])
    }

    func testSeekHasNoFineSteps() {
        let rig = Rig()
        rig.config.bottomMode = .seek
        rig.config.preciseSliding = true
        rig.modifiers = ModifierState(option: true, shift: true)
        rig.drag(from: (50, 2), to: (70.5, 2))
        XCTAssertEqual(rig.steps(.seek), [1, 1, 1, 1])
        XCTAssertFalse(rig.events.contains { if case .step(_, _, true) = $0 { return true } else { return false } })
    }

    func testSeekModeCanBeDisabled() {
        let rig = Rig()
        rig.config.bottomMode = .seek
        rig.config.mediaStripEnabled = false
        rig.drag(from: (50, 2), to: (110, 2))
        XCTAssertTrue(rig.events.isEmpty)
        XCTAssertFalse(rig.config.isEnabled(.seek))
    }

    func testSeekModeKeepsBottomDoubleTap() {
        let rig = Rig()
        rig.config.bottomMode = .seek
        rig.config.bottomDoubleTapEnabled = true
        rig.tap(at: (80, 2))
        rig.tap(at: (80, 2))
        XCTAssertTrue(rig.events.contains(.bottomDoubleTap))
        XCTAssertTrue(rig.steps(.seek).isEmpty)
    }

    func testSeekSlideFromBottomCornerStillSeeks() {
        let rig = Rig()
        rig.config.bottomMode = .seek
        rig.config.activeCorners = [.bottomRight]
        rig.drag(from: (155, 3), to: (130, 3))
        XCTAssertFalse(rig.steps(.seek).isEmpty)
        XCTAssertTrue(rig.steps(.seek).allSatisfy { $0 == -1 })
    }

    func testCornerDoubleTapFiresAction() {
        let rig = Rig()
        rig.tap(at: (3, 95))
        XCTAssertEqual(rig.events, [.candidateBegan(tapZone: .corner(.topLeft)), .candidateEnded(tapped: true)])
        rig.time += 0.1
        rig.tap(at: (4, 94))
        XCTAssertEqual(rig.events.last, .cornerDoubleTap(.topLeft))
    }

    func testSlowSecondTapDoesNotFire() {
        let rig = Rig()
        rig.tap(at: (154, 95))
        rig.time += 0.6
        rig.tap(at: (154, 95))
        XCTAssertFalse(rig.events.contains(.cornerDoubleTap(.topRight)))
        // ...but a third quick tap pairs with the second.
        rig.time += 0.1
        rig.tap(at: (154, 95))
        XCTAssertTrue(rig.events.contains(.cornerDoubleTap(.topRight)))
    }

    func testTapsInDifferentCornersDoNotPair() {
        let rig = Rig()
        rig.tap(at: (3, 95))
        rig.tap(at: (154, 95))
        XCTAssertFalse(rig.events.contains { if case .cornerDoubleTap = $0 { return true } else { return false } })
    }

    func testCornerWithoutActionIsNotATapZone() {
        let rig = Rig()
        rig.config.activeCorners = []
        rig.tap(at: (3, 95))
        rig.tap(at: (3, 95))
        XCTAssertEqual(rig.events.first, .candidateBegan(tapZone: nil))
        XCTAssertFalse(rig.events.contains(.candidateEnded(tapped: true)))
    }

    func testSlideFromCornerBecomesEdgeSlide() {
        let rig = Rig()
        rig.config.activeCorners = [.bottomRight]
        rig.drag(from: (155, 3), to: (155, 25))
        XCTAssertEqual(rig.events.first, .candidateBegan(tapZone: .corner(.bottomRight)))
        XCTAssertEqual(rig.steps(.volume).count, 4)
        rig.drag(from: (153, 3), to: (125, 3))
        XCTAssertTrue(rig.events.contains(.skipTrack(forward: false)))
    }

    func testBottomDoubleTapPlayPause() {
        let rig = Rig()
        rig.tap(at: (80, 2))
        rig.tap(at: (80, 2))
        XCTAssertFalse(rig.events.contains(.bottomDoubleTap))
        rig.config.bottomDoubleTapEnabled = true
        rig.tap(at: (80, 2))
        rig.tap(at: (81, 2))
        XCTAssertTrue(rig.events.contains(.bottomDoubleTap))
    }

    func testActiveAreaLimitsSideEdges() {
        let rig = Rig()
        rig.config.activeArea = .half
        rig.drag(from: (155, 70), to: (155, 90))
        XCTAssertFalse(rig.hasSlide)
        rig.drag(from: (155, 20), to: (155, 40))
        XCTAssertEqual(rig.steps(.volume).count, 4)
    }

    func testRequiredKey() {
        let rig = Rig()
        rig.config.requiredKey = .option
        rig.drag(from: (155, 20), to: (155, 40))
        XCTAssertFalse(rig.hasSlide)
        rig.modifiers.option = true
        rig.drag(from: (155, 20), to: (155, 40))
        XCTAssertTrue(rig.hasSlide)
    }

    func testRequiredKeyDoesNotBlockCornerTaps() {
        let rig = Rig()
        rig.config.requiredKey = .fn
        rig.tap(at: (3, 95))
        rig.tap(at: (3, 95))
        XCTAssertTrue(rig.events.contains(.cornerDoubleTap(.topLeft)))
    }

    func testFineControlWithShiftOption() {
        let rig = Rig()
        rig.modifiers.shift = true
        rig.modifiers.option = true
        rig.drag(from: (155, 20), to: (155, 30.2))
        let fineSteps = rig.events.filter { $0 == .step(.volume, direction: 1, fine: true) }
        XCTAssertEqual(fineSteps.count, 4) // 2.5 mm each
    }

    func testPreciseSlidingIsAlwaysFine() {
        let rig = Rig()
        rig.config.preciseSliding = true
        rig.drag(from: (155, 20), to: (155, 26))
        XCTAssertEqual(rig.events.filter { $0 == .step(.volume, direction: 1, fine: true) }.count, 2)
    }

    func testDisabledControlIsNotAnEdge() {
        let rig = Rig()
        rig.config.volumeEnabled = false
        rig.drag(from: (155, 20), to: (155, 40))
        XCTAssertTrue(rig.events.isEmpty)
    }

    func testTypingGuard() {
        let rig = Rig()
        rig.modifiers.typingRecently = true
        rig.drag(from: (155, 20), to: (155, 40))
        XCTAssertTrue(rig.events.isEmpty)
    }

    func testMagicTrackpadSize() {
        let rig = Rig(width: 156, height: 110.4)
        rig.drag(from: (152, 30), to: (152, 50.5))
        XCTAssertEqual(rig.steps(.volume).count, 4)
        rig.tap(at: (152, 107))
        rig.tap(at: (152, 107))
        XCTAssertTrue(rig.events.contains(.cornerDoubleTap(.topRight)))
    }

    func testDisablingMidSlideEndsIt() {
        let rig = Rig()
        rig.drag(from: (155, 20), to: (155, 30), lift: false)
        rig.config.enabled = false
        rig.frame([TouchPoint(id: 1, x: 155, y: 40)])
        XCTAssertEqual(rig.events.last, .slideEnded(.volume))
        rig.frame([])
        rig.config.enabled = true
        XCTAssertTrue(rig.engine.isIdle)
    }

    func testRestingFingerThatLaterSlidesStillWorks() {
        let rig = Rig()
        for _ in 0..<50 { rig.frame([TouchPoint(id: 1, x: 155, y: 20)]) }
        rig.drag(from: (155, 20), to: (155, 31), id: 1)
        XCTAssertEqual(rig.steps(.volume).count, 2)
    }
}
