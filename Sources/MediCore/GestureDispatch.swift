import Foundation

/// The part of the settings that decides how gesture events become effects.
public struct DispatchOptions: Equatable, Sendable {
    public var hapticLevel: HapticLevel
    public var holdPointer: Bool
    public var ignoreCornerClicks: Bool
    /// Seek slides: playback seconds per millimetre for a slow finger.
    public var seekSecondsPerMM: Double

    public init(hapticLevel: HapticLevel = .medium, holdPointer: Bool = true, ignoreCornerClicks: Bool = true,
                seekSecondsPerMM: Double = 1) {
        self.hapticLevel = hapticLevel
        self.holdPointer = holdPointer
        self.ignoreCornerClicks = ignoreCornerClicks
        self.seekSecondsPerMM = seekSecondsPerMM
    }
}

/// One thing the app must do in response to gesture events, in order.
///
/// Urgent effects (pointer hold, click suppression, haptics, scrubbing) must run on the
/// multitouch thread that produced them; everything else belongs on the main thread.
public enum GestureEffect: Equatable, Sendable {
    /// A finger landed in an edge or tap zone: freeze the pointer where it is, provisionally.
    case holdPointerTentatively
    /// The touch became a slide or swipe: keep the pointer frozen until it ends.
    case commitPointerHold
    case releasePointerHold
    /// A finger landed in an active corner: its tap-to-click may need swallowing.
    case cornerTouchBegan
    /// The candidate touch lifted or turned into something else.
    case candidateTouchEnded(tapped: Bool)
    case haptic(HapticLevel)

    /// A Seek slide began. Urgent, so the moves that follow in the same batch belong to it.
    case beginScrub(secondsPerMM: Double)
    /// The finger moved along the bottom edge during a Seek slide.
    case scrubMoved(deltaMM: Double, dt: Double)
    /// A coarse Seek step. Smooth scrubbing has nothing to feel, so `haptic` is only for
    /// players that fall back to arrow-key presses; the app knows which one it is.
    case scrubStep(direction: Int, haptic: HapticLevel?)
    case endScrub

    case beginControl(EdgeControl)
    case stepControl(EdgeControl, direction: Int, fine: Bool)
    case endControl(EdgeControl)
    case skipTrack(forward: Bool)
    case playPause
    case cornerAction(Corner)
    /// Which control is being slid, for the panel; nil when the slide is over.
    case activity(EdgeControl?)

    public var isUrgent: Bool {
        switch self {
        case .holdPointerTentatively, .commitPointerHold, .releasePointerHold,
             .cornerTouchBegan, .candidateTouchEnded, .haptic,
             .beginScrub, .scrubMoved, .scrubStep, .endScrub:
            return true
        case .beginControl, .stepControl, .endControl, .skipTrack, .playPause, .cornerAction, .activity:
            return false
        }
    }
}

/// Turns one batch of gesture events (one frame of one trackpad) into a plan of effects.
/// Pure: the rules about holds, click suppression and haptics live here and nowhere else.
public enum GestureDispatcher {
    public static func plan(_ events: [GestureEvent], options: DispatchOptions) -> [GestureEffect] {
        // A candidate that ends in the same batch as a slide/swipe begins keeps its hold.
        let becomesGesture = events.contains { event in
            switch event {
            case .slideBegan, .swipeBegan: return true
            default: return false
            }
        }
        let haptic: [GestureEffect] = options.hapticLevel == .off ? [] : [.haptic(options.hapticLevel)]
        let hold: (GestureEffect) -> [GestureEffect] = { options.holdPointer ? [$0] : [] }

        var plan: [GestureEffect] = []
        for event in events {
            switch event {
            case .candidateBegan(let zone):
                plan += hold(.holdPointerTentatively)
                if case .corner = zone, options.ignoreCornerClicks { plan.append(.cornerTouchBegan) }

            case .candidateEnded(let tapped):
                plan.append(.candidateTouchEnded(tapped: tapped))
                if !becomesGesture { plan += hold(.releasePointerHold) }

            case .slideBegan(let control):
                plan += hold(.commitPointerHold)
                plan.append(control == .seek ? .beginScrub(secondsPerMM: options.seekSecondsPerMM)
                                             : .beginControl(control))
                plan.append(.activity(control))

            case let .step(.seek, direction, _):
                let level = options.hapticLevel == .off ? nil : options.hapticLevel
                plan.append(.scrubStep(direction: direction, haptic: level))

            case let .step(control, direction, fine):
                plan += haptic
                plan.append(.stepControl(control, direction: direction, fine: fine))

            case let .seekMoved(deltaMM, dt):
                plan.append(.scrubMoved(deltaMM: deltaMM, dt: dt))

            case .slideEnded(let control):
                plan += hold(.releasePointerHold)
                plan.append(control == .seek ? .endScrub : .endControl(control))
                plan.append(.activity(nil))

            case .swipeBegan:
                plan += hold(.commitPointerHold)

            case .skipTrack(let forward):
                plan += haptic
                plan.append(.skipTrack(forward: forward))

            case .swipeEnded:
                plan += hold(.releasePointerHold)

            case .cornerDoubleTap(let corner):
                plan += haptic
                plan.append(.cornerAction(corner))

            case .bottomDoubleTap:
                plan += haptic
                plan.append(.playPause)
            }
        }
        return plan
    }
}
