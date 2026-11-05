import Foundation

/// Keyboard backlight through CoreBrightness' private KeyboardBrightnessClient.
/// Apple silicon MacBooks have no backlight keys, so media key events would do nothing.
final class KeyboardBacklight {
    static let shared = KeyboardBacklight()

    private typealias GetFn = @convention(c) (AnyObject, Selector, UInt64) -> Float
    private typealias SetFn = @convention(c) (AnyObject, Selector, Float, UInt64) -> Bool

    private let client: NSObject?
    private let keyboardID: UInt64
    private let getter: GetFn?
    private let setter: SetFn?
    private let getSelector = NSSelectorFromString("brightnessForKeyboard:")
    private let setSelector = NSSelectorFromString("setBrightness:forKeyboard:")

    /// Level we last asked for; the hardware value lags while it fades.
    private var target: Float?

    var isAvailable: Bool { client != nil && getter != nil && setter != nil }

    private init() {
        guard Bundle(path: "/System/Library/PrivateFrameworks/CoreBrightness.framework")?.load() == true,
              let cls = NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type else {
            client = nil
            keyboardID = 0
            getter = nil
            setter = nil
            Log.actions.error("KeyboardBrightnessClient unavailable")
            return
        }
        let client = cls.init()
        let ids = client.perform(NSSelectorFromString("copyKeyboardBacklightIDs"))?.takeRetainedValue() as? [NSNumber] ?? []

        var chosen = ids.first?.uint64Value
        let builtInSelector = NSSelectorFromString("isKeyboardBuiltIn:")
        if ids.count > 1, client.responds(to: builtInSelector) {
            typealias BoolFn = @convention(c) (AnyObject, Selector, UInt64) -> Bool
            let isBuiltIn = unsafeBitCast(client.method(for: builtInSelector), to: BoolFn.self)
            chosen = ids.first(where: { isBuiltIn(client, builtInSelector, $0.uint64Value) })?.uint64Value ?? chosen
        }

        self.client = chosen == nil ? nil : client
        self.keyboardID = chosen ?? 0
        getter = client.responds(to: getSelector) ? unsafeBitCast(client.method(for: getSelector), to: GetFn.self) : nil
        setter = client.responds(to: setSelector) ? unsafeBitCast(client.method(for: setSelector), to: SetFn.self) : nil
        if chosen == nil { Log.actions.error("No keyboard backlight found") }
    }

    var level: Float? {
        guard let client, let getter else { return nil }
        return getter(client, getSelector, keyboardID)
    }

    func beginSlide() {
        target = level
    }

    func endSlide() {
        target = nil
    }

    /// Moves one step (1/16, or 1/64 when fine) and returns the new level.
    @discardableResult
    func step(_ direction: Int, fine: Bool) -> Float? {
        guard let client, let setter, let current = target ?? level else { return nil }
        let unit: Float = fine ? 1.0 / 64.0 : 1.0 / 16.0
        let snapped = (current / unit).rounded() * unit
        let next = min(1, max(0, snapped + Float(direction) * unit))
        _ = setter(client, setSelector, next, keyboardID)
        target = next
        return next
    }
}
