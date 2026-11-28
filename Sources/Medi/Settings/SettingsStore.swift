import Foundation
import MediCore

enum AppearanceMode: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "Auto"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }
}

extension ActiveArea {
    var title: String {
        switch self {
        case .all: return "All"
        case .threeQuarters: return "¾"
        case .half: return "½"
        case .quarter: return "¼"
        }
    }
}

extension RequiredKey {
    var title: String {
        switch self {
        case .none: return "None"
        case .fn: return "fn"
        case .option: return "⌥"
        }
    }
}

extension BottomEdgeMode {
    /// Segmented control label.
    var title: String {
        switch self {
        case .skipTracks: return "Tracks"
        case .seek: return "Seek"
        }
    }

    /// Edge tile label.
    var tileTitle: String {
        switch self {
        case .skipTracks: return "Skip Tracks"
        case .seek: return "Seek"
        }
    }

    var subtitle: String {
        switch self {
        case .skipTracks: return "Swipe to skip a track"
        case .seek: return "Slide to scrub video smoothly"
        }
    }

    var symbol: String {
        switch self {
        case .skipTracks: return "forward.fill"
        case .seek: return "arrow.left.and.right"
        }
    }
}

/// Persistent settings (UserDefaults). Main thread only.
final class SettingsStore: ObservableObject {
    private let defaults: UserDefaults

    @Published var enabled: Bool { didSet { defaults.set(enabled, forKey: "enabled") } }

    @Published var volumeEnabled: Bool { didSet { defaults.set(volumeEnabled, forKey: "volumeEnabled") } }
    @Published var brightnessEnabled: Bool { didSet { defaults.set(brightnessEnabled, forKey: "brightnessEnabled") } }
    @Published var keyLightEnabled: Bool { didSet { defaults.set(keyLightEnabled, forKey: "keyLightEnabled") } }
    @Published var mediaStripEnabled: Bool { didSet { defaults.set(mediaStripEnabled, forKey: "mediaStripEnabled") } }
    @Published var bottomMode: BottomEdgeMode { didSet { defaults.set(bottomMode.rawValue, forKey: "bottomMode") } }
    @Published var bottomDoubleTap: Bool { didSet { defaults.set(bottomDoubleTap, forKey: "bottomDoubleTap") } }

    @Published var swapSides: Bool { didSet { defaults.set(swapSides, forKey: "swapSides") } }
    @Published var activeArea: ActiveArea { didSet { defaults.set(activeArea.rawValue, forKey: "activeArea") } }
    @Published var requiredKey: RequiredKey { didSet { defaults.set(requiredKey.rawValue, forKey: "requiredKey") } }
    @Published var preciseSliding: Bool { didSet { defaults.set(preciseSliding, forKey: "preciseSliding") } }
    @Published var holdPointer: Bool { didSet { defaults.set(holdPointer, forKey: "holdPointer") } }
    @Published var ignoreCornerClicks: Bool { didSet { defaults.set(ignoreCornerClicks, forKey: "ignoreCornerClicks") } }

    /// 0 = slow (8 mm per step) … 1 = fast (3 mm per step).
    @Published var sensitivity: Double { didSet { defaults.set(sensitivity, forKey: "sensitivity") } }
    @Published var edgeWidthMM: Double { didSet { defaults.set(edgeWidthMM, forKey: "edgeWidthMM") } }
    @Published var hapticLevel: HapticLevel { didSet { defaults.set(hapticLevel.rawValue, forKey: "hapticLevel") } }
    @Published var appearance: AppearanceMode { didSet { defaults.set(appearance.rawValue, forKey: "appearance") } }

    @Published var cornerActions: [Corner: CornerAction] {
        didSet {
            for corner in Corner.allCases {
                defaults.set((cornerActions[corner] ?? CornerAction.none).rawValue, forKey: "corner.\(corner.rawValue)")
            }
        }
    }

