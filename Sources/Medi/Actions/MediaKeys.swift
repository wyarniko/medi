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
    static func post(_ keyCode: CGKeyCode, flags: CGEventFlags) {
        guard EventPosting.isAllowed else { return }
        let source = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: down)
            event?.flags = flags
            event?.post(tap: .cghidEventTap)
        }
    }
}
