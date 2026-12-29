import AgentIslandCore
import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let store: StateStore
    private var hudController: HUDPanelController?
    private var isRecordDemoMode: Bool {
        CommandLine.arguments.contains("--record-demo")
            || CommandLine.arguments.contains("--render-island-hero")
            || CommandLine.arguments.contains("--render-story-plates")
    }

    override init() {
        L10n.parseCLIArgs(CommandLine.arguments)
        AppConfig.migrateLegacyUserDefaultsIfNeeded()
        self.store = StateStore(isDemoMode: CommandLine.arguments.contains("--demo"))
        super.init()
    }

    private func argValue(after flag: String) -> String? {
        let args = CommandLine.arguments
        guard let idx = args.firstIndex(of: flag), idx + 1 < args.count else { return nil }
        return args[idx + 1]
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let heroPath = argValue(after: "--render-island-hero") {
            let ok = IslandHeroRenderer.render(to: URL(fileURLWithPath: heroPath))
            print("IslandHeroRenderer: ok=\(ok) path=\(heroPath)")
            NSApp.terminate(nil)
            return
        }

        if let storyDir = argValue(after: "--render-story-plates") {
            let ok = StoryPlateRenderer.renderAll(toDirectory: URL(fileURLWithPath: storyDir))
            print("StoryPlateRenderer: ok=\(ok) dir=\(storyDir)")
            NSApp.terminate(nil)
            return
        }

        let isDemo = CommandLine.arguments.contains("--demo")
        let isDemoCollapsed = CommandLine.arguments.contains("--demo-collapsed")
        if isDemo && isDemoCollapsed {
            store.officeModeEnabled = false
        }
        if isDemo && CommandLine.arguments.contains("--show-pill") {
            store.showFloatingPill = true
        }

        NSApp.setActivationPolicy(.accessory)
        let hud = HUDPanelController(store: store)
        hudController = hud
        store.start()

        let launchedInBackground = CommandLine.arguments.contains("--background")
        let recordPath = argValue(after: "--record-demo")

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self else { return }
            if let recordPath {
                self.store.officeModeEnabled = true
                self.store.isExpanded = true
                DemoAutoRecorder.start(
                    outputURL: URL(fileURLWithPath: recordPath),
                    store: self.store,
                    hudController: hud
                )
                return
            }
            LiveActivityBridge.shared.bootstrap(officeModeEnabled: self.store.officeModeEnabled)
            if (isDemo && !isDemoCollapsed) || (!launchedInBackground && self.store.officeModeEnabled) {
                NSApp.activate(ignoringOtherApps: true)
                if !self.store.isExpanded {
                    self.store.isExpanded = true
                }
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard !isRecordDemoMode else { return false }
        if LiveActivityBridge.shared.isSilentFocusBoostInProgress { return false }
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
        guard !isRecordDemoMode else { return }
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
        if !isRecordDemoMode {
            LiveActivityBridge.shared.endAll()
        }
        store.stop()
    }
}
