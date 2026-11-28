import Foundation

public enum Edge: String, CaseIterable, Sendable {
    case left, right, top, bottom

    /// Left/right edges are slid vertically, top/bottom horizontally.
    var slidesVertically: Bool { self == .left || self == .right }
}

public enum Corner: String, CaseIterable, Codable, Sendable {
    case topLeft, topRight, bottomLeft, bottomRight
}

public enum EdgeControl: String, CaseIterable, Sendable {
    case volume, brightness, keyLight
    /// Bottom edge as a scrubber: each step seeks the frontmost player back or forward.
    case seek

    /// Whether ⇧⌥ / Precise sliding makes the steps finer. Seeking has no quarter steps.
    public var hasFineSteps: Bool { self != .seek }
}

/// What a slide along the bottom edge does.
public enum BottomEdgeMode: String, CaseIterable, Codable, Sendable {
    /// One swipe skips one track.
    case skipTracks
    /// A continuous slide scrubs the playing video or audio.
    case seek
}

public enum TapZone: Equatable, Sendable {
    case corner(Corner)
    case bottomCenter
}

public enum ActiveArea: String, CaseIterable, Codable, Sendable {
    case all, threeQuarters, half, quarter

    /// Portion of a side edge, measured from the bottom, where a slide may start.
    public var fraction: Double {
        switch self {
        case .all: return 1
        case .threeQuarters: return 0.75
        case .half: return 0.5
        case .quarter: return 0.25
        }
    }
}

public enum RequiredKey: String, CaseIterable, Codable, Sendable {
    case none, fn, option
}

public struct ModifierState: Equatable, Sendable {
    public var fn: Bool
    public var option: Bool
    public var shift: Bool
    /// A key was pressed very recently: the touch is most likely a resting palm.
    public var typingRecently: Bool

    public init(fn: Bool = false, option: Bool = false, shift: Bool = false, typingRecently: Bool = false) {
        self.fn = fn
        self.option = option
        self.shift = shift
        self.typingRecently = typingRecently
    }
}

/// One finger in contact with the surface, in millimetres from the bottom-left corner.
public struct TouchPoint: Equatable, Sendable {
    public var id: Int32
    public var x: Double
    public var y: Double

    public init(id: Int32, x: Double, y: Double) {
        self.id = id
        self.x = x
        self.y = y
    }
}

public struct TouchFrame: Sendable {
    /// Seconds, monotonic.
    public var time: Double
    /// Sensor size in millimetres.
    public var width: Double
    public var height: Double
    /// Only fingers that are actually touching (not hovering or lifting).
    public var touches: [TouchPoint]
    public var modifiers: ModifierState

    public init(time: Double, width: Double, height: Double, touches: [TouchPoint], modifiers: ModifierState = ModifierState()) {
        self.time = time
        self.width = width
        self.height = height
        self.touches = touches
        self.modifiers = modifiers
    }
}

public enum GestureEvent: Equatable, Sendable {
    /// A single finger landed in an edge or tap zone. The pointer position should be remembered now.
    case candidateBegan(tapZone: TapZone?)
    /// The candidate finished without becoming a slide. `tapped` is true for a quick tap in a tap zone.
    case candidateEnded(tapped: Bool)
    case slideBegan(EdgeControl)
    case step(EdgeControl, direction: Int, fine: Bool)
    /// Seek slides only: the finger moved `deltaMM` along the bottom edge (positive is
    /// right), `dt` seconds after it last moved. Sent every frame it moves, on top of the
    /// coarse steps.
    case seekMoved(deltaMM: Double, dt: Double)
    case slideEnded(EdgeControl)
    case swipeBegan
    case skipTrack(forward: Bool)
    case swipeEnded
    case cornerDoubleTap(Corner)
    case bottomDoubleTap
}

/// What a double-tap on a corner does. Behaviour lives in the app; this is the vocabulary.
public enum CornerAction: String, CaseIterable, Codable, Identifiable, Sendable {
    case none
    case mute
    case playPause
    case nextTrack
    case previousTrack
    case missionControl
    case appWindows
    case showDesktop
    case lockScreen
    case screenshot
    case spotlight
    case displaySleep
    case openApp

    public var id: String { rawValue }
}

extension Corner {
    public var defaultAction: CornerAction {
        switch self {
        case .topLeft: return .missionControl
        case .topRight: return .mute
        // Bottom corners are where people physically click, so they start empty.
        case .bottomLeft, .bottomRight: return .none
        }
    }

    public static var defaultActions: [Corner: CornerAction] {
        Dictionary(uniqueKeysWithValues: allCases.map { ($0, $0.defaultAction) })
    }
}

public enum HapticLevel: String, CaseIterable, Codable, Identifiable, Sendable {
    case off, light, medium, strong

    public var id: String { rawValue }
}
