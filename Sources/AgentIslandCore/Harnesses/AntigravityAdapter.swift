import Foundation
import SQLite3

public final class AntigravityAdapter: HarnessAdapter, @unchecked Sendable {
    public let kind: HarnessKind = .antigravity

    private let agyDesktopDir: URL
    private let agyCliDir: URL
    private let legacyCollector: NativeStateCollector
    private let lock = NSLock()
    private var agyCachedAt: TimeInterval = 0
    private var agyCachedWallEpoch: Int = 0
    private var agyLastFailedAt: TimeInterval = 0
    private var agyCachedSlot: HarnessQuotaSlot?
    private var agyQuotaInFlight = false

    public var onBatchUpdated: (() -> Void)? {
        get { legacyCollector.onBatchUpdated }
        set { legacyCollector.onBatchUpdated = newValue }
    }

    public init(agyDesktopDir: URL? = nil, agyCliDir: URL? = nil) {
        let home = FileManager.default.homeDirectoryForCurrentUser
        self.agyDesktopDir = agyDesktopDir ?? home.appendingPathComponent(".gemini/antigravity")
        self.agyCliDir = agyCliDir ?? home.appendingPathComponent(".gemini/antigravity-cli")
        self.legacyCollector = NativeStateCollector(agyDir: self.agyDesktopDir)
        self.legacyCollector.emitOnBatchCompletion = false
        // Lazy cache load: do NOT decode office caches during cold start when in Pure Quota Mode.
    }

    deinit {
        legacyCollector.stopBatchWork()
    }

    public func isInstalled() -> Bool {
        let fm = FileManager.default
        if fm.fileExists(atPath: agyDesktopDir.appendingPathComponent("conversation_summaries.db").path) {
            return true
        }
        if fm.fileExists(atPath: agyCliDir.appendingPathComponent("conversation_summaries.db").path) {
            return true
        }
        return findAgyBinary() != nil
    }

    public func watchDirectories() -> [URL] {
        let fm = FileManager.default
        return [agyDesktopDir, agyCliDir].filter { fm.fileExists(atPath: $0.path) }
    }

    public func clearCaches() {
        legacyCollector.stopBatchWork()
        legacyCollector.clearOfficeCaches()
    }

    public func collectConversations(maxPerProject: Int, isHUDExpanded: Bool) -> HarnessCollectionResult {
        legacyCollector.ensureOfficeCachesLoaded()
        legacyCollector.prepareForExternalPoll()
        legacyCollector.isHUDExpanded = isHUDExpanded
        let (snap, batchTargets) = legacyCollector.buildFastSnapshot(maxPerProject: maxPerProject, allowBatchEnqueue: isHUDExpanded)
        // Always enqueue returned targets (when collapsed, buildFastSnapshot only returns stale pendingInputReason clearers).
        if !batchTargets.isEmpty {
            legacyCollector.enqueueBatchInspection(batchTargets)
        }

        var rawProjects: [RawHarnessProject] = snap.projects.map { proj in
            let enrichedConvs = proj.conversations.map { c in
                let wsPath = WorkspaceNormalizer.normalizePath(proj.workspacePath)
                let workers = c.workers.map { w in
                    WorkerItem(
                        id: w.id,
                        conversationId: w.conversationId,
                        source: .antigravity,
                        name: w.name,
                        role: w.role,
                        avatarKey: w.avatarKey,
                        model: w.model,
                        workspaceMode: w.workspaceMode,
                        status: w.status,
                        actionPose: w.actionPose,
                        mentionTarget: w.mentionTarget,
                        stepCount: w.stepCount,
                        assignedTask: w.assignedTask,
                        latestPost: w.latestPost,
                        latestPostEpoch: w.latestPostEpoch,
                        hasRecentBubble: w.hasRecentBubble,
                        isCallingCodex: w.isCallingCodex,
                        codexTaskTitle: w.codexTaskTitle,
                        needsInput: w.needsInput,
                        needsInputReason: w.needsInputReason,
                        isMainConversation: w.isMainConversation,
                        telemetry: w.telemetry
                    )
                }
                return ConversationItem(
                    id: c.id,
                    source: .antigravity,
                    title: c.title,
                    preview: c.preview,
                    isRunning: c.isRunning,
                    isUnread: c.isUnread,
                    isPinned: c.isPinned,
                    isSwarm: c.isSwarm,
                    goalTitle: c.goalTitle,
                    goalLine: c.goalLine,
                    stepCount: c.stepCount,
                    updatedEpoch: c.updatedEpoch,
                    needsInput: c.needsInput,
                    needsInputReason: c.needsInputReason,
                    workspacePath: wsPath,
                    nativeSessionId: c.id,
                    resumeCommand: nil,
                    telemetry: c.telemetry,
                    workers: workers
                )
            }
            return RawHarnessProject(
                source: .antigravity,
                rawProjectId: proj.id,
                name: proj.name,
                workspacePath: proj.workspacePath,
                conversations: enrichedConvs
            )
        }

        // Also scan ~/.gemini/antigravity-cli summaries (deduplicated by conversation ID)
        let existingIds = Set(rawProjects.flatMap { $0.conversations.map(\.id) })
        let cliProjects = collectCliOnlyProjects(excludingIds: existingIds)
        rawProjects.append(contentsOf: cliProjects)

        return HarnessCollectionResult(projects: rawProjects, error: snap.engineError)
    }

