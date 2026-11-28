import AppKit

/// Decides whether a left click is really a tap-to-click from a corner double-tap.
/// Written from multitouch threads, read from the event tap on the main thread.
final class ClickSuppressor {
    static let shared = ClickSuppressor()

    /// A click this soon after a finger landed in an active corner is swallowed.
    var youngTouchWindow: TimeInterval = 0.3
    /// Tap-to-click arrives right after the finger lifts.
    var afterTapWindow: TimeInterval = 0.35

    private let lock = NSLock()
    private var cornerTouchStart: [UInt64: TimeInterval] = [:]
    private var lastTapEnd: TimeInterval = -100
    private var swallowNextUp = false

    func touchBegan(device: UInt64) {
        lock.locked { cornerTouchStart[device] = Clock.now }
    }

    func touchEnded(device: UInt64, tapped: Bool) {
        lock.locked {
            guard cornerTouchStart.removeValue(forKey: device) != nil else { return }
            if tapped { lastTapEnd = Clock.now }
        }
    }

    func shouldSwallowMouseDown() -> Bool {
        lock.locked {
            let now = Clock.now
            let young = cornerTouchStart.values.contains { now - $0 <= youngTouchWindow }
            let swallow = young || now - lastTapEnd <= afterTapWindow
            swallowNextUp = swallow
            return swallow
        }
    }

    func shouldSwallowMouseUp() -> Bool {
        lock.locked {
            defer { swallowNextUp = false }
            return swallowNextUp
        }
    }
}

/// Session event tap: swallows tap-to-clicks in active corners and notices typing,
/// so a palm resting on the trackpad while typing is not taken for a slide.
final class EventTap {
    static let shared = EventTap()

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private let lock = NSLock()
    private var lastKeyDown: TimeInterval = -100

    var isRunning: Bool { tap != nil }

    var typingRecently: Bool {
        lock.locked { Clock.now - lastKeyDown < 0.5 }
    }

    private init() {}

    /// Needs Accessibility. Returns false if the tap could not be created.
    @discardableResult
    func start() -> Bool {
        if tap != nil { return true }
        let types: [CGEventType] = [.leftMouseDown, .leftMouseUp, .keyDown]
        let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << CGEventMask($1.rawValue)) }

        let callback: CGEventTapCallBack = { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let me = Unmanaged<EventTap>.fromOpaque(refcon).takeUnretainedValue()
            return me.handle(type: type, event: event)
        }

        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap,
                                          place: .headInsertEventTap,
                                          options: .defaultTap,
                                          eventsOfInterest: mask,
                                          callback: callback,
                                          userInfo: Unmanaged.passUnretained(self).toOpaque()) else {
            Log.system.error("Could not create event tap (Accessibility missing?)")
            return false
        }
        self.tap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        Log.system.info("Event tap started")
        return true
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
        case .keyDown:
            // Arrows Medi posts while seeking are not typing: they must not block the next slide.
            if !Keystroke.isOwn(event) { lock.locked { lastKeyDown = Clock.now } }
        case .leftMouseDown:
            if ClickSuppressor.shared.shouldSwallowMouseDown() {
                Log.gestures.debug("Swallowed corner tap-to-click")
                return nil
            }
        case .leftMouseUp:
            if ClickSuppressor.shared.shouldSwallowMouseUp() { return nil }
        default:
            break
        }
        return Unmanaged.passUnretained(event)
    }
}
