import MediCore
import XCTest

/// A scripted monitor: answers DDC reads with `current`/`max`, or not at all.
private final class FakeLink: DDCLink {
    var current: Int
    var max: Int
    var answers = true
    var reads = 0
    var writes: [Int] = []

    init(current: Int, max: Int = 100) {
        self.current = current
        self.max = max
    }

    func readBrightness() -> (current: Int, max: Int)? {
        reads += 1
        return answers ? (current, max) : nil
    }

    func writeBrightness(_ value: Int) -> Bool {
        writes.append(value)
        current = value
        return true
    }
}

private final class FakeTransport: DDCTransport {
    var links: [DisplayID: FakeLink] = [:]
    var lookups = 0

    func link(for display: DisplayID) -> DDCLink? {
        lookups += 1
        return links[display]
    }
}

final class ExternalBrightnessTests: XCTestCase {
    private var now: TimeInterval = 1000
    private let queue = DispatchQueue(label: "test.ddc")
    private var transport = FakeTransport()
    private var reported: [(DisplayID, Double?)] = []
    private var external: ExternalBrightness!

    override func setUp() {
        super.setUp()
        transport = FakeTransport()
        reported = []
        external = ExternalBrightness(transport: transport, clock: { [unowned self] in self.now }, queue: queue)
        external.onLevel = { [unowned self] display, level in self.reported.append((display, level)) }
    }

    private func drain() { queue.sync {} }

    func testStepsArrivingTogetherBecomeOneWrite() {
        let link = FakeLink(current: 50)
        transport.links[1] = link
        external.step(display: 1, direction: 1, fine: false)
        external.step(display: 1, direction: 1, fine: false)
        external.step(display: 1, direction: 1, fine: false)
        drain()
        // 0.5 → 0.5625 → 0.625 → 0.6875
        XCTAssertEqual(link.writes, [69])
        XCTAssertEqual(link.reads, 1)
        XCTAssertEqual(reported.last?.1, 0.6875)
        XCTAssertEqual(external.level(for: 1), 0.6875)
    }

    func testOffGridLevelFromTheMonitorButtonsSnapsToTheGrid() {
        let link = FakeLink(current: 37)   // between 5/16 and 6/16
        transport.links[1] = link
        external.step(display: 1, direction: 1, fine: false)
        drain()
        XCTAssertEqual(link.writes, [38])   // 6/16 of 100, rounded
    }

    func testFreshLevelIsNotReReadButStaleOneIs() {
        let link = FakeLink(current: 50)
        transport.links[1] = link
        external.prepare(display: 1)
        drain()
        XCTAssertEqual(link.reads, 1)

        external.step(display: 1, direction: 1, fine: false)
        drain()
        XCTAssertEqual(link.reads, 1, "written moments ago: trust the cache")

        now += 11
        link.current = 10   // the monitor's own buttons changed it
        external.step(display: 1, direction: 1, fine: false)
        drain()
        XCTAssertEqual(link.reads, 2)
        XCTAssertEqual(link.writes.last, 13)   // 0.1 → 2/16 = 0.125 → 12.5 → 13
    }

    func testMonitorThatNeverAnswersIsReportedAndRetriedLater() {
        let link = FakeLink(current: 50)
        link.answers = false
        transport.links[1] = link
        external.step(display: 1, direction: 1, fine: false)
        drain()
        XCTAssertEqual(reported.count, 1)
        XCTAssertNil(reported[0].1)
        XCTAssertEqual(transport.lookups, 1)

        external.step(display: 1, direction: 1, fine: false)
        drain()
        XCTAssertEqual(transport.lookups, 1, "left alone during the backoff")

        now += 11
        link.answers = true
        external.step(display: 1, direction: 1, fine: false)
        drain()
        XCTAssertEqual(transport.lookups, 2)
        XCTAssertEqual(link.writes, [56])
    }

    func testDisplayWithoutADDCServiceIsReportedOnce() {
        external.step(display: 9, direction: 1, fine: false)
        external.step(display: 9, direction: 1, fine: false)
        drain()
        XCTAssertEqual(transport.lookups, 1)
        XCTAssertEqual(reported.count, 1)
        XCTAssertNil(reported[0].1)
    }

    func testPanelLevelRefreshesInTheBackgroundAtMostEveryFewSeconds() {
        let link = FakeLink(current: 80)
        transport.links[1] = link
        XCTAssertNil(external.level(for: 1), "nothing known yet")
        drain()
        XCTAssertEqual(external.level(for: 1), 0.8)
        drain()
        XCTAssertEqual(link.reads, 1, "second ask within the refresh window reads nothing")
        now += 6
        _ = external.level(for: 1)
        drain()
        XCTAssertEqual(link.reads, 1, "cached level is still fresh enough for the resync age")
        now += 6
        _ = external.level(for: 1)
        drain()
        XCTAssertEqual(link.reads, 2)
    }

    func testForgettingDisplaysDropsCachesAndLinks() {
        let link = FakeLink(current: 50)
        transport.links[1] = link
        external.prepare(display: 1)
        drain()
        external.forgetDisplays()
        drain()
        XCTAssertNil(external.level(for: 1))
        drain()
        XCTAssertEqual(transport.lookups, 2, "the link is looked up again after the displays changed")
    }
}
