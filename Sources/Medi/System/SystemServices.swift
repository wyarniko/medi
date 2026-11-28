import AppKit
import ApplicationServices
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
