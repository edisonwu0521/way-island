import AgentIslandCore
import AppKit
import CoreGraphics
import CryptoKit
import Foundation
import SwiftUI

struct DecisionInsight: Codable, Equatable {
    let convId: String
    let inputHash: String
    let category: String   // "decision" | "error" | "done"
    let summary: String
    let quickReplies: [String]
    let updatedEpoch: Int
}

struct WelcomeBriefing: Codable, Equatable {
    let awayMinutes: Int
    let headline: String
    let bullets: [String]
    let generatedEpoch: Int
}

struct AnomalyAlert: Identifiable, Codable, Equatable {
    let id: String
    let projectId: String?
    let projectName: String
    let conversationId: String?
    let title: String
    let diagnosis: String
    let detectedEpoch: Int
}

struct SecretaryChatTurn: Identifiable, Equatable {
    let id: UUID
    let isUser: Bool
    let text: String
    let timestamp: Date
}

struct WorkerCheckInReport: Codable, Equatable {
    let workerId: String
    let bubbleReply: String
    let roleSummary: String
    let progressDetail: String
    let updatedEpoch: Int
}

struct CheckInReplyEvent: Equatable {
    let nonce: Int
    let workerId: String
    let bubbleText: String
}

@MainActor
final class FlashLiteSecretaryService: ObservableObject {
    let isDemoMode: Bool
    @Published var isEnabled: Bool {
        didSet {
            guard !isDemoMode else {
                if isEnabled { isEnabled = false }
                return
            }
            if AppConfig.shared.aiSecretaryEnabled != isEnabled {
                AppConfig.shared.aiSecretaryEnabled = isEnabled
            }
            UserDefaults.standard.set(isEnabled, forKey: Self.enabledDefaultsKey)
            if !isEnabled {
                cancelAllInFlightTasks()
                decisionInsights = [:]
                welcomeBriefing = nil
                anomalyAlerts = [:]
                theaterBubbles = [:]
                workerCheckIns = [:]
                runningSince.removeAll()
                stepBaseline.removeAll()
                desktopIdleVramSince = nil
                sentinelCycleTokens.removeAll()
                try? FileManager.default.removeItem(at: cacheURL)
            }
        }
    }
    @Published var privacyExcludePersonal: Bool {
        didSet {
            guard !isDemoMode else { return }
            UserDefaults.standard.set(privacyExcludePersonal, forKey: Self.privacyDefaultsKey)
            if privacyExcludePersonal {
                purgeExcludedCachedEntries()
            }
        }
    }

    @Published var decisionInsights: [String: DecisionInsight] = [:]
    @Published var welcomeBriefing: WelcomeBriefing? = nil
    @Published var anomalyAlerts: [String: AnomalyAlert] = [:]
    @Published var theaterBubbles: [String: String] = [:]
    @Published var chatTurns: [SecretaryChatTurn] = []
    @Published var isChatLoading: Bool = false
    @Published var isTourLoading: Bool = false
    @Published var usageSummary: FlashLiteUsageSummary
    @Published var workerCheckIns: [String: WorkerCheckInReport] = [:]
    @Published var activeCheckInWorkerId: String? = nil
    @Published var latestCheckInReplyEvent: CheckInReplyEvent? = nil

    private static let enabledDefaultsKey = "flashLite.enabled"
    private static let enabledMigrationDoneKey = "flashLite.enabledSyncMigrated.v1"
    private static let privacyDefaultsKey = "flashLite.privacyExcludePersonal"

    private let client: GeminiFlashLiteClient?
    private let cacheURL: URL

    private var sleepObserver: NSObjectProtocol?
    private var lockObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var unlockObserver: NSObjectProtocol?
    private var configObserver: NSObjectProtocol?
    private var lastObservedProviderKey: String = ""
    private var welcomeFailureBackoffUntil: Date = .distantPast

    private var awayStartedAt: Date?
    private var awayBaselineCounts: [String: (running: Int, unread: Int, steps: Int)] = [:]
    private var lastSnapshot: IslandSnapshot?
    private var isOfficeModeEnabled: Bool = true

    // In-flight & throttling guards
    private var serviceGeneration: UInt64 = 0
    private var chatGeneration: UInt64 = 0
    private var activeDecisionTask: Task<Void, Never>?
    private var activeSentinelTask: Task<Void, Never>?
    private var activeCheckInTask: Task<Void, Never>?
    private var activeWelcomeTask: Task<Void, Never>?
    private var activeTheaterTask: Task<Void, Never>?
    private var activeChatTask: Task<Void, Never>?
    private var isDecisionInFlight = false
    private var inFlightDecisionHashes: [String: String] = [:]
    private var isTheaterInFlight = false
    private var lastTheaterAt: Date = .distantPast
    private var lastTheaterWorkerSignature: String = ""
    private var isWelcomeInFlight = false
    private var lastWelcomeAt: Date = .distantPast

    // Sentinel tracking
    private var runningSince: [String: Date] = [:]
    private var stepBaseline: [String: (steps: Int, updatedAt: Date)] = [:]
    private var desktopIdleVramSince: Date? = nil
    private var sentinelCycleTokens: [String: UInt64] = [:]
    private var sentinelCycleCounter: UInt64 = 0
    private var lastSentinelCheckedAt: [String: Date] = [:]
    private var isSentinelInFlight = false
    private var dismissedAlertKeys: [String: Date] = [:]
    private var checkInNonce: Int = 0

