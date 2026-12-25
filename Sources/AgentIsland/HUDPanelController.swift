import AgentIslandCore
import AppKit
import Combine
import SwiftUI

private final class KeyableHUDPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    var onEscape: (() -> Void)?

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Esc
            onEscape?()
            return
        }
        super.keyDown(with: event)
    }
}

private final class InteractivePillPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    var onRightClick: (() -> Void)?

    override func rightMouseUp(with event: NSEvent) {
        onRightClick?()
    }
}

struct DynamicIslandPillView: View {
    @ObservedObject var store: StateStore
    let onTap: () -> Void
    let onRightClick: () -> Void

    @State private var isHovered = false
    @State private var pulse = false

    var body: some View {
        let s = store.snapshot?.summary
        let q = store.snapshot?.quota
        let agyPct = q?.agyWeeklyRemainingPct.map { Int(round($0)) } ?? -1
        let codexPct = q?.codexWeeklyRemainingPct.map { Int(round($0)) } ?? -1
        let unread = s?.totalUnread ?? 0
        let needsIn = s?.needsInputCount ?? 0

        HStack(spacing: 0) {
            // Left of hardware notch: dual weekly quota rings (AGY + Codex)
            HStack(spacing: 5) {
                Spacer(minLength: 0)
                PillQuotaRing(letter: "A", pct: agyPct, normalColor: Color(red: 0.32, green: 0.72, blue: 1.0))
                PillQuotaRing(letter: "C", pct: codexPct, normalColor: Color(red: 0.24, green: 0.90, blue: 0.60))
            }
            .frame(width: 74, alignment: .trailing)

            // Center spacer straddling the 59pt MacBook hardware camera cutout
            Spacer()
                .frame(width: 64)

            // Right of hardware notch: compact icon + unread digit (or lowest quota % in quota-only mode)
            HStack(spacing: 4) {
                if store.officeModeEnabled {
                    Image(systemName: needsIn > 0 ? "hand.raised.fill" : "bell.fill")
                        .font(.system(size: 9.5, weight: .semibold))
                        .scaleEffect(needsIn > 0 && pulse ? 1.15 : 1.0)
                        .foregroundStyle(
                            needsIn > 0
                                ? Color(red: 0.98, green: 0.45, blue: 0.38)
                                : (unread > 0 ? Color(red: 0.28, green: 0.78, blue: 0.98) : Color.white.opacity(0.45))
                        )
                    Text("\(unread)")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(
                            needsIn > 0
                                ? Color(red: 0.98, green: 0.45, blue: 0.38)
                                : (unread > 0 ? Color(red: 0.28, green: 0.78, blue: 0.98) : .white.opacity(0.68))
                        )
                } else {
                    let validPcts = [agyPct, codexPct].filter { $0 >= 0 }
                    let minPct = validPcts.min() ?? -1
                    let pctColor: Color = {
                        if minPct < 0 { return .white.opacity(0.55) }
                        if minPct < 15 { return Color(red: 0.96, green: 0.36, blue: 0.36) }
                        if minPct < 40 { return Color(red: 0.98, green: 0.76, blue: 0.28) }
                        return Color(red: 0.32, green: 0.86, blue: 0.72)
                    }()
                    Text(minPct >= 0 ? "\(minPct)%" : "--")
                        .font(.system(size: 11.5, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(pctColor)
                }
                Spacer(minLength: 0)
            }
            .frame(width: 74, alignment: .leading)
        }
        .padding(.horizontal, 6)
        .frame(width: 224, height: 34)
        .background(
            Capsule()
                .fill(Color(red: 0.02, green: 0.024, blue: 0.032))
                .overlay(
                    Capsule()
                        .stroke(
                            Color.white.opacity(store.isExpanded || isHovered ? 0.26 : 0.14),
                            lineWidth: 1
                        )
                )
                .shadow(color: .black.opacity(0.45), radius: 8, y: 3)
        )
        .contentShape(Capsule())
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.15)) {
                isHovered = hovering
            }
        }
        .onTapGesture {
            if store.officeModeEnabled {
                onTap()
            }
        }
        .contextMenu {
            Button(store.officeModeEnabled ? "关闭看台模式（仅监控用量）" : "开启看台模式（启用二级页面）") {
                store.toggleOfficeMode()
            }
            if store.officeModeEnabled {
                Button(store.isExpanded ? "收起指挥台" : "展开指挥台") {
                    onTap()
                }
            }
            Button(store.showFloatingPill ? "隐藏顶部灵动岛胶囊" : "显示顶部灵动岛胶囊") {
                store.showFloatingPill.toggle()
            }
            Button("立即刷新数据") {
                store.forceRefresh()
            }
            Divider()
            Button("退出 AntigravityIsland") {
                NSApp.terminate(nil)
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            if needsIn > 0 {
                withAnimation(.easeInOut(duration: 1.2).repeatForever(autoreverses: true)) {
                    pulse = true
                }
            }
        }
        .onChange(of: needsIn > 0) { _, active in
            if active {
                withAnimation(.easeInOut(duration: 1.2).repeatForever(autoreverses: true)) {
                    pulse = true
                }
            } else {
                withAnimation(.easeOut(duration: 0.15)) {
                    pulse = false
                }
            }
        }
    }
}

