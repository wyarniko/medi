import Foundation

public struct GestureConfig: Equatable, Sendable {
    public var enabled = true

    public var volumeEnabled = true
    public var brightnessEnabled = true
    public var keyLightEnabled = true
    /// Slides along the bottom edge are recognised; `bottomMode` says what they do.
    public var mediaStripEnabled = true
    public var bottomMode: BottomEdgeMode = .skipTracks
    /// Double-tap the bottom edge (outside the corners) to play or pause.
    public var bottomDoubleTapEnabled = false
    /// Corners that have an action assigned. Other corners behave like plain edge.
    public var activeCorners: Set<Corner> = [.topLeft, .topRight]

    /// Brightness on the right, volume on the left.
    public var swapSides = false
    public var activeArea: ActiveArea = .all
    public var requiredKey: RequiredKey = .none
    /// Always use quarter steps, as if ⇧⌥ were held.
    public var preciseSliding = false

    /// Width of the edge strip where a slide may start.
    public var edgeWidthMM: Double = 6
    /// Finger travel for one full step.
    public var stepDistanceMM: Double = 5

    // Tuning
    public var cornerSizeMM: Double = 10
    public var activationMM: Double = 2
    public var dominanceRatio: Double = 1.5
    /// Past this distance, a touch moving more across than along every edge it could
    /// slide on is ordinary pointer use: let it go early. Kept above `tapMaxMoveMM`.
    public var earlyCancelMM: Double = 1.6
    public var cancelMM: Double = 5
    public var swipeMM: Double = 18
    public var tapMaxDuration: Double = 0.25
    public var tapMaxMoveMM: Double = 1.5
    /// Max gap between the first tap lifting and the second tap landing.
    public var doubleTapInterval: Double = 0.35
    /// Fine (quarter) steps need `stepDistanceMM / fineDivisor` of travel each.
    public var fineDivisor: Double = 2

    public init() {}

    public func control(for edge: Edge) -> EdgeControl? {
        switch edge {
        case .left: return swapSides ? .volume : .brightness
        case .right: return swapSides ? .brightness : .volume
        case .top: return .keyLight
        // Skipping tracks is a swipe, not a stepped slide.
        case .bottom: return bottomMode == .seek ? .seek : nil
        }
    }

    public func isEnabled(_ control: EdgeControl) -> Bool {
        switch control {
        case .volume: return volumeEnabled
        case .brightness: return brightnessEnabled
        case .keyLight: return keyLightEnabled
        case .seek: return mediaStripEnabled && bottomMode == .seek
        }
    }
}
