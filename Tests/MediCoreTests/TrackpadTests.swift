import MediCore
import XCTest

final class TrackpadTests: XCTestCase {
    private func raw(width: Int32 = 15780, height: Int32 = 9780, family: Int32 = 105, builtIn: Bool = false, product: String? = nil) -> RawMultitouchDevice {
        RawMultitouchDevice(id: 7, surfaceWidth: width, surfaceHeight: height, familyID: family, isBuiltIn: builtIn, productName: product)
    }

    func testBuiltInTrackpadIsNamedAndMeasuredInMillimetres() {
        let info = TrackpadInfo(identifying: raw(builtIn: true, product: "Apple Internal Keyboard / Trackpad"))
        XCTAssertEqual(info?.name, "Built-in Trackpad")
        XCTAssertEqual(info?.widthMM, 157.8)
        XCTAssertEqual(info?.heightMM, 97.8)
        XCTAssertEqual(info?.sizeDescription, "158 × 98 mm")
    }

    func testExternalTrackpadUsesItsProductNameOrAFallback() {
        XCTAssertEqual(TrackpadInfo(identifying: raw(width: 16000, height: 11490, product: "Magic Trackpad 2"))?.name, "Magic Trackpad 2")
        XCTAssertEqual(TrackpadInfo(identifying: raw(product: ""))?.name, "Magic Trackpad")
        XCTAssertEqual(TrackpadInfo(identifying: raw())?.name, "Magic Trackpad")
    }

    func testMagicMouseIsNotATrackpad() {
        XCTAssertNil(TrackpadInfo(identifying: raw(family: 112)))
        XCTAssertNil(TrackpadInfo(identifying: raw(family: 113)))
        XCTAssertNil(TrackpadInfo(identifying: raw(product: "Magic Mouse")))
    }

    func testTinySurfacesAreNotTrackpads() {
        XCTAssertNil(TrackpadInfo(identifying: raw(width: 5000, height: 4000)))   // smaller than 6 cm
        XCTAssertNil(TrackpadInfo(identifying: raw(width: 20000, height: 1000)))  // Touch Bar shape
        XCTAssertNil(TrackpadInfo(identifying: raw(width: 0, height: 0)))         // size unknown
    }

    func testBuiltInSortsFirstThenByName() {
        let b = TrackpadInfo(id: 1, name: "Magic Trackpad B", isBuiltIn: false, widthMM: 160, heightMM: 115, familyID: 105)
        let a = TrackpadInfo(id: 2, name: "Magic Trackpad A", isBuiltIn: false, widthMM: 160, heightMM: 115, familyID: 105)
        let built = TrackpadInfo(id: 3, name: "Built-in Trackpad", isBuiltIn: true, widthMM: 158, heightMM: 98, familyID: 105)
        XCTAssertEqual(TrackpadInfo.sorted([b, a, built]).map(\.id), [3, 2, 1])
    }

    func testOnlyContactsCountAndTheyAreScaledToMillimetres() {
        let trackpad = TrackpadInfo(id: 1, name: "T", isBuiltIn: true, widthMM: 100, heightMM: 50, familyID: 105)
        let raw = [
            RawTouch(id: 1, state: 4, x: 0.5, y: 0.5),   // touching
            RawTouch(id: 2, state: 3, x: 1, y: 0),       // make touch
            RawTouch(id: 3, state: 2, x: 0.1, y: 0.1),   // hover
            RawTouch(id: 4, state: 5, x: 0.2, y: 0.2),   // break
            RawTouch(id: 5, state: 6, x: 0.3, y: 0.3),   // linger
        ]
        XCTAssertEqual(TouchPoint.contacts(in: raw, on: trackpad), [
            TouchPoint(id: 1, x: 50, y: 25),
            TouchPoint(id: 2, x: 100, y: 0),
        ])
    }
}