private struct PillQuotaRing: View {
    let letter: String
    let pct: Int
    let normalColor: Color

    var body: some View {
        let ringColor: Color = {
            if pct < 0 { return Color.white.opacity(0.32) }
            if pct < 15 { return Color(red: 0.96, green: 0.36, blue: 0.36) }
            if pct < 40 { return Color(red: 0.98, green: 0.76, blue: 0.28) }
            return normalColor
        }()

        ZStack {
            if pct < 0 {
                Circle()
                    .stroke(Color.white.opacity(0.26), style: StrokeStyle(lineWidth: 2.0, dash: [2.4, 2.2]))
                    .frame(width: 15, height: 15)
            } else {
                Circle()
                    .stroke(Color.white.opacity(0.18), lineWidth: 2.3)
                    .frame(width: 15, height: 15)
                Circle()
                    .trim(from: 0, to: CGFloat(max(0, min(100, pct))) / 100.0)
                    .stroke(ringColor, style: StrokeStyle(lineWidth: 2.3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: 15, height: 15)
            }
            Text(letter)
                .font(.system(size: 6.5, weight: .bold, design: .rounded))
                .foregroundStyle(pct < 0 ? Color.white.opacity(0.55) : Color.white.opacity(0.92))
        }
    }
}

struct HUDRootView: View {
    @ObservedObject var store: StateStore

    var body: some View {
        VStack(spacing: 0) {
            AgentHQPixelView(store: store)
                .padding(18)
                .frame(width: 1160, height: 690)
                .background(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .fill(Color(red: 0.055, green: 0.065, blue: 0.095).opacity(0.96))
                        .background(
                            RoundedRectangle(cornerRadius: 24, style: .continuous)
                                .fill(.ultraThinMaterial)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 24, style: .continuous)
                                .stroke(Color.white.opacity(0.16), lineWidth: 1)
                        )
                        .shadow(color: .black.opacity(0.55), radius: 28, y: 14)
                )
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .preferredColorScheme(.dark)
        }
        .padding(18)
    }
}

@MainActor
final class HUDPanelController {
    private let store: StateStore
    private var statusItem: NSStatusItem!
    private var pillPanel: InteractivePillPanel?
    private var pillHosting: NSHostingController<DynamicIslandPillView>?
    private var panel: KeyableHUDPanel?
    var panelWindow: NSPanel? { panel }
    private var hostingController: NSHostingController<HUDRootView>?
    private var globalClickMonitor: Any?
    private var localKeyMonitor: Any?
    private var localScrollMonitor: Any?
    private var swipeAccumX: CGFloat = 0
    private var swipeAccumY: CGFloat = 0
    private var swipeTriggeredInGesture = false
    private var screenObserver: NSObjectProtocol?
    private var cancellables = Set<AnyCancellable>()

    init(store: StateStore) {
        self.store = store
        setupStatusItem()
        if store.showFloatingPill {
            setupPillPanel()
        }
        observeStore()
        observeScreenChanges()
    }