    /// Re-evaluates a cached Antigravity quota slot against `nowEpoch`.
    /// - Recomputes `resetLabel` dynamically so countdowns never freeze.
    /// - Marks data stale once `resetEpoch` has passed, or when a probe fails after `staleAfterSeconds`.
    public static func resolveCachedSlot(
        cached: HarnessQuotaSlot?,
        sampledEpoch: Int,
        nowEpoch: Int,
        probeFailed: Bool,
        staleAfterSeconds: Int = 300
    ) -> HarnessQuotaSlot? {
        guard let cached else { return nil }
        let effectiveSampled = sampledEpoch > 0 ? sampledEpoch : (cached.sampledEpoch ?? 0)
        let isPastReset = cached.resetEpoch.map { $0 > 0 && nowEpoch >= $0 } ?? false
        let age = effectiveSampled > 0 ? max(0, nowEpoch - effectiveSampled) : staleAfterSeconds
        if isPastReset || (probeFailed && age >= staleAfterSeconds) {
            return HarnessQuotaSlot(
                harness: .antigravity,
                remainingPct: nil,
                resetEpoch: isPastReset ? nil : cached.resetEpoch,
                resetLabel: isPastReset
                    ? L10n.t("已过重置时间 · 待刷新", "Reset passed · refresh")
                    : L10n.t("数据已过期 · 待刷新", "Stale · refresh"),
                plan: cached.plan,
                source: "stale",
                available: false,
                sampledEpoch: effectiveSampled > 0 ? effectiveSampled : nil
            )
        }
        let freshLabel = HarnessTextHelpers.formatResetCountdown(epoch: cached.resetEpoch, nowEpoch: nowEpoch)
        return HarnessQuotaSlot(
            harness: .antigravity,
            remainingPct: cached.remainingPct,
            resetEpoch: cached.resetEpoch,
            resetLabel: freshLabel.isEmpty ? cached.resetLabel : freshLabel,
            plan: cached.plan,
            source: probeFailed ? "agy_cli_cached" : cached.source,
            available: true,
            sampledEpoch: effectiveSampled > 0 ? effectiveSampled : nil
        )
    }

