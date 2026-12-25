import AgentIslandCore
import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let store = StateStore(isDemoMode: CommandLine.arguments.contains("--demo"))
    private var hudController: HUDPanelController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        hudController = HUDPanelController(store: store)
        store.start()

        let launchedInBackground = CommandLine.arguments.contains("--background")
        let isDemo = CommandLine.arguments.contains("--demo")

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self else { return }
            LiveActivityBridge.shared.bootstrap(officeModeEnabled: self.store.officeModeEnabled)
            if isDemo || (!launchedInBackground && self.store.officeModeEnabled) {
                NSApp.activate(ignoringOtherApps: true)
                if !self.store.isExpanded {
                    self.store.isExpanded = true
                }
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if LiveActivityBridge.shared.isSilentFocusBoostInProgress {
            return false
        }
        guard store.officeModeEnabled else {
            LiveActivityBridge.shared.ensureActiveIfNeeded(keepForeground: false, renewIfOlderThan: 4 * 3600)
            return false
        }
        NSApp.activate(ignoringOtherApps: true)
        LiveActivityBridge.shared.ensureActiveIfNeeded(keepForeground: true, renewIfOlderThan: 4 * 3600)
        store.isExpanded = true
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme?.lowercased() == AppConstants.urlScheme {
            let host = url.host?.lowercased()
            if host == "toggle-office" {
                store.toggleOfficeMode()
                LiveActivityBridge.shared.ensureActiveIfNeeded(keepForeground: false, renewIfOlderThan: 4 * 3600)
                continue
            }
            guard store.officeModeEnabled else { continue }
            NSApp.activate(ignoringOtherApps: true)
            LiveActivityBridge.shared.ensureActiveIfNeeded(keepForeground: true, renewIfOlderThan: 4 * 3600)
            if host == "toggle" {
                store.toggleExpanded()
            } else {
                store.isExpanded = true
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        LiveActivityBridge.shared.endAll()
        store.stop()
    }
}
