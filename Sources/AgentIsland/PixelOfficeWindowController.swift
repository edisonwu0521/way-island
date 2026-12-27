import AgentIslandCore
import AppKit
import SwiftUI

/// Tier-3 persistent, resizable Pixel Office window.
/// Stays open when switching to Cursor / Terminal / Xcode, saves its frame automatically,
/// and never steals Escape when typing inside a text field or chat input.
@MainActor
final class PixelOfficeWindowController: NSObject, NSWindowDelegate {
    private static let autosaveName = "AgentIsland.PixelOfficeWindow.v1"

    private let store: StateStore
    private var window: NSWindow?
    private var keyMonitor: Any?

    init(store: StateStore) {
        self.store = store
        super.init()
    }

    var isVisible: Bool {
        window?.isVisible ?? false
    }

    func showAndFocus() {
        NSApp.activate(ignoringOtherApps: true)
        let win = ensureWindow()
        win.makeKeyAndOrderFront(nil)
        store.isExpanded = true
        installKeyMonitor()
    }

    func closeWindow() {
        removeKeyMonitor()
        window?.orderOut(nil)
        store.isExpanded = false
    }

    func teardown() {
        removeKeyMonitor()
        if let w = window {
            w.delegate = nil
            w.orderOut(nil)
            w.contentViewController = nil
        }
        window = nil
        PixelArtAtlas.shared.releaseNonEssentialTextures()
    }

    private func ensureWindow() -> NSWindow {
        if let window { return window }
        let defaultRect = NSRect(x: 0, y: 0, width: 1140, height: 680)
        let win = NSWindow(
            contentRect: defaultRect,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = AppConstants.displayName
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.isMovableByWindowBackground = true
        win.backgroundColor = NSColor(calibratedRed: 0.045, green: 0.052, blue: 0.075, alpha: 1.0)
        win.minSize = NSSize(width: 840, height: 520)
        win.isReleasedWhenClosed = false
        win.delegate = self

        let root = AgentHQPixelView(store: store)
            .padding(.top, 26)
            .padding(.horizontal, 14)
            .padding(.bottom, 14)
            .frame(minWidth: 840, minHeight: 520)
            .background(Color(red: 0.045, green: 0.052, blue: 0.075))
            .preferredColorScheme(.dark)

        win.contentViewController = NSHostingController(rootView: root)
        if !win.setFrameUsingName(Self.autosaveName) {
            win.center()
        }
        win.setFrameAutosaveName(Self.autosaveName)
        self.window = win
        return win
    }

    func windowWillClose(_ notification: Notification) {
        removeKeyMonitor()
        store.isExpanded = false
    }

    func windowDidMiniaturize(_ notification: Notification) {
        store.isExpanded = false
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        store.isExpanded = true
    }

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let win = self.window, win.isKeyWindow else { return event }
            // Cmd+R refreshes; Cmd+, opens Settings window.
            if event.modifierFlags.contains(.command) {
                let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""
                if chars == "r" {
                    self.store.forceRefresh()
                    return nil
                }
                if chars == "," {
                    NotificationCenter.default.post(name: .agentIslandOpenSettings, object: nil)
                    return nil
                }
            }
            // Esc closes window ONLY when focus is NOT inside a text input / editor.
            if event.keyCode == 53 {
                if win.firstResponder is NSText || win.firstResponder is NSTextView {
                    return event
                }
                if self.store.inspectorTarget != nil {
                    self.store.unpinInspector()
                    return nil
                }
                self.closeWindow()
                return nil
            }
            return event
        }
    }

    private func removeKeyMonitor() {
        if let m = keyMonitor {
            NSEvent.removeMonitor(m)
            keyMonitor = nil
        }
    }
}

extension Notification.Name {
    static let agentIslandOpenSettings = Notification.Name("agentisland.openSettings")
}
