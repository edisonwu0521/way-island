import Foundation
import SQLite3

public final class CodexAdapter: HarnessAdapter, @unchecked Sendable {
    public let kind: HarnessKind = .codex

    private let codexDir: URL
    private let sessionsDir: URL
    private let lock = NSLock()

    public static func resolveStateDB(codexDir: URL, env: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let rawEnv = env["CODEX_SQLITE_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines), !rawEnv.isEmpty {
            let envDir = URL(fileURLWithPath: WorkspaceNormalizer.normalizePath(rawEnv))
            if let discovered = SQLiteReadOnlyHelper.discoverHighestVersionedSQLite(in: envDir) {
                return discovered
            }
        }
        let cfgURL = codexDir.appendingPathComponent("config.toml")
        if let cfgText = try? String(contentsOf: cfgURL, encoding: .utf8) {
            for line in cfgText.split(whereSeparator: \.isNewline) {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard trimmed.hasPrefix("sqlite_home"), let eq = trimmed.firstIndex(of: "=") else { continue }
                let rhs = trimmed[trimmed.index(after: eq)...]
                    .trimmingCharacters(in: .whitespaces)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                if !rhs.isEmpty {
                    let cfgDir = URL(fileURLWithPath: WorkspaceNormalizer.normalizePath(rhs))
                    if let discovered = SQLiteReadOnlyHelper.discoverHighestVersionedSQLite(in: cfgDir) {
                        return discovered
                    }
                }
            }
        }
        let subdir = codexDir.appendingPathComponent("sqlite")
        if let discovered = SQLiteReadOnlyHelper.discoverHighestVersionedSQLite(in: subdir) {
            return discovered
        }
        if let discovered = SQLiteReadOnlyHelper.discoverHighestVersionedSQLite(in: codexDir) {
            return discovered
        }
        return codexDir.appendingPathComponent("state_5.sqlite")
    }

    private var stateDB: URL { Self.resolveStateDB(codexDir: codexDir) }
    private var goalsDB: URL {
        let candidate = stateDB.deletingLastPathComponent().appendingPathComponent("goals_1.sqlite")
        if FileManager.default.fileExists(atPath: candidate.path) {
            return candidate
        }
        return codexDir.appendingPathComponent("goals_1.sqlite")
    }

    private struct RolloutTailInfo {
        let mtimeNs: Int64
        let size: Int64
        let lastEventType: String
        let hasActivityEvents: Bool
        let usedTokens: Int
        let cumulativeTokens: Int
        let limitTokens: Int
        let lastActivity: String
        let model: String?
        let lastUpdatedEpoch: Int
    }

    private var rolloutCache: [String: RolloutTailInfo] = [:]
    private var recentRolloutPaths: [String] = []
    private var quotaCache: (at: TimeInterval, slot: HarnessQuotaSlot)?
    private var quotaScanState = CodexQuotaScanner.ScanState()

    public init(codexDir: URL? = nil) {
        let base = codexDir ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
        self.codexDir = base
        self.sessionsDir = base.appendingPathComponent("sessions")
    }

