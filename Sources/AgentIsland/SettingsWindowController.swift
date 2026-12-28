import AgentIslandCore
import AppKit
import SwiftUI

enum SettingsTabID: Hashable {
    case general
    case tools
    case aiSecretary
    case proRemote
}

/// Dedicated standard macOS Settings window (`⌘,`) hosting 4 focused tabs:
/// General, Tools (5 harnesses), AI Secretary (3-card simple UX), and Pro & Remote GPU.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let store: StateStore
    private var window: NSWindow?
    @Published var selectedTab: SettingsTabID = .general

    init(store: StateStore) {
        self.store = store
        super.init()
    }

    func show(tab: SettingsTabID? = nil) {
        if let tab { selectedTab = tab }
        NSApp.activate(ignoringOtherApps: true)
        let win = ensureWindow()
        win.makeKeyAndOrderFront(nil)
    }

    func close() {
        window?.orderOut(nil)
    }

    private func ensureWindow() -> NSWindow {
        if let window { return window }
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 580, height: 500),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        win.title = L10n.t("\(AppConstants.displayName) 设置", "\(AppConstants.displayName) Settings")
        win.isReleasedWhenClosed = false
        win.delegate = self
        win.contentViewController = NSHostingController(rootView: SettingsTabbedRootView(store: store, controller: self))
        win.center()
        self.window = win
        return win
    }
}

private struct SettingsTabbedRootView: View {
    @ObservedObject var store: StateStore
    @ObservedObject var controller: SettingsWindowController

    var body: some View {
        TabView(selection: $controller.selectedTab) {
            SettingsGeneralTab(store: store)
                .tabItem { Label(L10n.t("通用", "General"), systemImage: "gearshape") }
                .tag(SettingsTabID.general)

            SettingsToolsTab(store: store)
                .tabItem { Label(L10n.t("工具", "Tools"), systemImage: "square.grid.2x2") }
                .tag(SettingsTabID.tools)

            SettingsAISecretaryTab(store: store, flashLite: store.flashLite)
                .tabItem { Label(L10n.t("AI 秘书", "AI Secretary"), systemImage: "sparkles") }
                .tag(SettingsTabID.aiSecretary)

            SettingsProRemoteTab(store: store)
                .tabItem {
                    if store.proAddon.isProBundled {
                        Label(L10n.t("Pro 与远程", "Pro & Remote"), systemImage: "dollarsign.circle")
                    } else {
                        Label(L10n.t("远程 GPU", "Remote GPU"), systemImage: "server.rack")
                    }
                }
                .tag(SettingsTabID.proRemote)
        }
        .frame(width: 580, height: 500)
        .preferredColorScheme(.dark)
    }
}

extension SettingsWindowController: ObservableObject {}