    init(isDemoMode: Bool = false) {
        self.isDemoMode = isDemoMode
        if isDemoMode {
            self.client = nil
            self.isEnabled = false
            self.privacyExcludePersonal = true
            let dir = AppConstants.cacheDir
            self.cacheURL = dir.appendingPathComponent("flash_lite_cache_demo.json")
            self.usageSummary = FlashLiteUsageSummary(
                hasKey: false,
                todayCalls: 0,
                dailyCapCalls: 0,
                monthCalls: 0,
                todayEstimatedUsd: 0,
                monthEstimatedUsd: 0,
                fuseTripped: false,
                lastError: ""
            )
            return
        }
        let defs = UserDefaults.standard
        if !defs.bool(forKey: Self.enabledMigrationDoneKey) {
            // One-time upgrade safety: if the user explicitly opted out via the menu in an older build,
            // preserve that opt-out instead of letting a stale AppConfig=true silently re-enable AI calls.
            if defs.object(forKey: Self.enabledDefaultsKey) != nil,
               !defs.bool(forKey: Self.enabledDefaultsKey),
               AppConfig.shared.aiSecretaryEnabled {
                AppConfig.shared.aiSecretaryEnabled = false
            }
            defs.set(true, forKey: Self.enabledMigrationDoneKey)
        }
        let initialEnabled = AppConfig.shared.aiSecretaryEnabled
        defs.set(initialEnabled, forKey: Self.enabledDefaultsKey)
        if defs.object(forKey: Self.privacyDefaultsKey) == nil {
            defs.set(true, forKey: Self.privacyDefaultsKey)
        }
        self.isEnabled = initialEnabled
        self.privacyExcludePersonal = defs.bool(forKey: Self.privacyDefaultsKey)

        let dir = AppConstants.cacheDir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.cacheURL = dir.appendingPathComponent("flash_lite_cache.json")
        let liveClient = GeminiFlashLiteClient()
        self.client = liveClient
        self.usageSummary = liveClient.currentSummary()

        if initialEnabled {
            loadDiskCache()
        }
        lastObservedProviderKey = "\(AppConfig.shared.aiProvider.rawValue)|\(AppConfig.shared.aiBaseURL)"
        configObserver = NotificationCenter.default.addObserver(
            forName: AppConfig.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleConfigChanged()
            }
        }
        registerAwayObservers()
    }

    deinit {
        if let sleepObserver { NSWorkspace.shared.notificationCenter.removeObserver(sleepObserver) }
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        if let lockObserver { DistributedNotificationCenter.default().removeObserver(lockObserver) }
        if let unlockObserver { DistributedNotificationCenter.default().removeObserver(unlockObserver) }
        if let configObserver { NotificationCenter.default.removeObserver(configObserver) }
    }

    private func handleConfigChanged() {
        guard !isDemoMode else { return }
        let newProviderKey = "\(AppConfig.shared.aiProvider.rawValue)|\(AppConfig.shared.aiBaseURL)"
        if newProviderKey != lastObservedProviderKey {
            lastObservedProviderKey = newProviderKey
            cancelAllInFlightTasks()
        }
        purgeExcludedCachedEntries()
        refreshUsageSummary()
    }

    private func purgeExcludedCachedEntries() {
        guard privacyExcludePersonal, let snap = lastSnapshot else { return }
        var excludedConvIds = Set<String>()
        var excludedProjIds = Set<String>()
        for p in snap.projects where PrivacyRedactor.isExcluded(projectName: p.name, projectId: p.id, workspacePath: p.workspacePath, privacyEnabled: true) {
            excludedProjIds.insert(p.id)
            for c in p.conversations {
                excludedConvIds.insert(c.id)
            }
        }
        guard !excludedConvIds.isEmpty || !excludedProjIds.isEmpty else { return }
        for cid in excludedConvIds {
            decisionInsights.removeValue(forKey: cid)
        }
        anomalyAlerts = anomalyAlerts.filter { _, alert in
            if let pid = alert.projectId, excludedProjIds.contains(pid) { return false }
            if let cid = alert.conversationId, excludedConvIds.contains(cid) { return false }
            return true
        }
        theaterBubbles = theaterBubbles.filter { wid, _ in
            !excludedConvIds.contains(where: { wid.hasPrefix($0 + ":") })
        }
        workerCheckIns = workerCheckIns.filter { wid, _ in
            !excludedConvIds.contains(where: { wid.hasPrefix($0 + ":") })
        }
        if !excludedConvIds.isEmpty {
            saveDiskCache()
        }
    }

    var isReadyAndActive: Bool {
        !isDemoMode && isOfficeModeEnabled && isEnabled && usageSummary.hasKey && !usageSummary.fuseTripped
    }

    private func cancelAllInFlightTasks() {
        serviceGeneration &+= 1
        chatGeneration &+= 1
        activeDecisionTask?.cancel()
        activeDecisionTask = nil
        activeSentinelTask?.cancel()
        activeSentinelTask = nil
        activeCheckInTask?.cancel()
        activeCheckInTask = nil
        activeWelcomeTask?.cancel()
        activeWelcomeTask = nil
        activeTheaterTask?.cancel()
        activeTheaterTask = nil
        activeChatTask?.cancel()
        activeChatTask = nil
        isDecisionInFlight = false
        inFlightDecisionHashes.removeAll()
        isSentinelInFlight = false
        isTheaterInFlight = false
        isWelcomeInFlight = false
        isTourLoading = false
        isChatLoading = false
        activeCheckInWorkerId = nil
        checkInNonce += 1
    }

    func setOfficeModeEnabled(_ enabled: Bool) {
        isOfficeModeEnabled = enabled
        if !enabled {
            cancelAllInFlightTasks()
            awayStartedAt = nil
            awayBaselineCounts.removeAll()
            lastSnapshot = nil
        }
    }

    /// Returns a human-readable preview of exactly which fields will be sent to the AI provider
    /// under the current privacy settings (used by the AI Secretary Settings tab).
    func previewPayloadSample() -> String {
        let includeSnippets = AppConfig.shared.aiIncludeMessageSnippets
        let includeLogs = AppConfig.shared.aiIncludeLogTail
        var fields = [
            "project (sanitized name; skipped if excluded by privacy rules)",
            "status, pose, waitingInput, harness, role, model, stepCount, usedPct, bgTaskCount, callingCodex",
            "weeklyQuotaRemainingPct (Antigravity, Codex — when available)",
            "remoteGPUStatus (online, workloadLabel, GPU/VRAM/CPU % — when configured)"
        ]
        if includeSnippets {
            fields.append("conversationTitle, goalTitle, assignedTask, codexTask, lastActivity, latestMessageSnippet & waitingReason (redacted)")
        }
        if includeLogs {
            fields.append("bgTaskTitle/status/logTail & remoteGPU activeProcesses (redacted)")
        }
        let header = L10n.t("当前允许发送字段：", "Fields currently permitted outbound:")
        return header + "\n• " + fields.joined(separator: "\n• ")
    }

    func refreshUsageSummary() {
        guard !isDemoMode, let client else { return }
        usageSummary = client.currentSummary()
    }

    @discardableResult
    func saveCustomApiKeyChecked(
        _ key: String,
        for provider: AIProviderPreset = AppConfig.shared.aiProvider,
        baseURL: String = AppConfig.shared.aiBaseURL
    ) -> Bool {
        guard !isDemoMode, let client else { return false }
        let ok = client.saveApiKey(key, for: provider, baseURL: baseURL)
        if ok { refreshUsageSummary() }
        return ok
    }

    func saveCustomApiKey(
        _ key: String,
        for provider: AIProviderPreset = AppConfig.shared.aiProvider,
        baseURL: String = AppConfig.shared.aiBaseURL
    ) {
        _ = saveCustomApiKeyChecked(key, for: provider, baseURL: baseURL)
    }

    func clearCustomApiKey(
        for provider: AIProviderPreset = AppConfig.shared.aiProvider,
        baseURL: String = AppConfig.shared.aiBaseURL
    ) {
        guard !isDemoMode, let client else { return }
        client.deleteApiKey(for: provider, baseURL: baseURL)
        refreshUsageSummary()
    }

    func hasStoredKey(
        for provider: AIProviderPreset = AppConfig.shared.aiProvider,
        baseURL: String = AppConfig.shared.aiBaseURL
    ) -> Bool {
        guard !isDemoMode, let client else { return false }
        return client.hasKeychainKey(for: provider, baseURL: baseURL)
    }

    func hasKeychainKey(
        for provider: AIProviderPreset = AppConfig.shared.aiProvider,
        baseURL: String = AppConfig.shared.aiBaseURL,
        allowSyncRead: Bool = false
    ) -> Bool {
        guard !isDemoMode, let client else { return false }
        return client.hasKeychainKey(for: provider, baseURL: baseURL, allowSyncRead: allowSyncRead)
    }

    func keySource(
        for provider: AIProviderPreset = AppConfig.shared.aiProvider,
        baseURL: String = AppConfig.shared.aiBaseURL
    ) -> AIKeySource {
        guard !isDemoMode, let client else { return .none }
        return client.keySource(for: provider, baseURL: baseURL)
    }

    func testConnection() async -> Result<String, Error> {
        guard !isDemoMode, let client else {
            return .failure(NSError(
                domain: AppConstants.subsystem,
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: L10n.t("演示模式不调用真实 AI 接口", "Demo mode never calls real AI APIs")]
            ))
        }
        let result = await client.testConnection()
        refreshUsageSummary()
        return result
    }

    // MARK: - Main Event Entrypoints

    func ingest(snapshot: IslandSnapshot, isHUDExpanded: Bool) {
        guard !isDemoMode else { return }
        self.lastSnapshot = snapshot
        refreshUsageSummary()
        syncSentinelLocalState(snapshot: snapshot)

        // Track HID idle passively in background before a user click resets mouse/keyboard idle timers.
        let hidIdleSec = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .mouseMoved)
        let keyIdleSec = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown)
        if min(hidIdleSec, keyIdleSec) >= 1800 && awayStartedAt == nil && isOfficeModeEnabled {
            markUserAwayStarted()
        }

        guard isReadyAndActive else { return }

        processDecisionInsightsIfNeeded(snapshot: snapshot)
        processAnomalySentinelIfNeeded(snapshot: snapshot)
        if isHUDExpanded {
            processTheaterBubblesIfNeeded(snapshot: snapshot)
        }
    }

    func setHUDExpanded(_ expanded: Bool, snapshot: IslandSnapshot?) {
        guard !isDemoMode, expanded, let snapshot else { return }
        self.lastSnapshot = snapshot
        refreshUsageSummary()
        guard isReadyAndActive else { return }

        if let started = awayStartedAt {
            let awayMin = Int(Date().timeIntervalSince(started) / 60.0)
            awayStartedAt = nil
            if awayMin >= 20 {
                triggerWelcomeBackBriefing(awayMinutes: awayMin, snapshot: snapshot)
            } else {
                awayBaselineCounts.removeAll()
            }
        }

        processTheaterBubblesIfNeeded(snapshot: snapshot)
    }

    func dismissWelcomeBriefing() {
        welcomeBriefing = nil
    }

    func dismissAnomalyAlert(id: String) {
        anomalyAlerts.removeValue(forKey: id)
        dismissedAlertKeys[id] = Date()
    }

    func clearChat() {
        chatGeneration &+= 1
        activeChatTask?.cancel()
        activeChatTask = nil
        isChatLoading = false
        chatTurns.removeAll()
    }

    // MARK: - 1. 拍板翻译官 (Decision & Unread Translator)

    private func processDecisionInsightsIfNeeded(snapshot: IslandSnapshot) {
        guard !isDecisionInFlight else { return }

        struct Candidate {
            let convId: String
            let projectName: String
            let title: String
            let rawText: String
            let isWaitingInput: Bool
            let waitingReason: String
            let hash: String
        }

        var candidates: [Candidate] = []
        var seenConvIds = Set<String>()
        for p in snapshot.projects {
            if PrivacyRedactor.isExcluded(projectName: p.name, projectId: p.id, workspacePath: p.workspacePath, privacyEnabled: privacyExcludePersonal) {
                continue
            }
            for c in p.conversations where (c.isUnread || c.isWaitingInput) {
                if seenConvIds.contains(c.id) { continue }
                let includeSnippets = AppConfig.shared.aiIncludeMessageSnippets
                let explicitWaitingReason = (includeSnippets && c.isWaitingInput) ? (c.needsInputReason ?? "").trimmingCharacters(in: .whitespacesAndNewlines) : ""
                let latestPost = includeSnippets ? (c.workers.first(where: { $0.isMain })?.latestPost ?? c.workers.first?.latestPost ?? "") : ""
                let telAct = includeSnippets ? (c.telemetry?.lastActivity ?? "") : ""
                let rawBody = includeSnippets
                    ? ([explicitWaitingReason, latestPost, telAct, c.preview].first(where: { !$0.isEmpty && $0 != c.title }) ?? c.preview)
                    : ""
                let langTag = L10n.isEnglish ? "en" : "zh"
                let statusTag = c.isWaitingInput ? "waiting_input" : (c.isRunning ? "running" : "unread")
                let sigSource = "\(langTag)|\(includeSnippets)|\(statusTag)|\(c.source.rawValue)|\(c.stepCount)|\(explicitWaitingReason)|\(latestPost)"
                let hash = shortHash(sigSource)

                if decisionInsights[c.id]?.inputHash == hash { continue }
                if inFlightDecisionHashes[c.id] == hash { continue }

                seenConvIds.insert(c.id)
                candidates.append(Candidate(
                    convId: c.id,
                    projectName: PrivacyRedactor.sanitize(p.name, maxChars: 40),
                    title: includeSnippets ? PrivacyRedactor.sanitize(c.title, maxChars: 60) : "\(c.source.shortCode) session (\(statusTag))",
                    rawText: includeSnippets ? PrivacyRedactor.sanitize(rawBody, maxChars: 280) : "status=\(statusTag), steps=\(c.stepCount)",
                    isWaitingInput: c.isWaitingInput,
                    waitingReason: includeSnippets ? PrivacyRedactor.sanitize(explicitWaitingReason, maxChars: 80) : "",
                    hash: hash
                ))
                if candidates.count >= 4 { break }
            }
            if candidates.count >= 4 { break }
        }

        guard !candidates.isEmpty else { return }

        isDecisionInFlight = true
        for cand in candidates {
            inFlightDecisionHashes[cand.convId] = cand.hash
        }

        var slotToCandidate: [String: Candidate] = [:]
        let payloadRows: [[String: Any]] = candidates.enumerated().map { idx, c in
            let slotId = "c\(idx)"
            slotToCandidate[slotId] = c
            return [
                "convId": slotId,
                "project": c.projectName,
                "title": c.title,
                "waitingInput": c.isWaitingInput,
                "waitingReason": c.waitingReason,
                "latestText": c.rawText
            ]
        }
        guard let payloadData = try? JSONSerialization.data(withJSONObject: payloadRows),
              let payloadJson = String(data: payloadData, encoding: .utf8) else {
            isDecisionInFlight = false
            inFlightDecisionHashes.removeAll()
            return
        }

        let sysPrompt = !L10n.isEnglish
            ? """
              你是 \(AppConfig.shared.buildingName) AI 秘书。请将多个工作对话的未读动态翻译给老板快速拍板。
              必须严格输出 JSON 对象：{"items":[{"convId":"...","category":"decision|error|done","summary":"不超过28字简体中文大白话，说清是卡住等你定什么、报什么错、还是完成了什么","quickReplies":["不超过12字的简短批复草稿，仅当category为decision或error且确实需要回复时提供1-2个，否则空数组"]}]}。
              严禁编造事实、严禁出现$费用、保留关键技术名词。
              """
            : """
              You are the \(AppConfig.shared.buildingName) floor secretary. Summarize unread coding-session updates so the developer can decide quickly.
              Respond strictly with JSON: {"items":[{"convId":"...","category":"decision|error|done","summary":"concise plain-English summary (<=16 words) explaining what is waiting, failed, or finished","quickReplies":["short draft reply (<=6 words), 1-2 items only if decision or error requires input, else empty array"]}]}.
              Never invent facts, never mention $ costs, keep key technical terms.
              """

        let expectedGen = serviceGeneration
        activeDecisionTask?.cancel()
        activeDecisionTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.serviceGeneration == expectedGen {
                    self.isDecisionInFlight = false
                    for cand in candidates {
                        self.inFlightDecisionHashes.removeValue(forKey: cand.convId)
                    }
                    self.activeDecisionTask = nil
                    self.refreshUsageSummary()
                }
            }
            guard !Task.isCancelled, self.serviceGeneration == expectedGen, self.isReadyAndActive, let client = self.client else { return }
            guard let res = await client.generateText(
                feature: "decision",
                systemInstruction: sysPrompt,
                prompt: !L10n.isEnglish ? "请解析以下对话动态：\n\(payloadJson)" : "Summarize these session updates:\n\(payloadJson)",
                jsonMode: true,
                maxOutputTokens: 512,
                temperature: 0.2
            ),
            !Task.isCancelled,
            self.serviceGeneration == expectedGen,
            self.isReadyAndActive,
            let root = parseJsonObject(res.text),
            let items = root["items"] as? [[String: Any]] else {
                return
            }

            let nowEpoch = Int(Date().timeIntervalSince1970)
            var updated = false
            for item in items {
                guard let slotId = item["convId"] as? String,
                      let cand = slotToCandidate[slotId],
                      let summary = (item["summary"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !summary.isEmpty else {
                    continue
                }
                let catRaw = ((item["category"] as? String) ?? "done").lowercased()
                let cat = ["decision", "error", "done"].contains(catRaw) ? catRaw : "done"
                let replies = ((item["quickReplies"] as? [String]) ?? [])
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                    .prefix(2)
                self.decisionInsights[cand.convId] = DecisionInsight(
                    convId: cand.convId,
                    inputHash: cand.hash,
                    category: cat,
                    summary: String(summary.prefix(L10n.isEnglish ? 110 : 40)),
                    quickReplies: Array(replies),
                    updatedEpoch: nowEpoch
                )
                updated = true
            }
            if updated {
                self.saveDiskCache()
            }
        }
    }

    // MARK: - 2. 离席归来接风简报 & 一键办公室简报

    private func registerAwayObservers() {
        sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.markUserAwayStarted()
            }
        }

        lockObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.screenIsLocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.markUserAwayStarted()
            }
        }

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                self?.handleUserReturnedIfAway()
            }
        }

        unlockObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.screenIsUnlocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                self?.handleUserReturnedIfAway()
            }
        }
    }

    private func markUserAwayStarted() {
        guard isOfficeModeEnabled, awayStartedAt == nil else { return }
        awayStartedAt = Date()
        var baseline: [String: (running: Int, unread: Int, steps: Int)] = [:]
        for p in lastSnapshot?.projects ?? [] {
            let stepsSum = p.conversations.reduce(0) { $0 + $1.stepCount }
            baseline[p.id] = (p.runningCount, p.unreadCount, stepsSum)
        }
        awayBaselineCounts = baseline
    }

    private func handleUserReturnedIfAway() {
        guard isOfficeModeEnabled else {
            awayStartedAt = nil
            awayBaselineCounts.removeAll()
            return
        }
        guard let started = awayStartedAt else { return }
        let awayMinutes = Int(Date().timeIntervalSince(started) / 60.0)
        awayStartedAt = nil
        guard awayMinutes >= 25, isReadyAndActive, let snap = lastSnapshot else {
            awayBaselineCounts.removeAll()
            return
        }
        triggerWelcomeBackBriefing(awayMinutes: awayMinutes, snapshot: snap)
    }

    func triggerManualTourBriefing(snapshot: IslandSnapshot?) {
        guard !isDemoMode, let snapshot else { return }
        guard isReadyAndActive else { return }
        isTourLoading = true
        triggerWelcomeBackBriefing(awayMinutes: 0, snapshot: snapshot, isManualTour: true)
    }

    private func triggerWelcomeBackBriefing(awayMinutes: Int, snapshot: IslandSnapshot, isManualTour: Bool = false) {
        guard !isWelcomeInFlight else {
            isTourLoading = false
            return
        }
        if !isManualTour && (Date().timeIntervalSince(lastWelcomeAt) < 1200 || Date() < welcomeFailureBackoffUntil) {
            return
        }
        isWelcomeInFlight = true

        let digest = buildSanitizedFloorDigest(snapshot: snapshot, includeDiff: !awayBaselineCounts.isEmpty)
        awayBaselineCounts.removeAll()

        let sysPrompt = !L10n.isEnglish
            ? """
              你是 \(AppConfig.shared.buildingName) AI 秘书。
              请根据提供的办公室快照，给老板做一次简短精干的口播汇总。
              严格输出 JSON：{"headline":"一句总览(<=26字)","bullets":["最多3条要点，每条<=28字，提到具体房间/有未读/远程GPU主机/容量偏高等真实情况"]}。
              严禁编造事实、严禁出现$费用、语气干练自然。
              """
            : """
              You are the \(AppConfig.shared.buildingName) floor secretary.
              Give the developer a crisp, grounded floor status briefing from the snapshot provided.
              Respond strictly with JSON: {"headline":"one-line overview (<=12 words)","bullets":["up to 3 concise bullets (<=16 words each) naming real rooms/unread items/GPU/high context"]}.
              Never invent facts, never mention $ costs, keep it crisp and natural.
              """
        let prefix = !L10n.isEnglish
            ? (isManualTour ? "老板点名要看【即时办公室简报】" : "老板刚离开电脑约 \(awayMinutes) 分钟回来，请做【离席接风简报】")
            : (isManualTour ? "The developer requested an immediate floor check-in." : "The developer just returned after ~\(awayMinutes) minutes away.")

        let expectedGen = serviceGeneration
        activeWelcomeTask?.cancel()
        activeWelcomeTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.serviceGeneration == expectedGen {
                    self.isWelcomeInFlight = false
                    self.isTourLoading = false
                    self.activeWelcomeTask = nil
                    self.refreshUsageSummary()
                }
            }
            guard !Task.isCancelled, self.serviceGeneration == expectedGen, self.isReadyAndActive, let client = self.client else { return }
            guard let res = await client.generateText(
                feature: "welcome_back",
                systemInstruction: sysPrompt,
                prompt: !L10n.isEnglish ? "\(prefix)。当前各部门状态：\n\(digest)" : "\(prefix) Current room states:\n\(digest)",
                jsonMode: true,
                maxOutputTokens: 320,
                temperature: 0.3
            ),
            !Task.isCancelled,
            self.serviceGeneration == expectedGen,
            self.isReadyAndActive,
            let root = parseJsonObject(res.text),
            let headline = (root["headline"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
            !headline.isEmpty else {
                // Short backoff after wake/Wi-Fi failure so retry works soon instead of locking out for 20 min.
                self.welcomeFailureBackoffUntil = Date().addingTimeInterval(60.0)
                return
            }
            self.lastWelcomeAt = Date()
            self.welcomeFailureBackoffUntil = .distantPast
            let bullets = ((root["bullets"] as? [String]) ?? [])
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .prefix(3)
            self.welcomeBriefing = WelcomeBriefing(
                awayMinutes: awayMinutes,
                headline: headline,
                bullets: Array(bullets),
                generatedEpoch: Int(Date().timeIntervalSince1970)
            )
        }
    }

    // MARK: - 3. 暗雷雷达 / 烧钱防呆哨兵

    private func syncSentinelLocalState(snapshot: IslandSnapshot) {
        if !isEnabled {
            runningSince.removeAll()
            stepBaseline.removeAll()
            desktopIdleVramSince = nil
            sentinelCycleTokens.removeAll()
            anomalyAlerts = [:]
            return
        }

        let now = Date()

        // Track running conversations + desktop idle high-VRAM state locally (0 tokens)
        var activeConvIds = Set<String>()
        for p in snapshot.projects {
            if PrivacyRedactor.isExcluded(projectName: p.name, projectId: p.id, workspacePath: p.workspacePath, privacyEnabled: privacyExcludePersonal) {
                continue
            }
            for c in p.conversations {
                let alertKey = "sentinel::\(c.id)"
                if c.isRunning {
                    activeConvIds.insert(c.id)
                    if runningSince[c.id] == nil {
                        runningSince[c.id] = now
                        stepBaseline[c.id] = (c.stepCount, now)
                        sentinelCycleCounter &+= 1
                        sentinelCycleTokens[alertKey] = sentinelCycleCounter
                    }
                } else {
                    runningSince.removeValue(forKey: c.id)
                    stepBaseline.removeValue(forKey: c.id)
                    sentinelCycleTokens.removeValue(forKey: alertKey)
                    anomalyAlerts.removeValue(forKey: alertKey)
                }
            }
        }
        for key in Array(runningSince.keys) where !activeConvIds.contains(key) {
            runningSince.removeValue(forKey: key)
            stepBaseline.removeValue(forKey: key)
            sentinelCycleTokens.removeValue(forKey: "sentinel::\(key)")
        }
        for key in Array(anomalyAlerts.keys) where key.hasPrefix("sentinel::") && key != "sentinel::desktop" {
            let convId = String(key.dropFirst("sentinel::".count))
            if !activeConvIds.contains(convId) {
                anomalyAlerts.removeValue(forKey: key)
                sentinelCycleTokens.removeValue(forKey: key)
            }
        }

        if let desk = snapshot.desktop, desk.online, desk.vramUsedGb >= 4.0, desk.gpuUtilPct < 2.0 {
            if desktopIdleVramSince == nil {
                desktopIdleVramSince = now
                sentinelCycleCounter &+= 1
                sentinelCycleTokens["sentinel::desktop"] = sentinelCycleCounter
            }
        } else {
            desktopIdleVramSince = nil
            sentinelCycleTokens.removeValue(forKey: "sentinel::desktop")
            anomalyAlerts.removeValue(forKey: "sentinel::desktop")
        }

        if desktopIdleVramSince == nil && lastSentinelCheckedAt.count > 40 {
            lastSentinelCheckedAt = lastSentinelCheckedAt.filter { now.timeIntervalSince($0.value) < 7200 }
        }
        if dismissedAlertKeys.count > 40 {
            dismissedAlertKeys = dismissedAlertKeys.filter { now.timeIntervalSince($0.value) < 7200 }
        }
    }

    private func processAnomalySentinelIfNeeded(snapshot: IslandSnapshot) {
        guard !isSentinelInFlight else { return }
        let now = Date()

        // Look for first suspicious conversation or desktop idle-VRAM anomaly
        let errorCues = ["traceback", "error:", "exception", "connection refused", "timed out", "retry", "fatal"]
        for p in snapshot.projects {
            if PrivacyRedactor.isExcluded(projectName: p.name, projectId: p.id, workspacePath: p.workspacePath, privacyEnabled: privacyExcludePersonal) {
                continue
            }
            for c in p.conversations where c.isRunning {
                let alertKey = "sentinel::\(c.id)"
                if let dismissed = dismissedAlertKeys[alertKey], now.timeIntervalSince(dismissed) < 1800 { continue }
                if let lastChk = lastSentinelCheckedAt[alertKey], now.timeIntervalSince(lastChk) < 1200 { continue }
                guard let started = runningSince[c.id],
                      let cycleToken = sentinelCycleTokens[alertKey],
                      now.timeIntervalSince(started) >= 900 else { continue }

                let baseSteps = stepBaseline[c.id]?.steps ?? c.stepCount
                let stepJump = c.stepCount - baseSteps
                let bgLogs = (c.telemetry?.backgroundTasks ?? [])
                    .filter { $0.status == "running" || $0.status == "active" }
                    .map { "\($0.title): \($0.logTail)" }
                    .joined(separator: "\n")
                let lowLogs = bgLogs.lowercased()
                let hasErrorCue = errorCues.contains(where: { lowLogs.contains($0) })

                if stepJump >= 25 || hasErrorCue {
                    lastSentinelCheckedAt[alertKey] = now
                    stepBaseline[c.id] = (c.stepCount, now)
                    let includeSnippets = AppConfig.shared.aiIncludeMessageSnippets
                    let includeLogs = AppConfig.shared.aiIncludeLogTail
                    var evParts = ["已持续运行 \(Int(now.timeIntervalSince(started)/60)) 分钟，新增步数 +\(stepJump)，命中错误关键词=\(hasErrorCue)。"]
                    if includeSnippets {
                        evParts.append("最近活动：\(PrivacyRedactor.sanitize(c.telemetry?.lastActivity ?? c.preview, maxChars: 180))。")
                    }
                    if includeLogs {
                        evParts.append("后台日志尾：\n\(PrivacyRedactor.sanitize(bgLogs, maxChars: 500))")
                    }
                    runSentinelCheck(
                        alertKey: alertKey,
                        projectId: p.id,
                        projectName: p.name,
                        convId: c.id,
                        title: includeSnippets ? c.title : "\(c.source.shortCode) session",
                        evidence: evParts.joined(separator: " "),
                        expectedCycleToken: cycleToken
                    )
                    return
                }
            }
        }

        if let idleSince = desktopIdleVramSince,
           let cycleToken = sentinelCycleTokens["sentinel::desktop"],
           now.timeIntervalSince(idleSince) >= 600,
           let desk = snapshot.desktop {
            let alertKey = "sentinel::desktop"
            let canCheck = (lastSentinelCheckedAt[alertKey].map { now.timeIntervalSince($0) >= 1200 } ?? true)
                && (dismissedAlertKeys[alertKey].map { now.timeIntervalSince($0) >= 1800 } ?? true)
            if canCheck {
                lastSentinelCheckedAt[alertKey] = now
                let procNote = AppConfig.shared.aiIncludeLogTail
                    ? (L10n.isEnglish
                        ? ", active processes: \(PrivacyRedactor.sanitize(desk.activeProcesses.joined(separator: ", "), maxChars: 160))"
                        : "，活跃进程：\(PrivacyRedactor.sanitize(desk.activeProcesses.joined(separator: ", "), maxChars: 160))")
                    : ""
                runSentinelCheck(
                    alertKey: alertKey,
                    projectId: nil,
                    projectName: L10n.t("远程 GPU 主机", "Remote GPU Host"),
                    convId: nil,
                    title: L10n.t("远程 GPU 疑似显存占位空转", "Remote GPU VRAM appears idle"),
                    evidence: L10n.isEnglish
                        ? String(format: "VRAM held at %.1f/%.0f GB while GPU utilization stayed %.1f%% for over %d min%@", desk.vramUsedGb, desk.vramTotalGb, desk.gpuUtilPct, Int(now.timeIntervalSince(idleSince)/60), procNote)
                        : String(format: "显存持续占用 %.1f/%.0f GB 但 GPU 利用率仅 %.1f%% 已超过 %d 分钟%@", desk.vramUsedGb, desk.vramTotalGb, desk.gpuUtilPct, Int(now.timeIntervalSince(idleSince)/60), procNote),
                    expectedCycleToken: cycleToken
                )
            }
        }
    }

    private func runSentinelCheck(
        alertKey: String,
        projectId: String?,
        projectName: String,
        convId: String?,
        title: String,
        evidence: String,
        expectedCycleToken: UInt64
    ) {
        isSentinelInFlight = true
        let expectedGen = serviceGeneration
        let sysPrompt = L10n.isEnglish ? """
        You are the \(AppConfig.shared.buildingName) anomaly sentinel. Decide whether the reported long-running session or idle VRAM occupancy indicates a real hang, error loop, or wasted GPU.
        Output strict JSON only: {"isAnomaly":true or false,"diagnosis":"If true, 1 concise sentence (<=18 words) with cause & suggested action; else empty string"}.
        Do not flag normal long builds or training runs.
        """ : """
        你是 \(AppConfig.shared.buildingName) 防呆哨兵。判断给定的长时间运行/显存占位迹象是否属于真实卡死、反复报错或空转浪费资源。
        严格输出 JSON：{"isAnomaly":true或false,"diagnosis":"若为true给一句<=26字提醒原因和建议动作；否则留空"}。
        正常长编译、长训练推进不应误报。
        """

        activeSentinelTask?.cancel()
        activeSentinelTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.serviceGeneration == expectedGen {
                    self.isSentinelInFlight = false
                    self.activeSentinelTask = nil
                    self.refreshUsageSummary()
                }
            }
            guard !Task.isCancelled,
                  self.serviceGeneration == expectedGen,
                  self.isReadyAndActive,
                  self.sentinelCycleTokens[alertKey] == expectedCycleToken,
                  self.dismissedAlertKeys[alertKey].map({ Date().timeIntervalSince($0) >= 1800 }) ?? true,
                  let client = self.client else { return }
            guard let res = await client.generateText(
                feature: "sentinel",
                systemInstruction: sysPrompt,
                prompt: "项目：\(PrivacyRedactor.sanitize(projectName, maxChars: 40))\n对象：\(PrivacyRedactor.sanitize(title, maxChars: 60))\n现场证据：\n\(evidence)",
                jsonMode: true,
                maxOutputTokens: 160,
                temperature: 0.1
            ),
            !Task.isCancelled,
            self.serviceGeneration == expectedGen,
            self.isReadyAndActive,
            self.sentinelCycleTokens[alertKey] == expectedCycleToken,
            let root = parseJsonObject(res.text),
            let isAnomaly = root["isAnomaly"] as? Bool else {
                return
            }

            if !isAnomaly {
                self.anomalyAlerts.removeValue(forKey: alertKey)
                return
            }

            if let dismissed = self.dismissedAlertKeys[alertKey], Date().timeIntervalSince(dismissed) < 1800 {
                return
            }

            guard let diag = (root["diagnosis"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !diag.isEmpty else {
                return
            }

            self.anomalyAlerts[alertKey] = AnomalyAlert(
                id: alertKey,
                projectId: projectId,
                projectName: projectName,
                conversationId: convId,
                title: title,
                diagnosis: String(diag.prefix(L10n.isEnglish ? 110 : 40)),
                detectedEpoch: Int(Date().timeIntervalSince1970)
            )
        }
    }

    // MARK: - 4. 像素办公室剧场

    private func processTheaterBubblesIfNeeded(snapshot: IslandSnapshot) {
        guard !isTheaterInFlight else { return }

        struct Target {
            let id: String
            let label: String
            let stateDesc: String
        }

        let includeSnippets = AppConfig.shared.aiIncludeMessageSnippets
        var targets: [Target] = []
        for p in snapshot.projects {
            if PrivacyRedactor.isExcluded(projectName: p.name, projectId: p.id, workspacePath: p.workspacePath, privacyEnabled: privacyExcludePersonal) {
                continue
            }
            for c in p.conversations {
                for w in c.workers where (
                    w.status == "working" || w.status == "unread" || w.status == "waiting" || w.isWaitingInput || w.callingCodex ||
                    (!(w.telemetry?.compacted ?? false) && (w.telemetry?.alertLevel == "warn" || w.telemetry?.alertLevel == "danger"))
                ) {
                    let safeProject = PrivacyRedactor.sanitize(p.name, maxChars: 40)
                    let safeRole = PrivacyRedactor.sanitize(w.role, maxChars: 40)
                    let desc: String
                    if includeSnippets {
                        let safeTitle = PrivacyRedactor.sanitize(c.title, maxChars: 60)
                        let post = PrivacyRedactor.sanitize(w.latestPost, maxChars: 80)
                        desc = "\(safeProject) · \(safeTitle) | 角色:\(safeRole) | 动作:\(Formatters.poseLabel(w.actionPose)) | Codex:\(w.callingCodex) | 近况:\(post)"
                    } else {
                        let alertTag = (w.telemetry?.compacted ?? false) ? "ok" : (w.telemetry?.alertLevel ?? "ok")
                        desc = "\(safeProject) [\(c.source.shortCode)] | 角色:\(safeRole) | 动作:\(Formatters.poseLabel(w.actionPose)) | Codex:\(w.callingCodex) | 水位:\(alertTag) | 步数:\(w.stepCount)"
                    }
                    targets.append(Target(id: w.id, label: "\(safeProject)-\(safeRole)", stateDesc: desc))
                    if targets.count >= 8 { break }
                }
                if targets.count >= 8 { break }
            }
            if targets.count >= 8 { break }
        }

        if let desk = snapshot.desktop, desk.online {
            let safeWorkload = PrivacyRedactor.sanitize(desk.workloadLabel, maxChars: 80)
            let dDesc = String(format: "远程 GPU 主机 | %@ | GPU %.0f%% VRAM %.1f/%.0fG", safeWorkload, desk.gpuUtilPct, desk.vramUsedGb, desk.vramTotalGb)
            targets.append(Target(id: "desktop", label: "远程 GPU 主机", stateDesc: dDesc))
        }

        guard !targets.isEmpty else {
            if !theaterBubbles.isEmpty { theaterBubbles = [:] }
            return
        }

        let langTag = L10n.isEnglish ? "en" : "zh"
        let sig = "\(langTag)|\(includeSnippets ? 1 : 0)|" + targets.map { "\($0.id):\($0.stateDesc)" }.joined(separator: "|")
        let elapsed = Date().timeIntervalSince(lastTheaterAt)
        let shouldRun = (theaterBubbles.isEmpty && elapsed >= 15)
            || elapsed >= 720
            || (sig != lastTheaterWorkerSignature && elapsed >= 90)
        guard shouldRun else { return }

        isTheaterInFlight = true
        lastTheaterAt = Date()
        lastTheaterWorkerSignature = sig

        var slotToTargetId: [String: String] = [:]
        let rows: [[String: String]] = targets.enumerated().map { idx, t in
            let slotId = (t.id == "desktop") ? "desktop" : "w\(idx)"
            slotToTargetId[slotId] = t.id
            return ["id": slotId, "desc": t.stateDesc]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: rows),
              let jsonStr = String(data: data, encoding: .utf8) else {
            isTheaterInFlight = false
            return
        }

        let sysPrompt = !L10n.isEnglish
            ? """
              你正在给像素办公室里的员工头顶生成超短实时吐槽/工作气泡。
              严格输出 JSON：{"bubbles":{"传入的id":"不超过12字(含中文)的可爱/接地气真实工作气泡"}}。
              必须紧扣传入的真实数字或动作（如容量偏高提示/compact、报错求助、GPU算力运行、Codex协同），禁止瞎编不存在的数据，禁止出现$金额。
              """
            : """
              Write ultra-short, grounded speech bubbles for pixel-office workers based strictly on their real status.
              Respond strictly with JSON: {"bubbles":{"input_id":"<=5 crisp English words reflecting the real task or alert"}}.
              Never invent facts or mention $ costs.
              """

        let expectedGen = serviceGeneration
        activeTheaterTask?.cancel()
        activeTheaterTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.serviceGeneration == expectedGen {
                    self.isTheaterInFlight = false
                    self.activeTheaterTask = nil
                    self.refreshUsageSummary()
                }
            }
            guard !Task.isCancelled, self.serviceGeneration == expectedGen, self.isReadyAndActive, let client = self.client else { return }
            guard let res = await client.generateText(
                feature: "theater",
                systemInstruction: sysPrompt,
                prompt: !L10n.isEnglish ? "请为以下在线工位和设备各写一条像素气泡：\n\(jsonStr)" : "Write a short bubble for each active desk:\n\(jsonStr)",
                jsonMode: true,
                maxOutputTokens: 320,
                temperature: 0.65
            ),
            !Task.isCancelled,
            self.serviceGeneration == expectedGen,
            self.isReadyAndActive,
            let root = parseJsonObject(res.text),
            let rawBubbles = root["bubbles"] as? [String: String] else {
                return
            }

            var cleaned: [String: String] = [:]
            for (slotId, v) in rawBubbles {
                guard let realId = slotToTargetId[slotId] else { continue }
                let s = v.trimmingCharacters(in: .whitespacesAndNewlines)
                if !s.isEmpty {
                    cleaned[realId] = String(s.prefix(L10n.isEnglish ? 40 : 16))
                }
            }
            self.theaterBubbles = cleaned
        }
    }

    // MARK: - 5. 秘书直聊一行输入框

    func askSecretary(question: String, snapshot: IslandSnapshot?) {
        let q = PrivacyRedactor.sanitize(question, maxChars: 240)
        guard !q.isEmpty else { return }

        chatTurns.append(SecretaryChatTurn(id: UUID(), isUser: true, text: q, timestamp: Date()))
        if chatTurns.count > 16 {
            chatTurns.removeFirst(chatTurns.count - 16)
        }

        guard !isDemoMode, isOfficeModeEnabled, isEnabled else {
            chatTurns.append(SecretaryChatTurn(id: UUID(), isUser: false, text: L10n.t("AI 秘书增强当前已关闭，可在设置中开启后向我提问。", "Optional AI Secretary is off. Enable it in Settings to ask questions."), timestamp: Date()))
            return
        }
        refreshUsageSummary()
        guard usageSummary.hasKey else {
            chatTurns.append(SecretaryChatTurn(id: UUID(), isUser: false, text: L10n.t("当前 AI 秘书接口尚未配置完成，请先在设置中选择接口（或本地 Ollama）并填写密钥后再试。", "AI Secretary provider is not configured yet. Choose a provider (or local Ollama) in Settings first."), timestamp: Date()))
            return
        }
        guard !usageSummary.fuseTripped else {
            chatTurns.append(SecretaryChatTurn(id: UUID(), isUser: false, text: L10n.t("今天/本月 AI 秘书安全熔断已触发，当前仅提供纯本地监测。", "Daily/monthly AI safety cap reached. Running in local-only mode."), timestamp: Date()))
            return
        }

        // Capture recent prior conversation turns (excluding the turn just appended) for multi-turn follow-ups.
        let priorTurns = chatTurns.dropLast().suffix(6).map { turn in
            let speaker = turn.isUser ? L10n.t("老板", "User") : L10n.t("秘书", "Assistant")
            return "\(speaker): \(PrivacyRedactor.sanitize(turn.text, maxChars: 160))"
        }
        let historyBlock = priorTurns.isEmpty
            ? ""
            : (L10n.isEnglish ? "[Recent Conversation]\n\(priorTurns.joined(separator: "\n"))\n\n" : "【近期对话】\n\(priorTurns.joined(separator: "\n"))\n\n")

        isChatLoading = true
        let digest = snapshot.map { buildSanitizedFloorDigest(snapshot: $0, includeDiff: false) } ?? L10n.t("暂无办公室快照。", "No workspace snapshot yet.")
        let sysPrompt = L10n.isEnglish ? """
        You are the \(AppConfig.shared.buildingName) AI Secretary. The user is asking about current workspace status from the macOS HUD.
        Answer strictly from the provided redacted snapshot in 2-4 concise English sentences, citing specific rooms, sessions, VRAM, or quota numbers. If something is missing, say you don't know. Never fabricate details or mention dollar costs.
        """ : """
        你是 \(AppConfig.shared.buildingName) AI 秘书。老板在桌面悬浮岛直接向你打字问询当前办公室状态。
        请严格依据下面提供的【实时办公室快照】回答，用 2-4 句自然简明中文作答，指出具体房间、对话、显存或额度数字；快照里没有的明确说明不知道，严禁编造，严禁输出 $ 美元开销数字。
        """

        let expectedGen = serviceGeneration
        chatGeneration &+= 1
        let expectedChatGen = chatGeneration
        activeChatTask?.cancel()
        activeChatTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.serviceGeneration == expectedGen && self.chatGeneration == expectedChatGen {
                    self.isChatLoading = false
                    self.activeChatTask = nil
                    self.refreshUsageSummary()
                }
            }
            guard !Task.isCancelled, self.serviceGeneration == expectedGen, self.chatGeneration == expectedChatGen, self.isEnabled, let client = self.client else { return }
            let maybeRes = await client.generateText(
                feature: "chat",
                systemInstruction: sysPrompt,
                prompt: L10n.isEnglish ? "[Snapshot]\n\(digest)\n\n\(historyBlock)[Question]\n\(q)" : "【实时全楼快照】\n\(digest)\n\n\(historyBlock)【老板提问】\n\(q)",
                jsonMode: false,
                maxOutputTokens: 320,
                temperature: 0.3
            )
            guard !Task.isCancelled, self.serviceGeneration == expectedGen, self.chatGeneration == expectedChatGen, self.isEnabled else { return }
            if let res = maybeRes {
                self.chatTurns.append(SecretaryChatTurn(id: UUID(), isUser: false, text: res.text, timestamp: Date()))
            } else {
                self.refreshUsageSummary()
                let err = self.usageSummary.lastError
                let msg = err.isEmpty
                    ? L10n.t("刚才网络开小差了，请稍后再问。", "Network request failed. Please try again.")
                    : L10n.t("请求未能完成（\(err)）。", "Request failed (\(err)).")
                self.chatTurns.append(SecretaryChatTurn(id: UUID(), isUser: false, text: msg, timestamp: Date()))
            }
            if self.chatTurns.count > 16 {
                self.chatTurns.removeFirst(self.chatTurns.count - 16)
            }
        }
    }

    // MARK: - 6. 点击小人 -> 秘书跑去询问 (On-Demand Worker Check-In)

    func cancelActiveCheckIn() {
        checkInNonce += 1
        activeCheckInTask?.cancel()
        activeCheckInTask = nil
        activeCheckInWorkerId = nil
    }

    func inquireWorker(worker: WorkerItem, conversation: ConversationItem, projectName: String) {
        cancelActiveCheckIn()

        func emitBubble(_ text: String) {
            checkInNonce += 1
            latestCheckInReplyEvent = CheckInReplyEvent(nonce: checkInNonce, workerId: worker.id, bubbleText: text)
        }

        guard !isDemoMode else {
            emitBubble(L10n.t("演示模式不调用真实 AI 接口", "Demo mode never calls real AI APIs"))
            return
        }
        refreshUsageSummary()

        guard isEnabled else {
            emitBubble(L10n.t("AI 秘书暂未开启", "AI Secretary is off"))
            return
        }
        guard usageSummary.hasKey else {
            emitBubble(L10n.t("暂未检测到 API 密钥", "No API key set"))
            return
        }
        guard !usageSummary.fuseTripped else {
            emitBubble(L10n.t("今日额度已达熔断上限", "Daily cap reached"))
            return
        }
        let matchedProject = lastSnapshot?.projects.first(where: { $0.conversations.contains(where: { $0.id == conversation.id }) })
        let resolvedWorkspacePath = (conversation.workspacePath?.isEmpty == false ? conversation.workspacePath : nil)
            ?? matchedProject?.workspacePath ?? ""
        let resolvedProjectId = matchedProject?.id ?? "name:\(projectName.lowercased())"
        if PrivacyRedactor.isExcluded(
            projectName: projectName,
            projectId: resolvedProjectId,
            workspacePath: resolvedWorkspacePath,
            privacyEnabled: privacyExcludePersonal
        ) {
            emitBubble(L10n.t("隐私项目已隔离", "Private project excluded"))
            return
        }

        checkInNonce += 1
        let myNonce = checkInNonce
        let workerId = worker.id
        let workerRole = worker.isMain ? L10n.t("主对话", "Main") : worker.role
        activeCheckInWorkerId = workerId

        let includeSnippets = AppConfig.shared.aiIncludeMessageSnippets
        let includeLogs = AppConfig.shared.aiIncludeLogTail
        let safeProject = PrivacyRedactor.sanitize(projectName, maxChars: 40)
        let safeConvTitle = includeSnippets ? PrivacyRedactor.sanitize(conversation.title, maxChars: 60) : "\(worker.source.shortCode) session"
        let safeGoal = includeSnippets ? PrivacyRedactor.sanitize(conversation.goalTitle, maxChars: 70) : ""
        let safeRole = PrivacyRedactor.sanitize(workerRole, maxChars: 40)
        let safeTask = includeSnippets ? PrivacyRedactor.sanitize(worker.assignedTask, maxChars: 140) : ""
        let safePost = includeSnippets ? PrivacyRedactor.sanitize(worker.latestPost, maxChars: 160) : ""
        let safeTelActivity = includeSnippets ? PrivacyRedactor.sanitize(conversation.telemetry?.lastActivity ?? "", maxChars: 140) : ""
        let safePreview = includeSnippets ? PrivacyRedactor.sanitize(conversation.preview, maxChars: 140) : ""
        let safeCodexTask = includeSnippets ? PrivacyRedactor.sanitize(worker.codexTask, maxChars: 90) : ""
        let safeWaitReason = includeSnippets ? PrivacyRedactor.sanitize(worker.waitingInputReason, maxChars: 80) : ""

        let bgDesc: String
        if includeLogs {
            bgDesc = (conversation.telemetry?.backgroundTasks ?? []).prefix(2).map { t in
                let log = PrivacyRedactor.sanitize(t.logTail, maxChars: 70)
                let safeTaskStatus = PrivacyRedactor.sanitize(t.status, maxChars: 24)
                return "\(PrivacyRedactor.sanitize(t.title, maxChars: 45))(\(safeTaskStatus)) \(log)"
            }.joined(separator: "；")
        } else {
            let count = (conversation.telemetry?.backgroundTasks ?? []).count
            bgDesc = count > 0 ? "\(count) background tasks" : ""
        }

        let safeModel = PrivacyRedactor.sanitize(worker.model, maxChars: 40)
        let safeStatus = PrivacyRedactor.sanitize(worker.status, maxChars: 24)
        let stateDesc = [
            "部门:\(safeProject)",
            "小组对话:\(safeConvTitle)",
            safeGoal.isEmpty ? "" : "团队目标:\(safeGoal)",
            "员工角色:\(safeRole)",
            "模型:\(safeModel)",
            "状态:\(safeStatus) · 动作:\(Formatters.poseLabel(worker.actionPose))",
            "步数:\(worker.stepCount)",
            worker.isWaitingInput ? (safeWaitReason.isEmpty ? "需要老板回复:是" : "需要老板回复:\(safeWaitReason)") : "",
            worker.callingCodex ? (safeCodexTask.isEmpty ? "正在调用Codex:是" : "正在调用Codex:\(safeCodexTask)") : "",
            safeTask.isEmpty ? "" : "当前分工:\(safeTask)",
            safePost.isEmpty ? "" : "最近工位动态:\(safePost)",
            safeTelActivity.isEmpty ? "" : "上下文活动:\(safeTelActivity)",
            safePreview.isEmpty ? "" : "对话摘要:\(safePreview)",
            bgDesc.isEmpty ? "" : "后台任务:\(bgDesc)"
        ].filter { !$0.isEmpty }.joined(separator: "\n")

        let expectedGen = serviceGeneration
        activeCheckInTask?.cancel()
        activeCheckInTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.checkInNonce == myNonce {
                    self.activeCheckInWorkerId = nil
                    self.activeCheckInTask = nil
                }
                self.refreshUsageSummary()
            }
            guard !Task.isCancelled,
                  self.serviceGeneration == expectedGen,
                  self.checkInNonce == myNonce,
                  self.isEnabled,
                  !self.isDemoMode,
                  let client = self.client else {
                return
            }

            // Privacy-first: send ONLY sanitized structured status summary (never raw transcript logs)
            let sysPrompt = L10n.isEnglish ? """
            You are the worker "\(safeRole)" inside the \(AppConfig.shared.buildingName) pixel office. The secretary just walked over for a quick status check.
            Answer strictly from the provided redacted status summary. Never fabricate facts or mention dollar costs.
            Output strict JSON only:
            {"bubble":"5 to 12 word casual first-person status line without quotes","role":"1 short sentence summarizing current responsibility","progress":"1 to 2 concise sentences describing latest progress or blockers"}
            """ : """
            你是 \(AppConfig.shared.buildingName) 像素办公室里的这位员工「\(safeRole)」，AI 秘书刚刚走到你工位旁问你「老板问你在忙啥呢？」。
            请严格依据提供的脱敏工位状态回答，严禁编造不存在的操作或出现 $ 金额。
            严格输出 JSON：
            {"bubble":"10到22字的第一人称接地气口语汇报，适合头顶像素气泡，不带引号","role":"1句话大白话概括自己当前分工","progress":"1到2句话大白话汇报最新进展与卡点（若已空闲或完工，如实说明上次完成了什么）"}
            """

            let prompt = L10n.isEnglish ? "[Redacted Status]\n\(stateDesc)" : "【脱敏工位档案】\n\(stateDesc)"

            let res = await client.generateText(
                feature: "checkin",
                systemInstruction: sysPrompt,
                prompt: prompt,
                jsonMode: true,
                maxOutputTokens: 260,
                temperature: 0.55
            )
            guard !Task.isCancelled,
                  self.serviceGeneration == expectedGen,
                  self.checkInNonce == myNonce,
                  self.isEnabled,
                  !self.isDemoMode else {
                return
            }
            guard let res, let obj = parseJsonObject(res.text) else {
                self.latestCheckInReplyEvent = CheckInReplyEvent(
                    nonce: myNonce,
                    workerId: workerId,
                    bubbleText: L10n.t("刚走神了，麻烦再问我一次", "Missed that — please try again")
                )
                return
            }

            var bubble = (obj["bubble"] as? String ?? "")
                .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"“”'「」")))
            if bubble.isEmpty {
                bubble = L10n.t("正在手头工位处理这条线～", "Working on this thread at my desk")
            }
            let maxBubbleChars = L10n.isEnglish ? 72 : 24
            if bubble.count > maxBubbleChars {
                bubble = String(bubble.prefix(maxBubbleChars - 1)) + "…"
            }

            var roleSummary = (obj["role"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if roleSummary.count > 70 { roleSummary = String(roleSummary.prefix(69)) + "…" }

            var progressDetail = (obj["progress"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if progressDetail.count > 140 { progressDetail = String(progressDetail.prefix(139)) + "…" }

            let report = WorkerCheckInReport(
                workerId: workerId,
                bubbleReply: bubble,
                roleSummary: roleSummary,
                progressDetail: progressDetail,
                updatedEpoch: Int(Date().timeIntervalSince1970)
            )
            self.workerCheckIns[workerId] = report
            if self.workerCheckIns.count > 40 {
                let kept = self.workerCheckIns.sorted { $0.value.updatedEpoch > $1.value.updatedEpoch }.prefix(40)
                self.workerCheckIns = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
            }
            self.latestCheckInReplyEvent = CheckInReplyEvent(
                nonce: myNonce,
                workerId: workerId,
                bubbleText: bubble
            )
        }
    }

    // MARK: - Snapshot Digest & Cache Helpers

    private func buildSanitizedFloorDigest(snapshot: IslandSnapshot, includeDiff: Bool) -> String {
        var lines: [String] = []
        let visibleProjects = snapshot.projects.filter {
            !PrivacyRedactor.isExcluded(
                projectName: $0.name,
                projectId: $0.id,
                workspacePath: $0.workspacePath,
                privacyEnabled: privacyExcludePersonal
            )
        }
        let visRunning = visibleProjects.reduce(0) { $0 + $1.runningCount }
        let visUnread = visibleProjects.reduce(0) { $0 + $1.unreadCount }
        let visNeedsInput = visibleProjects.reduce(0) { acc, p in
            acc + p.conversations.filter(\.isWaitingInput).count
        }
        let visCodex = visibleProjects.reduce(0) { acc, p in
            acc + p.conversations.filter { ($0.telemetry?.codexActive == true) || $0.workers.contains(where: \.callingCodex) }.count
        }
        let visBg = visibleProjects.reduce(0) { acc, p in
            acc + p.conversations.reduce(0) { $0 + ($1.telemetry?.activeBgCount ?? 0) }
        }
        lines.append("总览：\(visibleProjects.count)个部门，\(visRunning)个运行中，\(visUnread)个未读，\(visNeedsInput)个待回复，\(visCodex)个Codex协同，\(visBg)个后台任务。")

        if let q = snapshot.quota {
            let agy = q.agyWeeklyRemainingPct.map { String(format: "%.1f%%", $0) } ?? "未知"
            let cdx = q.codexWeeklyRemainingPct.map { String(format: "%.1f%%", $0) } ?? "未知"
            lines.append("周额度：Antigravity剩余\(agy)，Codex剩余\(cdx)。")
        }

        if let d = snapshot.desktop {
            if d.online {
                let safeWorkload = PrivacyRedactor.sanitize(d.workloadLabel, maxChars: 80)
                let procNote = AppConfig.shared.aiIncludeLogTail
                    ? "，进程：\(PrivacyRedactor.sanitize(d.activeProcesses.joined(separator: ","), maxChars: 160))"
                    : ""
                lines.append(String(format: "远程 GPU 主机：在线·%@，GPU %.1f%%，显存 %.1f/%.0fGB，CPU %.1f%%%@", safeWorkload, d.gpuUtilPct, d.vramUsedGb, d.vramTotalGb, d.cpuUtilPct, procNote))
            } else {
                lines.append("远程 GPU 主机：离线或休眠。")
            }
        }

        for p in visibleProjects.prefix(8) {
            var diffNote = ""
            if includeDiff, let base = awayBaselineCounts[p.id] {
                let curSteps = p.conversations.reduce(0) { $0 + $1.stepCount }
                let dStep = curSteps - base.steps
                if dStep > 0 || p.unreadCount != base.unread || p.runningCount != base.running {
                    diffNote = "（离席期间步数+\(max(0, dStep))，未读\(base.unread)->\(p.unreadCount)）"
                }
            }
            let topConvs = p.conversations.prefix(3).map { c -> String in
                var tags: [String] = []
                if c.isWaitingInput { tags.append("待回复") }
                if c.isRunning { tags.append("运行中") }
                if c.isUnread { tags.append("未读") }
                if let t = c.telemetry, !t.compacted, t.alertLevel != "ok" {
                    tags.append("上下文\(Int(t.usedTokens/1000))K")
                }
                let stStr = tags.isEmpty ? "空闲" : tags.joined(separator: "/")
                if AppConfig.shared.aiIncludeMessageSnippets {
                    let sum = PrivacyRedactor.sanitize(c.telemetry?.lastActivity ?? c.preview, maxChars: 65)
                    return "「\(PrivacyRedactor.sanitize(c.title, maxChars: 30))」[\(stStr)] \(sum)"
                } else {
                    return "[\(c.source.shortCode)] [\(stStr)] steps=\(c.stepCount)"
                }
            }.joined(separator: "；")
            lines.append("部门[\(PrivacyRedactor.sanitize(p.name, maxChars: 30))] 运行\(p.runningCount) 未读\(p.unreadCount)\(diffNote)：\(topConvs)")
        }

        if visibleProjects.isEmpty {
            lines.append("（隐私屏蔽开启中，当前无非屏蔽活跃项目。）")
        }
        return lines.joined(separator: "\n")
    }

    private func parseJsonObject(_ text: String) -> [String: Any]? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let data = trimmed.data(using: .utf8),
           let direct = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return direct
        }
        // Extract fenced ```json ... ``` block anywhere inside prose
        if let fenceStart = trimmed.range(of: "```") {
            let afterFence = trimmed[fenceStart.upperBound...]
            if let nl = afterFence.firstIndex(of: "\n") {
                let body = afterFence[afterFence.index(after: nl)...]
                if let fenceEnd = body.range(of: "```") {
                    let candidate = body[..<fenceEnd.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
                    if let d = candidate.data(using: .utf8),
                       let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
                        return obj
                    }
                }
            }
        }
        // Extract first balanced top-level { ... } JSON object
        var depth = 0
        var inString = false
        var escaped = false
        var startIdx: String.Index?
        for idx in trimmed.indices {
            let ch = trimmed[idx]
            if inString {
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inString = false
                }
                continue
            }
            if ch == "\"" {
                inString = true
            } else if ch == "{" {
                if depth == 0 { startIdx = idx }
                depth += 1
            } else if ch == "}" && depth > 0 {
                depth -= 1
                if depth == 0, let s = startIdx {
                    let candidate = String(trimmed[s...idx])
                    if let d = candidate.data(using: .utf8),
                       let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
                        return obj
                    }
                    startIdx = nil
                }
            }
        }
        return nil
    }

    private func shortHash(_ input: String) -> String {
        let digest = SHA256.hash(data: Data(input.utf8))
        return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    private func loadDiskCache() {
        guard let data = try? Data(contentsOf: cacheURL),
              let decoded = try? JSONDecoder().decode([String: DecisionInsight].self, from: data) else {
            return
        }
        decisionInsights = decoded
    }

    private func saveDiskCache() {
        guard !isDemoMode else { return }
        let trimmed: [String: DecisionInsight]
        if decisionInsights.count > 60 {
            let top = decisionInsights.sorted { $0.value.updatedEpoch > $1.value.updatedEpoch }.prefix(60)
            trimmed = Dictionary(uniqueKeysWithValues: top.map { ($0.key, $0.value) })
            decisionInsights = trimmed
        } else {
            trimmed = decisionInsights
        }
        if let data = try? JSONEncoder().encode(trimmed) {
            try? data.write(to: cacheURL, options: .atomic)
        }
    }
}
