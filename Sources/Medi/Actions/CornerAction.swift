import AppKit
import MediCore

enum CornerAction: String, CaseIterable, Identifiable, Codable {
    case none
    case mute
    case playPause
    case nextTrack
    case previousTrack
    case missionControl
    case appWindows
    case showDesktop
    case lockScreen
    case screenshot
    case spotlight
    case displaySleep
    case openApp

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: return "Nothing"
        case .mute: return "Mute"
        case .playPause: return "Play / Pause"
        case .nextTrack: return "Next Track"
        case .previousTrack: return "Previous Track"
        case .missionControl: return "Mission Control"
        case .appWindows: return "App Windows"
        case .showDesktop: return "Show Desktop"
        case .lockScreen: return "Lock Screen"
        case .screenshot: return "Screenshot"
        case .spotlight: return "Spotlight"
        case .displaySleep: return "Sleep Display"
        case .openApp: return "Open App…"
        }
    }

    var symbol: String {
        switch self {
        case .none: return "circle.dashed"
        case .mute: return "speaker.slash.fill"
        case .playPause: return "playpause.fill"
        case .nextTrack: return "forward.fill"
        case .previousTrack: return "backward.fill"
        case .missionControl: return "rectangle.3.group"
        case .appWindows: return "rectangle.stack"
        case .showDesktop: return "menubar.dock.rectangle"
        case .lockScreen: return "lock.fill"
        case .screenshot: return "camera.viewfinder"
        case .spotlight: return "magnifyingglass"
        case .displaySleep: return "moon.fill"
        case .openApp: return "app.badge"
        }
    }

    /// Menu order: a separator goes before these.
    var startsGroup: Bool {
        self == .mute || self == .missionControl || self == .lockScreen || self == .openApp
    }

    func perform(appPath: String?) {
        Log.actions.info("Corner action \(self.rawValue, privacy: .public)")
        switch self {
        case .none:
            break
        case .mute:
            MediaKeys.press(.mute)
        case .playPause:
            MediaKeys.press(.play)
        case .nextTrack:
            MediaKeys.press(.next)
        case .previousTrack:
            MediaKeys.press(.previous)
        case .missionControl:
            if !SystemActions.dock("com.apple.expose.awake") {
                NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Mission Control.app"))
            }
        case .appWindows:
            _ = SystemActions.dock("com.apple.expose.front.awake")
        case .showDesktop:
            _ = SystemActions.dock("com.apple.showdesktop.awake")
        case .lockScreen:
            SystemActions.lockScreen()
        case .screenshot:
            NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Screenshot.app"))
        case .spotlight:
            Keystroke.post(49, flags: .maskCommand) // ⌘Space
        case .displaySleep:
            SystemActions.run("/usr/bin/pmset", ["displaysleepnow"])
        case .openApp:
            guard let appPath else { return }
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: appPath),
                                               configuration: NSWorkspace.OpenConfiguration()) { _, error in
                if let error { Log.actions.error("Open app failed: \(error.localizedDescription, privacy: .public)") }
            }
        }
    }
}

extension Corner {
    var title: String {
        switch self {
        case .topLeft: return "Top left"
        case .topRight: return "Top right"
        case .bottomLeft: return "Bottom left"
        case .bottomRight: return "Bottom right"
        }
    }

    var defaultAction: CornerAction {
        switch self {
        case .topLeft: return .missionControl
        case .topRight: return .mute
        // Bottom corners are where people physically click, so they start empty.
        case .bottomLeft, .bottomRight: return .none
        }
    }
}

enum SystemActions {
    private typealias DockNotify = @convention(c) (CFString, UnsafeMutableRawPointer?) -> Void
    private typealias LockFn = @convention(c) () -> Int32

    private static let dockNotify: DockNotify? = {
        // Exported by HIServices, which AppKit already loads.
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CoreDockSendNotification") else { return nil }
        return unsafeBitCast(symbol, to: DockNotify.self)
    }()

    private static let lockFn: LockFn? = {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_NOW),
              let symbol = dlsym(handle, "SACLockScreenImmediate") else { return nil }
        return unsafeBitCast(symbol, to: LockFn.self)
    }()

    /// Sends a Dock notification such as Mission Control. Returns false if unavailable.
    @discardableResult
    static func dock(_ name: String) -> Bool {
        guard let dockNotify else { return false }
        dockNotify(name as CFString, nil)
        return true
    }

    static func lockScreen() {
        if let lockFn {
            _ = lockFn()
        } else {
            Keystroke.post(12, flags: [.maskCommand, .maskControl]) // ⌃⌘Q
        }
    }

    static func run(_ path: String, _ arguments: [String]) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        do { try process.run() } catch {
            Log.actions.error("\(path, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
