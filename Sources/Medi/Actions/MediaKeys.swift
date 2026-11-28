import AppKit

/// NX_KEYTYPE_* codes from IOKit/hidsystem/ev_keymap.h.
enum MediaKey: Int32 {
    case soundUp = 0
    case soundDown = 1
    case brightnessUp = 2
    case brightnessDown = 3
    case mute = 7
    case play = 16
    case next = 17
    case previous = 18
    case fast = 19
    case rewind = 20
    case illuminationUp = 21
    case illuminationDown = 22
}

/// Posts the same system-defined events the media keys send, so macOS shows its own
/// volume and brightness display. Holding ⇧⌥ on those keys means quarter steps, so a
/// fine step is the same key with ⇧⌥ flags. Requires Accessibility.
enum MediaKeys {
    static func press(_ key: MediaKey, fine: Bool = false) {
        guard EventPosting.isAllowed else { return }
        post(key, down: true, fine: fine)
        post(key, down: false, fine: fine)
    }

    private static func post(_ key: MediaKey, down: Bool, fine: Bool) {
        var flags: UInt = down ? 0xA00 : 0xB00
        if fine {
            flags |= NSEvent.ModifierFlags.shift.rawValue | NSEvent.ModifierFlags.option.rawValue
        }
        let data1 = Int((key.rawValue << 16) | ((down ? 0xA : 0xB) << 8))
        let event = NSEvent.otherEvent(
            with: .systemDefined,
            location: .zero,
            modifierFlags: NSEvent.ModifierFlags(rawValue: flags),
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            subtype: 8,
            data1: data1,
            data2: -1
        )
        event?.cgEvent?.post(tap: .cghidEventTap)
    }
}

/// macOS drops posted events silently unless the app is allowed to post them
/// (Privacy & Security › Accessibility). Make that failure visible. Main thread.
enum EventPosting {
    private static var lastCheck: TimeInterval = -100
    private static var allowed = false
    private static var lastWarning: TimeInterval = -100

    /// Cached for a couple of seconds: the TCC preflight is an IPC round trip.
    static var isAllowed: Bool {
        let now = Clock.now
        if now - lastCheck > 2 {
            allowed = CGPreflightPostEventAccess()
            lastCheck = now
        }
        if !allowed, now - lastWarning > 3 {
            lastWarning = now
            Log.actions.error("Posting events is not allowed — Medi needs Accessibility")
            HUD.shared.show(symbol: "lock.shield", title: "Allow Medi in Accessibility", level: nil)
        }
        return allowed
    }

    static func invalidate() {
        lastCheck = -100
    }
}

enum Keystroke {
    /// Stamped on every key Medi posts, so the event tap can tell them from real typing.
    static let marker: Int64 = 0x4D454449 // "MEDI"

    static let leftArrow: CGKeyCode = 123
    static let rightArrow: CGKeyCode = 124
    /// What the hardware sends with an arrow key. Explicit, so a modifier the user
    /// happens to hold doesn't turn a seek into a word jump or a selection.
    static let arrowFlags: CGEventFlags = [.maskNumericPad, .maskSecondaryFn]

    static func post(_ keyCode: CGKeyCode, flags: CGEventFlags) {
        guard EventPosting.isAllowed else { return }
        let source = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: down)
            event?.flags = flags
            event?.setIntegerValueField(.eventSourceUserData, value: marker)
            event?.post(tap: .cghidEventTap)
        }
    }

    static func isOwn(_ event: CGEvent) -> Bool {
        event.getIntegerValueField(.eventSourceUserData) == marker
    }
}

/// The app the user is watching in. While Medi's panel is open Medi itself is in front,
/// so remember the app the user was in before, and hand the keyboard back to it when
/// arrow keys are needed. Main thread only.
enum PlayerApp {
    private static var last: NSRunningApplication?
    private static var observer: NSObjectProtocol?

    /// The frontmost app, or the one before Medi when Medi's panel is in front.
    static var current: NSRunningApplication? {
        NSApp.isActive ? last : NSWorkspace.shared.frontmostApplication
    }

    static func startTracking() {
        guard observer == nil else { return }
        remember(NSWorkspace.shared.frontmostApplication)
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { note in
            remember(note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)
        }
    }

    private static var waiting: [() -> Void] = []
    private static var resignObserver: NSObjectProtocol?
    private static var handoff = 0

    /// Runs `action` once the keyboard belongs to the player: now, or after Medi has
    /// handed it back (activation is asynchronous). Dropped if that doesn't happen soon.
    static func whenKeyboardFree(_ action: @escaping () -> Void) {
        guard NSApp.isActive else {
            if waiting.isEmpty { action() } else { waiting.append(action) }
            return
        }
        waiting.append(action)
        guard resignObserver == nil else { return }
        handoff += 1
        let current = handoff
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification, object: nil, queue: .main
        ) { _ in
            // The newly active app takes the keyboard right after we resign.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { drain(current, run: true) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { drain(current, run: !NSApp.isActive) }
        takeKeyboardBack()
    }

    private static func drain(_ which: Int, run: Bool) {
        guard which == handoff, resignObserver != nil || !waiting.isEmpty else { return }
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        resignObserver = nil
        let actions = waiting
        waiting = []
        if run { actions.forEach { $0() } }
    }

    /// Returns false while Medi still has the keyboard.
    @discardableResult
    static func takeKeyboardBack() -> Bool {
        guard NSApp.isActive else { return true }
        if let last, !last.isTerminated {
            // Medi is active, so it may yield; the panel closes as Medi resigns.
            last.activate(options: [])
        } else {
            NSApp.deactivate()
        }
        return false
    }

    private static func remember(_ app: NSRunningApplication?) {
        guard let app, app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        last = app
    }
}
