import AppKit
import MediCore

/// Performs the plan `GestureDispatcher` makes from each batch of gesture events.
///
/// Called on multitouch threads. Urgent effects (pointer hold, click suppression, haptics,
/// scrubbing) run right there; the rest is sent to the main thread in order. No decisions are made
/// here: which effects follow which events is MediCore's business, and is tested there.
final class GestureController {
    /// Main thread: which control is being slid (nil when done), for the panel.
    var onActivity: ((EdgeControl?) -> Void)?

    private let controls: EdgeControls
    private let lock = NSLock()
    private var options = DispatchOptions()
    private var cornerActions: [Corner: CornerAction] = [:]
    private var cornerApps: [Corner: String] = [:]

    init(controls: EdgeControls) {
        self.controls = controls
    }

    func update(_ settings: Settings) {
        let dropHold = lock.withLock { () -> Bool in
            let drop = options.holdPointer && !settings.holdPointer
            options = settings.dispatchOptions
            cornerActions = settings.cornerActions
            cornerApps = settings.cornerApps
            return drop
        }
        if dropHold { PointerHold.shared.releaseAll() }
    }

    func handle(device: TrackpadInfo, events: [GestureEvent]) {
        let options = lock.withLock { self.options }
        var deferred: [GestureEffect] = []
        for effect in GestureDispatcher.plan(events, options: options) {
            if effect.isUrgent {
                perform(effect, device: device.id)
            } else {
                deferred.append(effect)
            }
        }
        guard !deferred.isEmpty else { return }
        DispatchQueue.main.async {
            for effect in deferred { self.performOnMain(effect, device: device) }
        }
    }

    // MARK: - Multitouch thread

    private func perform(_ effect: GestureEffect, device: UInt64) {
        switch effect {
        case .holdPointerTentatively:
            if let location = CGEvent(source: nil)?.location {
                PointerHold.shared.beginTentative(device: device, at: location)
            }
        case .commitPointerHold:
            PointerHold.shared.commit(device: device)
        case .releasePointerHold:
            PointerHold.shared.end(device: device)
        case .cornerTouchBegan:
            ClickSuppressor.shared.touchBegan(device: device)
        case .candidateTouchEnded(let tapped):
            ClickSuppressor.shared.touchEnded(device: device, tapped: tapped)
        case .haptic(let level):
            Haptics.shared.tick(device: device, level: level)
        case .beginScrub(let secondsPerMM):
            Log.gestures.info("Slide seek")
            Scrubber.shared.begin(secondsPerMM: secondsPerMM)
        case let .scrubMoved(deltaMM, dt):
            Scrubber.shared.move(deltaMM: deltaMM, dt: dt)
        case let .scrubStep(direction, haptic):
            if let haptic, Scrubber.shared.usesKeys { Haptics.shared.tick(device: device, level: haptic) }
            Scrubber.shared.step(direction)
        case .endScrub:
            Scrubber.shared.end()
        case .beginControl, .stepControl, .endControl, .skipTrack, .playPause, .cornerAction, .activity:
            assertionFailure("\(effect) is not urgent")
        }
    }

    // MARK: - Main thread

    private func performOnMain(_ effect: GestureEffect, device: TrackpadInfo) {
        switch effect {
        case .beginControl(let control):
            Log.gestures.info("Slide \(control.rawValue, privacy: .public) on \(device.name, privacy: .public)")
            controls[control]?.beginSlide()
        case let .stepControl(control, direction, fine):
            controls[control]?.step(direction, fine: fine)
        case .endControl(let control):
            controls[control]?.endSlide()
        case .activity(let control):
            onActivity?(control)
        case .skipTrack(let forward):
            Log.gestures.info("Skip \(forward ? "forward" : "back", privacy: .public)")
            MediaKeys.press(forward ? .next : .previous)
            HUD.shared.show(symbol: forward ? "forward.fill" : "backward.fill",
                            title: forward ? "Next Track" : "Previous Track", level: nil)
        case .playPause:
            MediaKeys.press(.play)
            HUD.shared.show(symbol: "playpause.fill", title: "Play / Pause", level: nil)
        case .cornerAction(let corner):
            let (action, appPath) = lock.withLock { (cornerActions[corner] ?? .none, cornerApps[corner]) }
            guard action != .none else { return }
            action.perform(appPath: appPath)
        case .holdPointerTentatively, .commitPointerHold, .releasePointerHold, .cornerTouchBegan, .candidateTouchEnded,
             .haptic, .beginScrub, .scrubMoved, .scrubStep, .endScrub:
            assertionFailure("\(effect) is urgent")
        }
    }
}
