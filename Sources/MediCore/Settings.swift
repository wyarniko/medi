import Foundation

public enum AppearanceMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case system, light, dark

    public var id: String { rawValue }
}

/// Everything the user can change, as one value. Defaults are the initial values;
/// decoding fills in whatever a stored copy lacks, so adding a field is one line.
public struct Settings: Equatable, Codable, Sendable {
    public var enabled = true

    public var volumeEnabled = true
    public var brightnessEnabled = true
    public var keyLightEnabled = true
    public var mediaStripEnabled = true
    public var bottomMode: BottomEdgeMode = .skipTracks
    public var bottomDoubleTap = false

    public var swapSides = false
    public var activeArea: ActiveArea = .all
    public var requiredKey: RequiredKey = .none
    public var preciseSliding = false
    public var holdPointer = true
    public var ignoreCornerClicks = true

    /// 0 = slow (8 mm per step) … 1 = fast (3 mm per step).
    public var sensitivity = 0.6
    public var edgeWidthMM = 6.0
    public var hapticLevel: HapticLevel = .medium
    public var appearance: AppearanceMode = .system

    public var cornerActions: [Corner: CornerAction] = Corner.defaultActions
    public var cornerApps: [Corner: String] = [:]

    public init() {}

    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, into value: inout T) throws {
            if let stored = try c.decodeIfPresent(T.self, forKey: key) { value = stored }
        }
        try read(.enabled, into: &enabled)
        try read(.volumeEnabled, into: &volumeEnabled)
        try read(.brightnessEnabled, into: &brightnessEnabled)
        try read(.keyLightEnabled, into: &keyLightEnabled)
        try read(.mediaStripEnabled, into: &mediaStripEnabled)
        try read(.bottomMode, into: &bottomMode)
        try read(.bottomDoubleTap, into: &bottomDoubleTap)
        try read(.swapSides, into: &swapSides)
        try read(.activeArea, into: &activeArea)
        try read(.requiredKey, into: &requiredKey)
        try read(.preciseSliding, into: &preciseSliding)
        try read(.holdPointer, into: &holdPointer)
        try read(.ignoreCornerClicks, into: &ignoreCornerClicks)
        try read(.sensitivity, into: &sensitivity)
        try read(.edgeWidthMM, into: &edgeWidthMM)
        try read(.hapticLevel, into: &hapticLevel)
        try read(.appearance, into: &appearance)
        try read(.cornerActions, into: &cornerActions)
        try read(.cornerApps, into: &cornerApps)
    }

    // MARK: - Derived

    public var stepDistanceMM: Double { 8 - 5 * min(1, max(0, sensitivity)) }

    /// Follows Speed too: 1 s per mm at the default, before acceleration.
    public var seekSecondsPerMM: Double { 5 / stepDistanceMM }

    public func action(for corner: Corner) -> CornerAction { cornerActions[corner] ?? .none }

    public func isCornerActive(_ corner: Corner) -> Bool {
        switch action(for: corner) {
        case .none: return false
        case .openApp: return cornerApps[corner] != nil
        default: return true
        }
    }

    public var gestureConfig: GestureConfig {
        var config = GestureConfig()
        config.enabled = enabled
        config.volumeEnabled = volumeEnabled
        config.brightnessEnabled = brightnessEnabled
        config.keyLightEnabled = keyLightEnabled
        config.mediaStripEnabled = mediaStripEnabled
        config.bottomMode = bottomMode
        config.bottomDoubleTapEnabled = bottomDoubleTap
        config.activeCorners = Set(Corner.allCases.filter(isCornerActive))
        config.swapSides = swapSides
        config.activeArea = activeArea
        config.requiredKey = requiredKey
        config.preciseSliding = preciseSliding
        config.edgeWidthMM = edgeWidthMM
        config.stepDistanceMM = stepDistanceMM
        return config
    }

    public var dispatchOptions: DispatchOptions {
        DispatchOptions(hapticLevel: hapticLevel, holdPointer: holdPointer, ignoreCornerClicks: ignoreCornerClicks,
                        seekSecondsPerMM: seekSecondsPerMM)
    }

    // MARK: - Migration from the first release's per-key UserDefaults

    public static let legacyKeys: [String] = [
        "enabled", "volumeEnabled", "brightnessEnabled", "keyLightEnabled", "mediaStripEnabled", "bottomMode", "bottomDoubleTap",
        "swapSides", "activeArea", "requiredKey", "preciseSliding", "holdPointer", "ignoreCornerClicks",
        "sensitivity", "edgeWidthMM", "hapticLevel", "appearance",
    ] + Corner.allCases.flatMap { ["corner.\($0.rawValue)", "cornerApp.\($0.rawValue)"] }

    /// Builds settings from the old flat key/value layout on top of `base`; anything the
    /// old layout lacks keeps its value from `base`.
    public init(legacy values: [String: Any], over base: Settings = Settings()) {
        self = base
        func bool(_ key: String, _ into: inout Bool) { if let v = values[key] as? Bool { into = v } }
        func double(_ key: String, _ into: inout Double) { if let v = values[key] as? Double { into = v } }
        func raw<T: RawRepresentable>(_ key: String, _ into: inout T) where T.RawValue == String {
            if let v = values[key] as? String, let parsed = T(rawValue: v) { into = parsed }
        }
        bool("enabled", &enabled)
        bool("volumeEnabled", &volumeEnabled)
        bool("brightnessEnabled", &brightnessEnabled)
        bool("keyLightEnabled", &keyLightEnabled)
        bool("mediaStripEnabled", &mediaStripEnabled)
        raw("bottomMode", &bottomMode)
        bool("bottomDoubleTap", &bottomDoubleTap)
        bool("swapSides", &swapSides)
        raw("activeArea", &activeArea)
        raw("requiredKey", &requiredKey)
        bool("preciseSliding", &preciseSliding)
        bool("holdPointer", &holdPointer)
        bool("ignoreCornerClicks", &ignoreCornerClicks)
        double("sensitivity", &sensitivity)
        double("edgeWidthMM", &edgeWidthMM)
        raw("hapticLevel", &hapticLevel)
        raw("appearance", &appearance)
        for corner in Corner.allCases {
            var action = cornerActions[corner] ?? .none
            raw("corner.\(corner.rawValue)", &action)
            cornerActions[corner] = action
            if let path = values["cornerApp.\(corner.rawValue)"] as? String { cornerApps[corner] = path }
        }
    }
}
