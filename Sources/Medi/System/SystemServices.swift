import AppKit
import ApplicationServices
import AudioToolbox
import CoreAudio
import ServiceManagement

enum Permissions {
    /// Both are needed: Accessibility for the event tap, event posting for media keys.
    /// They are granted together by the Accessibility switch for Medi.
    static var isAccessibilityTrusted: Bool { AXIsProcessTrusted() && CGPreflightPostEventAccess() }

    /// Shows the system prompt that leads to Privacy & Security › Accessibility.
    static func requestAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}

enum LoginItem {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    static func set(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}

struct Levels: Equatable {
    var volume: Float?
    var muted = false
    var brightness: Float?
    var keyLight: Float?
}

/// Reads current levels for the panel. Writing always goes through the media keys.
enum SystemLevels {
    static func read() -> Levels {
        var levels = Levels()
        if let output = outputVolume() {
            levels.volume = output.volume
            levels.muted = output.muted
        }
        levels.brightness = DisplayBrightness.currentLevel()
        levels.keyLight = KeyboardBacklight.shared.level
        return levels
    }

    static func outputVolume() -> (volume: Float, muted: Bool)? {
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