    public func probeQuota(force: Bool) -> HarnessQuotaSlot {
        let nowMono = ProcessInfo.processInfo.systemUptime
        let nowEpoch = Int(Date().timeIntervalSince1970)
        lock.lock()
        let cached = agyCachedSlot
        let lastAt = agyCachedAt
        let lastWallEpoch = agyCachedWallEpoch
        let lastFail = agyLastFailedAt
        lock.unlock()

        if !force && lastAt > 0 && (nowMono - lastAt) < 300.0,
           let fresh = Self.resolveCachedSlot(cached: cached, sampledEpoch: lastWallEpoch, nowEpoch: nowEpoch, probeFailed: false) {
            if fresh.available {
                return fresh
            }
            // Past reset window: allow falling through to refresh if polling is enabled.
            if !AppConfig.shared.antigravityQuotaPollingEnabled {
                return fresh
            }
        }
        if !force && !AppConfig.shared.antigravityQuotaPollingEnabled {
            return Self.resolveCachedSlot(cached: cached, sampledEpoch: lastWallEpoch, nowEpoch: nowEpoch, probeFailed: false) ?? HarnessQuotaSlot(
                harness: .antigravity,
                remainingPct: nil,
                resetEpoch: nil,
                resetLabel: L10n.t("手动刷新查额度", "Manual refresh only"),
                plan: nil,
                source: "manual_only",
                available: false
            )
        }
        if !force && lastFail > 0 && (nowMono - lastFail) < 20.0 {
            return Self.resolveCachedSlot(cached: cached, sampledEpoch: lastWallEpoch, nowEpoch: nowEpoch, probeFailed: true) ?? HarnessQuotaSlot(
                harness: .antigravity,
                remainingPct: nil,
                resetEpoch: nil,
                resetLabel: L10n.t("暂不可用", "Unavailable"),
                plan: nil,
                source: "unavailable",
                available: false
            )
        }

        // Single-flight guard so slow `agy usage --json` calls never stack concurrent subprocesses.
        lock.lock()
        if agyQuotaInFlight {
            lock.unlock()
            return Self.resolveCachedSlot(cached: cached, sampledEpoch: lastWallEpoch, nowEpoch: nowEpoch, probeFailed: false) ?? HarnessQuotaSlot(
                harness: .antigravity,
                remainingPct: nil,
                resetEpoch: nil,
                resetLabel: L10n.t("查询中…", "Checking…"),
                plan: nil,
                source: "in_flight",
                available: false
            )
        }
        agyQuotaInFlight = true
        lock.unlock()
        defer {
            lock.lock()
            agyQuotaInFlight = false
            lock.unlock()
        }

        guard let agyBin = findAgyBinary() else {
            let fallback = Self.resolveCachedSlot(cached: cached, sampledEpoch: lastWallEpoch, nowEpoch: nowEpoch, probeFailed: true) ?? HarnessQuotaSlot(
                harness: .antigravity,
                remainingPct: nil,
                resetEpoch: nil,
                resetLabel: L10n.t("未检测到 agy", "agy CLI not found"),
                plan: nil,
                source: "unavailable",
                available: false
            )
            lock.lock()
            agyLastFailedAt = nowMono
            lock.unlock()
            return fallback
        }

        let (code, stdout) = NativeProbeHelpers.runProcessSync(
            executable: agyBin,
            arguments: ["usage", "--json"],
            environment: NativeProbeHelpers.guiSafeEnvironment(),
            timeout: 30.0
        )

        if code == 0,
           !stdout.isEmpty,
           let json = try? JSONSerialization.jsonObject(with: stdout) {
            let (rem, rst) = AgyQuotaParser.extractWeekly(from: json)
            if let rem {
                let sampleEpoch = Int(Date().timeIntervalSince1970)
                let slot = HarnessQuotaSlot(
                    harness: .antigravity,
                    remainingPct: rem,
                    resetEpoch: rst,
                    resetLabel: HarnessTextHelpers.formatResetCountdown(epoch: rst, nowEpoch: sampleEpoch),
                    plan: nil,
                    source: "agy_cli",
                    available: true,
                    sampledEpoch: sampleEpoch
                )
                lock.lock()
                agyCachedAt = ProcessInfo.processInfo.systemUptime
                agyCachedWallEpoch = sampleEpoch
                agyLastFailedAt = 0
                agyCachedSlot = slot
                lock.unlock()
                return slot
            }
        }

        let failEpoch = Int(Date().timeIntervalSince1970)
        lock.lock()
        agyLastFailedAt = ProcessInfo.processInfo.systemUptime
        lock.unlock()
        return Self.resolveCachedSlot(cached: cached, sampledEpoch: lastWallEpoch, nowEpoch: failEpoch, probeFailed: true) ?? HarnessQuotaSlot(
            harness: .antigravity,
            remainingPct: nil,
            resetEpoch: nil,
            resetLabel: L10n.t("暂不可用", "Unavailable"),
            plan: nil,
            source: "unavailable",
            available: false
        )
    }

    public func jumpAction(for conversation: ConversationItem, worker: WorkerItem?, project: ProjectItem) -> HarnessJumpAction {
        if let rc = conversation.resumeCommand, !rc.isEmpty {
            let sid = conversation.nativeSessionId ?? conversation.id
            let cmd = "agy --conversation \(sid)"
            return HarnessJumpAction(
                bundleIdentifiers: [],
                appPaths: [],
                workspacePath: conversation.workspacePath ?? project.workspacePath,
                copyText: cmd,
                toastMessage: L10n.t("已复制 \(cmd)", "Copied \(cmd)"),
                useAntigravityAX: false,
                cliProcessHint: "agy",
                cliSessionId: sid
            )
        }
        return HarnessJumpAction(
            bundleIdentifiers: ["com.google.antigravity"],
            appPaths: ["/Applications/Antigravity.app"],
            workspacePath: conversation.workspacePath ?? project.workspacePath,
            copyText: nil,
            toastMessage: L10n.t("正在切往 Antigravity · 「\(conversation.title)」", "Switching to Antigravity · \"\(conversation.title)\""),
            useAntigravityAX: true
        )
    }

