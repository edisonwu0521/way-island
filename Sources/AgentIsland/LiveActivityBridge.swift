import AgentIslandCore
import AppKit
import Combine
import Foundation
import os

#if canImport(ActivityKit) && compiler(>=6.4)
import ActivityKit
#endif

private final class SilentFocusHelperWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class LiveActivityBridge: ObservableObject {
    static let shared = LiveActivityBridge()

    @Published private(set) var statusText: String = L10n.t("原生灵动岛：等待初始化", "Dynamic Island: Initializing")
    @Published private(set) var isActive: Bool = false
    private(set) var isSilentFocusBoostInProgress: Bool = false

    private let logger = Logger(subsystem: AppConstants.subsystem, category: "LiveActivity")
    private var lastSignature: String = ""
    private var lastDispatchedSignature: String = ""
    private var lastDispatchedAt: TimeInterval = 0
    private var lastDispatchedNeedsInputCount: Int = 0
    private var lastDispatchedOfficeMode: Bool = true
    private var lastDispatchedQuotaPcts: [String: Int] = [:]
    private var lastState: Any?
    private var isUpdating = false
    private var queuedRequest: (state: Any, alertTitle: String?, alertBody: String?, allowFocusBoost: Bool, keepForeground: Bool, forceRenew: Bool)?
    private var pendingThrottled: (sig: String, state: Any, needsInputCount: Int, officeModeEnabled: Bool, quotaPcts: [String: Int])?
    private var throttledFlushTask: Task<Void, Never>?
    private var activityStartedAt: Date?
    private var lastActivityCreatedAt: Date?
    private var lastFailedRequestAt: Date?
    private var autoRecoverBlockedUntil: Date?
    private var userDismissed: Bool = false
    private var lastFocusBoostAt: Date?
    private var consecutiveRapidDismissals: Int = 0
    private var isIntentionalReset: Bool = false
    private var observedActivityId: String?
    private var stateObserverTask: Task<Void, Never>?
    private var rolloverTimer: Timer?
    private var wakeObserver: NSObjectProtocol?
    private var unlockObserver: NSObjectProtocol?
    private var lastWorkspaceName: String = ""

    private static let maxLogBytes: UInt64 = 256 * 1024
    private static let rolloverInterval: TimeInterval = 7 * 3600 + 20 * 60
    private static let minUpdateIntervalSec: TimeInterval = 4.0
    private static let diagDateFormatter = ISO8601DateFormatter()

    private init() {
        if !isNativeDynamicIslandSupported {
            statusText = L10n.t("当前系统不支持 macOS 27.3+ 原生灵动岛", "macOS 27.3+ required for native Dynamic Island")
            return
        }
        startLifecycleMonitors()
    }

    deinit {
        rolloverTimer?.invalidate()
        stateObserverTask?.cancel()
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
        if let unlockObserver {
            DistributedNotificationCenter.default().removeObserver(unlockObserver)
        }
    }

