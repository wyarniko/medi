import AppKit
import MediCore

/// Turns gesture events into actions. Called on multitouch threads; anything timing
/// sensitive (pointer hold, click suppression, haptics) happens right here, the rest is
/// sent to the main thread.
final class GestureController {
    static let shared = GestureController()

    struct Options: Equatable {
        var hapticLevel: HapticLevel = .medium
        var holdPointer = true
        var ignoreCornerClicks = true
        var cornerActions: [Corner: CornerAction] = [:]
        var cornerApps: [Corner: String] = [:]
        /// Seek slides: playback seconds per millimetre for a slow finger.
        var seekSecondsPerMM: Double = 1
    }

    /// Main thread: which edge is being slid (nil when done), for the panel.
    var onActivity: ((EdgeControl?) -> Void)?

    private let lock = NSLock()
    private var options = Options()

    private init() {}

    func update(_ newOptions: Options) {
        let dropHold = lock.locked { () -> Bool in
            let drop = options.holdPointer && !newOptions.holdPointer
            options = newOptions
            return drop
        }
        if dropHold { PointerHold.shared.releaseAll() }
    }

    func handle(device: TrackpadInfo, events: [GestureEvent]) {
        let options = lock.locked { self.options }
        let id = device.id

        // A candidate that ends in the same batch as a slide/swipe begins keeps its hold.
        let becomesGesture = events.contains { event in
            switch event {
            case .slideBegan, .swipeBegan: return true
            default: return false
            }
        }

        for event in events {
            switch event {
            case .candidateBegan(let zone):
                if options.holdPointer, let location = CGEvent(source: nil)?.location {
                    PointerHold.shared.beginTentative(device: id, at: location)
                }
                if case .corner = zone, options.ignoreCornerClicks {
                    ClickSuppressor.shared.touchBegan(device: id)
                }

            case .candidateEnded(let tapped):
                ClickSuppressor.shared.touchEnded(device: id, tapped: tapped)
                if !becomesGesture { PointerHold.shared.end(device: id) }

            case .slideBegan(let control):
                holdPointer(device: id, options: options)
                Log.gestures.info("Slide \(control.rawValue, privacy: .public) on \(device.name, privacy: .public)")
                // Right here, not on main: the moves that follow in this batch belong to it.
                if control == .seek { Scrubber.shared.begin(secondsPerMM: options.seekSecondsPerMM) }
                DispatchQueue.main.async {
                    if control == .keyLight { KeyboardBacklight.shared.beginSlide() }
                    if control == .brightness { DisplayBrightness.beginSlide() }
                    self.onActivity?(control)
                }

            case let .step(.seek, direction, _):
                // Smooth scrubbing has no steps to feel; only the arrow-key fallback does.
                if Scrubber.shared.usesKeys { Haptics.shared.tick(device: id, level: options.hapticLevel) }
                Scrubber.shared.step(direction)

            case let .step(control, direction, fine):
                Haptics.shared.tick(device: id, level: options.hapticLevel)
                DispatchQueue.main.async { Self.performStep(control, direction: direction, fine: fine) }

            case let .seekMoved(deltaMM, dt):
                Scrubber.shared.move(deltaMM: deltaMM, dt: dt)

            case .slideEnded(let control):
                PointerHold.shared.end(device: id)
                if control == .seek { Scrubber.shared.end() }
                DispatchQueue.main.async {
                    if control == .keyLight { KeyboardBacklight.shared.endSlide() }
                    if control == .brightness { DisplayBrightness.endSlide() }
                    self.onActivity?(nil)
                }

            case .swipeBegan:
                holdPointer(device: id, options: options)

            case .skipTrack(let forward):
                Haptics.shared.tick(device: id, level: options.hapticLevel)
                Log.gestures.info("Skip \(forward ? "forward" : "back", privacy: .public)")
                DispatchQueue.main.async {
                    MediaKeys.press(forward ? .next : .previous)
                    HUD.shared.show(symbol: forward ? "forward.fill" : "backward.fill",
                                    title: forward ? "Next Track" : "Previous Track", level: nil)
                }

            case .swipeEnded:
                PointerHold.shared.end(device: id)

            case .cornerDoubleTap(let corner):
                let action = options.cornerActions[corner] ?? CornerAction.none
                guard action != .none else { continue }
                Haptics.shared.tick(device: id, level: options.hapticLevel)
                let appPath = options.cornerApps[corner]
                DispatchQueue.main.async { action.perform(appPath: appPath) }

            case .bottomDoubleTap:
                Haptics.shared.tick(device: id, level: options.hapticLevel)
                DispatchQueue.main.async {
                    MediaKeys.press(.play)
                    HUD.shared.show(symbol: "playpause.fill", title: "Play / Pause", level: nil)
                }
            }
        }
    }

    private func holdPointer(device: UInt64, options: Options) {
        guard options.holdPointer else { return }
        PointerHold.shared.commit(device: device)
    }

    /// Main thread.
    private static func performStep(_ control: EdgeControl, direction: Int, fine: Bool) {
        switch control {
        case .volume:
            MediaKeys.press(direction > 0 ? .soundUp : .soundDown, fine: fine)
        case .brightness:
            DisplayBrightness.step(direction, fine: fine)
        case .keyLight:
            if let level = KeyboardBacklight.shared.step(direction, fine: fine) {
                HUD.shared.show(symbol: level > 0 ? "light.max" : "light.min", title: "Keyboard Light", level: Double(level))
            } else {
                // Fall back to the classic backlight keys (Intel MacBooks).
                MediaKeys.press(direction > 0 ? .illuminationUp : .illuminationDown, fine: fine)
            }
        case .seek:
            break // Scrubber handles seek steps.
        }
    }
}
