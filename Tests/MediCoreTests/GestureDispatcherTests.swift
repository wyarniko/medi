import MediCore
import XCTest

final class GestureDispatcherTests: XCTestCase {
    private let options = DispatchOptions(hapticLevel: .medium, holdPointer: true, ignoreCornerClicks: true)

    func testFingerInACornerFreezesPointerAndArmsClickSuppression() {
        let plan = GestureDispatcher.plan([.candidateBegan(tapZone: .corner(.topLeft))], options: options)
        XCTAssertEqual(plan, [.holdPointerTentatively, .cornerTouchBegan])
    }

    func testFingerOnAPlainEdgeOnlyFreezesPointer() {
        let plan = GestureDispatcher.plan([.candidateBegan(tapZone: nil)], options: options)
        XCTAssertEqual(plan, [.holdPointerTentatively])
    }

    func testCornerClicksCanBeLeftAlone() {
        var options = self.options
        options.ignoreCornerClicks = false
        let plan = GestureDispatcher.plan([.candidateBegan(tapZone: .corner(.topRight))], options: options)
        XCTAssertEqual(plan, [.holdPointerTentatively])
    }

    func testCandidateThatEndsAloneReleasesThePointer() {
        let plan = GestureDispatcher.plan([.candidateEnded(tapped: false)], options: options)
        XCTAssertEqual(plan, [.candidateTouchEnded(tapped: false), .releasePointerHold])
    }

    func testCandidateEndingInTheSameBatchAsASlideKeepsItsHold() {
        let plan = GestureDispatcher.plan([.candidateEnded(tapped: false), .slideBegan(.volume), .step(.volume, direction: 1, fine: false)],
                                          options: options)
        XCTAssertEqual(plan, [
            .candidateTouchEnded(tapped: false),
            .commitPointerHold, .beginControl(.volume), .activity(.volume),
            .haptic(.medium), .stepControl(.volume, direction: 1, fine: false),
        ])
        XCTAssertFalse(plan.contains(.releasePointerHold))
    }

    func testSwipeAlsoKeepsTheHold() {
        let plan = GestureDispatcher.plan([.candidateEnded(tapped: false), .swipeBegan], options: options)
        XCTAssertEqual(plan, [.candidateTouchEnded(tapped: false), .commitPointerHold])
    }

    func testSlideEndReleasesPointerAndClearsActivity() {
        let plan = GestureDispatcher.plan([.slideEnded(.brightness)], options: options)
        XCTAssertEqual(plan, [.releasePointerHold, .endControl(.brightness), .activity(nil)])
    }

    func testHapticsOffMeansNoHapticEffects() {
        var options = self.options
        options.hapticLevel = .off
        let plan = GestureDispatcher.plan([.step(.keyLight, direction: -1, fine: true), .skipTrack(forward: true), .cornerDoubleTap(.topLeft), .bottomDoubleTap],
                                          options: options)
        XCTAssertEqual(plan, [.stepControl(.keyLight, direction: -1, fine: true), .skipTrack(forward: true), .cornerAction(.topLeft), .playPause])
    }

    func testPointerHoldOffMeansNoHoldEffects() {
        var options = self.options
        options.holdPointer = false
        let plan = GestureDispatcher.plan([.candidateBegan(tapZone: nil), .candidateEnded(tapped: false), .slideBegan(.volume),
                                           .slideEnded(.volume), .swipeBegan, .swipeEnded], options: options)
        XCTAssertEqual(plan, [.candidateTouchEnded(tapped: false), .beginControl(.volume), .activity(.volume),
                              .endControl(.volume), .activity(nil)])
    }

    func testTapIsReportedToClickSuppression() {
        let plan = GestureDispatcher.plan([.candidateEnded(tapped: true), .cornerDoubleTap(.topRight)], options: options)
        XCTAssertEqual(plan, [.candidateTouchEnded(tapped: true), .releasePointerHold, .haptic(.medium), .cornerAction(.topRight)])
    }

    func testOnlyPointerClickAndHapticEffectsAreUrgent() {
        let urgent: [GestureEffect] = [.holdPointerTentatively, .commitPointerHold, .releasePointerHold, .cornerTouchBegan,
                                       .candidateTouchEnded(tapped: true), .haptic(.light)]
        let deferred: [GestureEffect] = [.beginControl(.volume), .stepControl(.volume, direction: 1, fine: false), .endControl(.volume),
                                         .skipTrack(forward: false), .playPause, .cornerAction(.bottomLeft), .activity(nil)]
        XCTAssertTrue(urgent.allSatisfy(\.isUrgent))
        XCTAssertFalse(deferred.contains(where: \.isUrgent))
    }

    // MARK: - Seek

    func testSeekSlideScrubsInsteadOfDrivingALevel() {
        var options = self.options
        options.seekSecondsPerMM = 2
        let plan = GestureDispatcher.plan([
            .slideBegan(.seek), .seekMoved(deltaMM: 1.5, dt: 0.016),
            .step(.seek, direction: 1, fine: false), .slideEnded(.seek),
        ], options: options)
        XCTAssertEqual(plan, [
            .commitPointerHold, .beginScrub(secondsPerMM: 2), .activity(.seek),
            .scrubMoved(deltaMM: 1.5, dt: 0.016),
            .scrubStep(direction: 1, haptic: .medium),
            .releasePointerHold, .endScrub, .activity(nil),
        ])
    }

    func testSeekStepsCarryNoHapticWhenHapticsAreOff() {
        var options = self.options
        options.hapticLevel = .off
        let plan = GestureDispatcher.plan([.step(.seek, direction: -1, fine: true)], options: options)
        XCTAssertEqual(plan, [.scrubStep(direction: -1, haptic: nil)])
    }

    func testScrubEffectsRunOnTheMultitouchThread() {
        let scrub: [GestureEffect] = [.beginScrub(secondsPerMM: 1), .scrubMoved(deltaMM: 1, dt: 0.01),
                                      .scrubStep(direction: 1, haptic: .light), .endScrub]
        XCTAssertTrue(scrub.allSatisfy(\.isUrgent))
    }
}