    deinit {
        if let globalClickMonitor { NSEvent.removeMonitor(globalClickMonitor) }
        if let localKeyMonitor { NSEvent.removeMonitor(localKeyMonitor) }
        if let localScrollMonitor { NSEvent.removeMonitor(localScrollMonitor) }
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        updateStatusButton()
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(handleStatusClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
    }

    private func updateStatusButton() {
        guard let button = statusItem.button else { return }
        let s = store.snapshot?.summary
        let q = store.snapshot?.quota
        let running = s?.totalRunning ?? 0
        let unread = s?.totalUnread ?? 0
        let needsInput = s?.needsInputCount ?? 0

        if !store.officeModeEnabled {
            let agyPct = q?.agyWeeklyRemainingPct.map { Int(round($0)) } ?? -1
            let codexPct = q?.codexWeeklyRemainingPct.map { Int(round($0)) } ?? -1
            let validPcts = [agyPct, codexPct].filter { $0 >= 0 }
            let minPct = validPcts.min() ?? -1
            let dotNSColor: NSColor
            if minPct >= 0 && minPct < 15 {
                dotNSColor = NSColor.systemRed
            } else if minPct >= 0 && minPct < 40 {
                dotNSColor = NSColor.systemOrange
            } else {
                dotNSColor = NSColor.systemUnreadBlueFallback
            }
            let config = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
                .applying(NSImage.SymbolConfiguration(paletteColors: [dotNSColor]))
            let symbolName = LiveActivityBridge.shared.isNativeDynamicIslandSupported ? "gauge.with.dots.needle.33percent" : "circle.fill"
            if let sym = NSImage(systemSymbolName: symbolName, accessibilityDescription: "WAY 剩余用量")?.withSymbolConfiguration(config) {
                sym.isTemplate = false
                button.image = sym
                button.imagePosition = LiveActivityBridge.shared.isNativeDynamicIslandSupported ? .imageOnly : .imageLeading
            }
            let agyText = agyPct >= 0 ? "\(agyPct)%" : "--"
            let codexText = codexPct >= 0 ? "\(codexPct)%" : "--"
            if LiveActivityBridge.shared.isNativeDynamicIslandSupported {
                button.title = ""
                button.toolTip = "WAY 剩余用量监控 · AGY \(agyText) · Codex \(codexText)"
            } else {
                button.title = " A \(agyText) · C \(codexText)"
                button.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            }
            return
        }

        let dotNSColor: NSColor
        if needsInput > 0 {
            dotNSColor = NSColor.systemRed
        } else if running > 0 {
            dotNSColor = NSColor.systemGreen
        } else if unread > 0 {
            dotNSColor = NSColor.systemUnreadBlueFallback
        } else {
            dotNSColor = NSColor.secondaryLabelColor
        }

        let config = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [dotNSColor]))
        let symbolName = LiveActivityBridge.shared.isNativeDynamicIslandSupported ? "sparkles" : "circle.fill"
        if let sym = NSImage(systemSymbolName: symbolName, accessibilityDescription: "Antigravity HQ")?.withSymbolConfiguration(config) {
            sym.isTemplate = false
            button.image = sym
            button.imagePosition = LiveActivityBridge.shared.isNativeDynamicIslandSupported ? .imageOnly : .imageLeading
        }

