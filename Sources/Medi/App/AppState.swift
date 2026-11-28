import AppKit
import Combine
import MediCore

/// App-wide state for the panel; wires settings, devices and the event tap together.
/// Main thread only.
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

    private var cancellables: Set<AnyCancellable> = []
    private var permissionTimer: Timer?
    private var levelTimer: Timer?
    private var started = false

    private init() {}

    func start() {
        guard !started else { return }
        started = true

        let manager = TouchDeviceManager.shared
        manager.modifierProvider = {
            // Hardware state: unaffected by the event suppression PointerHold relies on.
            let flags = CGEventSource.flagsState(.hidSystemState)
            return ModifierState(fn: flags.contains(.maskSecondaryFn),
                                 option: flags.contains(.maskAlternate),
                                 shift: flags.contains(.maskShift),
                                 typingRecently: EventTap.shared.typingRecently)
        }
        manager.eventHandler = { device, events in
            GestureController.shared.handle(device: device, events: events)
        }
        manager.frameObserver = {
            PointerHold.shared.tick()
        }
        manager.onRebuild = {
            Haptics.shared.reset()
            PointerHold.shared.releaseAll()
        }
        manager.onDevicesChanged = { [weak self] list in
            self?.trackpads = list
        }
        GestureController.shared.onActivity = { [weak self] control in
            self?.activeControl = control
            self?.refreshLevels()
        }

        PlayerApp.startTracking()
        applySettings()
        settings.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.applySettings() }
            .store(in: &cancellables)

        manager.start()
        multitouchAvailable = manager.isLoaded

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
        TouchDeviceManager.shared.updateConfig(settings.gestureConfig)
        GestureController.shared.update(settings.controllerOptions)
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
        let newLevels = SystemLevels.read()
        if newLevels != levels { levels = newLevels }
    }

    func panelDidAppear() {
        accessibilityTrusted = Permissions.isAccessibilityTrusted
        openAtLogin = LoginItem.isEnabled
        trackpads = TouchDeviceManager.shared.currentDevices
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
        TouchDeviceManager.shared.rebuild()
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
        switch settings.appearance {
        case .system: appearance = nil
        case .light: appearance = NSAppearance(named: .aqua)
        case .dark: appearance = NSAppearance(named: .darkAqua)
        }
        if NSApp.appearance != appearance { NSApp.appearance = appearance }
    }
}
