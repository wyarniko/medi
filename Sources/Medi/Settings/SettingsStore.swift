import Foundation
import MediCore

extension AppearanceMode {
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

/// Persists one `Settings` value in UserDefaults. Main thread only.
final class SettingsStore: ObservableObject {
    private static let key = "settings"
    private let defaults: UserDefaults

    @Published var values: Settings {
        didSet { save() }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let stored = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Settings.self, from: $0) }
        // Keys in the old one-key-per-setting layout come from a release before this one:
        // on first launch, or after running an older build again. Either way they are newer
        // than the stored copy, so they go on top of it, and then go away.
        let legacy = Dictionary(uniqueKeysWithValues: Settings.legacyKeys.compactMap { key in
            defaults.object(forKey: key).map { (key, $0) }
        })
        values = Settings(legacy: legacy, over: stored ?? Settings())
        if !legacy.isEmpty {
            save()
            for key in legacy.keys { defaults.removeObject(forKey: key) }
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(values) {
            defaults.set(data, forKey: Self.key)
        }
    }
}
