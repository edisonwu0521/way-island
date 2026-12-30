import AgentIslandCore
#if AGENT_ISLAND_PRO
import AgentIslandPro
#endif
import AppKit
import Combine
import Foundation
import SwiftUI

enum InspectorTarget: Equatable {
    case worker(worker: WorkerItem, conversation: ConversationItem, projectName: String)
    case conversation(conversation: ConversationItem, projectId: String, projectName: String)
    case projectOverflow(project: ProjectItem)
    case desktop(DesktopStatus)

    var highlightedWorkerId: String? {
        if case .worker(let w, _, _) = self { return w.id }
        return nil
    }
}

enum HeaderHighlightTag: String, Equatable, Hashable {
    case running
    case unread
    case highContext
    case background
    case codex
    case needsInput
}

enum ProjectFilterMode: String, CaseIterable {
    case all = "全部"
    case activeOnly = "仅活跃"
}

@MainActor
final class StateStore: ObservableObject {
    private static let officeModeDefaultsKey = "agentisland.officeModeEnabled"

    let isDemoMode: Bool
    @Published var buildingName: String = AppConfig.shared.buildingName
    @Published var snapshot: IslandSnapshot?
    @Published var harnessFilter: HarnessKind? = nil
    @Published var harnessDetectionStatus: [(kind: HarnessKind, installed: Bool, active: Bool)] = []
    @Published var officeModeEnabled: Bool {
        didSet {
            guard oldValue != officeModeEnabled else { return }
            if !isDemoMode {
                UserDefaults.standard.set(officeModeEnabled, forKey: Self.officeModeDefaultsKey)
            }
            if !officeModeEnabled {
                if isExpanded { isExpanded = false }
                if isOfficeWindowOpen { isOfficeWindowOpen = false }
                inspectorTarget = nil
                pinnedInspector = false
                lockedHeaderTag = nil
                hoveredHeaderTag = nil
                selectedProjectId = nil
                hasActiveCanvasHover = false
                isSecretaryChatOpen = false
            }
            collector.setOfficeModeEnabled(officeModeEnabled)
            flashLite.setOfficeModeEnabled(officeModeEnabled)
            if !officeModeEnabled {
                hasInitializedStates = false
                previousConvStates.removeAll()
                previousNeedsInputIds.removeAll()
                pendingImmediateLiveActivitySync = false
                if let snap = snapshot {
                    LiveActivityBridge.shared.sync(
                        snapshot: snap,
                        alertNeedsInput: nil,
                        officeModeEnabled: false,
                        forceImmediate: true
                    )
                }
            } else {
                pendingImmediateLiveActivitySync = true
            }
        }
    }
    @Published var isExpanded: Bool = false {
        didSet {
            if !officeModeEnabled && isExpanded {
                isExpanded = false
                return
            }
            updateOfficeActiveState()
        }
    }
    @Published var isOfficeWindowOpen: Bool = false {
        didSet {
            if !officeModeEnabled && isOfficeWindowOpen {
                isOfficeWindowOpen = false
                return
            }
            updateOfficeActiveState()
        }
    }
    var isAnyOfficeVisible: Bool {
        officeModeEnabled && (isExpanded || isOfficeWindowOpen)
    }
    private func updateOfficeActiveState() {
        let active = isAnyOfficeVisible
        collector.setHUDExpanded(active)
        flashLite.setHUDExpanded(active, snapshot: snapshot)
    }
    @Published var selectedProjectId: String? = nil
    @Published var filterMode: ProjectFilterMode = .all
    @Published var inspectorTarget: InspectorTarget? = nil
    @Published var pinnedInspector: Bool = false
    @Published var isSecretaryChatOpen: Bool = false
    @Published var secretaryChatDraft: String = ""
    @Published var hoveredHeaderTag: HeaderHighlightTag? = nil
    @Published var lockedHeaderTag: HeaderHighlightTag? = nil
    @Published var showFloatingPill: Bool = !LiveActivityBridge.shared.isNativeDynamicIslandSupported
    @Published var lastError: String? = nil
    @Published var toastMessage: String? = nil
    @Published var showSettingsOverlay: Bool = false
    @Published var soundOnTaskComplete: Bool = true
    weak var activeSceneController: PixelOfficeController?

