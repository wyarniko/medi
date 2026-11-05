import MediCore
import XCTest

final class BrightnessStepTests: XCTestCase {
    func testStepsOnTheSixteenthGrid() {
        XCTAssertEqual(BrightnessStep.next(from: 0.5, direction: 1, fine: false), 0.5625)
        XCTAssertEqual(BrightnessStep.next(from: 0.5, direction: -1, fine: false), 0.4375)
    }

    func testFineStepIsAQuarter() {
        XCTAssertEqual(BrightnessStep.next(from: 0.5, direction: 1, fine: true), 0.515625)
    }

    func testOffGridLevelSnapsToTheNextGridPoint() {
        // 0.37 sits between 5/16 and 6/16.
        XCTAssertEqual(BrightnessStep.next(from: 0.37, direction: 1, fine: false), 6.0 / 16)
        XCTAssertEqual(BrightnessStep.next(from: 0.37, direction: -1, fine: false), 5.0 / 16)
    }

    func testClampsAtTheEnds() {
        XCTAssertEqual(BrightnessStep.next(from: 1, direction: 1, fine: false), 1)
        XCTAssertEqual(BrightnessStep.next(from: 0, direction: -1, fine: false), 0)
        XCTAssertEqual(BrightnessStep.next(from: 0.99, direction: 1, fine: false), 1)
    }
}
