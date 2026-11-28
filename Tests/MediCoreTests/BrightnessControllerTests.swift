import MediCore
import XCTest

private final class FakeProbe: DisplayProbe {
    var underPointer: DisplayID = 1
    var builtIn: Set<DisplayID> = [1]
    var appleDisplays: Set<DisplayID> = [2]
    var levels: [DisplayID: Double] = [1: 0.5, 2: 0.5]
    var sets: [(DisplayID, Double)] = []

    func displayUnderPointer() -> DisplayID { underPointer }
    func isBuiltIn(_ display: DisplayID) -> Bool { builtIn.contains(display) }
    func canChangeBrightness(_ display: DisplayID) -> Bool { appleDisplays.contains(display) }
    func brightness(of display: DisplayID) -> Double? { levels[display] }
    func setBrightness(_ level: Double, of display: DisplayID) -> Bool {
        sets.append((display, level))
        levels[display] = level
        return true
    }
}

private final class NoDDC: DDCTransport {
    var asked: [DisplayID] = []
    func link(for display: DisplayID) -> DDCLink? {
        asked.append(display)
        return nil
    }
}

final class BrightnessControllerTests: XCTestCase {
    private let probe = FakeProbe()
    private let ddc = NoDDC()
    private let queue = DispatchQueue(label: "test.ddc")
    private var keys: [(Int, Bool)] = []
    private var shown: [(DisplayID, Double)] = []
    private var controller: BrightnessController!

    override func setUp() {
        super.setUp()
        let external = ExternalBrightness(transport: ddc, clock: { 0 }, queue: queue)
        controller = BrightnessController(probe: probe, external: external) { [unowned self] direction, fine in
            self.keys.append((direction, fine))
        }
        controller.onLevel = { [unowned self] display, level in self.shown.append((display, level)) }
    }

    func testRoutes() {
        XCTAssertEqual(controller.route(for: 1), .keys)
        XCTAssertEqual(controller.route(for: 2), .displayServices)
        XCTAssertEqual(controller.route(for: 3), .ddc)
    }

    func testBuiltInDisplayUsesTheBrightnessKeys() {
        controller.beginSlide()
        controller.step(1, fine: true)
        XCTAssertEqual(keys.count, 1)
        XCTAssertEqual(keys[0].0, 1)
        XCTAssertTrue(keys[0].1)
        XCTAssertTrue(probe.sets.isEmpty)
        XCTAssertTrue(shown.isEmpty, "macOS shows its own display")
    }

    func testAppleDisplayStepsOnTheGridAndShowsALevel() {
        probe.underPointer = 2
        controller.beginSlide()
        controller.step(-1, fine: false)
        XCTAssertEqual(probe.sets.count, 1)
        XCTAssertEqual(probe.sets[0].1, 0.4375)
        XCTAssertEqual(shown.count, 1)
        XCTAssertEqual(shown[0].1, 0.4375)
        XCTAssertTrue(keys.isEmpty)
    }

    func testDisplayIsChosenWhenTheSlideBeginsNotPerStep() {
        probe.underPointer = 2
        controller.beginSlide()
        probe.underPointer = 1   // pointer wandered to the built-in display
        controller.step(1, fine: false)
        XCTAssertEqual(probe.sets.count, 1, "still the Apple display")
        XCTAssertTrue(keys.isEmpty)
        controller.endSlide()
        controller.step(1, fine: false)
        XCTAssertEqual(keys.count, 1, "no slide: follows the pointer")
    }

    func testOtherMonitorsGoToDDC() {
        probe.underPointer = 3
        controller.beginSlide()
        queue.sync {}
        XCTAssertEqual(ddc.asked, [3], "prepared ahead of the first step")
        controller.step(1, fine: false)
        queue.sync {}
        XCTAssertTrue(keys.isEmpty)
        XCTAssertTrue(probe.sets.isEmpty)
    }

    func testPanelLevelFollowsThePointer() {
        probe.underPointer = 2
        probe.levels[2] = 0.25
        XCTAssertEqual(controller.level, 0.25)
        probe.underPointer = 3
        XCTAssertNil(controller.level)
    }
}