    private let collector: MultiHarnessStateCollector
    let flashLite: FlashLiteSecretaryService
    let proAddon: ProAddonProviding
    @Published var costOverview: CostOverviewSnapshot? = nil
    private var cancellables = Set<AnyCancellable>()
    private var hoverClearTask: DispatchWorkItem?
    private var toastClearTask: DispatchWorkItem?
    private var licenseRevalidateTimer: Timer?
    private var isHoveringSidebar = false
    private var hasActiveCanvasHover = false
    private var previousConvStates: [String: (running: Bool, unread: Bool)] = [:]
    private var previousNeedsInputIds: Set<String> = []
    private var lastAlertedAt: [String: Date] = [:]
    private var hasInitializedStates = false
    private var isStopped = false
    private var pendingImmediateLiveActivitySync = false
    private lazy var glassSound: NSSound? = NSSound(named: NSSound.Name("Glass"))
    private lazy var tinkSound: NSSound? = NSSound(named: NSSound.Name("Tink"))

    init(isDemoMode: Bool = false) {
        self.isDemoMode = isDemoMode
        self.buildingName = isDemoMode ? AppConstants.defaultBuildingName : AppConfig.shared.buildingName
        self.flashLite = FlashLiteSecretaryService(isDemoMode: isDemoMode)
        #if AGENT_ISLAND_PRO
        self.proAddon = isDemoMode ? NoOpProAddonProvider() : ProAddonBridge()
        #else
        self.proAddon = NoOpProAddonProvider()
        #endif
        let defaults = UserDefaults.standard
        let initialOfficeOn = defaults.object(forKey: Self.officeModeDefaultsKey) != nil
            ? defaults.bool(forKey: Self.officeModeDefaultsKey)
            : true
        self.officeModeEnabled = initialOfficeOn
        self.collector = MultiHarnessStateCollector(isDemoMode: isDemoMode, initialOfficeModeEnabled: initialOfficeOn)
        self.harnessDetectionStatus = self.collector.detectionStatus()
        self.flashLite.setOfficeModeEnabled(self.officeModeEnabled)
        flashLite.objectWillChange
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: AppConfig.didChangeNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.buildingName = self.isDemoMode ? AppConstants.defaultBuildingName : AppConfig.shared.buildingName
                self.refreshDetectionStatus()
                if let snap = self.snapshot {
                    LiveActivityBridge.shared.sync(
                        snapshot: snap,
                        alertNeedsInput: nil,
                        officeModeEnabled: self.officeModeEnabled,
                        forceImmediate: true
                    )
                    self.activeSceneController?.reconcile(projects: self.filteredProjects, allProjects: snap.projects, desktop: snap.desktop)
                }
            }
            .store(in: &cancellables)
    }

    func refreshDetectionStatus() {
        harnessDetectionStatus = collector.detectionStatus()
    }

    var activeHarnessKinds: [HarnessKind] {
        if isDemoMode { return [.antigravity, .codex, .claudeCode, .workbuddy] }
        let active = harnessDetectionStatus.filter(\.active).map(\.kind)
        return active.isEmpty ? HarnessKind.allCases : active
    }

    func toggleOfficeMode() { officeModeEnabled.toggle() }
    func setOfficeModeEnabled(_ enabled: Bool) { officeModeEnabled = enabled }

    var activeHeaderTag: HeaderHighlightTag? { lockedHeaderTag ?? hoveredHeaderTag }

    var selectedProject: ProjectItem? {
        guard let pid = selectedProjectId else { return nil }
        return snapshot?.projects.first(where: { $0.id == pid })
    }

    var filteredProjects: [ProjectItem] {
        guard var projects = snapshot?.projects else { return [] }
        if let hf = harnessFilter {
            projects = projects.compactMap { proj in
                let convs = proj.conversations.filter { $0.source == hf }
                guard !convs.isEmpty else { return nil }
                return ProjectItem(
                    id: proj.id, name: proj.name, workspacePath: proj.workspacePath,
                    runningCount: convs.filter(\.isRunning).count,
                    unreadCount: convs.filter { !$0.isRunning && !$0.isWaitingInput && $0.isUnread }.count,
                    totalConversations: convs.count,
                    swarmWorkerCount: convs.reduce(0) { $0 + max(0, $1.workers.count - 1) },
                    latestUpdatedEpoch: convs.map(\.updatedEpoch).max() ?? proj.latestUpdatedEpoch,
                    latestSummary: convs.first?.title ?? proj.latestSummary,
                    estimatedCostUsd: proj.estimatedCostUsd,
                    maxContextPct: convs.compactMap { $0.telemetry?.usedPct }.max() ?? 0,
                    maxAlertLevel: proj.maxAlertLevel,
                    previewAvatars: proj.previewAvatars,
                    sources: [hf],
                    conversations: convs
                )
            }
        }
        switch filterMode {
        case .all:
            return projects
        case .activeOnly:
            return projects.filter {
                $0.runningCount > 0 || $0.unreadCount > 0 || $0.swarmWorkerCount > 0 || $0.conversations.contains {
                    $0.isWaitingInput || $0.workers.contains { $0.status == "waiting" } || ($0.telemetry?.activeBgCount ?? 0) > 0
                }
            }
        }
    }

    func start() {
        isStopped = false
        collector.onSnapshot = { [weak self] snap in
            Task { @MainActor [weak self] in
                self?.applySnapshot(snap)
            }
        }
        collector.onError = { [weak self] err in
            Task { @MainActor [weak self] in
                self?.lastError = err
            }
        }
        collector.setOfficeModeEnabled(officeModeEnabled)
        collector.setHUDExpanded(isAnyOfficeVisible)
        collector.start()

        licenseRevalidateTimer?.invalidate()
        Task { [weak self] in
            await self?.revalidateProLicenseIfNeeded()
        }
        licenseRevalidateTimer = Timer.scheduledTimer(withTimeInterval: 86_400, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.revalidateProLicenseIfNeeded()
            }
        }
    }

    func stop() {
        isStopped = true
        licenseRevalidateTimer?.invalidate()
        licenseRevalidateTimer = nil
        collector.stop()
    }

    private func revalidateProLicenseIfNeeded() async {
        guard !isStopped, !isDemoMode, proAddon.isProBundled else { return }
        switch proAddon.licenseState {
        case .notInstalled, .unlicensed:
            return
        case .active, .expiredOrInvalid:
            await proAddon.validateCachedLicense()
            if !isStopped, let snap = snapshot {
                costOverview = proAddon.evaluateCosts(from: snap)
            }
        }
    }

    func toggleExpanded() {
        guard officeModeEnabled else {
            if isExpanded { isExpanded = false }
            return
        }
        withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
            isExpanded.toggle()
        }
    }

    func collapse() {
        withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
            isExpanded = false
        }
    }

    func selectProject(_ projectId: String?, anchor: UnitPoint? = nil) {
        withAnimation(.spring(response: 0.48, dampingFraction: 0.84)) {
            selectedProjectId = projectId
            inspectorTarget = nil
            pinnedInspector = false
            hasActiveCanvasHover = false
        }
    }

    func setHover(worker: WorkerItem?, conversation: ConversationItem? = nil, projectName: String = "") {
        hoverClearTask?.cancel()
        if let worker, let conversation {
            hasActiveCanvasHover = true
            if !pinnedInspector {
                inspectorTarget = .worker(worker: worker, conversation: conversation, projectName: projectName)
            }
        } else {
            hasActiveCanvasHover = false
            scheduleHoverClearIfNeeded()
        }
    }

    func setHoverConversation(_ conv: ConversationItem?, projectId: String = "", projectName: String = "") {
        hoverClearTask?.cancel()
        if let conv {
            hasActiveCanvasHover = true
            if !pinnedInspector {
                inspectorTarget = .conversation(conversation: conv, projectId: projectId, projectName: projectName)
            }
        } else {
            hasActiveCanvasHover = false
            scheduleHoverClearIfNeeded()
        }
    }

    func setHoverDesktop(_ status: DesktopStatus?) {
        hoverClearTask?.cancel()
        if let status {
            hasActiveCanvasHover = true
            if !pinnedInspector {
                inspectorTarget = .desktop(status)
            }
        } else {
            hasActiveCanvasHover = false
            scheduleHoverClearIfNeeded()
        }
    }

    func setHoveringSidebar(_ hovering: Bool) {
        isHoveringSidebar = hovering
        if hovering { hoverClearTask?.cancel() }
        else if !hasActiveCanvasHover { scheduleHoverClearIfNeeded() }
    }

    private func scheduleHoverClearIfNeeded() {
        guard !pinnedInspector, !isHoveringSidebar, !hasActiveCanvasHover else { return }
        hoverClearTask?.cancel()
        let task = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self, !self.pinnedInspector, !self.isHoveringSidebar, !self.hasActiveCanvasHover else { return }
                self.inspectorTarget = nil
            }
        }
        hoverClearTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: task)
    }

    func pinTarget(_ target: InspectorTarget) {
        hoverClearTask?.cancel()
        pinnedInspector = true
        inspectorTarget = target
    }

    func setHoverHeaderTag(_ tag: HeaderHighlightTag?) { hoveredHeaderTag = tag }

    func toggleLockHeaderTag(_ tag: HeaderHighlightTag) {
        lockedHeaderTag = (lockedHeaderTag == tag) ? nil : tag
    }

    func clearHeaderTagLock() { lockedHeaderTag = nil }

    func matchingWorkerIds(for tag: HeaderHighlightTag) -> Set<String> {
        let projectsToSearch: [ProjectItem] = selectedProject.map { [$0] } ?? filteredProjects
        var matched = Set<String>()
        for proj in projectsToSearch {
            for conv in proj.conversations {
                for w in conv.workers {
                    let hit: Bool
                    switch tag {
                    case .running:
                        hit = (w.status == "working") && !w.isWaitingInput && !conv.isWaitingInput
                    case .unread:
                        hit = (w.status == "unread") || (conv.isUnread && !conv.isWaitingInput && !conv.isRunning && !w.isWaitingInput)
                    case .highContext:
                        let tel = w.telemetry ?? conv.telemetry
                        let lvl = tel?.alertLevel ?? "ok"
                        hit = !(tel?.compacted ?? false) && (lvl == "warn" || lvl == "danger")
                    case .background:
                        hit = (w.status == "waiting") || (!conv.isRunning && !conv.isWaitingInput && !w.isWaitingInput && ((w.telemetry?.activeBgCount ?? 0) > 0 || (conv.telemetry?.activeBgCount ?? 0) > 0))
                    case .codex:
                        hit = w.callingCodex || (conv.telemetry?.codexActive == true) || conv.source == .codex
                    case .needsInput:
                        hit = w.isWaitingInput || w.status == "needs_reply" || conv.isWaitingInput
                    }
                    if hit { matched.insert(w.id) }
                }
            }
        }
        return matched
    }

    func unpinInspector() {
        hoverClearTask?.cancel()
        pinnedInspector = false
        inspectorTarget = nil
    }

    func forceRefresh(refreshQuotas: Bool = true) { collector.forceRefresh(refreshQuotas: refreshQuotas) }

    func jumpToConversation(conversationTitle: String, projectName: String, swarmMemberRole: String? = nil, conversationId: String? = nil, preservePasteboard: Bool = false) {
        var foundConv: ConversationItem?
        var foundProj: ProjectItem?
        if let cid = conversationId {
            for p in snapshot?.projects ?? [] {
                if let c = p.conversations.first(where: { $0.id == cid }) {
                    foundConv = c
                    foundProj = p
                    break
                }
            }
        }
        if let conv = foundConv, let proj = foundProj,
           let adapter = collector.adapter(for: conv.source) {
            let action = adapter.jumpAction(for: conv, worker: nil, project: proj)
            if !preservePasteboard {
                if let copy = action.copyText, !copy.isEmpty {
                    let pb = NSPasteboard.general
                    pb.clearContents()
                    pb.setString(copy, forType: .string)
                }
                showToast(action.toastMessage)
            }
            if action.useAntigravityAX {
                let resolvedTitle = conversationTitle.isEmpty ? conv.title : conversationTitle
                let resolvedProject = projectName.isEmpty ? proj.name : projectName
                performAntigravityAXJump(conversationTitle: resolvedTitle, projectName: resolvedProject, swarmMemberRole: swarmMemberRole)
                return
            }
            if isExpanded { collapse() }
            let activateFallback = {
                for bid in action.bundleIdentifiers {
                    if let app = NSRunningApplication.runningApplications(withBundleIdentifier: bid).first {
                        app.unhide()
                        app.activate(options: .activateAllWindows)
                        return
                    }
                }
                for path in action.appPaths where FileManager.default.fileExists(atPath: path) {
                    let cfg = NSWorkspace.OpenConfiguration()
                    cfg.activates = true
                    NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: cfg) { _, _ in }
                    return
                }
                if let ws = action.workspacePath, !ws.isEmpty {
                    let expanded = WorkspaceNormalizer.normalizePath(ws)
                    if FileManager.default.fileExists(atPath: expanded) {
                        NSWorkspace.shared.open(URL(fileURLWithPath: expanded))
                    }
                }
            }

            if action.openWorkspaceInApp,
               let ws = action.workspacePath, !ws.isEmpty {
                let expanded = WorkspaceNormalizer.normalizePath(ws)
                if FileManager.default.fileExists(atPath: expanded) {
                    let targetAppURL = action.appPaths
                        .first(where: { FileManager.default.fileExists(atPath: $0) })
                        .map { URL(fileURLWithPath: $0) }
                        ?? action.bundleIdentifiers
                            .compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
                            .first
                    if let targetAppURL {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                            let cfg = NSWorkspace.OpenConfiguration()
                            cfg.activates = true
                            NSWorkspace.shared.open([URL(fileURLWithPath: expanded)], withApplicationAt: targetAppURL, configuration: cfg) { _, _ in }
                        }
                        return
                    }
                }
            }

            if let hint = action.cliProcessHint, !hint.isEmpty {
                TerminalTabNavigator.focusLiveTab(
                    processHint: hint,
                    workspacePath: action.workspacePath,
                    sessionId: action.cliSessionId
                ) { [weak self] result in
                    switch result {
                    case .focused:
                        Task { @MainActor [weak self] in
                            self?.showToast(L10n.t("已直达终端标签页（\(hint)）", "Focused live terminal tab (\(hint))"))
                        }
                    case .ambiguous(let count):
                        Task { @MainActor [weak self] in
                            if let copy = action.copyText, !copy.isEmpty {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(copy, forType: .string)
                                self?.showToast(L10n.t("同目录存在 \(count) 个 \(hint) 终端，为防跳错已复制恢复命令（在目标终端粘贴即可）", "Found \(count) \(hint) terminals in this folder — copied resume command to avoid focusing the wrong tab"))
                            } else {
                                self?.showToast(L10n.t("同目录存在 \(count) 个 \(hint) 终端，无法唯一确定目标标签页", "Found \(count) \(hint) terminals in this folder — cannot uniquely determine the target tab"))
                            }
                        }
                    case .notFound:
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) {
                            activateFallback()
                        }
                    }
                }
                return
            }

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                activateFallback()
            }
            return
        }
        performAntigravityAXJump(conversationTitle: conversationTitle, projectName: projectName, swarmMemberRole: swarmMemberRole)
    }

    private func performAntigravityAXJump(conversationTitle: String, projectName: String, swarmMemberRole: String?) {
        if !AntigravityAXNavigator.isTrusted(prompt: false) {
            _ = AntigravityAXNavigator.isTrusted(prompt: true)
            showToast(L10n.t("请在「系统设置 → 隐私与安全性 → 辅助功能」勾选 WayIsland，即可自动直达 Antigravity 对话", "Enable Accessibility for WayIsland in System Settings to jump directly to Antigravity sessions"))
            return
        }
        if isExpanded { collapse() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
            if let running = NSRunningApplication.runningApplications(withBundleIdentifier: "com.google.antigravity").first {
                running.unhide()
                running.activate(options: .activateAllWindows)
            } else {
                let appURL = URL(fileURLWithPath: "/Applications/Antigravity.app")
                let config = NSWorkspace.OpenConfiguration()
                config.activates = true
                NSWorkspace.shared.openApplication(at: appURL, configuration: config) { _, _ in }
            }
            AntigravityAXNavigator.navigate(
                conversationTitle: conversationTitle,
                projectName: projectName,
                swarmMemberRole: swarmMemberRole
            ) { _, _ in }
        }
    }

    func openActiveWorkspace() {
        let projects = snapshot?.projects ?? []
        let targetProject: ProjectItem? = {
            if let pid = selectedProjectId, let match = projects.first(where: { $0.id == pid }), !match.conversations.isEmpty {
                return match
            }
            return nil
        }()
        let pool: [(ProjectItem, ConversationItem)] = (targetProject.map { [$0] } ?? projects).flatMap { p in
            p.conversations.map { (p, $0) }
        }
        let ranked = pool.sorted { a, b in
            let sa = (a.1.isWaitingInput ? 4 : 0) + (a.1.isRunning ? 2 : 0) + (a.1.isUnread ? 1 : 0)
            let sb = (b.1.isWaitingInput ? 4 : 0) + (b.1.isRunning ? 2 : 0) + (b.1.isUnread ? 1 : 0)
            if sa != sb { return sa > sb }
            return a.1.updatedEpoch > b.1.updatedEpoch
        }
        if let (proj, conv) = ranked.first {
            jumpToConversation(conversationTitle: conv.title, projectName: proj.name, conversationId: conv.id)
            return
        }
        if isExpanded { collapse() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
            let candidates: [(bundleId: String, path: String)] = [
                ("com.todesktop.230313mzl4w4u92", "/Applications/Cursor.app"),
                ("com.google.antigravity", "/Applications/Antigravity.app"),
                ("com.tencent.workbuddy.mac", "/Applications/WorkBuddy.app")
            ]
            for c in candidates {
                if let app = NSRunningApplication.runningApplications(withBundleIdentifier: c.bundleId).first {
                    app.unhide()
                    app.activate(options: .activateAllWindows)
                    return
                }
            }
            for c in candidates where FileManager.default.fileExists(atPath: c.path) {
                let cfg = NSWorkspace.OpenConfiguration()
                cfg.activates = true
                NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: c.path), configuration: cfg) { _, _ in }
                return
            }
        }
    }

    func openAntigravity(conversationId: String? = nil, title: String? = nil, preservePasteboard: Bool = false) {
        if isExpanded { collapse() }
        if let cid = conversationId, !cid.isEmpty {
            if let title, !title.isEmpty {
                showToast(L10n.t("已切往 Antigravity · 「\(title)」", "Switched to Antigravity · \"\(title)\""))
            } else if !preservePasteboard {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(cid, forType: .string)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
            if let running = NSRunningApplication.runningApplications(withBundleIdentifier: "com.google.antigravity").first {
                running.unhide()
                running.activate(options: .activateAllWindows)
            } else if FileManager.default.fileExists(atPath: "/Applications/Antigravity.app") {
                let config = NSWorkspace.OpenConfiguration()
                config.activates = true
                NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/Applications/Antigravity.app"), configuration: config) { _, _ in }
            }
        }
    }

    func copyCompactAndOpen(conversationId: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString("/compact", forType: .string)
        showToast(L10n.t("已复制 /compact · 切往对话后粘贴执行即可", "Copied /compact — paste in session to compact"))
        jumpToConversation(conversationTitle: "", projectName: "", conversationId: conversationId, preservePasteboard: true)
    }

    func copyReplyDraftAndOpen(conversationId: String, draft: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(draft, forType: .string)
        showToast(L10n.t("已复制草稿「\(draft)」· 切往对话粘贴即可", "Copied draft \"\(draft)\" — paste in session"))
        jumpToConversation(conversationTitle: "", projectName: "", conversationId: conversationId, preservePasteboard: true)
    }

    func showToast(_ message: String) {
        toastClearTask?.cancel()
        withAnimation(.easeOut(duration: 0.16)) { toastMessage = message }
        let task = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                withAnimation(.easeInOut(duration: 0.2)) { self?.toastMessage = nil }
            }
        }
        toastClearTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4, execute: task)
    }

    func refreshCostOverview() {
        guard !isDemoMode, let snap = snapshot else { return }
        costOverview = proAddon.evaluateCosts(from: snap)
    }

    private func applySnapshot(_ snap: IslandSnapshot) {
        if !isDemoMode {
            self.costOverview = proAddon.evaluateCosts(from: snap)
        }
        if !officeModeEnabled {
            self.snapshot = snap
            self.lastError = nil
            LiveActivityBridge.shared.sync(snapshot: snap, alertNeedsInput: nil, officeModeEnabled: false)
            return
        }

        var nextStates: [String: (running: Bool, unread: Bool)] = [:]
        var nextNeedsInput = Set<String>()
        var newlyFinished = false
        var newInputAlert: (project: String, title: String, reason: String, sourceName: String)? = nil
        let nowDate = Date()

        for p in snap.projects {
            for c in p.conversations {
                nextStates[c.id] = (c.isRunning, c.isUnread)
                if c.isWaitingInput {
                    nextNeedsInput.insert(c.id)
                    if hasInitializedStates, !previousNeedsInputIds.contains(c.id) {
                        let lastAt = lastAlertedAt[c.id] ?? .distantPast
                        if nowDate.timeIntervalSince(lastAt) >= 60.0, newInputAlert == nil {
                            newInputAlert = (p.name, c.title, c.waitingInputReason, c.source.displayName)
                            lastAlertedAt[c.id] = nowDate
                        }
                    }
                }
                if hasInitializedStates, let prev = previousConvStates[c.id], prev.running && !prev.unread && c.isUnread {
                    newlyFinished = true
                }
            }
        }
        if hasInitializedStates && newInputAlert != nil && soundOnTaskComplete { glassSound?.play() }
        else if hasInitializedStates && newlyFinished && soundOnTaskComplete { tinkSound?.play() }
        if lastAlertedAt.count > 40 {
            lastAlertedAt = lastAlertedAt.filter { nowDate.timeIntervalSince($0.value) < 3600 }
        }
        previousConvStates = nextStates
        previousNeedsInputIds = nextNeedsInput
        hasInitializedStates = true

        self.snapshot = snap
        self.lastError = snap.engineError
        if !isDemoMode {
            flashLite.ingest(snapshot: snap, isHUDExpanded: isAnyOfficeVisible)
        }
        let forceSync = pendingImmediateLiveActivitySync
        pendingImmediateLiveActivitySync = false
        LiveActivityBridge.shared.sync(snapshot: snap, alertNeedsInput: newInputAlert, officeModeEnabled: true, forceImmediate: forceSync)

        if let current = inspectorTarget {
            var found = false
            switch current {
            case .worker(let w, _, _):
                outerWorker: for p in snap.projects {
                    for c in p.conversations {
                        if let updated = c.workers.first(where: { $0.id == w.id }) {
                            inspectorTarget = .worker(worker: updated, conversation: c, projectName: p.name)
                            found = true
                            break outerWorker
                        }
                    }
                }
            case .conversation(let conv, _, _):
                for p in snap.projects {
                    if let updatedConv = p.conversations.first(where: { $0.id == conv.id }) {
                        inspectorTarget = .conversation(conversation: updatedConv, projectId: p.id, projectName: p.name)
                        found = true
                        break
                    }
                }
            case .projectOverflow(let proj):
                if let updatedProj = snap.projects.first(where: { $0.id == proj.id }) {
                    inspectorTarget = .projectOverflow(project: updatedProj)
                    found = true
                }
            case .desktop:
                if let updatedDesktop = snap.desktop {
                    inspectorTarget = .desktop(updatedDesktop)
                    found = true
                }
            }
            if !found {
                unpinInspector()
            }
        }
    }
}