    @Published var cornerApps: [Corner: String] {
        didSet {
            for corner in Corner.allCases {
                defaults.set(cornerApps[corner], forKey: "cornerApp.\(corner.rawValue)")
            }
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        var registered: [String: Any] = [
            "enabled": true,
            "volumeEnabled": true,
            "brightnessEnabled": true,
            "keyLightEnabled": true,
            "mediaStripEnabled": true,
            "bottomMode": BottomEdgeMode.skipTracks.rawValue,
            "bottomDoubleTap": false,
            "swapSides": false,
            "activeArea": ActiveArea.all.rawValue,
            "requiredKey": RequiredKey.none.rawValue,
            "preciseSliding": false,
            "holdPointer": true,
            "ignoreCornerClicks": true,
            "sensitivity": 0.6,
            "edgeWidthMM": 6.0,
            "hapticLevel": HapticLevel.medium.rawValue,
            "appearance": AppearanceMode.system.rawValue,
        ]
        for corner in Corner.allCases {
            registered["corner.\(corner.rawValue)"] = corner.defaultAction.rawValue
        }
        defaults.register(defaults: registered)

        enabled = defaults.bool(forKey: "enabled")
        volumeEnabled = defaults.bool(forKey: "volumeEnabled")
        brightnessEnabled = defaults.bool(forKey: "brightnessEnabled")
        keyLightEnabled = defaults.bool(forKey: "keyLightEnabled")
        mediaStripEnabled = defaults.bool(forKey: "mediaStripEnabled")
        bottomMode = BottomEdgeMode(rawValue: defaults.string(forKey: "bottomMode") ?? "") ?? .skipTracks
        bottomDoubleTap = defaults.bool(forKey: "bottomDoubleTap")
        swapSides = defaults.bool(forKey: "swapSides")
        activeArea = ActiveArea(rawValue: defaults.string(forKey: "activeArea") ?? "") ?? .all
        requiredKey = RequiredKey(rawValue: defaults.string(forKey: "requiredKey") ?? "") ?? RequiredKey.none
        preciseSliding = defaults.bool(forKey: "preciseSliding")
        holdPointer = defaults.bool(forKey: "holdPointer")
        ignoreCornerClicks = defaults.bool(forKey: "ignoreCornerClicks")
        sensitivity = defaults.double(forKey: "sensitivity")
        edgeWidthMM = defaults.double(forKey: "edgeWidthMM")
        hapticLevel = HapticLevel(rawValue: defaults.string(forKey: "hapticLevel") ?? "") ?? .medium
        appearance = AppearanceMode(rawValue: defaults.string(forKey: "appearance") ?? "") ?? .system

        var actions: [Corner: CornerAction] = [:]
        var apps: [Corner: String] = [:]
        for corner in Corner.allCases {
            actions[corner] = CornerAction(rawValue: defaults.string(forKey: "corner.\(corner.rawValue)") ?? "") ?? CornerAction.none
            apps[corner] = defaults.string(forKey: "cornerApp.\(corner.rawValue)")
        }
        cornerActions = actions
        cornerApps = apps
    }

    var stepDistanceMM: Double { 8 - 5 * min(1, max(0, sensitivity)) }

    /// Follows Speed too: 1 s per mm at the default, before acceleration.
    var seekSecondsPerMM: Double { 5 / stepDistanceMM }

    func action(for corner: Corner) -> CornerAction { cornerActions[corner] ?? CornerAction.none }

    func isCornerActive(_ corner: Corner) -> Bool {
        switch action(for: corner) {
        case .none: return false
        case .openApp: return cornerApps[corner] != nil
        default: return true
        }
    }

    var gestureConfig: GestureConfig {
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

    var controllerOptions: GestureController.Options {
        GestureController.Options(hapticLevel: hapticLevel,
                                  holdPointer: holdPointer,
                                  ignoreCornerClicks: ignoreCornerClicks,
                                  cornerActions: cornerActions,
                                  cornerApps: cornerApps,
                                  seekSecondsPerMM: seekSecondsPerMM)
    }
}
