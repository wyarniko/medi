import AppKit
import SwiftUI

@main
struct MediApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            PanelView(state: AppState.shared, settings: AppState.shared.settings)
        } label: {
            Image(nsImage: MenuBarIcon.image)
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        // Two copies would both post every step.
        if let bundleID = Bundle.main.bundleIdentifier {
            let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
            if !others.isEmpty {
                Log.system.info("Another Medi is already running, quitting")
                NSApp.terminate(nil)
                return
            }
        }
        AppState.shared.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        PointerHold.shared.releaseAll()
    }
}