    private func findAgyBinary() -> String? {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        let candidates = [
            "\(home)/.local/bin/agy",
            "/opt/homebrew/bin/agy",
            "/usr/local/bin/agy",
            "\(home)/.antigravity/bin/agy"
        ]
        for path in candidates where fm.isExecutableFile(atPath: path) {
            return path
        }
        if let pathEnv = ProcessInfo.processInfo.environment["PATH"] {
            for dir in pathEnv.split(separator: ":") {
                let full = "\(dir)/agy"
                if fm.isExecutableFile(atPath: full) {
                    return full
                }
            }
        }
        return nil
    }

    private func collectCliOnlyProjects(excludingIds: Set<String>) -> [RawHarnessProject] {
        let cliDB = agyCliDir.appendingPathComponent("conversation_summaries.db")
        guard FileManager.default.fileExists(atPath: cliDB.path),
              let db = SQLiteReadOnly.open(path: cliDB.path) else {
            return []
        }
        defer { SQLiteReadOnly.close(db) }

        let nowEpoch = Int(Date().timeIntervalSince1970)
        let cutoff = nowEpoch - (14 * 86400)
        var convs: [ConversationItem] = []

        var stmt: OpaquePointer?
        let hasKilledCol: Bool = {
            var infoStmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "PRAGMA table_info(conversation_summaries);", -1, &infoStmt, nil) == SQLITE_OK,
                  let infoStmt else {
                return false
            }
            defer { sqlite3_finalize(infoStmt) }
            while sqlite3_step(infoStmt) == SQLITE_ROW {
                if let c = sqlite3_column_text(infoStmt, 1), String(cString: c).lowercased() == "killed" {
                    return true
                }
            }
            return false
        }()
        let sql = hasKilledCol
            ? "SELECT conversation_id, title, preview, step_count, last_modified_time FROM conversation_summaries WHERE COALESCE(killed, 0) = 0 ORDER BY last_modified_time DESC LIMIT 30"
            : "SELECT conversation_id, title, preview, step_count, last_modified_time FROM conversation_summaries ORDER BY last_modified_time DESC LIMIT 30"
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(stmt) }
            while sqlite3_step(stmt) == SQLITE_ROW {
                let cid = SQLiteReadOnly.columnText(stmt, 0)
                guard !cid.isEmpty, !excludingIds.contains(cid) else { continue }
                let rawTitle = SQLiteReadOnly.columnText(stmt, 1)
                let preview = SQLiteReadOnly.columnText(stmt, 2)
                let steps = Int(SQLiteReadOnly.columnInt64(stmt, 3))
                let modRaw = SQLiteReadOnly.columnText(stmt, 4)
                let modEpoch = NativeProbeHelpers.parseIsoEpoch(modRaw)
                guard modEpoch == 0 || modEpoch >= cutoff else { continue }

                let isLocked = FileManager.default.fileExists(
                    atPath: agyCliDir.appendingPathComponent("presence/\(cid).lock").path
                )
                let title = HarnessTextHelpers.compactTitle(rawTitle, fallback: "agy-cli-\(String(cid.prefix(6)))")
                let cleanPrev = HarnessTextHelpers.compactTitle(preview, fallback: L10n.t("Antigravity CLI 会话", "Antigravity CLI session"), maxLen: 140)
                let status = isLocked ? "working" : "idle"
                let pose = isLocked ? "coding" : "sleeping"

                let worker = WorkerItem(
                    id: "\(cid):cli",
                    conversationId: cid,
                    source: .antigravity,
                    name: "CLI",
                    role: L10n.t("主对话", "Main"),
                    avatarKey: "blue",
                    model: "AGY CLI",
                    workspaceMode: "inherit",
                    status: status,
                    actionPose: pose,
                    mentionTarget: "",
                    stepCount: steps,
                    assignedTask: title,
                    latestPost: cleanPrev,
                    latestPostEpoch: modEpoch > 0 ? modEpoch : nowEpoch,
                    hasRecentBubble: false,
                    isMainConversation: true,
                    telemetry: nil
                )
                convs.append(ConversationItem(
                    id: cid,
                    source: .antigravity,
                    title: title,
                    preview: cleanPrev,
                    isRunning: isLocked,
                    isUnread: false,
                    isPinned: false,
                    isSwarm: false,
                    goalTitle: "",
                    goalLine: "",
                    stepCount: steps,
                    updatedEpoch: modEpoch > 0 ? modEpoch : nowEpoch,
                    workspacePath: "",
                    nativeSessionId: cid,
                    resumeCommand: "agy --conversation \(cid)",
                    telemetry: nil,
                    workers: [worker]
                ))
            }
        }
        guard !convs.isEmpty else { return [] }
        return [
            RawHarnessProject(
                source: .antigravity,
                rawProjectId: "agy-cli",
                name: "Antigravity CLI",
                workspacePath: "",
                conversations: convs
            )
        ]
    }
}
