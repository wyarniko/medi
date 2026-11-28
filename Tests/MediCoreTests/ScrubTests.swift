import XCTest
@testable import MediCore

final class ScrubTests: XCTestCase {
    func testSlowFingerUsesBaseGain() {
        var acceleration = ScrubAcceleration(secondsPerMM: 1)
        var total = 0.0
        // 10 mm/s: 0.1 mm per 10 ms frame.
        for _ in 0..<100 { total += acceleration.seconds(forDeltaMM: 0.1, dt: 0.01) }
        XCTAssertEqual(total, 10, accuracy: 1e-9)
    }

    func testFastFlickCoversMuchMore() {
        var slow = ScrubAcceleration(secondsPerMM: 1)
        var fast = ScrubAcceleration(secondsPerMM: 1)
        var slowTotal = 0.0, fastTotal = 0.0
        for _ in 0..<100 { slowTotal += slow.seconds(forDeltaMM: 0.3, dt: 0.01) }   // 30 mm at 30 mm/s
        for _ in 0..<10 { fastTotal += fast.seconds(forDeltaMM: 3, dt: 0.01) }      // 30 mm at 300 mm/s
        XCTAssertGreaterThan(fastTotal, slowTotal * 4)
        XCTAssertLessThanOrEqual(fastTotal, 30 * 8 + 1e-9)
    }

    func testDirectionIsKept() {
        var acceleration = ScrubAcceleration(secondsPerMM: 2)
        XCTAssertEqual(acceleration.seconds(forDeltaMM: -0.1, dt: 0.01), -0.2, accuracy: 1e-9)
    }

    func testBogusIntervalDoesNotExplode() {
        var acceleration = ScrubAcceleration(secondsPerMM: 1)
        let seconds = acceleration.seconds(forDeltaMM: 0.5, dt: 0)
        XCTAssertTrue(seconds.isFinite)
        XCTAssertLessThanOrEqual(seconds, 0.5 * 8)
    }

    func testRestingAfterAFlickStartsSlowAgain() {
        var acceleration = ScrubAcceleration(secondsPerMM: 1)
        for _ in 0..<10 { _ = acceleration.seconds(forDeltaMM: 3, dt: 0.01) }   // 300 mm/s flick
        // Finger rests 0.3 s, then creeps 0.1 mm: that is fine-tuning, not a flick.
        XCTAssertEqual(acceleration.seconds(forDeltaMM: 0.1, dt: 0.3), 0.1, accuracy: 0.001)
    }

    func testSpeedStillSmoothsBetweenFrames() {
        var acceleration = ScrubAcceleration(secondsPerMM: 1)
        for _ in 0..<10 { _ = acceleration.seconds(forDeltaMM: 3, dt: 0.01) }
        // One slower frame right after a flick keeps most of the boost.
        XCTAssertGreaterThan(acceleration.seconds(forDeltaMM: 0.1, dt: 0.01), 0.1 * 3)
    }

    func testTimelineKeepsPlaybackThatRanDuringAPause() {
        var timeline = ScrubTimeline(start: PlaybackPosition(time: 100, duration: 600), at: 0)
        XCTAssertEqual(timeline.target(for: 5), 105)
        timeline.confirm(PlaybackPosition(time: 105, duration: 600), offset: 5, at: 0.1)
        XCTAssertFalse(timeline.isStale(at: 0.2))
        // The finger rests 4 s; the video plays on to 109.
        XCTAssertTrue(timeline.isStale(at: 4.1))
        timeline.refresh(PlaybackPosition(time: 109, duration: 600), at: 4.1)
        // A 1 s nudge forward goes to 110, never back to 106.
        XCTAssertEqual(timeline.target(for: 6), 110)
        XCTAssertEqual(timeline.target(for: 4), 108)
    }

    func testTimelineKeepsDurationWhenThePlayerOmitsIt() {
        var timeline = ScrubTimeline(start: PlaybackPosition(time: 10, duration: 60), at: 0)
        timeline.confirm(PlaybackPosition(time: 20, duration: nil), offset: 10, at: 1)
        XCTAssertEqual(timeline.target(for: 1000), 59.5)
    }

    func testBoostRampsSmoothly() {
        let acceleration = ScrubAcceleration(secondsPerMM: 1)
        XCTAssertEqual(acceleration.boost(atSpeed: 0), 1)
        XCTAssertEqual(acceleration.boost(atSpeed: 1000), 8)
        let mid = acceleration.boost(atSpeed: 120)
        XCTAssertGreaterThan(mid, 1)
        XCTAssertLessThan(mid, 8)
    }

    func testTargetStaysInsideTheMedia() {
        let start = PlaybackPosition(time: 100, duration: 600)
        XCTAssertEqual(PlaybackPosition.target(from: start, offset: 25), 125)
        XCTAssertEqual(PlaybackPosition.target(from: start, offset: -500), 0)
        XCTAssertEqual(PlaybackPosition.target(from: start, offset: 1000), 599.5)
        let live = PlaybackPosition(time: 100, duration: nil)
        XCTAssertEqual(PlaybackPosition.target(from: live, offset: 1000), 1100)
    }

    func testParsesPageReply() {
        XCTAssertEqual(PlaybackPosition(scriptReply: "12.5,600"), PlaybackPosition(time: 12.5, duration: 600))
        XCTAssertEqual(PlaybackPosition(scriptReply: "12.5,-1")?.duration, nil)
        XCTAssertNil(PlaybackPosition(scriptReply: ""))
        XCTAssertNil(PlaybackPosition(scriptReply: "NaN,600"))
        XCTAssertEqual(PlaybackPosition(time: 30, duration: 120).fraction, 0.25)
    }

    func testFormatsTime() {
        XCTAssertEqual(formatPlaybackTime(0), "0:00")
        XCTAssertEqual(formatPlaybackTime(83.9), "1:23")
        XCTAssertEqual(formatPlaybackTime(3723), "1:02:03")
        XCTAssertEqual(formatPlaybackTime(.nan), "0:00")
    }
}