        if LiveActivityBridge.shared.isNativeDynamicIslandSupported {
            button.title = ""
            button.toolTip = "Antigravity HQ · \(running) 运行 · \(unread) 未读"
        } else {
            button.title = " \(running)运行 · \(unread)未读"
            button.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        }
    }

    private func setupPillPanel() {
        let p = InteractivePillPanel(
            contentRect: NSRect(x: 0, y: 0, width: 224, height: 34),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = .statusBar
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        p.isMovableByWindowBackground = false
        p.onRightClick = { [weak self] in
            self?.showContextMenu(fromPill: true)
        }

        let root = DynamicIslandPillView(
            store: store,
            onTap: { [weak self] in
                self?.store.toggleExpanded()
            },
            onRightClick: { [weak self] in
                self?.showContextMenu(fromPill: true)
            }
        )
        let hc = NSHostingController(rootView: root)
        hc.view.wantsLayer = true
        hc.view.layer?.backgroundColor = NSColor.clear.cgColor
        p.contentViewController = hc

        self.pillPanel = p
        self.pillHosting = hc
        updatePillVisibilityAndPosition()
    }

    private func updatePillVisibilityAndPosition() {
        if store.showFloatingPill {
            if pillPanel == nil {
                setupPillPanel()
                return
            }
            guard let pillPanel else { return }
            if let screen = targetScreen() {
                let frame = screen.frame
                let x = frame.midX - 224.0 / 2.0
                let y = frame.maxY - 37.0
                pillPanel.setFrame(NSRect(x: x, y: y, width: 224, height: 34), display: true)
            }
            pillPanel.orderFrontRegardless()
        } else {
            pillPanel?.orderOut(nil)
            pillPanel = nil
            pillHosting = nil
        }
    }

    private func targetScreen() -> NSScreen? {
        NSScreen.main ?? NSScreen.screens.first
    }

    private func observeScreenChanges() {
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.updatePillVisibilityAndPosition()
                self?.repositionPanelIfVisible()
            }
        }
    }

    private func observeStore() {
        store.$isExpanded
            .receive(on: RunLoop.main)
            .sink { [weak self] expanded in
                guard let self else { return }
                if expanded && self.store.officeModeEnabled {
                    self.showPanel()
                } else {
                    self.hidePanel()
                }
            }
            .store(in: &cancellables)

        store.$officeModeEnabled
            .receive(on: RunLoop.main)
            .sink { [weak self] enabled in
                guard let self else { return }
                self.updateStatusButton()
                if !enabled {
                    self.teardownPanel()
                }
            }
            .store(in: &cancellables)

        store.$showFloatingPill
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updatePillVisibilityAndPosition()
            }
            .store(in: &cancellables)

        store.$snapshot
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateStatusButton()
            }
            .store(in: &cancellables)
    }

    @objc private func handleStatusClick(_ sender: Any?) {
        if let event = NSApp.currentEvent, event.type == .rightMouseUp {
            showContextMenu(fromPill: false)
            return
        }
        if !store.officeModeEnabled {
            showContextMenu(fromPill: false)
            return
        }
        if !store.isExpanded {
            NSApp.activate(ignoringOtherApps: true)
            LiveActivityBridge.shared.ensureActiveIfNeeded(keepForeground: true, renewIfOlderThan: 4 * 3600)
        }
        store.toggleExpanded()
    }

    private func showContextMenu(fromPill: Bool) {
        let menu = NSMenu()
        let officeModeItem = NSMenuItem(
            title: "看台模式（开启二级 \(store.buildingName)）",
            action: #selector(menuToggleOfficeMode),
            keyEquivalent: ""
        )
        officeModeItem.state = store.officeModeEnabled ? .on : .off
        officeModeItem.target = self
        menu.addItem(officeModeItem)

        if store.officeModeEnabled {
            let toggleItem = NSMenuItem(
                title: store.isExpanded ? "收起指挥台" : "展开指挥台",
                action: #selector(menuToggle),
                keyEquivalent: ""
            )
            toggleItem.target = self
            menu.addItem(toggleItem)
        }

        let pillToggleItem = NSMenuItem(
            title: store.showFloatingPill ? "隐藏顶部灵动岛胶囊" : "显示顶部灵动岛胶囊",
            action: #selector(menuTogglePill),
            keyEquivalent: ""
        )
        pillToggleItem.target = self
        menu.addItem(pillToggleItem)

        if store.officeModeEnabled {
            let filterItem = NSMenuItem(
                title: store.filterMode == .activeOnly ? "显示全部项目" : "仅显示活跃与未读",
                action: #selector(menuToggleFilter),
                keyEquivalent: ""
            )
            filterItem.target = self
            menu.addItem(filterItem)
        }

        let refreshItem = NSMenuItem(title: "立即刷新数据", action: #selector(menuRefresh), keyEquivalent: "r")
        refreshItem.target = self
        menu.addItem(refreshItem)

        if FileManager.default.fileExists(atPath: "/Applications/Antigravity.app") {
            let openItem = NSMenuItem(title: "打开 Antigravity", action: #selector(menuOpenAntigravity), keyEquivalent: "")
            openItem.target = self
            menu.addItem(openItem)
        }

        menu.addItem(.separator())

        let soundItem = NSMenuItem(title: "任务完成轻提示音", action: #selector(menuToggleSound), keyEquivalent: "")
        soundItem.state = store.soundOnTaskComplete ? .on : .off
        soundItem.target = self
        menu.addItem(soundItem)

        menu.addItem(.separator())

        let flashLiteItem = NSMenuItem(title: "可选 AI 秘书增强", action: #selector(menuToggleFlashLite), keyEquivalent: "")
        flashLiteItem.state = store.flashLite.isEnabled ? .on : .off
        flashLiteItem.target = self
        menu.addItem(flashLiteItem)

        let privacyItem = NSMenuItem(title: "隐私隔离（屏蔽私人/未分类项目）", action: #selector(menuToggleFlashPrivacy), keyEquivalent: "")
        privacyItem.state = store.flashLite.privacyExcludePersonal ? .on : .off
        privacyItem.target = self
        menu.addItem(privacyItem)

        let tourItem = NSMenuItem(title: "立即生成巡楼简报", action: #selector(menuManualTourBriefing), keyEquivalent: "")
        tourItem.target = self
        tourItem.isEnabled = store.officeModeEnabled && store.flashLite.isReadyAndActive
        menu.addItem(tourItem)

        let usageSummary = store.flashLite.usageSummary
        let usageLine = usageSummary.hasKey
            ? "Flash-Lite 今日 \(usageSummary.todayCalls)/\(usageSummary.dailyCapCalls) 次"
            : "Flash-Lite：未检测到 Key"
        let usageInfoItem = NSMenuItem(title: usageLine, action: nil, keyEquivalent: "")
        usageInfoItem.isEnabled = false
        menu.addItem(usageInfoItem)

        menu.addItem(.separator())

        let islandStatus = LiveActivityBridge.shared.statusText
        let infoItem = NSMenuItem(title: islandStatus, action: nil, keyEquivalent: "")
        infoItem.isEnabled = false
        menu.addItem(infoItem)

        let reconnectItem = NSMenuItem(title: "恢复/刷新原生灵动岛", action: #selector(menuReconnectIsland), keyEquivalent: "")
        reconnectItem.target = self
        menu.addItem(reconnectItem)

        menu.addItem(.separator())
        let quitItem = NSMenuItem(title: "退出 AntigravityIsland", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        if fromPill, let pillView = pillHosting?.view {
            menu.popUp(positioning: nil, at: NSPoint(x: 112, y: 0), in: pillView)
        } else {
            statusItem.menu = menu
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
        }
    }

    @objc private func menuToggleOfficeMode() { store.toggleOfficeMode() }
    @objc private func menuToggle() { store.toggleExpanded() }
    @objc private func menuTogglePill() { store.showFloatingPill.toggle() }
    @objc private func menuToggleFilter() {
        store.filterMode = (store.filterMode == .all) ? .activeOnly : .all
    }
    @objc private func menuRefresh() { store.forceRefresh() }
    @objc private func menuOpenAntigravity() { store.openAntigravity() }
    @objc private func menuToggleSound() { store.soundOnTaskComplete.toggle() }
    @objc private func menuToggleFlashLite() { store.flashLite.isEnabled.toggle() }
    @objc private func menuToggleFlashPrivacy() { store.flashLite.privacyExcludePersonal.toggle() }
    @objc private func menuManualTourBriefing() {
        store.flashLite.triggerManualTourBriefing(snapshot: store.snapshot)
        if !store.isExpanded {
            store.toggleExpanded()
        }
    }
    @objc private func menuReconnectIsland() { LiveActivityBridge.shared.forceReconnect() }
    @objc private func menuQuit() { NSApp.terminate(nil) }

    private func teardownPanel() {
        removeClickMonitor()
        if let p = panel {
            p.orderOut(nil)
            p.contentViewController = nil
        }
        panel = nil
        hostingController = nil
    }

    private func ensurePanel() -> KeyableHUDPanel {
        if let panel { return panel }
        let p = KeyableHUDPanel(
            contentRect: NSRect(x: 0, y: 0, width: 736, height: 420),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = .popUpMenu
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        p.isMovableByWindowBackground = false
        p.onEscape = { [weak self] in
            self?.store.collapse()
        }

        let hc = NSHostingController(rootView: HUDRootView(store: store))
        hc.view.wantsLayer = true
        hc.view.layer?.backgroundColor = NSColor.clear.cgColor
        p.contentViewController = hc

        self.panel = p
        self.hostingController = hc
        return p
    }

    private func showPanel() {
        NSApp.activate(ignoringOtherApps: true)
        LiveActivityBridge.shared.ensureActiveIfNeeded(keepForeground: true, renewIfOlderThan: 4 * 3600)
        let p = ensurePanel()
        p.ignoresMouseEvents = false
        positionPanel(p)
        p.alphaValue = 0
        p.makeKeyAndOrderFront(nil)
        p.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.22
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            p.animator().alphaValue = 1
        }
        installClickMonitor()
    }

    private func hidePanel() {
        removeClickMonitor()
        guard let p = panel, p.isVisible else { return }
        p.ignoresMouseEvents = true
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.14
            p.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, !self.store.isExpanded else { return }
                p.orderOut(nil)
            }
        })
    }

    private func repositionPanelIfVisible() {
        guard let p = panel, p.isVisible else { return }
        positionPanel(p)
    }

    private func positionPanel(_ p: KeyableHUDPanel) {
        guard let screen = targetScreen() else { return }
        let frame = screen.frame
        let width = min(frame.width - 40.0, 1196.0)
        let height = min(screen.visibleFrame.height - 20.0, 726.0)
        let topInset = max(screen.safeAreaInsets.top, NSStatusBar.system.thickness)
        let originX = frame.midX - width / 2
        let originY = frame.maxY - topInset - height - 4
        p.setFrame(NSRect(x: originX, y: originY, width: width, height: height), display: true)
    }

    private func installClickMonitor() {
        removeClickMonitor()
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self, let p = self.panel, p.isVisible else { return }
            let loc = NSEvent.mouseLocation
            if !p.frame.contains(loc) {
                if let btnWindow = self.statusItem.button?.window, btnWindow.frame.contains(loc) {
                    return
                }
                if let pillPanel = self.pillPanel, pillPanel.isVisible, pillPanel.frame.contains(loc) {
                    return
                }
                Task { @MainActor in
                    self.store.collapse()
                }
            }
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 {
                Task { @MainActor in
                    guard let self else { return }
                    if self.store.lockedHeaderTag != nil {
                        self.store.clearHeaderTagLock()
                    } else if self.store.pinnedInspector {
                        self.store.unpinInspector()
                    } else {
                        self.store.collapse()
                    }
                }
                return nil
            }
            return event
        }
        localScrollMonitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .swipe]) { [weak self] event in
            MainActor.assumeIsolated {
                self?.handleScrollOrSwipe(event)
            }
            return event
        }
    }

    private func handleScrollOrSwipe(_ event: NSEvent) {
        guard let p = panel, p.isVisible, event.window == p else { return }

        if event.type == .swipe {
            if event.deltaX > 0 {
                handleBackGesture()
            }
            return
        }

        guard event.type == .scrollWheel, event.hasPreciseScrollingDeltas else { return }

        // Ignore inertia/momentum scroll events after fingers lift
        if !event.momentumPhase.isEmpty {
            return
        }

        if event.phase == .began {
            swipeAccumX = 0
            swipeAccumY = 0
            swipeTriggeredInGesture = false
            return
        }

        if event.phase == .ended || event.phase == .cancelled {
            swipeAccumX = 0
            swipeAccumY = 0
            swipeTriggeredInGesture = false
            return
        }

        if event.phase == .changed || event.phase.isEmpty {
            // Natural scrolling inverts scrollingDeltaX relative to physical finger movement
            let dxRight = event.isDirectionInvertedFromDevice ? event.scrollingDeltaX : -event.scrollingDeltaX
            swipeAccumX += dxRight
            swipeAccumY += abs(event.scrollingDeltaY)

            if !swipeTriggeredInGesture,
               swipeAccumX > 55,
               swipeAccumX > swipeAccumY * 1.6 {
                swipeTriggeredInGesture = true
                handleBackGesture()
            }
        }
    }

    private func handleBackGesture() {
        if store.selectedProjectId != nil {
            store.selectProject(nil)
        } else {
            store.collapse()
        }
    }

    private func removeClickMonitor() {
        if let globalClickMonitor {
            NSEvent.removeMonitor(globalClickMonitor)
            self.globalClickMonitor = nil
        }
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
        if let localScrollMonitor {
            NSEvent.removeMonitor(localScrollMonitor)
            self.localScrollMonitor = nil
        }
        swipeAccumX = 0
        swipeAccumY = 0
        swipeTriggeredInGesture = false
    }
}

private extension NSColor {
    static var systemUnreadBlueFallback: NSColor {
        NSColor(calibratedRed: 0.28, green: 0.78, blue: 0.98, alpha: 1.0)
    }
}
