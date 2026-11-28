import AppKit
import Combine
import MediCore

/// App-wide state for the panel; wires settings, the trackpad roster, the gesture
/// controller and the event tap together. Main thread only, except the roster callbacks
/// that only forward to thread-safe modules.
final class AppState: ObservableObject {
    static let shared = AppState()

    let settings = SettingsStore()

    @Published private(set) var trackpads: [TrackpadInfo] = []
    @Published private(set) var accessibilityTrusted = Permissions.isAccessibilityTrusted
    @Published private(set) var multitouchAvailable = true
    @Published private(set) var activeControl: EdgeControl?
    @Published private(set) var levels = Levels()
    @Published private(set) var openAtLogin = LoginItem.isEnabled
    @Published var loginItemError: String?

    private let controls = EdgeControls()
    private lazy var gestures = GestureController(controls: controls)
    private var cancellables: Set<AnyCancellable> = []
    private var permissionTimer: Timer?
    private var levelTimer: Timer?
    private var started = false

    private init() {}

    func start() {
        guard !started else { return }
        started = true

        let roster = TrackpadRoster.shared
        roster.delegate = self
        gestures.onActivity = { [weak self] control in
            self?.activeControl = control
            self?.refreshLevels()
        }

        PlayerApp.startTracking()
        applySettings()
        settings.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.applySettings() }
            .store(in: &cancellables)

        roster.start()
        multitouchAvailable = roster.isLoaded

        if Permissions.isAccessibilityTrusted {
            EventTap.shared.start()
        } else {
            Permissions.requestAccessibility()
        }
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            self?.checkPermissions()
        }
        refreshLevels()
    }

    func applySettings() {
        TrackpadRoster.shared.updateConfig(settings.values.gestureConfig)
        gestures.update(settings.values)
        applyAppearance()
    }

    func setOpenAtLogin(_ enabled: Bool) {
        do {
            try LoginItem.set(enabled)
            loginItemError = nil
        } catch {
            loginItemError = error.localizedDescription
        }
        openAtLogin = LoginItem.isEnabled
    }

    func refreshLevels() {
        let newLevels = controls.readLevels()
        if newLevels != levels { levels = newLevels }
    }

    func panelDidAppear() {
        accessibilityTrusted = Permissions.isAccessibilityTrusted
        openAtLogin = LoginItem.isEnabled
        trackpads = TrackpadRoster.shared.trackpads
        refreshLevels()
        levelTimer?.invalidate()
        levelTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
            self?.refreshLevels()
        }
    }

    func panelDidDisappear() {
        levelTimer?.invalidate()
        levelTimer = nil
    }

    func rescanDevices() {
        TrackpadRoster.shared.rebuild()
    }

    private func checkPermissions() {
        let trusted = Permissions.isAccessibilityTrusted
        if trusted != accessibilityTrusted {
            accessibilityTrusted = trusted
            EventPosting.invalidate()
        }
        if trusted, !EventTap.shared.isRunning { EventTap.shared.start() }
    }

    private func applyAppearance() {
        let appearance: NSAppearance?
        switch settings.values.appearance {
        case .system: appearance = nil
        case .light: appearance = NSAppearance(named: .aqua)
        case .dark: appearance = NSAppearance(named: .darkAqua)
        }
        if NSApp.appearance != appearance { NSApp.appearance = appearance }
    }
}

extension AppState: TrackpadRosterDelegate {
    func roster(_ roster: TrackpadRoster, didRecognize events: [GestureEvent], on trackpad: TrackpadInfo) {
        gestures.handle(device: trackpad, events: events)
    }

    func rosterDidProcessFrame(_ roster: TrackpadRoster) {
        PointerHold.shared.tick()
    }

    func rosterModifiers(_ roster: TrackpadRoster) -> ModifierState {
        // Hardware state: unaffected by the event suppression PointerHold relies on.
        let flags = CGEventSource.flagsState(.hidSystemState)
        return ModifierState(fn: flags.contains(.maskSecondaryFn),
                             option: flags.contains(.maskAlternate),
                             shift: flags.contains(.maskShift),
                             typingRecently: EventTap.shared.typingRecently)
    }

    func rosterWillRebuild(_ roster: TrackpadRoster) {
        Haptics.shared.reset()
        PointerHold.shared.releaseAll()
    }

    func roster(_ roster: TrackpadRoster, didChange trackpads: [TrackpadInfo]) {
        self.trackpads = trackpads
    }
}
