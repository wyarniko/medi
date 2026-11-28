import AppKit
import AudioToolbox
import CoreAudio
import MediCore

/// One Edge control the user slides: Volume, Brightness or Key Light. Main thread.
/// Each adapter hides how its level is read and written and whether it shows a HUD.
protocol LevelControl: AnyObject {
    func beginSlide()
    func step(_ direction: Int, fine: Bool)
    func endSlide()
    /// 0…1, nil when unknown.
    var level: Float? { get }
}

/// The three level controls, indexed by `EdgeControl`. Seek has none: `Scrubber` drives it.
final class EdgeControls {
    let volume = VolumeControl()
    let brightness = BrightnessControl()
    let keyLight = KeyLightControl()

    subscript(_ control: EdgeControl) -> LevelControl? {
        switch control {
        case .volume: return volume
        case .brightness: return brightness
        case .keyLight: return keyLight
        case .seek: return nil
        }
    }

    /// For the panel.
    func readLevels() -> Levels {
        Levels(volume: volume.level, muted: volume.isMuted, brightness: brightness.level, keyLight: keyLight.level)
    }
}

struct Levels: Equatable {
    var volume: Float?
    var muted = false
    var brightness: Float?
    var keyLight: Float?
}

/// Volume goes through the media keys, so macOS shows its own display; the level is read
/// from the default output device.
final class VolumeControl: LevelControl {
    func beginSlide() {}
    func endSlide() {}

    func step(_ direction: Int, fine: Bool) {
        MediaKeys.press(direction > 0 ? .soundUp : .soundDown, fine: fine)
    }

    var level: Float? { output()?.volume }
    var isMuted: Bool { output()?.muted ?? false }

    private func output() -> (volume: Float, muted: Bool)? {
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr,
              device != 0 else { return nil }

        var volume = Float32(0)
        size = UInt32(MemoryLayout<Float32>.size)
        address = AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                                             mScope: kAudioDevicePropertyScopeOutput,
                                             mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectHasProperty(device, &address),
              AudioObjectGetPropertyData(device, &address, 0, nil, &size, &volume) == noErr else { return nil }

        var muted = UInt32(0)
        size = UInt32(MemoryLayout<UInt32>.size)
        address.mSelector = kAudioDevicePropertyMute
        if AudioObjectHasProperty(device, &address) {
            _ = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &muted)
        }
        return (volume, muted != 0)
    }
}

/// Keyboard backlight through CoreBrightness, with Medi's own HUD. Apple silicon MacBooks
/// have no backlight keys, so on them media key events would do nothing; Intel MacBooks
/// without the client fall back to the classic illumination keys.
final class KeyLightControl: LevelControl {
    private let client = KeyboardBacklightClient()
    /// Level we last asked for; the hardware value lags while it fades.
    private var target: Float?

    func beginSlide() {
        target = client.level
    }

    func endSlide() {
        target = nil
    }

    func step(_ direction: Int, fine: Bool) {
        guard client.isAvailable, let current = target ?? client.level else {
            MediaKeys.press(direction > 0 ? .illuminationUp : .illuminationDown, fine: fine)
            return
        }
        let unit: Float = fine ? 1.0 / 64.0 : 1.0 / 16.0
        let snapped = (current / unit).rounded() * unit
        let next = min(1, max(0, snapped + Float(direction) * unit))
        client.set(next)
        target = next
        HUD.shared.show(symbol: next > 0 ? "light.max" : "light.min", title: "Keyboard Light", level: Double(next))
    }

    var level: Float? { client.level }
}

/// CoreBrightness' private KeyboardBrightnessClient.
private final class KeyboardBacklightClient {
    private typealias GetFn = @convention(c) (AnyObject, Selector, UInt64) -> Float
    private typealias SetFn = @convention(c) (AnyObject, Selector, Float, UInt64) -> Bool

    private let client: NSObject?
    private let keyboardID: UInt64
    private let getter: GetFn?
    private let setter: SetFn?
    private let getSelector = NSSelectorFromString("brightnessForKeyboard:")
    private let setSelector = NSSelectorFromString("setBrightness:forKeyboard:")

    var isAvailable: Bool { client != nil && getter != nil && setter != nil }

    init() {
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

    func set(_ level: Float) {
        guard let client, let setter else { return }
        _ = setter(client, setSelector, level, keyboardID)
    }
}
