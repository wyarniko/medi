import MediCore
import XCTest

final class SettingsTests: XCTestCase {
    func testRoundTripsThroughJSON() throws {
        var settings = Settings()
        settings.swapSides = true
        settings.sensitivity = 0.2
        settings.hapticLevel = .strong
        settings.cornerActions[.bottomLeft] = .openApp
        settings.cornerApps[.bottomLeft] = "/Applications/Safari.app"
        let data = try JSONEncoder().encode(settings)
        XCTAssertEqual(try JSONDecoder().decode(Settings.self, from: data), settings)
    }

    func testMissingFieldsKeepTheirDefaults() throws {
        let data = Data(#"{"enabled": false, "edgeWidthMM": 9}"#.utf8)
        let settings = try JSONDecoder().decode(Settings.self, from: data)
        XCTAssertFalse(settings.enabled)
        XCTAssertEqual(settings.edgeWidthMM, 9)
        XCTAssertEqual(settings.hapticLevel, .medium)
        XCTAssertEqual(settings.cornerActions, Corner.defaultActions)
    }

    func testMigratesTheFirstReleaseLayout() {
        let legacy: [String: Any] = [
            "enabled": false,
            "swapSides": true,
            "activeArea": "half",
            "requiredKey": "fn",
            "sensitivity": 1.0,
            "hapticLevel": "light",
            "appearance": "dark",
            "corner.topLeft": "lockScreen",
            "corner.bottomRight": "openApp",
            "cornerApp.bottomRight": "/Applications/Music.app",
            "corner.topRight": "not-an-action",
        ]
        let settings = Settings(legacy: legacy)
        XCTAssertFalse(settings.enabled)
        XCTAssertTrue(settings.swapSides)
        XCTAssertEqual(settings.activeArea, .half)
        XCTAssertEqual(settings.requiredKey, .fn)
        XCTAssertEqual(settings.sensitivity, 1.0)
        XCTAssertEqual(settings.hapticLevel, .light)
        XCTAssertEqual(settings.appearance, .dark)
        XCTAssertEqual(settings.action(for: .topLeft), .lockScreen)
        XCTAssertEqual(settings.action(for: .bottomRight), .openApp)
        XCTAssertEqual(settings.cornerApps[.bottomRight], "/Applications/Music.app")
        // Unknown values and missing keys fall back to the defaults.
        XCTAssertEqual(settings.action(for: .topRight), .mute)
        XCTAssertTrue(settings.volumeEnabled)
    }

    func testEmptyLegacyLayoutIsTheDefaults() {
        XCTAssertEqual(Settings(legacy: [:]), Settings())
    }

    func testGestureConfigIsDerived() {
        var settings = Settings()
        settings.sensitivity = 0          // slow
        settings.cornerActions[.bottomLeft] = .openApp   // no app chosen: not active
        settings.cornerActions[.topRight] = .none
        settings.swapSides = true
        let config = settings.gestureConfig
        XCTAssertEqual(config.stepDistanceMM, 8)
        XCTAssertEqual(config.activeCorners, [.topLeft])
        XCTAssertEqual(config.control(for: .left), .volume)

        settings.sensitivity = 1          // fast
        XCTAssertEqual(settings.gestureConfig.stepDistanceMM, 3)
    }

    func testDispatchOptionsAreDerived() {
        var settings = Settings()
        settings.holdPointer = false
        settings.hapticLevel = .off
        XCTAssertEqual(settings.dispatchOptions, DispatchOptions(hapticLevel: .off, holdPointer: false, ignoreCornerClicks: true))
    }

    // MARK: - Seek

    func testBottomModeDefaultsToTracksAndSurvivesMigration() {
        XCTAssertEqual(Settings().bottomMode, .skipTracks)
        XCTAssertEqual(Settings(legacy: ["bottomMode": "seek"]).bottomMode, .seek)
        XCTAssertTrue(Settings.legacyKeys.contains("bottomMode"))
    }

    func testBottomModeReachesTheGestureConfig() {
        var settings = Settings()
        settings.bottomMode = .seek
        XCTAssertEqual(settings.gestureConfig.bottomMode, .seek)
    }

    func testSeekSpeedFollowsTheSpeedSetting() {
        var settings = Settings()
        XCTAssertEqual(settings.dispatchOptions.seekSecondsPerMM, 1, accuracy: 1e-9)
        settings.sensitivity = 1 // 3 mm per step
        XCTAssertEqual(settings.dispatchOptions.seekSecondsPerMM, 5.0 / 3, accuracy: 1e-9)
    }

    func testOldLayoutGoesOnTopOfAStoredCopy() {
        // Ran this release, then an older build again: the old keys are the newer ones.
        var stored = Settings()
        stored.edgeWidthMM = 8
        stored.cornerActions[.topLeft] = .missionControl
        let settings = Settings(legacy: ["bottomMode": "seek", "corner.topLeft": "none"], over: stored)
        XCTAssertEqual(settings.bottomMode, .seek)
        XCTAssertEqual(settings.action(for: .topLeft), .none)
        XCTAssertEqual(settings.edgeWidthMM, 8)
    }
}

