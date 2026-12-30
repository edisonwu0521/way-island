import AgentIslandCore
import AppKit
import Combine
import SwiftUI

private final class KeyableHUDPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    var onEscape: (() -> Void)?

    override func cancelOperation(_ sender: Any?) {
        if let responder = firstResponder, responder is NSText || responder is NSTextView {
            super.cancelOperation(sender)
            return
        }
        onEscape?()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Esc
            if let responder = firstResponder, responder is NSText || responder is NSTextView {
                super.keyDown(with: event)
                return
            }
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

    override func rightMouseDown(with event: NSEvent) {
        onRightClick?()
    }
}

struct DynamicIslandPillView: View {
    @ObservedObject var store: StateStore
    let hasNotch: Bool
    let rawNotchWidth: CGFloat
    let onTap: () -> Void

    @State private var isHovered = false
    @State private var pulse = false

    var body: some View {
        let s = store.snapshot?.summary
        let allSlots = store.snapshot?.quota?.slots ?? []
        let prioritizedSlots = allSlots.sorted { ($0.remainingPct != nil ? 0 : 1) < ($1.remainingPct != nil ? 0 : 1) }
        let slots = Array(prioritizedSlots.prefix(4))
        let overflowCount = max(0, allSlots.count - slots.count)
        let unread = s?.totalUnread ?? 0
        let needsIn = s?.needsInputCount ?? 0
        let notchGap: CGFloat = hasNotch ? max(160, min(248, rawNotchWidth + 12)) : 0
        let ringCount = max(1, slots.count)
        let leftWidth: CGFloat = CGFloat(ringCount) * 20.0 + (overflowCount > 0 ? 18.0 : 4.0)
        let rightWidth: CGFloat = store.officeModeEnabled ? 46.0 : 44.0
        let pillHeight: CGFloat = hasNotch ? 32 : max(22, NSStatusBar.system.thickness - 2)
        let totalWidth: CGFloat = hasNotch ? (notchGap + max(leftWidth, rightWidth) * 2.0 + 16.0) : (leftWidth + rightWidth + 24.0)

        HStack(spacing: 0) {
            // Left: dynamic active harness quota rings (1..4)
            HStack(spacing: 4) {
                if hasNotch { Spacer(minLength: 0) }
                if slots.isEmpty {
                    PillQuotaRing(letter: "A", pct: -1, normalColor: Color(red: 0.32, green: 0.72, blue: 1.0))
                } else {
                    ForEach(slots) { slot in
                        PillQuotaRing(
                            letter: slot.harness.ringLetter,
                            pct: slot.remainingPct.map { Int(round($0)) } ?? -1,
                            normalColor: slot.harness.accentColor
                        )
                    }
                    if overflowCount > 0 {
                        Text("+\(overflowCount)")
                            .font(.system(size: 8.5, weight: .bold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.65))
                    }
                }
            }
            .frame(width: hasNotch ? max(leftWidth, rightWidth) : leftWidth, alignment: hasNotch ? .trailing : .center)

            if hasNotch {
                Spacer()
                    .frame(width: notchGap)
            } else {
                Divider()
                    .frame(height: 12)
                    .background(Color.white.opacity(0.18))
                    .padding(.horizontal, 6)
            }

            // Right: unread/reply indicator (or lowest remaining quota % in pure quota mode)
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
                    Text("\(needsIn > 0 ? needsIn : unread)")
                        .font(.system(size: 11.5, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(
                            needsIn > 0
                                ? Color(red: 0.98, green: 0.45, blue: 0.38)
                                : (unread > 0 ? Color(red: 0.28, green: 0.78, blue: 0.98) : .white.opacity(0.68))
                        )
                } else {
                    let validPcts = allSlots.compactMap { $0.remainingPct.map { Int(round($0)) } }
                    let minPct = validPcts.min() ?? -1
                    let pctColor: Color = {
                        if minPct < 0 { return .white.opacity(0.55) }
                        if minPct < 15 { return Color(red: 0.96, green: 0.36, blue: 0.36) }
                        if minPct < 40 { return Color(red: 0.98, green: 0.76, blue: 0.28) }
                        return Color(red: 0.32, green: 0.86, blue: 0.72)
                    }()
                    Text(minPct >= 0 ? "\(minPct)%" : "--")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(pctColor)
                }
                if hasNotch { Spacer(minLength: 0) }
            }
            .frame(width: hasNotch ? max(leftWidth, rightWidth) : rightWidth, alignment: hasNotch ? .leading : .center)
        }
        .padding(.horizontal, 8)
        .frame(width: totalWidth, height: pillHeight)
        .background(
            Capsule()
                .fill(Color(red: 0.02, green: 0.024, blue: 0.032))
                .overlay(
                    Capsule()
                        .stroke(
                            Color.white.opacity(store.isAnyOfficeVisible || isHovered ? 0.26 : 0.14),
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
            onTap()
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
                .frame(minWidth: 840, maxWidth: .infinity, minHeight: 520, maxHeight: .infinity)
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

extension Notification.Name {
    static let agentIslandCheckForUpdates = Notification.Name("agentIslandCheckForUpdates")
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
    private var updateCheckObserver: NSObjectProtocol?
    private var openSettingsObserver: NSObjectProtocol?
    private var hoverCardPanel: KeyableHUDPanel?
    private var hoverCardHosting: NSHostingController<NotchHoverCardView>?
    private var hoverCardGlobalMonitor: Any?
    private var hoverCardResignObserver: NSObjectProtocol?
    private var lastPillFrame: NSRect = .zero
    private var lastPillScreenId: CGDirectDisplayID = 0
    private var lastPillHasNotch: Bool = false
    private var lastPillRawNotchWidth: CGFloat = 0
    private lazy var officeWindow = PixelOfficeWindowController(store: store)
    private lazy var settingsWindow = SettingsWindowController(store: store)
    private var preferPillScreenForPanel = false
    private var cancellables = Set<AnyCancellable>()

    init(store: StateStore) {
        self.store = store
        setupStatusItem()
        if store.showFloatingPill {
            setupPillPanel()
        }
        observeStore()
        observeScreenChanges()
        updateCheckObserver = NotificationCenter.default.addObserver(
            forName: .agentIslandCheckForUpdates,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.triggerManualUpdateCheck()
            }
        }
        openSettingsObserver = NotificationCenter.default.addObserver(
            forName: .agentIslandOpenSettings,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.hoverCardPanel?.orderOut(nil)
                self?.settingsWindow.show()
            }
        }
    }

    deinit {
        if let globalClickMonitor { NSEvent.removeMonitor(globalClickMonitor) }
        if let hoverCardGlobalMonitor { NSEvent.removeMonitor(hoverCardGlobalMonitor) }
        if let hoverCardResignObserver { NotificationCenter.default.removeObserver(hoverCardResignObserver) }
        if let localKeyMonitor { NSEvent.removeMonitor(localKeyMonitor) }
        if let localScrollMonitor { NSEvent.removeMonitor(localScrollMonitor) }
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        if let updateCheckObserver { NotificationCenter.default.removeObserver(updateCheckObserver) }
        if let openSettingsObserver { NotificationCenter.default.removeObserver(openSettingsObserver) }
    }

    func focusOfficeWindowIfOpen() -> Bool {
        guard store.isOfficeWindowOpen else { return false }
        officeWindow.showAndFocus()
        return true
    }

    private func hideHoverQuickCard() {
        removeHoverCardMonitors()
        hoverCardPanel?.orderOut(nil)
    }

    private func installHoverCardMonitors(for card: NSPanel) {
        removeHoverCardMonitors()
        hoverCardGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self, weak card] _ in
            guard let self, let card, card.isVisible else { return }
            let loc = NSEvent.mouseLocation
            if card.frame.contains(loc) { return }
            if let pill = self.pillPanel, pill.isVisible, pill.frame.contains(loc) { return }
            Task { @MainActor [weak self] in
                self?.hideHoverQuickCard()
            }
        }
        hoverCardResignObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: card,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.hideHoverQuickCard()
            }
        }
    }

    private func removeHoverCardMonitors() {
        if let m = hoverCardGlobalMonitor {
            NSEvent.removeMonitor(m)
            hoverCardGlobalMonitor = nil
        }
        if let o = hoverCardResignObserver {
            NotificationCenter.default.removeObserver(o)
            hoverCardResignObserver = nil
        }
    }

    private func toggleHoverQuickCard() {
        if let hc = hoverCardPanel, hc.isVisible {
            hideHoverQuickCard()
            return
        }
        let card = ensureHoverCardPanel()
        if let screen = pillScreen() {
            let f = screen.frame
            let topInset = max(screen.safeAreaInsets.top, NSStatusBar.system.thickness)
            let w: CGFloat = 368
            let fittedHeight: CGFloat
            if let hc = hoverCardHosting {
                let sz = hc.sizeThatFits(in: NSSize(width: w, height: 640))
                fittedHeight = max(210, min(560, ceil(sz.height)))
            } else {
                fittedHeight = max(210, card.frame.height)
            }
            card.setFrame(NSRect(x: f.midX - w / 2, y: f.maxY - topInset - fittedHeight - 6, width: w, height: fittedHeight), display: true)
        }
        card.makeKeyAndOrderFront(nil)
        card.orderFrontRegardless()
        installHoverCardMonitors(for: card)
    }

    private func ensureHoverCardPanel() -> KeyableHUDPanel {
        if let hoverCardPanel { return hoverCardPanel }
        let p = KeyableHUDPanel(
            contentRect: NSRect(x: 0, y: 0, width: 368, height: 240),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = .popUpMenu
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        p.onEscape = { [weak self] in self?.hideHoverQuickCard() }
        let view = NotchHoverCardView(
            store: store,
            onOpenOfficeWindow: { [weak self] in
                self?.hideHoverQuickCard()
                self?.officeWindow.showAndFocus()
            },
            onOpenSettings: { [weak self] in
                self?.hideHoverQuickCard()
                self?.settingsWindow.show()
            },
            onJumpConversation: { [weak self] conv, projName in
                self?.hideHoverQuickCard()
                self?.store.jumpToConversation(conversationTitle: conv.title, projectName: projName, conversationId: conv.id)
            }
        )
        let hc = NSHostingController(rootView: view)
        hc.sizingOptions = .preferredContentSize
        hc.view.wantsLayer = true
        hc.view.layer?.backgroundColor = NSColor.clear.cgColor
        p.contentViewController = hc
        self.hoverCardPanel = p
        self.hoverCardHosting = hc
        return p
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
            let slots = q?.slots ?? []
            let validPcts = slots.compactMap { $0.remainingPct.map { Int(round($0)) } }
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
            if let sym = NSImage(systemSymbolName: symbolName, accessibilityDescription: L10n.t("\(AppConstants.displayName) 剩余用量", "\(AppConstants.displayName) Usage"))?.withSymbolConfiguration(config) {
                sym.isTemplate = false
                button.image = sym
                button.imagePosition = LiveActivityBridge.shared.isNativeDynamicIslandSupported ? .imageOnly : .imageLeading
            }
            let summaryParts = slots.prefix(3).map { slot in
                let pctText = slot.remainingPct.map { "\(Int(round($0)))%" } ?? "--"
                return "\(slot.harness.ringLetter) \(pctText)"
            }
            let joined = summaryParts.isEmpty ? "--" : summaryParts.joined(separator: " · ")
            if LiveActivityBridge.shared.isNativeDynamicIslandSupported {
                button.title = ""
                button.toolTip = "\(AppConstants.displayName) · \(joined)"
            } else {
                button.title = " \(joined)"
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
        if let sym = NSImage(systemSymbolName: symbolName, accessibilityDescription: store.buildingName)?.withSymbolConfiguration(config) {
            sym.isTemplate = false
            button.image = sym
            button.imagePosition = LiveActivityBridge.shared.isNativeDynamicIslandSupported ? .imageOnly : .imageLeading
        }

        if LiveActivityBridge.shared.isNativeDynamicIslandSupported {
            button.title = ""
            button.toolTip = L10n.t("\(store.buildingName) · \(running) 运行 · \(unread) 未读", "\(store.buildingName) · \(running) run · \(unread) unread")
        } else {
            button.title = L10n.t(" \(running)运行 · \(unread)未读", " \(running) run · \(unread) unread")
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

        let screen = pillScreen()
        let geometry = pillGeometry(for: screen)
        let root = DynamicIslandPillView(
            store: store,
            hasNotch: geometry.hasNotch,
            rawNotchWidth: geometry.rawNotchWidth,
            onTap: { [weak self] in
                self?.preferPillScreenForPanel = true
                self?.toggleHoverQuickCard()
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

    private func pillGeometry(for screen: NSScreen?) -> (hasNotch: Bool, rawNotchWidth: CGFloat, height: CGFloat, width: CGFloat) {
        let totalSlots = store.snapshot?.quota?.slots.count ?? store.activeHarnessKinds.count
        let visibleSlots = max(1, min(4, totalSlots))
        let hasOverflow = totalSlots > 4
        let leftWidth = CGFloat(visibleSlots) * 20.0 + (hasOverflow ? 18.0 : 4.0)
        let rightWidth: CGFloat = store.officeModeEnabled ? 46.0 : 44.0

        guard let screen, screen.safeAreaInsets.top > 0 else {
            let h = max(22.0, NSStatusBar.system.thickness - 2.0)
            return (false, 0, h, leftWidth + rightWidth + 40.0)
        }
        var rawNotch: CGFloat = 188.0
        if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            let measured = screen.frame.width - left.width - right.width
            if measured > 100 && measured < 320 {
                rawNotch = measured
            }
        }
        let notchGap: CGFloat = max(160.0, min(248.0, rawNotch + 12.0))
        let h = max(30.0, min(36.0, screen.safeAreaInsets.top - 2.0))
        return (true, rawNotch, h, notchGap + max(leftWidth, rightWidth) * 2.0 + 32.0)
    }

    private func updatePillVisibilityAndPosition() {
        if store.showFloatingPill {
            if pillPanel == nil {
                setupPillPanel()
                return
            }
            guard let pillPanel else { return }
            let screen = pillScreen()
            let screenId = (screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
            let geom = pillGeometry(for: screen)
            let newFrame: NSRect = {
                guard let screen else { return lastPillFrame }
                let frame = screen.frame
                let x = frame.midX - geom.width / 2.0
                let y = frame.maxY - geom.height - (geom.hasNotch ? 2.0 : 1.0)
                return NSRect(x: x, y: y, width: geom.width, height: geom.height)
            }()
            let geomChanged = (screenId != lastPillScreenId)
                || (geom.hasNotch != lastPillHasNotch)
                || abs(geom.rawNotchWidth - lastPillRawNotchWidth) > 0.5
            let frameChanged = newFrame != lastPillFrame
            if geomChanged, let hc = pillHosting {
                hc.rootView = DynamicIslandPillView(
                    store: store,
                    hasNotch: geom.hasNotch,
                    rawNotchWidth: geom.rawNotchWidth,
                    onTap: { [weak self] in
                        self?.preferPillScreenForPanel = true
                        self?.toggleHoverQuickCard()
                    }
                )
            }
            if screen != nil && (frameChanged || !pillPanel.isVisible) {
                pillPanel.setFrame(newFrame, display: true)
            }
            if !pillPanel.isVisible || geomChanged {
                pillPanel.orderFrontRegardless()
            }
            lastPillScreenId = screenId
            lastPillHasNotch = geom.hasNotch
            lastPillRawNotchWidth = geom.rawNotchWidth
            lastPillFrame = newFrame
        } else {
            pillPanel?.orderOut(nil)
            pillPanel = nil
            pillHosting = nil
            lastPillFrame = .zero
            lastPillScreenId = 0
        }
    }

    private func pillScreen() -> NSScreen? {
        if let notched = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) {
            return notched
        }
        return NSScreen.screens.first ?? NSScreen.main
    }

    private func panelScreen() -> NSScreen? {
        if preferPillScreenForPanel {
            return pillPanel?.screen ?? pillScreen()
        }
        return statusItem.button?.window?.screen ?? NSScreen.main ?? NSScreen.screens.first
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
                self?.updatePillVisibilityAndPosition()
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: AppConfig.didChangeNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateStatusButton()
                self?.updatePillVisibilityAndPosition()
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
        if store.isOfficeWindowOpen {
            officeWindow.showAndFocus()
            return
        }
        if !store.isExpanded {
            preferPillScreenForPanel = false
            NSApp.activate(ignoringOtherApps: true)
            LiveActivityBridge.shared.ensureActiveIfNeeded(keepForeground: true, renewIfOlderThan: 4 * 3600)
        }
        store.toggleExpanded()
    }

    private func showContextMenu(fromPill: Bool) {
        let menu = NSMenu()
        let officeModeItem = NSMenuItem(
            title: L10n.t("像素办公室模式（开启独立窗口）", "Pixel Office Mode (Show Window)"),
            action: #selector(menuToggleOfficeMode),
            keyEquivalent: ""
        )
        officeModeItem.state = store.officeModeEnabled ? .on : .off
        officeModeItem.target = self
        menu.addItem(officeModeItem)

        let settingsItem = NSMenuItem(
            title: L10n.t("设置…", "Settings…"),
            action: #selector(menuOpenSettings),
            keyEquivalent: ","
        )
        settingsItem.target = self
        menu.addItem(settingsItem)

        if store.officeModeEnabled {
            let toggleItem = NSMenuItem(
                title: store.isAnyOfficeVisible ? L10n.t("收起指挥台", "Collapse HQ") : L10n.t("展开指挥台", "Expand HQ"),
                action: #selector(menuToggle),
                keyEquivalent: ""
            )
            toggleItem.target = self
            menu.addItem(toggleItem)
        }

        let pillToggleItem = NSMenuItem(
            title: store.showFloatingPill ? L10n.t("隐藏顶部胶囊", "Hide Floating Pill") : L10n.t("显示顶部胶囊", "Show Floating Pill"),
            action: #selector(menuTogglePill),
            keyEquivalent: ""
        )
        pillToggleItem.target = self
        menu.addItem(pillToggleItem)

        if store.officeModeEnabled {
            let filterItem = NSMenuItem(
                title: store.filterMode == .activeOnly ? L10n.t("显示全部项目", "Show All Workspaces") : L10n.t("仅显示活跃与未读", "Active & Unread Only"),
                action: #selector(menuToggleFilter),
                keyEquivalent: ""
            )
            filterItem.target = self
            menu.addItem(filterItem)
        }

        let refreshItem = NSMenuItem(title: L10n.t("立即刷新数据", "Refresh Now"), action: #selector(menuRefresh), keyEquivalent: "r")
        refreshItem.target = self
        menu.addItem(refreshItem)

        if FileManager.default.fileExists(atPath: "/Applications/Antigravity.app") {
            let openItem = NSMenuItem(title: L10n.t("打开 Antigravity", "Open Antigravity"), action: #selector(menuOpenAntigravity), keyEquivalent: "")
            openItem.target = self
            menu.addItem(openItem)
        }

        menu.addItem(.separator())

        let soundItem = NSMenuItem(title: L10n.t("任务完成轻提示音", "Completion Sound"), action: #selector(menuToggleSound), keyEquivalent: "")
        soundItem.state = store.soundOnTaskComplete ? .on : .off
        soundItem.target = self
        menu.addItem(soundItem)

        menu.addItem(.separator())

        let flashLiteItem = NSMenuItem(title: L10n.t("可选 AI 秘书", "Optional AI Secretary"), action: #selector(menuToggleFlashLite), keyEquivalent: "")
        flashLiteItem.state = store.flashLite.isEnabled ? .on : .off
        flashLiteItem.target = self
        menu.addItem(flashLiteItem)

        let privacyItem = NSMenuItem(title: L10n.t("隐私隔离（屏蔽私人/未分类项目）", "Privacy Filter (Skip Personal Projects)"), action: #selector(menuToggleFlashPrivacy), keyEquivalent: "")
        privacyItem.state = store.flashLite.privacyExcludePersonal ? .on : .off
        privacyItem.target = self
        menu.addItem(privacyItem)

        let tourItem = NSMenuItem(title: L10n.t("立即生成办公室简报", "Generate Office Briefing"), action: #selector(menuManualTourBriefing), keyEquivalent: "")
        tourItem.target = self
        tourItem.isEnabled = store.officeModeEnabled && store.flashLite.isReadyAndActive
        menu.addItem(tourItem)

        if store.flashLite.isEnabled {
            let usageSummary = store.flashLite.usageSummary
            let usageLine = usageSummary.hasKey
                ? L10n.t("AI 秘书今日 \(usageSummary.todayCalls)/\(usageSummary.dailyCapCalls) 次", "AI Secretary \(usageSummary.todayCalls)/\(usageSummary.dailyCapCalls) today")
                : L10n.t("AI 秘书：未配置 Key", "AI Secretary: No API Key")
            let usageInfoItem = NSMenuItem(title: usageLine, action: nil, keyEquivalent: "")
            usageInfoItem.isEnabled = false
            menu.addItem(usageInfoItem)
        }

        if LiveActivityBridge.shared.isNativeDynamicIslandSupported {
            menu.addItem(.separator())

            let islandStatus = LiveActivityBridge.shared.statusText
            let infoItem = NSMenuItem(title: islandStatus, action: nil, keyEquivalent: "")
            infoItem.isEnabled = false
            menu.addItem(infoItem)

            let reconnectItem = NSMenuItem(title: L10n.t("恢复/刷新原生灵动岛", "Reconnect Dynamic Island"), action: #selector(menuReconnectIsland), keyEquivalent: "")
            reconnectItem.target = self
            menu.addItem(reconnectItem)
        }

        menu.addItem(.separator())
        let updateItem = NSMenuItem(title: L10n.t("检查更新…", "Check for Updates…"), action: #selector(menuCheckForUpdates), keyEquivalent: "")
        updateItem.target = self
        menu.addItem(updateItem)

        let quitItem = NSMenuItem(title: L10n.t("退出 \(AppConstants.displayName)", "Quit \(AppConstants.displayName)"), action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        if fromPill, let pillView = pillHosting?.view {
            menu.popUp(positioning: nil, at: NSPoint(x: pillView.bounds.midX, y: 0), in: pillView)
        } else {
            statusItem.menu = menu
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
        }
    }

    @objc private func menuToggleOfficeMode() { store.toggleOfficeMode() }
    @objc private func menuToggle() {
        if store.isOfficeWindowOpen {
            officeWindow.closeWindow()
        } else {
            store.toggleExpanded()
        }
    }
    @objc private func menuTogglePill() { store.showFloatingPill.toggle() }
    @objc private func menuCheckForUpdates() { triggerManualUpdateCheck() }

    private func triggerManualUpdateCheck() {
        let currentVersion = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0.5"
        UpdateChecker.checkLatestRelease(currentVersion: currentVersion) { outcome in
            Task { @MainActor in
                NSApp.activate(ignoringOtherApps: true)
                let alert = NSAlert()
                alert.alertStyle = .informational
                switch outcome {
                case let .updateAvailable(latestTag, releaseURL):
                    alert.messageText = L10n.t("发现新版本 \(latestTag)", "Update Available: \(latestTag)")
                    alert.informativeText = L10n.t(
                        "当前版本：\(currentVersion)。前往 GitHub Releases 查看最新开源版本并从源码编译升级。",
                        "Current version: \(currentVersion). Open GitHub Releases to view the latest MIT source release."
                    )
                    alert.addButton(withTitle: L10n.t("前往下载", "Open Releases"))
                    alert.addButton(withTitle: L10n.t("稍后", "Later"))
                    if alert.runModal() == .alertFirstButtonReturn {
                        NSWorkspace.shared.open(releaseURL)
                    }
                case let .upToDate(version):
                    alert.messageText = L10n.t("已是最新版本", "You're Up to Date")
                    alert.informativeText = L10n.t(
                        "WayIsland \(version) 已是当前最新正式版本。",
                        "WayIsland \(version) is the latest release."
                    )
                    alert.addButton(withTitle: L10n.t("好", "OK"))
                    alert.runModal()
                case .unavailable:
                    alert.messageText = L10n.t("暂时无法连接 GitHub", "Could Not Check for Updates")
                    alert.informativeText = L10n.t(
                        "网络异常或尚无公开发布版本。你也可以手动打开 Releases 页面查看。",
                        "Could not reach GitHub Releases right now. You can open the Releases page manually."
                    )
                    alert.addButton(withTitle: L10n.t("打开 Releases", "Open Releases"))
                    alert.addButton(withTitle: L10n.t("关闭", "Close"))
                    if alert.runModal() == .alertFirstButtonReturn {
                        NSWorkspace.shared.open(UpdateChecker.releasesPageURL)
                    }
                }
            }
        }
    }
    @objc private func menuToggleFilter() {
        store.filterMode = (store.filterMode == .all) ? .activeOnly : .all
    }
    @objc private func menuRefresh() { store.forceRefresh() }
    @objc private func menuOpenSettings() { settingsWindow.show() }
    @objc private func menuOpenAntigravity() { store.openAntigravity() }
    @objc private func menuToggleSound() { store.soundOnTaskComplete.toggle() }
    @objc private func menuToggleFlashLite() { store.flashLite.isEnabled.toggle() }
    @objc private func menuToggleFlashPrivacy() { store.flashLite.privacyExcludePersonal.toggle() }
    @objc private func menuManualTourBriefing() {
        store.flashLite.triggerManualTourBriefing(snapshot: store.snapshot)
        if store.isOfficeWindowOpen {
            officeWindow.showAndFocus()
        } else if !store.isExpanded {
            store.toggleExpanded()
        }
    }
    @objc private func menuReconnectIsland() { LiveActivityBridge.shared.forceReconnect() }
    @objc private func menuQuit() { NSApp.terminate(nil) }

    private func teardownPanel() {
        removeClickMonitor()
        // Keep hoverCardPanel open if the user toggled Pure Quota Mode from inside it.
        officeWindow.teardown()
        if let p = panel {
            p.orderOut(nil)
            p.contentViewController = nil
        }
        panel = nil
        hostingController = nil
        PixelArtAtlas.shared.releaseNonEssentialTextures()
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
        // Never allow both standalone Tier-3 window and legacy HUD panel open simultaneously.
        if store.isOfficeWindowOpen {
            officeWindow.closeWindow()
        }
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
        guard let screen = panelScreen() else { return }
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
                guard let self,
                      let panel = self.panel,
                      panel.isVisible,
                      panel.isKeyWindow else {
                    return event
                }
                if let responder = NSApp.keyWindow?.firstResponder,
                   (responder is NSText || responder is NSTextView) {
                    return event
                }
                Task { @MainActor in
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