    public func isInstalled() -> Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: stateDB.path) || fm.fileExists(atPath: sessionsDir.path)
    }

    public func watchDirectories() -> [URL] {
        let fm = FileManager.default
        var dirs: [URL] = []
        if fm.fileExists(atPath: codexDir.path) {
            dirs.append(codexDir)
        }
        let dbParent = stateDB.deletingLastPathComponent()
        if dbParent.standardizedFileURL != codexDir.standardizedFileURL && fm.fileExists(atPath: dbParent.path) {
            dirs.append(dbParent)
        }
        return dirs
    }

    public func clearCaches() {
        lock.lock()
        rolloutCache.removeAll()
        lock.unlock()
    }

    public func probeQuota(force: Bool) -> HarnessQuotaSlot {
        let nowMono = ProcessInfo.processInfo.systemUptime
        let nowEpoch = Int(Date().timeIntervalSince1970)
        lock.lock()
        if !force, let cached = quotaCache, (nowMono - cached.at) < 30.0 {
            let cachedSlot = cached.slot
            lock.unlock()
            if let rst = cachedSlot.resetEpoch, nowEpoch >= rst, (cachedSlot.remainingPct ?? 0) < 100.0 {
                return HarnessQuotaSlot(
                    harness: cachedSlot.harness,
                    remainingPct: 100.0,
                    resetEpoch: rst,
                    resetLabel: HarnessTextHelpers.formatResetCountdown(epoch: rst),
                    plan: cachedSlot.plan,
                    source: cachedSlot.source,
                    available: cachedSlot.available
                )
            }
            return cachedSlot
        }
        var scanState = quotaScanState
        var extraRollouts = recentRolloutPaths
        lock.unlock()
        if extraRollouts.isEmpty {
            extraRollouts = readRecentRolloutPathsFromDB(limit: 8)
        }

        let (rem, rst, plan) = CodexQuotaScanner.scanSessionsDir(
            sessionsDir,
            state: &scanState,
            nowEpoch: nowEpoch,
            extraRolloutPaths: extraRollouts
        )
        let slot = HarnessQuotaSlot(
            harness: .codex,
            remainingPct: rem,
            resetEpoch: rst,
            resetLabel: HarnessTextHelpers.formatResetCountdown(epoch: rst),
            plan: plan,
            source: rem != nil ? "codex_rollout" : "unavailable",
            available: rem != nil
        )
        lock.lock()
        quotaScanState.topFilesSig = scanState.topFilesSig
        let shouldCommit =
            quotaScanState.cachedResult.remainingPct == nil
            || (scanState.lastIsCodex && (!quotaScanState.lastIsCodex || scanState.lastEventEpoch >= quotaScanState.lastEventEpoch))
            || (!quotaScanState.lastIsCodex && scanState.lastEventEpoch >= quotaScanState.lastEventEpoch)
        if shouldCommit {
            quotaScanState.lastEventEpoch = scanState.lastEventEpoch
            quotaScanState.lastIsCodex = scanState.lastIsCodex
            quotaScanState.cachedResult = scanState.cachedResult
        }
        quotaCache = (nowMono, slot)
        lock.unlock()
        return slot
    }

    public func probeQuotaFromHintPaths(_ hintPaths: Set<String>) -> HarnessQuotaSlot? {
        guard !hintPaths.isEmpty else { return nil }
        let nowMono = ProcessInfo.processInfo.systemUptime
        let nowEpoch = Int(Date().timeIntervalSince1970)
        lock.lock()
        var scanState = quotaScanState
        lock.unlock()

        let res = CodexQuotaScanner.scanHintRolloutsWithStatus(
            hintPaths,
            state: &scanState,
            nowEpoch: nowEpoch
        )
        guard res.didUpdate, res.remainingPct != nil else { return nil }

        let slot = HarnessQuotaSlot(
            harness: .codex,
            remainingPct: res.remainingPct,
            resetEpoch: res.resetEpoch,
            resetLabel: HarnessTextHelpers.formatResetCountdown(epoch: res.resetEpoch),
            plan: res.plan,
            source: "codex_rollout",
            available: true
        )
        lock.lock()
        let shouldCommit =
            quotaScanState.cachedResult.remainingPct == nil
            || (scanState.lastIsCodex && (!quotaScanState.lastIsCodex || scanState.lastEventEpoch >= quotaScanState.lastEventEpoch))
            || (!quotaScanState.lastIsCodex && scanState.lastEventEpoch >= quotaScanState.lastEventEpoch)
        if shouldCommit {
            quotaScanState.topFilesSig = scanState.topFilesSig
            quotaScanState.lastEventEpoch = scanState.lastEventEpoch
            quotaScanState.lastIsCodex = scanState.lastIsCodex
            quotaScanState.cachedResult = scanState.cachedResult
            quotaCache = (nowMono, slot)
        }
        let committedSlot = quotaCache?.slot ?? slot
        lock.unlock()
        return committedSlot
    }

    public func collectConversations(maxPerProject: Int, isHUDExpanded: Bool) -> HarnessCollectionResult {
        guard FileManager.default.fileExists(atPath: stateDB.path) else {
            return HarnessCollectionResult(projects: [], error: nil)
        }
        guard let db = SQLiteReadOnly.open(path: stateDB.path) else {
            return HarnessCollectionResult(projects: [], error: L10n.t("Codex state_5.sqlite 暂时无法只读打开", "Codex state_5.sqlite temporarily unavailable (read-only)"))
        }
        defer { SQLiteReadOnly.close(db) }

        let nowEpoch = Int(Date().timeIntervalSince1970)
        let recencyCutoff = nowEpoch - (14 * 86400)

        // 1. Project display names
        var projectNames: [String: String] = [:]
        var projStmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "SELECT id, name FROM projects", -1, &projStmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(projStmt) }
            while sqlite3_step(projStmt) == SQLITE_ROW {
                let pid = SQLiteReadOnly.columnText(projStmt, 0)
                let pname = SQLiteReadOnly.columnText(projStmt, 1)
                if !pid.isEmpty && !pname.isEmpty {
                    projectNames[pid] = pname
                }
            }
        }

        // 2. Spawn edges (parent -> children)
        var childrenByParent: [String: [(childId: String, status: String)]] = [:]
        var edgeStmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "SELECT parent_thread_id, child_thread_id, status FROM thread_spawn_edges", -1, &edgeStmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(edgeStmt) }
            while sqlite3_step(edgeStmt) == SQLITE_ROW {
                let parent = SQLiteReadOnly.columnText(edgeStmt, 0)
                let child = SQLiteReadOnly.columnText(edgeStmt, 1)
                let status = SQLiteReadOnly.columnText(edgeStmt, 2)
                if !parent.isEmpty && !child.isEmpty {
                    childrenByParent[parent, default: []].append((child, status))
                }
            }
        }

        // 3. Goals (optional background tasks)
        let goalsByThread = readThreadGoals()

        // 4. Threads — CRITICAL: exclude internal guardian review subagents
        struct ThreadRow {
            let id: String
            let rolloutPath: String
            let updatedAt: Int
            let source: String
            let cwd: String
            let title: String
            let preview: String
            let model: String
            let agentNickname: String
            let isPinned: Bool
            let projectId: String
            let tokensUsed: Int64
        }

        var rowsById: [String: ThreadRow] = [:]
        var topLevel: [ThreadRow] = []

        let query = """
            SELECT id, rollout_path, updated_at, source, cwd, title, preview, model, agent_nickname, is_pinned, project_id, tokens_used
            FROM threads
            WHERE archived = 0
              AND source NOT LIKE '%guardian%'
              AND (updated_at >= ? OR is_pinned = 1)
            ORDER BY updated_at DESC
            LIMIT 400
            """
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, query, -1, &stmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_int64(stmt, 1, Int64(recencyCutoff))
            var stepErr: String?
            var done = false
            while !done {
                switch SQLiteReadOnlyHelper.stepWithRetry(stmt!, db: db) {
                case .success(SQLITE_ROW):
                    let row = ThreadRow(
                        id: SQLiteReadOnly.columnText(stmt, 0),
                        rolloutPath: SQLiteReadOnly.columnText(stmt, 1),
                        updatedAt: Int(SQLiteReadOnly.columnInt64(stmt, 2)),
                        source: SQLiteReadOnly.columnText(stmt, 3),
                        cwd: SQLiteReadOnly.columnText(stmt, 4),
                        title: SQLiteReadOnly.columnText(stmt, 5),
                        preview: SQLiteReadOnly.columnText(stmt, 6),
                        model: SQLiteReadOnly.columnText(stmt, 7),
                        agentNickname: SQLiteReadOnly.columnText(stmt, 8),
                        isPinned: SQLiteReadOnly.columnInt64(stmt, 9) != 0,
                        projectId: SQLiteReadOnly.columnText(stmt, 10),
                        tokensUsed: SQLiteReadOnly.columnInt64(stmt, 11)
                    )
                    rowsById[row.id] = row
                    let isSubagent = row.source.trimmingCharacters(in: .whitespaces).hasPrefix("{")
                    if !isSubagent {
                        topLevel.append(row)
                    }
                case .success:
                    done = true
                case .failure(let err):
                    stepErr = err.description
                    done = true
                }
            }
            if let stepErr, rowsById.isEmpty {
                return HarnessCollectionResult(projects: [], error: stepErr)
            }
        } else {
            return HarnessCollectionResult(projects: [], error: L10n.t("Codex threads 查询失败", "Codex threads query failed"))
        }

        // Also fetch recent spawned child rows missing from the top 400
        var buckets: [String: (name: String, path: String, rows: [ThreadRow])] = [:]
        for r in topLevel {
            let normPath = WorkspaceNormalizer.normalizePath(r.cwd)
            let fallbackName = projectNames[r.projectId] ?? WorkspaceNormalizer.displayName(for: normPath, fallback: "Codex")
            let key = WorkspaceNormalizer.mergeKey(workspacePath: normPath, fallbackName: fallbackName, fallbackId: r.projectId.isEmpty ? r.id : r.projectId)
            if var existing = buckets[key] {
                existing.rows.append(r)
                buckets[key] = existing
            } else {
                buckets[key] = (fallbackName, normPath, [r])
            }
        }

        var rawProjects: [RawHarnessProject] = []
        var usedRolloutPaths = Set<String>()
        let limitPerProj = max(4, min(maxPerProject, 8))

        for (key, bucket) in buckets {
            let sorted = bucket.rows.sorted { a, b in
                if a.isPinned != b.isPinned { return a.isPinned && !b.isPinned }
                return a.updatedAt > b.updatedAt
            }
            var convs: [ConversationItem] = []

            for r in sorted.prefix(limitPerProj) {
                if !r.rolloutPath.isEmpty { usedRolloutPaths.insert(r.rolloutPath) }
                let tail = inspectRolloutTail(path: r.rolloutPath)
                let effectiveUpdated = max(r.updatedAt, tail?.lastUpdatedEpoch ?? 0)
                let mtimeFresh = (nowEpoch - effectiveUpdated) < 120
                let isRunning: Bool
                if tail?.lastEventType == "task_complete" {
                    isRunning = false
                } else if tail?.lastEventType == "task_started" {
                    isRunning = mtimeFresh
                } else if let tail {
                    // Long-running turn streamed >512 KB (or a single oversized >512 KB record) without completing yet.
                    isRunning = (tail.hasActivityEvents || tail.size > 512 * 1024) && (nowEpoch - effectiveUpdated) < 45
                } else {
                    isRunning = false
                }
                let isHeadlessExec = r.source.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "exec"
                let isUnread = !isHeadlessExec && !isRunning && (tail?.lastEventType == "task_complete") && (nowEpoch - effectiveUpdated) < 7200
                let bgTasks = goalsByThread[r.id] ?? []
                let hasBg = !bgTasks.isEmpty

                let usedTokens = tail?.usedTokens ?? 0
                let cumulativeTokens = max(Int(r.tokensUsed), tail?.cumulativeTokens ?? 0, usedTokens)
                let limitTokens = tail?.limitTokens ?? 258_000
                let usedPct = limitTokens > 0 ? min(100.0, ((Double(usedTokens) / Double(limitTokens)) * 1000.0).rounded() / 10.0) : 0.0
                let modelName = HarnessTextHelpers.humanizeModel(tail?.model ?? (r.model.isEmpty ? "codex" : r.model))

                let telemetry = TelemetryInfo(
                    model: modelName,
                    usedTokens: usedTokens,
                    limitTokens: limitTokens,
                    usedPct: usedPct,
                    compacted: false,
                    alertLevel: HarnessTextHelpers.alertLevel(usedPct: usedPct),
                    segments: [],
                    cacheLastHitPct: nil,
                    cacheSessionHitPct: nil,
                    thinkingPct: nil,
                    estimatedCostUsd: nil,
                    subagentsCostUsd: nil,
                    activeBgCount: bgTasks.count,
                    backgroundTasks: bgTasks,
                    checkpointsCount: 0,
                    activeCheckpointTitle: "",
                    lastActivity: tail?.lastActivity.isEmpty == false ? tail?.lastActivity : nil,
                    codexActive: isRunning,
                    codexTask: isRunning ? HarnessTextHelpers.compactTitle(r.title, fallback: "Codex") : nil,
                    cumulativeTokens: cumulativeTokens > 0 ? cumulativeTokens : nil
                )

                let title = HarnessTextHelpers.compactTitle(
                    r.title.isEmpty ? r.preview : r.title,
                    fallback: "Codex-\(String(r.id.prefix(6)))"
                )
                let preview = HarnessTextHelpers.compactTitle(
                    tail?.lastActivity.isEmpty == false ? tail!.lastActivity : r.preview,
                    fallback: L10n.t("Codex 会话", "Codex session"),
                    maxLen: 140
                )

                let mainStatus = isRunning ? "working" : (isUnread ? "unread" : (hasBg ? "waiting" : "idle"))
                let mainPose = isRunning ? "coding" : (isUnread ? "unread_sign" : (hasBg ? "waiting_bg" : "sleeping"))

                var workers: [WorkerItem] = [
                    WorkerItem(
                        id: "codex:\(r.id):main",
                        conversationId: "codex:\(r.id)",
                        source: .codex,
                        name: L10n.t("主线程", "Main"),
                        role: L10n.t("主对话", "Main"),
                        avatarKey: "green",
                        model: modelName,
                        workspaceMode: "inherit",
                        status: mainStatus,
                        actionPose: mainPose,
                        mentionTarget: "",
                        stepCount: 0,
                        assignedTask: title,
                        latestPost: preview,
                        latestPostEpoch: effectiveUpdated,
                        hasRecentBubble: isUnread,
                        isCallingCodex: false,
                        codexTaskTitle: "",
                        needsInput: false,
                        needsInputReason: "",
                        isMainConversation: true,
                        telemetry: telemetry
                    )
                ]

                let childEdges = (childrenByParent[r.id] ?? [])
                    .compactMap { edge -> (edge: (childId: String, status: String), row: ThreadRow)? in
                        guard let cr = rowsById[edge.childId], !cr.source.contains("guardian") else { return nil }
                        return (edge, cr)
                    }
                    .sorted { $0.row.updatedAt > $1.row.updatedAt }
                    .prefix(5)
                var hasActiveChild = false
                for item in childEdges {
                    let edge = item.edge
                    let childRow = item.row
                    if !childRow.rolloutPath.isEmpty { usedRolloutPaths.insert(childRow.rolloutPath) }
                    let cTail = inspectRolloutTail(path: childRow.rolloutPath)
                    let cUpdated = max(childRow.updatedAt, cTail?.lastUpdatedEpoch ?? 0)
                    let cRunning = edge.status == "open" && (nowEpoch - cUpdated) < 180 && cTail?.lastEventType != "task_complete"
                    if cRunning { hasActiveChild = true }
                    let cName = (!childRow.agentNickname.isEmpty ? childRow.agentNickname : "sub-\(String(edge.childId.prefix(4)))")
                    workers.append(WorkerItem(
                        id: "codex:\(r.id):\(edge.childId)",
                        conversationId: "codex:\(edge.childId)",
                        source: .codex,
                        name: cName,
                        role: cName,
                        avatarKey: "cyan",
                        model: modelName,
                        workspaceMode: "inherit",
                        status: cRunning ? "working" : (edge.status == "open" ? "waiting" : "idle"),
                        actionPose: cRunning ? "coding" : (edge.status == "open" ? "waiting_bg" : "sleeping"),
                        mentionTarget: "",
                        stepCount: 0,
                        assignedTask: HarnessTextHelpers.compactTitle(childRow.title, fallback: cName),
                        latestPost: HarnessTextHelpers.compactTitle(cTail?.lastActivity ?? childRow.preview, fallback: L10n.t("分身线程", "Subthread"), maxLen: 120),
                        latestPostEpoch: cUpdated,
                        hasRecentBubble: cRunning,
                        isMainConversation: false,
                        telemetry: nil
                    ))
                }

                let finalRunning = isRunning || hasActiveChild
                convs.append(ConversationItem(
                    id: "codex:\(r.id)",
                    source: .codex,
                    title: title,
                    preview: preview,
                    isRunning: finalRunning,
                    isUnread: !finalRunning && isUnread,
                    isPinned: r.isPinned,
                    isSwarm: workers.count > 1,
                    goalTitle: workers.count > 1 ? title : "",
                    goalLine: bgTasks.first?.title ?? "",
                    stepCount: 0,
                    updatedEpoch: effectiveUpdated,
                    needsInput: false,
                    needsInputReason: "",
                    workspacePath: bucket.path,
                    nativeSessionId: r.id,
                    resumeCommand: "codex resume \(r.id)",
                    telemetry: telemetry,
                    workers: workers
                ))
            }

            if !convs.isEmpty {
                rawProjects.append(RawHarnessProject(
                    source: .codex,
                    rawProjectId: "codex:\(key)",
                    name: bucket.name,
                    workspacePath: bucket.path,
                    conversations: convs
                ))
            }
        }

        let newestRollouts = topLevel
            .sorted { $0.updatedAt > $1.updatedAt }
            .compactMap { $0.rolloutPath.isEmpty ? nil : $0.rolloutPath }
            .prefix(8)

        lock.lock()
        recentRolloutPaths = Array(newestRollouts)
        if !usedRolloutPaths.isEmpty {
            rolloutCache = rolloutCache.filter { usedRolloutPaths.contains($0.key) }
        }
        if rolloutCache.count > 1000 {
            let keep = rolloutCache.sorted { $0.value.lastUpdatedEpoch > $1.value.lastUpdatedEpoch }.prefix(1000)
            rolloutCache = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
        }
        lock.unlock()

        return HarnessCollectionResult(projects: rawProjects, error: nil)
    }

    public func jumpAction(for conversation: ConversationItem, worker: WorkerItem?, project: ProjectItem) -> HarnessJumpAction {
        let sid = conversation.nativeSessionId ?? conversation.id.replacingOccurrences(of: "codex:", with: "")
        let cmd = conversation.resumeCommand ?? "codex resume \(sid)"
        return HarnessJumpAction(
            bundleIdentifiers: ["com.openai.codex"],
            appPaths: ["/Applications/Codex.app"],
            workspacePath: conversation.workspacePath ?? project.workspacePath,
            copyText: cmd,
            toastMessage: L10n.t("已复制 \(cmd)（可切到 Codex 终端继续）", "Copied \(cmd) (paste in Codex terminal to resume)"),
            cliProcessHint: "codex",
            cliSessionId: sid
        )
    }

    private func readRecentRolloutPathsFromDB(limit: Int = 8) -> [String] {
        guard FileManager.default.fileExists(atPath: stateDB.path),
              let db = SQLiteReadOnly.open(path: stateDB.path) else {
            return []
        }
        defer { SQLiteReadOnly.close(db) }
        var paths: [String] = []
        var stmt: OpaquePointer?
        let sql = "SELECT rollout_path FROM threads WHERE archived = 0 AND rollout_path != '' ORDER BY updated_at DESC LIMIT ?"
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_int(stmt, 1, Int32(limit))
            while sqlite3_step(stmt) == SQLITE_ROW {
                let p = SQLiteReadOnly.columnText(stmt, 0)
                if !p.isEmpty {
                    paths.append(p)
                }
            }
        }
        return paths
    }

    private func readThreadGoals() -> [String: [BackgroundTaskItem]] {
        guard FileManager.default.fileExists(atPath: goalsDB.path),
              let db = SQLiteReadOnly.open(path: goalsDB.path) else {
            return [:]
        }
        defer { SQLiteReadOnly.close(db) }
        var map: [String: [BackgroundTaskItem]] = [:]
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "SELECT thread_id, goal_id, status FROM thread_goals WHERE status NOT IN ('done','completed','cancelled') LIMIT 100", -1, &stmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(stmt) }
            while sqlite3_step(stmt) == SQLITE_ROW {
                let tid = SQLiteReadOnly.columnText(stmt, 0)
                let gid = SQLiteReadOnly.columnText(stmt, 1)
                let st = SQLiteReadOnly.columnText(stmt, 2)
                if !tid.isEmpty {
                    map[tid, default: []].append(BackgroundTaskItem(
                        id: gid.isEmpty ? UUID().uuidString : gid,
                        kind: "schedule",
                        title: "Goal (\(st))",
                        status: st == "blocked" ? "waiting" : "running",
                        commandOrPrompt: "",
                        logTail: ""
                    ))
                }
            }
        }
        return map
    }

    private func inspectRolloutTail(path: String) -> RolloutTailInfo? {
        guard !path.isEmpty else { return nil }
        let url = URL(fileURLWithPath: path)
        guard let stamp = TailFileReader.fileStamp(at: url) else { return nil }

        lock.lock()
        if let cached = rolloutCache[path], cached.mtimeNs == stamp.mtimeNs && cached.size == stamp.size {
            lock.unlock()
            return cached
        }
        lock.unlock()

        let windows: [Int] = stamp.size > 96 * 1024 ? [96 * 1024, 512 * 1024] : [96 * 1024]
        var lastEvent = ""
        var hasActivityEvents = false
        var usedTokens = 0
        var cumulativeTokens = 0
        var limitTokens = 258_000
        var lastActivity = ""
        var model: String?
        var lastEpoch = Int(stamp.mtimeNs / 1_000_000_000)

        for windowBytes in windows {
            let lines = TailFileReader.readTailLines(at: url, maxBytes: windowBytes)
            for line in lines.reversed() {
                guard let data = line.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    continue
                }
                if let ts = obj["timestamp"] as? String {
                    let ep = NativeProbeHelpers.parseIsoEpoch(ts)
                    if ep > lastEpoch { lastEpoch = ep }
                }
                let type = obj["type"] as? String ?? ""
                if type == "event_msg" || type == "response_item" || type == "turn_context" {
                    hasActivityEvents = true
                }
                let payload = obj["payload"] as? [String: Any] ?? [:]
                let pType = payload["type"] as? String ?? ""

                if lastEvent.isEmpty && type == "event_msg" && (pType == "task_started" || pType == "task_complete") {
                    lastEvent = pType
                }
                if (usedTokens == 0 || cumulativeTokens == 0) && pType == "token_count", let info = payload["info"] as? [String: Any] {
                    if let win = (info["model_context_window"] as? NSNumber)?.intValue, win > 0 {
                        limitTokens = win
                    }
                    if usedTokens == 0, let lastUsage = info["last_token_usage"] as? [String: Any] {
                        let inp = (lastUsage["input_tokens"] as? NSNumber)?.intValue ?? 0
                        let out = (lastUsage["output_tokens"] as? NSNumber)?.intValue ?? 0
                        let total = (lastUsage["total_tokens"] as? NSNumber)?.intValue ?? (inp + out)
                        usedTokens = max(usedTokens, total)
                    }
                    if cumulativeTokens == 0, let totalUsage = info["total_token_usage"] as? [String: Any] {
                        let inp = (totalUsage["input_tokens"] as? NSNumber)?.intValue ?? 0
                        let out = (totalUsage["output_tokens"] as? NSNumber)?.intValue ?? 0
                        let total = (totalUsage["total_tokens"] as? NSNumber)?.intValue ?? (inp + out)
                        cumulativeTokens = max(cumulativeTokens, total)
                    }
                }
                if model == nil && type == "turn_context", let m = payload["model"] as? String, !m.isEmpty {
                    model = m
                }
                if lastActivity.isEmpty && type == "response_item" && pType == "message" {
                    if let content = payload["content"] as? [[String: Any]] {
                        for part in content {
                            if let t = part["text"] as? String, !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                lastActivity = HarnessTextHelpers.compactTitle(t, fallback: "", maxLen: 120)
                                break
                            }
                        }
                    }
                }
                if !lastEvent.isEmpty && usedTokens > 0 && cumulativeTokens > 0 && !lastActivity.isEmpty && model != nil {
                    break
                }
            }
            if !lastEvent.isEmpty && usedTokens > 0 && cumulativeTokens > 0 {
                break
            }
        }

        let info = RolloutTailInfo(
            mtimeNs: stamp.mtimeNs,
            size: stamp.size,
            lastEventType: lastEvent,
            hasActivityEvents: hasActivityEvents,
            usedTokens: usedTokens,
            cumulativeTokens: cumulativeTokens,
            limitTokens: limitTokens,
            lastActivity: lastActivity,
            model: model,
            lastUpdatedEpoch: lastEpoch
        )
        lock.lock()
        rolloutCache[path] = info
        lock.unlock()
        return info
    }
}