    var isNativeDynamicIslandSupported: Bool {
        #if canImport(ActivityKit) && compiler(>=6.4)
        if #available(macOS 27.3, *) {
            return true
        }
        #endif
        return false
    }

    private func startLifecycleMonitors() {
        let timer = Timer(timeInterval: 600, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.ensureActiveIfNeeded(keepForeground: false, renewIfOlderThan: Self.rolloverInterval)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        rolloverTimer = timer

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                self?.ensureActiveIfNeeded(keepForeground: false, renewIfOlderThan: 7 * 3600)
            }
        }

        unlockObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.screenIsUnlocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                self?.ensureActiveIfNeeded(keepForeground: false, renewIfOlderThan: 7 * 3600)
            }
        }
    }

    private func writeDiag(_ msg: String) {
        let dir = AppConstants.cacheDir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("live_activity_status.log")

        if let attrs = try? FileManager.default.attributesOfItem(atPath: file.path),
           let size = attrs[.size] as? UInt64,
           size > Self.maxLogBytes,
           let content = try? String(contentsOf: file, encoding: .utf8) {
            let tailLines = content.split(separator: "\n", omittingEmptySubsequences: true).suffix(200)
            let trimmed = tailLines.joined(separator: "\n") + (tailLines.isEmpty ? "" : "\n")
            try? trimmed.data(using: .utf8)?.write(to: file, options: .atomic)
        }

        let line = "[\(Self.diagDateFormatter.string(from: Date()))] \(msg)\n"
        if let data = line.data(using: .utf8) {
            if FileManager.default.fileExists(atPath: file.path),
               let fh = try? FileHandle(forWritingTo: file) {
                fh.seekToEndOfFile()
                fh.write(data)
                try? fh.close()
            } else {
                try? data.write(to: file)
            }
        }
    }

    private func formatResetCountdown(_ epoch: Int?) -> String {
        guard let epoch, epoch > 0 else { return "" }
        let now = Int(Date().timeIntervalSince1970)
        let remaining = epoch - now
        guard remaining > 0 else { return "" }
        if remaining >= 86400 {
            let d = remaining / 86400
            let h = (remaining % 86400) / 3600
            return h > 0 ? L10n.t("\(d)天\(h)小时后重置", "\(d)d \(h)h") : L10n.t("\(d)天后重置", "\(d)d left")
        } else if remaining >= 3600 {
            let h = remaining / 3600
            let m = (remaining % 3600) / 60
            return m > 0 ? L10n.t("\(h)小时\(m)分后重置", "\(h)h \(m)m") : L10n.t("\(h)小时后重置", "\(h)h left")
        } else {
            let m = max(1, remaining / 60)
            return L10n.t("\(m)分钟后重置", "\(m)m left")
        }
    }

    #if canImport(ActivityKit) && compiler(>=6.4)
    @available(macOS 27.3, *)
    private func defaultInitialState(officeModeEnabled: Bool = true) -> AgentIslandAttributes.ContentState {
        AgentIslandAttributes.ContentState(
            totalRunning: 0,
            totalUnread: 0,
            totalProjects: 0,
            maxAlertLevel: "ok",
            quotaSlots: [],
            needsInputCount: 0,
            needsInputProject: "",
            needsInputTitle: "",
            needsInputReason: "",
            needsInputSourceName: "Agent",
            officeModeEnabled: officeModeEnabled,
            isEnglish: L10n.isEnglish
        )
    }

    @available(macOS 27.3, *)
    private func observeActivityState(_ activity: Activity<AgentIslandAttributes>) {
        if observedActivityId == activity.id && stateObserverTask != nil {
            return
        }
        stateObserverTask?.cancel()
        observedActivityId = activity.id
        stateObserverTask = Task { @MainActor [weak self] in
            for await newState in activity.activityStateUpdates {
                guard !Task.isCancelled, let self else { return }
                self.writeDiag("STATE_CHANGE id=\(activity.id) state=\(newState)")
                if newState == .ended || newState == .dismissed {
                    guard !self.isIntentionalReset else { return }
                    self.isActive = false
                    self.observedActivityId = nil
                    self.activityStartedAt = nil
                    let livedSec = self.lastActivityCreatedAt.map { Date().timeIntervalSince($0) } ?? 999.0
                    if livedSec < 12.0 {
                        self.consecutiveRapidDismissals += 1
                        let backoff: TimeInterval
                        if self.consecutiveRapidDismissals == 1 {
                            backoff = 5.0
                        } else if self.consecutiveRapidDismissals == 2 {
                            backoff = 30.0
                        } else {
                            backoff = 600.0
                        }
                        self.autoRecoverBlockedUntil = Date().addingTimeInterval(backoff)
                        if self.consecutiveRapidDismissals >= 3 {
                            self.writeDiag("CIRCUIT_BREAKER_TRIPPED rapid=\(self.consecutiveRapidDismissals) lived=\(String(format: "%.1f", livedSec))s")
                            self.statusText = L10n.t("原生灵动岛：已暂停自动重连（点击菜单恢复）", "Dynamic Island: Auto-reconnect paused (use menu)")
                            return
                        }
                        self.statusText = L10n.t("原生灵动岛：异常关闭，\(Int(backoff))秒后重试...", "Dynamic Island: Closed, retrying in \(Int(backoff))s...")
                        Task { @MainActor [weak self] in
                            try? await Task.sleep(nanoseconds: UInt64(backoff * 1_000_000_000))
                            guard !Task.isCancelled, let self else { return }
                            self.ensureActiveIfNeeded(keepForeground: false)
                        }
                    } else if newState == .dismissed {
                        self.consecutiveRapidDismissals = 0
                        self.userDismissed = true
                        self.statusText = L10n.t("原生灵动岛：已手动关闭（点击菜单恢复）", "Dynamic Island: Dismissed (reconnect in menu)")
                    } else {
                        self.consecutiveRapidDismissals = 0
                        self.autoRecoverBlockedUntil = Date().addingTimeInterval(2.0)
                        self.statusText = L10n.t("原生灵动岛：已到期，正在恢复...", "Dynamic Island: Expired, renewing...")
                        Task { @MainActor [weak self] in
                            try? await Task.sleep(nanoseconds: 2_000_000_000)
                            guard !Task.isCancelled, let self else { return }
                            self.ensureActiveIfNeeded(keepForeground: false)
                        }
                    }
                    return
                }
            }
        }
    }
    #endif

    func bootstrap(officeModeEnabled: Bool = true) {
        #if canImport(ActivityKit) && compiler(>=6.4)
        if #available(macOS 27.3, *) {
            consecutiveRapidDismissals = 0
            autoRecoverBlockedUntil = nil
            userDismissed = false
            lastDispatchedOfficeMode = officeModeEnabled
            lastWorkspaceName = String(AppConfig.shared.buildingName.prefix(24))
            let fallback = defaultInitialState(officeModeEnabled: officeModeEnabled)
            if lastState == nil {
                lastState = fallback
                lastSignature = ""
                lastDispatchedSignature = ""
            }
            Task { @MainActor in
                let startState: AgentIslandAttributes.ContentState
                if var existing = self.lastState as? AgentIslandAttributes.ContentState {
                    existing.officeModeEnabled = self.lastDispatchedOfficeMode
                    startState = existing
                } else {
                    startState = fallback
                }
                self.lastDispatchedQuotaPcts = Dictionary(
                    startState.quotaSlots.map { ($0.id, $0.remainingPct) },
                    uniquingKeysWith: { _, new in new }
                )
                await self.updateOrRequestActivity(
                    state: startState,
                    alertTitle: nil,
                    alertBody: nil,
                    allowFocusBoost: true,
                    keepForeground: false,
                    forceRenew: true
                )
            }
        }
        #endif
    }

    func ensureActiveIfNeeded(keepForeground: Bool = false, renewIfOlderThan maxAge: TimeInterval? = nil) {
        #if canImport(ActivityKit) && compiler(>=6.4)
        if #available(macOS 27.3, *) {
            if keepForeground {
                userDismissed = false
            } else if userDismissed {
                return
            }
            if let blockedUntil = autoRecoverBlockedUntil, Date() < blockedUntil, !keepForeground {
                return
            }
            let activeExists = Activity<AgentIslandAttributes>.activities.contains {
                $0.activityState == .active || $0.activityState == .stale
            }
            let ageExceeded: Bool = {
                guard keepForeground || NSApp.isActive else { return false }
                guard let maxAge, let started = activityStartedAt else { return false }
                return Date().timeIntervalSince(started) >= maxAge
            }()
            guard !isActive || !activeExists || ageExceeded else { return }
            let state = (lastState as? AgentIslandAttributes.ContentState) ?? defaultInitialState(officeModeEnabled: lastDispatchedOfficeMode)
            lastState = state
            Task { @MainActor in
                await self.updateOrRequestActivity(
                    state: state,
                    alertTitle: nil,
                    alertBody: nil,
                    allowFocusBoost: keepForeground,
                    keepForeground: keepForeground,
                    forceRenew: ageExceeded
                )
            }
        }
        #endif
    }

    func forceReconnect() {
        #if canImport(ActivityKit) && compiler(>=6.4)
        if #available(macOS 27.3, *) {
            lastFailedRequestAt = nil
            consecutiveRapidDismissals = 0
            autoRecoverBlockedUntil = nil
            userDismissed = false
            lastFocusBoostAt = nil
            let state = (lastState as? AgentIslandAttributes.ContentState) ?? defaultInitialState(officeModeEnabled: lastDispatchedOfficeMode)
            lastState = state
            Task { @MainActor in
                await self.updateOrRequestActivity(
                    state: state,
                    alertTitle: nil,
                    alertBody: nil,
                    allowFocusBoost: true,
                    keepForeground: false,
                    forceRenew: true
                )
            }
        }
        #endif
    }

    func sync(
        snapshot: IslandSnapshot,
        alertNeedsInput: (project: String, title: String, reason: String, sourceName: String)? = nil,
        officeModeEnabled: Bool = true,
        forceImmediate: Bool = false
    ) {
        let s = snapshot.summary
        let q = snapshot.quota
        let cappedWorkspace = String(AppConfig.shared.buildingName.prefix(24))
        let workspaceNameChanged = (!lastWorkspaceName.isEmpty && lastWorkspaceName != cappedWorkspace && isActive)
        lastWorkspaceName = cappedWorkspace

        let prioritizedSlots = Array((q?.slots ?? []).sorted { ($0.remainingPct != nil ? 0 : 1) < ($1.remainingPct != nil ? 0 : 1) }.prefix(6))
        let dynamicSlots: [DynamicQuotaSlot] = prioritizedSlots.map { slot in
            let rawReset = slot.resetLabel ?? formatResetCountdown(slot.resetEpoch)
            return DynamicQuotaSlot(
                id: slot.id,
                shortCode: slot.harness.shortCode,
                letter: slot.harness.ringLetter,
                displayName: String(slot.harness.displayName.prefix(16)),
                remainingPct: slot.remainingPct.map { Int(round($0)) } ?? -1,
                resetText: String(rawReset.prefix(24)),
                colorKey: slot.harness.colorKey
            )
        }

        let running = officeModeEnabled ? s.totalRunning : 0
        let unread = officeModeEnabled ? s.totalUnread : 0
        let highCtxCount = officeModeEnabled ? (s.contextDangerCount + s.contextWarnCount) : 0
        let bgCount = officeModeEnabled ? s.totalActiveBgTasks : 0
        let needsInputCount = officeModeEnabled ? s.needsInputCount : 0
        var firstNeedsProj = ""
        var firstNeedsTitle = ""
        var firstNeedsReason = ""
        var firstNeedsSource = "Agent"
        let effectiveAlert = officeModeEnabled ? alertNeedsInput : nil

        if officeModeEnabled {
            outer: for p in snapshot.projects {
                for c in p.conversations where c.isWaitingInput {
                    firstNeedsProj = String(p.name.prefix(32))
                    firstNeedsTitle = String(c.title.prefix(36))
                    firstNeedsReason = String(c.waitingInputReason.prefix(80))
                    firstNeedsSource = String(c.source.displayName.prefix(16))
                    break outer
                }
            }
            if let effectiveAlert {
                firstNeedsProj = String(effectiveAlert.project.prefix(32))
                firstNeedsTitle = String(effectiveAlert.title.prefix(36))
                firstNeedsReason = String(effectiveAlert.reason.prefix(80))
                firstNeedsSource = String(effectiveAlert.sourceName.prefix(16))
            }
        }

        let slotsSig = dynamicSlots.map { "\($0.id)=\($0.remainingPct):\($0.resetText)" }.joined(separator: ",")
        let isEn = L10n.isEnglish
        let sig = "\(officeModeEnabled ? 1 : 0):\(isEn ? 1 : 0):\(running):\(unread):\(bgCount):\(highCtxCount):\(slotsSig):\(needsInputCount):\(firstNeedsProj):\(firstNeedsTitle):\(firstNeedsReason):\(firstNeedsSource)"
        let shouldRetryInactive: Bool = {
            guard !isActive, !userDismissed else { return false }
            guard let lastFail = lastFailedRequestAt else { return true }
            return Date().timeIntervalSince(lastFail) >= 300
        }()
        guard forceImmediate || sig != lastSignature || effectiveAlert != nil || shouldRetryInactive else { return }
        lastSignature = sig

        #if canImport(ActivityKit) && compiler(>=6.4)
        if #available(macOS 27.3, *) {
            let state = AgentIslandAttributes.ContentState(
                totalRunning: running,
                totalUnread: unread,
                totalProjects: officeModeEnabled ? s.totalProjects : 0,
                maxAlertLevel: officeModeEnabled ? s.maxAlertLevel : "ok",
                quotaSlots: dynamicSlots,
                needsInputCount: needsInputCount,
                needsInputProject: firstNeedsProj,
                needsInputTitle: firstNeedsTitle,
                needsInputReason: firstNeedsReason,
                needsInputSourceName: firstNeedsSource,
                highContextCount: highCtxCount,
                bgTaskCount: bgCount,
                officeModeEnabled: officeModeEnabled,
                isEnglish: L10n.isEnglish
            )
            lastState = state

            let nowUptime = ProcessInfo.processInfo.systemUptime
            let needsInputChanged = (needsInputCount != lastDispatchedNeedsInputCount)
            let officeModeChanged = (officeModeEnabled != lastDispatchedOfficeMode)
            let currentQuotaPcts = Dictionary(
                dynamicSlots.map { ($0.id, $0.remainingPct) },
                uniquingKeysWith: { _, new in new }
            )
            let quotaResetJump = dynamicSlots.contains { slot in
                guard slot.remainingPct >= 0 else { return false }
                guard let prev = lastDispatchedQuotaPcts[slot.id], prev >= 0 else {
                    return true
                }
                return abs(slot.remainingPct - prev) >= 10
            }
            let isUrgent = forceImmediate
                || officeModeChanged
                || workspaceNameChanged
                || quotaResetJump
                || effectiveAlert != nil
                || !isActive
                || (needsInputCount > 0 && lastDispatchedNeedsInputCount == 0)
                || needsInputChanged
            let elapsed = nowUptime - lastDispatchedAt

            if isUrgent || lastDispatchedAt == 0 || elapsed >= Self.minUpdateIntervalSec {
                throttledFlushTask?.cancel()
                throttledFlushTask = nil
                pendingThrottled = nil
                lastDispatchedSignature = sig
                lastDispatchedAt = nowUptime
                lastDispatchedNeedsInputCount = needsInputCount
                lastDispatchedOfficeMode = officeModeEnabled
                lastDispatchedQuotaPcts = currentQuotaPcts

                let alertTitle = effectiveAlert.map { L10n.t("需要你输入 · \($0.project)", "Reply Needed · \($0.project)") }
                let alertBody = effectiveAlert.map { L10n.t("「\($0.title)」\($0.reason)", "\"\($0.title)\" — \($0.reason)") }
                Task { @MainActor in
                    await self.updateOrRequestActivity(
                        state: state,
                        alertTitle: alertTitle,
                        alertBody: alertBody,
                        allowFocusBoost: false,
                        keepForeground: false,
                        forceRenew: workspaceNameChanged
                    )
                }
            } else {
                // Coalesce rapid non-urgent flips into a single trailing update
                pendingThrottled = (sig: sig, state: state, needsInputCount: needsInputCount, officeModeEnabled: officeModeEnabled, quotaPcts: currentQuotaPcts)
                if throttledFlushTask == nil {
                    let delaySec = max(0.2, Self.minUpdateIntervalSec - elapsed)
                    throttledFlushTask = Task { @MainActor [weak self] in
                        try? await Task.sleep(nanoseconds: UInt64(delaySec * 1_000_000_000))
                        guard !Task.isCancelled, let self else { return }
                        self.throttledFlushTask = nil
                        guard let pending = self.pendingThrottled,
                              let pendingState = pending.state as? AgentIslandAttributes.ContentState else {
                            return
                        }
                        self.pendingThrottled = nil
                        // Skip XPC update if state reverted back to last dispatched signature inside the window
                        guard pending.sig != self.lastDispatchedSignature else { return }
                        self.lastDispatchedSignature = pending.sig
                        self.lastDispatchedAt = ProcessInfo.processInfo.systemUptime
                        self.lastDispatchedNeedsInputCount = pending.needsInputCount
                        self.lastDispatchedOfficeMode = pending.officeModeEnabled
                        self.lastDispatchedQuotaPcts = pending.quotaPcts
                        await self.updateOrRequestActivity(
                            state: pendingState,
                            alertTitle: nil,
                            alertBody: nil,
                            allowFocusBoost: false,
                            keepForeground: false,
                            forceRenew: false
                        )
                    }
                }
            }
        }
        #endif
    }

    func endAll() {
        throttledFlushTask?.cancel()
        throttledFlushTask = nil
        pendingThrottled = nil
        rolloverTimer?.invalidate()
        rolloverTimer = nil
        #if canImport(ActivityKit) && compiler(>=6.4)
        if #available(macOS 27.3, *) {
            stateObserverTask?.cancel()
            stateObserverTask = nil
            observedActivityId = nil
            activityStartedAt = nil
            for activity in Activity<AgentIslandAttributes>.activities {
                Task {
                    await activity.end(nil, dismissalPolicy: .immediate)
                }
            }
            isActive = false
            statusText = L10n.t("原生灵动岛：已结束", "Dynamic Island: Stopped")
        }
        #endif
    }

    #if canImport(ActivityKit) && compiler(>=6.4)
    @available(macOS 27.3, *)
    private func updateOrRequestActivity(
        state: AgentIslandAttributes.ContentState,
        alertTitle: String?,
        alertBody: String?,
        allowFocusBoost: Bool = false,
        keepForeground: Bool = false,
        forceRenew: Bool = false
    ) async {
        if isUpdating {
            let keepTitle = alertTitle ?? queuedRequest?.alertTitle
            let keepBody = alertBody ?? queuedRequest?.alertBody
            let mergedBoost = allowFocusBoost || (queuedRequest?.allowFocusBoost ?? false)
            let mergedKeepFg = keepForeground || (queuedRequest?.keepForeground ?? false)
            let mergedRenew = forceRenew || (queuedRequest?.forceRenew ?? false)
            queuedRequest = (state: state, alertTitle: keepTitle, alertBody: keepBody, allowFocusBoost: mergedBoost, keepForeground: mergedKeepFg, forceRenew: mergedRenew)
            return
        }
        isUpdating = true
        defer {
            isUpdating = false
            if let next = queuedRequest,
               let nextState = next.state as? AgentIslandAttributes.ContentState {
                queuedRequest = nil
                Task { @MainActor in
                    await self.updateOrRequestActivity(
                        state: nextState,
                        alertTitle: next.alertTitle,
                        alertBody: next.alertBody,
                        allowFocusBoost: next.allowFocusBoost,
                        keepForeground: next.keepForeground,
                        forceRenew: next.forceRenew
                    )
                }
            }
        }

        let content = ActivityContent(state: state, staleDate: nil)
        let allActivities = Activity<AgentIslandAttributes>.activities
        let activeList = allActivities.filter { $0.activityState == .active || $0.activityState == .stale }
        let deadList = allActivities.filter { $0.activityState == .ended || $0.activityState == .dismissed }

        for dead in deadList {
            await dead.end(nil, dismissalPolicy: .immediate)
        }

        if let existing = activeList.first, !forceRenew {
            if activeList.count > 1 {
                for extra in activeList.dropFirst() {
                    await extra.end(nil, dismissalPolicy: .immediate)
                }
            }
            if let alertTitle, let alertBody {
                let alertCfg = AlertConfiguration(
                    title: LocalizedStringResource(stringLiteral: alertTitle),
                    body: LocalizedStringResource(stringLiteral: alertBody),
                    sound: .default
                )
                await existing.update(content, alertConfiguration: alertCfg)
            } else {
                await existing.update(content)
            }
            isActive = true
            lastFailedRequestAt = nil
            if activityStartedAt == nil {
                activityStartedAt = Date()
            }
            statusText = L10n.t("原生灵动岛：已连接", "Dynamic Island: Connected")
            observeActivityState(existing)
            writeDiag("UPDATED id=\(existing.id) state=\(existing.activityState) run=\(state.totalRunning) unread=\(state.totalUnread) slots=\(state.quotaSlots.count) office=\(state.officeModeEnabled ? 1 : 0)")
            logger.notice("Updated native Live Activity id=\(existing.id, privacy: .public) run=\(state.totalRunning, privacy: .public) unread=\(state.totalUnread, privacy: .public)")
            return
        }

        let now = Date()
        if userDismissed && !allowFocusBoost && !keepForeground {
            isActive = false
            statusText = L10n.t("原生灵动岛：已手动关闭（点击菜单恢复）", "Dynamic Island: Dismissed (reconnect in menu)")
            return
        }
        if !allowFocusBoost && !keepForeground && !NSApp.isActive {
            // Preserve existing healthy activity; do not tear it down from background
            if !forceRenew {
                isActive = false
                statusText = L10n.t("原生灵动岛：等待恢复（点此或展开看台）", "Dynamic Island: Pending (open HQ or reconnect)")
            }
            return
        }

        if forceRenew {
            isIntentionalReset = true
            stateObserverTask?.cancel()
            stateObserverTask = nil
            observedActivityId = nil
            activityStartedAt = nil
            for old in activeList {
                await old.end(nil, dismissalPolicy: .immediate)
            }
            isIntentionalReset = false
        }

        let prevPolicy = NSApp.activationPolicy()
        let prevFrontApp = NSWorkspace.shared.frontmostApplication
        var didBoostFocus = false
        var helperWindow: SilentFocusHelperWindow?
        let needsBoost = (prevPolicy != .regular || !NSApp.isActive)
        let focusBoostCooldownOK = keepForeground || lastFocusBoostAt.map { now.timeIntervalSince($0) >= 30.0 } ?? true
        if needsBoost && focusBoostCooldownOK && (allowFocusBoost || keepForeground) {
            lastFocusBoostAt = now
            didBoostFocus = true
            isSilentFocusBoostInProgress = true

            if prevPolicy != .regular {
                NSApp.setActivationPolicy(.regular)
                try? await Task.sleep(nanoseconds: 50_000_000)
            }

            let helper = SilentFocusHelperWindow(
                contentRect: NSRect(x: 0, y: 0, width: 1, height: 1),
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            helper.isOpaque = false
            helper.backgroundColor = .clear
            helper.alphaValue = 0.001
            helper.ignoresMouseEvents = true
            helper.hasShadow = false
            helper.level = .floating
            helper.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
            helper.makeKeyAndOrderFront(nil)
            helperWindow = helper

            // Step A: in-process activation + LaunchServices openApplication
            NSApp.activate(ignoringOtherApps: true)
            let cfg = NSWorkspace.OpenConfiguration()
            cfg.activates = true
            cfg.createsNewApplicationInstance = false
            _ = try? await NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: cfg)
            for _ in 0..<6 {
                if NSApp.isActive { break }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }

            // Step B: external LaunchServices fallback via /usr/bin/open -a
            if !NSApp.isActive {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
                proc.arguments = ["-a", Bundle.main.bundlePath]
                try? proc.run()
                for _ in 0..<10 {
                    if NSApp.isActive { break }
                    try? await Task.sleep(nanoseconds: 50_000_000)
                }
            }

            if NSApp.isActive {
                try? await Task.sleep(nanoseconds: 80_000_000)
            }
        }
        defer {
            if let helperWindow {
                helperWindow.orderOut(nil)
            }
            helperWindow = nil
            if prevPolicy != .regular {
                NSApp.setActivationPolicy(prevPolicy)
            }
            if didBoostFocus && !keepForeground,
               let prevFrontApp,
               prevFrontApp.bundleIdentifier != Bundle.main.bundleIdentifier {
                NSApp.yieldActivation(to: prevFrontApp)
                prevFrontApp.activate()
            }
            if didBoostFocus {
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 200_000_000)
                    self?.isSilentFocusBoostInProgress = false
                }
            }
        }

        let authInfo = ActivityAuthorizationInfo()
        writeDiag("attempt: areActivitiesEnabled=\(authInfo.areActivitiesEnabled) isActiveApp=\(NSApp.isActive) policy=\(NSApp.activationPolicy().rawValue) bundle=\(Bundle.main.bundleIdentifier ?? "nil")")
        logger.notice("areActivitiesEnabled=\(authInfo.areActivitiesEnabled, privacy: .public) bundle=\(Bundle.main.bundleIdentifier ?? "nil", privacy: .public)")

        do {
            let activity = try Activity<AgentIslandAttributes>.request(
                attributes: AgentIslandAttributes(workspaceName: String(AppConfig.shared.buildingName.prefix(24))),
                content: content,
                pushType: nil
            )
            let nowCreated = Date()
            if let prevCreated = lastActivityCreatedAt, nowCreated.timeIntervalSince(prevCreated) >= 15.0 {
                consecutiveRapidDismissals = 0
            }
            lastActivityCreatedAt = nowCreated
            isActive = true
            activityStartedAt = nowCreated
            lastFailedRequestAt = nil
            statusText = L10n.t("原生灵动岛：已连接", "Dynamic Island: Connected")
            observeActivityState(activity)
            writeDiag("SUCCESS id=\(activity.id) state=\(activity.activityState) run=\(state.totalRunning) unread=\(state.totalUnread) slots=\(state.quotaSlots.count) office=\(state.officeModeEnabled ? 1 : 0)")
            logger.notice("SUCCESS started native Live Activity id=\(activity.id, privacy: .public) state=\(String(describing: activity.activityState), privacy: .public)")
        } catch {
            isActive = false
            lastFailedRequestAt = Date()
            let desc = "\(error) (\(error.localizedDescription))"
            statusText = L10n.t("原生灵动岛失败：\(error.localizedDescription)", "Dynamic Island error: \(error.localizedDescription)")
            writeDiag("ERROR \(desc)")
            logger.error("Activity.request failed: \(desc, privacy: .public)")
        }
    }
    #endif
}
