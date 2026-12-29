import Darwin
import Foundation
import SQLite3

/// Unified WorkBuddy desktop (`~/.workbuddy`) + CodeBuddy CLI (`~/.codebuddy`) adapter.
public final class WorkBuddyAdapter: HarnessAdapter, @unchecked Sendable {
    public let kind: HarnessKind = .workbuddy

    private let wbDir: URL
    private let cbDir: URL
    private let wbDB: URL
    private let lock = NSLock()

    private struct JsonlTailStats {
        let mtimeNs: Int64
        let size: Int64
        let title: String
        let preview: String
        let cwd: String
        let model: String
        let contextTokens: Int
        let segments: [ContextSegment]
        let terminalStopReason: String
        let lastEpoch: Int
    }

    private var jsonlCache: [String: JsonlTailStats] = [:]

    public init(workbuddyDir: URL? = nil, codebuddyDir: URL? = nil) {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let wb = workbuddyDir ?? home.appendingPathComponent(".workbuddy")
        let cb = codebuddyDir ?? home.appendingPathComponent(".codebuddy")
        self.wbDir = wb
        self.cbDir = cb
        self.wbDB = wb.appendingPathComponent("workbuddy.db")
    }

    public func isInstalled() -> Bool {
        let fm = FileManager.default
        if fm.fileExists(atPath: wbDB.path) || fm.fileExists(atPath: wbDir.appendingPathComponent("projects").path) {
            return true
        }
        if AppConfig.shared.scanCodeBuddyCLI && fm.fileExists(atPath: cbDir.appendingPathComponent("projects").path) {
            return true
        }
        return false
    }

    public func watchDirectories() -> [URL] {
        let fm = FileManager.default
        var dirs: [URL] = []
        if fm.fileExists(atPath: wbDir.path) { dirs.append(wbDir) }
        if AppConfig.shared.scanCodeBuddyCLI && fm.fileExists(atPath: cbDir.path) { dirs.append(cbDir) }
        return dirs
    }

    public func clearCaches() {
        lock.lock()
        jsonlCache.removeAll()
        lock.unlock()
    }

    public func probeQuota(force: Bool) -> HarnessQuotaSlot {
        // WorkBuddy does not currently persist a remaining quota percentage locally.
        HarnessQuotaSlot(
            harness: .workbuddy,
            remainingPct: nil,
            resetEpoch: nil,
            resetLabel: L10n.t("暂无本地额度", "No local quota"),
            plan: nil,
            source: "no_local_quota",
            available: false
        )
    }

    public func collectConversations(maxPerProject: Int, isHUDExpanded: Bool) -> HarnessCollectionResult {
        var buckets: [String: (name: String, path: String, convs: [ConversationItem])] = [:]
        var seenSessionIds = Set<String>()
        var usedJsonlPaths = Set<String>()
        var errMsg: String?

        // 1. WorkBuddy Desktop DB
        if FileManager.default.fileExists(atPath: wbDB.path) {
            let res = collectFromWorkBuddyDB(maxPerProject: maxPerProject, usedPaths: &usedJsonlPaths)
            errMsg = res.error
            for conv in res.conversations {
                let sid = conv.nativeSessionId ?? conv.id
                seenSessionIds.insert(sid)
                let path = WorkspaceNormalizer.normalizePath(conv.workspacePath ?? "")
                let name = WorkspaceNormalizer.displayName(for: path, fallback: "WorkBuddy")
                let key = WorkspaceNormalizer.mergeKey(workspacePath: path, fallbackName: name, fallbackId: conv.id)
                if var b = buckets[key] {
                    b.convs.append(conv)
                    buckets[key] = b
                } else {
                    buckets[key] = (name, path, [conv])
                }
            }
        }

        // 2. CodeBuddy CLI (merged when enabled)
        if AppConfig.shared.scanCodeBuddyCLI && FileManager.default.fileExists(atPath: cbDir.appendingPathComponent("projects").path) {
            let cliConvs = collectFromCodeBuddyCLI(excludingSessionIds: seenSessionIds, maxCount: max(8, maxPerProject * 2), usedPaths: &usedJsonlPaths)
            for conv in cliConvs {
                let path = WorkspaceNormalizer.normalizePath(conv.workspacePath ?? "")
                let name = WorkspaceNormalizer.displayName(for: path, fallback: "CodeBuddy")
                let key = WorkspaceNormalizer.mergeKey(workspacePath: path, fallbackName: name, fallbackId: conv.id)
                if var b = buckets[key] {
                    b.convs.append(conv)
                    buckets[key] = b
                } else {
                    buckets[key] = (name, path, [conv])
                }
            }
        }

        lock.lock()
        if !usedJsonlPaths.isEmpty {
            jsonlCache = jsonlCache.filter { usedJsonlPaths.contains($0.key) }
        }
        if jsonlCache.count > 1000 {
            let keep = jsonlCache.sorted { $0.value.lastEpoch > $1.value.lastEpoch }.prefix(1000)
            jsonlCache = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
        }
        lock.unlock()

        let projects = buckets.map { key, b in
            RawHarnessProject(
                source: .workbuddy,
                rawProjectId: "wb:\(key)",
                name: b.name,
                workspacePath: b.path,
                conversations: Array(b.convs.sorted { $0.updatedEpoch > $1.updatedEpoch }.prefix(max(4, maxPerProject)))
            )
        }
        return HarnessCollectionResult(projects: projects, error: errMsg)
    }

    public func jumpAction(for conversation: ConversationItem, worker: WorkerItem?, project: ProjectItem) -> HarnessJumpAction {
        if conversation.id.hasPrefix("cb:") {
            let sid = conversation.nativeSessionId ?? String(conversation.id.dropFirst(3))
            let cmd = "codebuddy --resume \(sid)"
            return HarnessJumpAction(
                bundleIdentifiers: [],
                appPaths: [],
                workspacePath: conversation.workspacePath ?? project.workspacePath,
                copyText: cmd,
                toastMessage: L10n.t("已复制 \(cmd)", "Copied \(cmd)"),
                cliProcessHint: "codebuddy",
                cliSessionId: sid
            )
        }
        return HarnessJumpAction(
            bundleIdentifiers: ["com.tencent.workbuddy.mac"],
            appPaths: ["/Applications/WorkBuddy.app"],
            workspacePath: conversation.workspacePath ?? project.workspacePath,
            copyText: nil,
            toastMessage: L10n.t("已切回 WorkBuddy", "Switched to WorkBuddy")
        )
    }

    private func collectFromWorkBuddyDB(maxPerProject: Int, usedPaths: inout Set<String>) -> (conversations: [ConversationItem], error: String?) {
        guard let db = SQLiteReadOnly.open(path: wbDB.path) else {
            return ([], L10n.t("WorkBuddy workbuddy.db 暂时无法只读打开", "WorkBuddy workbuddy.db temporarily unavailable (read-only)"))
        }
        defer { SQLiteReadOnly.close(db) }

        let nowEpoch = Int(Date().timeIntervalSince1970)

        // Session usage map
        var usageBySession: [String: (used: Int, size: Int)] = [:]
        var uStmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "SELECT session_id, used, size FROM session_usage", -1, &uStmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(uStmt) }
            while sqlite3_step(uStmt) == SQLITE_ROW {
                let sid = SQLiteReadOnly.columnText(uStmt, 0)
                let used = Int(SQLiteReadOnly.columnInt64(uStmt, 1))
                let size = Int(SQLiteReadOnly.columnInt64(uStmt, 2))
                if !sid.isEmpty { usageBySession[sid] = (used, size) }
            }
        }

        // Automations + runtime state (optionally read running_conversation_id for exact binding)
        var activeAutomations: [BackgroundTaskItem] = []
        var automationsBySession: [String: [BackgroundTaskItem]] = [:]
        var matchedAutomationIds = Set<String>()
        var aStmt: OpaquePointer?
        let aSQLWithConv = """
            SELECT a.id, a.name, a.status, COALESCE(r.running, 0), COALESCE(r.last_error, ''), COALESCE(r.running_conversation_id, '')
            FROM automations a
            LEFT JOIN automation_runtime_state r ON a.id = r.automation_id
            WHERE a.deleted_at IS NULL
            """
        let aSQLBasic = """
            SELECT a.id, a.name, a.status, COALESCE(r.running, 0), COALESCE(r.last_error, '')
            FROM automations a
            LEFT JOIN automation_runtime_state r ON a.id = r.automation_id
            WHERE a.deleted_at IS NULL
            """
        let hasConvCol = sqlite3_prepare_v2(db, aSQLWithConv, -1, &aStmt, nil) == SQLITE_OK
        if hasConvCol || sqlite3_prepare_v2(db, aSQLBasic, -1, &aStmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(aStmt) }
            while sqlite3_step(aStmt) == SQLITE_ROW {
                let aid = SQLiteReadOnly.columnText(aStmt, 0)
                let name = SQLiteReadOnly.columnText(aStmt, 1)
                let st = SQLiteReadOnly.columnText(aStmt, 2)
                let running = SQLiteReadOnly.columnInt64(aStmt, 3) != 0
                let err = SQLiteReadOnly.columnText(aStmt, 4)
                let runningConvId = hasConvCol ? SQLiteReadOnly.columnText(aStmt, 5) : ""
                if running || st.uppercased() == "ACTIVE" {
                    let task = BackgroundTaskItem(
                        id: "wb-auto-\(aid)",
                        kind: "schedule",
                        title: name.isEmpty ? L10n.t("定时自动化", "Automation") : name,
                        status: running ? "running" : (!err.isEmpty ? "error" : "waiting"),
                        commandOrPrompt: "",
                        logTail: err
                    )
                    activeAutomations.append(task)
                    if !runningConvId.isEmpty {
                        automationsBySession[runningConvId, default: []].append(task)
                        matchedAutomationIds.insert(task.id)
                    }
                }
            }
        }
        let unmatchedAutomations = activeAutomations.filter { !matchedAutomationIds.contains($0.id) }
        var attachedAutomationIds = Set<String>()
        var attachedFallbackAutomations = false

        // Index project jsonl paths by sessionId
        let jsonlMap = indexProjectJsonls(root: wbDir.appendingPathComponent("projects"))

        // Sessions
        var convs: [ConversationItem] = []
        var sStmt: OpaquePointer?
        let sSQLWithRel = """
            SELECT id, cwd, title, custom_title, status, updated_at, last_activity_at, model, context_window, unread, is_background_automation, COALESCE(released_from_automation_id, '')
            FROM sessions
            WHERE deleted_at IS NULL
            ORDER BY COALESCE(last_activity_at, updated_at) DESC
            LIMIT 80
            """
        let sSQLBasic = """
            SELECT id, cwd, title, custom_title, status, updated_at, last_activity_at, model, context_window, unread, is_background_automation
            FROM sessions
            WHERE deleted_at IS NULL
            ORDER BY COALESCE(last_activity_at, updated_at) DESC
            LIMIT 80
            """
        let hasRelCol = sqlite3_prepare_v2(db, sSQLWithRel, -1, &sStmt, nil) == SQLITE_OK
        if hasRelCol || sqlite3_prepare_v2(db, sSQLBasic, -1, &sStmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(sStmt) }
            while sqlite3_step(sStmt) == SQLITE_ROW {
                let sid = SQLiteReadOnly.columnText(sStmt, 0)
                let cwd = SQLiteReadOnly.columnText(sStmt, 1)
                let rawTitle = SQLiteReadOnly.columnText(sStmt, 2)
                let customTitle = SQLiteReadOnly.columnText(sStmt, 3)
                let statusStr = SQLiteReadOnly.columnText(sStmt, 4).lowercased()
                let updatedRaw = SQLiteReadOnly.columnInt64(sStmt, 5)
                let lastActRaw = SQLiteReadOnly.columnInt64(sStmt, 6)
                let modelRaw = SQLiteReadOnly.columnText(sStmt, 7)
                let ctxWin = Int(SQLiteReadOnly.columnInt64(sStmt, 8))
                let unread = SQLiteReadOnly.columnInt64(sStmt, 9) != 0
                let isAuto = SQLiteReadOnly.columnInt64(sStmt, 10) != 0
                let relAutoId = hasRelCol ? SQLiteReadOnly.columnText(sStmt, 11) : ""

                let tsRaw = max(updatedRaw, lastActRaw)
                let updatedEpoch = tsRaw > 10_000_000_000 ? Int(tsRaw / 1000) : Int(tsRaw)
                let jsonlStats: JsonlTailStats?
                if let jUrl = jsonlMap[sid] {
                    usedPaths.insert(jUrl.path)
                    jsonlStats = inspectJsonlTail(url: jUrl)
                } else {
                    jsonlStats = nil
                }
                let effectiveUpdated = max(updatedEpoch, jsonlStats?.lastEpoch ?? 0)

                let usage = usageBySession[sid]
                let usedTokens = max(usage?.used ?? 0, jsonlStats?.contextTokens ?? 0)
                let limitTokens = (usage?.size ?? 0) > 0 ? usage!.size : (ctxWin > 0 ? ctxWin : 200_000)
                let usedPct = limitTokens > 0 ? min(100.0, ((Double(usedTokens) / Double(limitTokens)) * 1000.0).rounded() / 10.0) : 0.0

                let isRunning = (statusStr == "running" || statusStr == "working") || (statusStr == "active" && (nowEpoch - effectiveUpdated) < 90 && jsonlStats?.terminalStopReason != "end_turn")
                var bgList: [BackgroundTaskItem] = automationsBySession[sid] ?? []
                if bgList.isEmpty && !relAutoId.isEmpty {
                    let targetTaskId = "wb-auto-\(relAutoId)"
                    if !attachedAutomationIds.contains(targetTaskId),
                       let exact = unmatchedAutomations.first(where: { $0.id == targetTaskId }) {
                        bgList = [exact]
                        attachedAutomationIds.insert(targetTaskId)
                    }
                }
                if isAuto && bgList.isEmpty && !attachedFallbackAutomations {
                    let rest = unmatchedAutomations.filter { !attachedAutomationIds.contains($0.id) }
                    if !rest.isEmpty {
                        bgList = rest
                        rest.forEach { attachedAutomationIds.insert($0.id) }
                        attachedFallbackAutomations = true
                    }
                }
                let hasBg = !bgList.isEmpty

                let titleBase = !customTitle.isEmpty ? customTitle : (!rawTitle.isEmpty ? rawTitle : (jsonlStats?.title ?? ""))
                let title = HarnessTextHelpers.compactTitle(titleBase, fallback: "WorkBuddy-\(String(sid.prefix(6)))")
                let preview = HarnessTextHelpers.compactTitle(jsonlStats?.preview ?? "", fallback: L10n.t("WorkBuddy 会话", "WorkBuddy session"), maxLen: 140)
                let modelName = HarnessTextHelpers.humanizeModel(!modelRaw.isEmpty ? modelRaw : (jsonlStats?.model ?? "WorkBuddy"))

                let tel = TelemetryInfo(
                    model: modelName,
                    usedTokens: usedTokens,
                    limitTokens: limitTokens,
                    usedPct: usedPct,
                    compacted: false,
                    alertLevel: HarnessTextHelpers.alertLevel(usedPct: usedPct),
                    segments: jsonlStats?.segments ?? [],
                    cacheLastHitPct: nil,
                    cacheSessionHitPct: nil,
                    thinkingPct: nil,
                    estimatedCostUsd: nil,
                    subagentsCostUsd: nil,
                    activeBgCount: bgList.count,
                    backgroundTasks: bgList,
                    checkpointsCount: 0,
                    activeCheckpointTitle: "",
                    lastActivity: preview,
                    codexActive: false,
                    codexTask: nil
                )

                let wStatus = isRunning ? "working" : (unread ? "unread" : (hasBg ? "waiting" : "idle"))
                let wPose = isRunning ? "coding" : (unread ? "unread_sign" : (hasBg ? "waiting_bg" : "sleeping"))
                let worker = WorkerItem(
                    id: "wb:\(sid):main",
                    conversationId: "wb:\(sid)",
                    source: .workbuddy,
                    name: isAuto ? L10n.t("定时任务", "Scheduled") : L10n.t("主对话", "Main"),
                    role: isAuto ? L10n.t("自动化", "Automation") : L10n.t("主对话", "Main"),
                    avatarKey: "purple",
                    model: modelName,
                    workspaceMode: "inherit",
                    status: wStatus,
                    actionPose: wPose,
                    mentionTarget: "",
                    stepCount: 0,
                    assignedTask: title,
                    latestPost: preview,
                    latestPostEpoch: effectiveUpdated,
                    hasRecentBubble: unread,
                    isMainConversation: true,
                    telemetry: tel
                )

                convs.append(ConversationItem(
                    id: "wb:\(sid)",
                    source: .workbuddy,
                    title: title,
                    preview: preview,
                    isRunning: isRunning,
                    isUnread: !isRunning && unread,
                    isPinned: false,
                    isSwarm: false,
                    goalTitle: "",
                    goalLine: bgList.first?.title ?? "",
                    stepCount: 0,
                    updatedEpoch: effectiveUpdated,
                    needsInput: false,
                    needsInputReason: "",
                    workspacePath: cwd.isEmpty ? (jsonlStats?.cwd ?? "") : cwd,
                    nativeSessionId: sid,
                    resumeCommand: nil,
                    telemetry: tel,
                    workers: [worker]
                ))
            }
        }
        return (convs, nil)
    }

    private func collectFromCodeBuddyCLI(excludingSessionIds: Set<String>, maxCount: Int, usedPaths: inout Set<String>) -> [ConversationItem] {
        let fm = FileManager.default
        let nowEpoch = Int(Date().timeIntervalSince1970)

        // Check live PID heartbeats
        var liveSessionIds = Set<String>()
        let sessionsDir = cbDir.appendingPathComponent("sessions")
        if let items = try? fm.contentsOfDirectory(at: sessionsDir, includingPropertiesForKeys: nil) {
            for url in items where url.pathExtension == "json" {
                guard let data = try? Data(contentsOf: url),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let sid = obj["sessionId"] as? String else { continue }
                let pid = (obj["pid"] as? NSNumber)?.int32Value ?? 0
                if pid > 0 && kill(pid, 0) == 0 {
                    liveSessionIds.insert(sid)
                }
            }
        }

        let map = indexProjectJsonls(root: cbDir.appendingPathComponent("projects"))
        var items = map.filter { !excludingSessionIds.contains($0.key) }
            .map { (sid: $0.key, url: $0.value, mtime: TailFileReader.mtimeEpoch(at: $0.value)) }
            .filter { liveSessionIds.contains($0.sid) || (nowEpoch - $0.mtime) < (14 * 86400) }
        items.sort { $0.mtime > $1.mtime }

        var convs: [ConversationItem] = []
        for entry in items.prefix(maxCount) {
            usedPaths.insert(entry.url.path)
            let stats = inspectJsonlTail(url: entry.url)
            let isLive = liveSessionIds.contains(entry.sid) && (nowEpoch - entry.mtime) < 120 && stats?.terminalStopReason != "end_turn"
            let title = HarnessTextHelpers.compactTitle(stats?.title ?? "", fallback: "CodeBuddy-\(String(entry.sid.prefix(6)))")
            let preview = HarnessTextHelpers.compactTitle(stats?.preview ?? "", fallback: L10n.t("CodeBuddy CLI 会话", "CodeBuddy CLI session"), maxLen: 140)
            let used = stats?.contextTokens ?? 0
            let limit = 200_000
            let pct = min(100.0, ((Double(used) / Double(limit)) * 1000.0).rounded() / 10.0)
            let modelName = HarnessTextHelpers.humanizeModel(stats?.model ?? "CodeBuddy")

            let tel = TelemetryInfo(
                model: modelName,
                usedTokens: used,
                limitTokens: limit,
                usedPct: pct,
                compacted: false,
                alertLevel: HarnessTextHelpers.alertLevel(usedPct: pct),
                segments: stats?.segments ?? [],
                cacheLastHitPct: nil,
                cacheSessionHitPct: nil,
                thinkingPct: nil,
                estimatedCostUsd: nil,
                subagentsCostUsd: nil,
                activeBgCount: 0,
                backgroundTasks: [],
                checkpointsCount: 0,
                activeCheckpointTitle: "",
                lastActivity: preview,
                codexActive: false,
                codexTask: nil
            )
            let wStatus = isLive ? "working" : "idle"
            let worker = WorkerItem(
                id: "cb:\(entry.sid):main",
                conversationId: "cb:\(entry.sid)",
                source: .workbuddy,
                name: "CLI",
                role: L10n.t("主对话", "Main"),
                avatarKey: "purple",
                model: modelName,
                workspaceMode: "inherit",
                status: wStatus,
                actionPose: isLive ? "coding" : "sleeping",
                mentionTarget: "",
                stepCount: 0,
                assignedTask: title,
                latestPost: preview,
                latestPostEpoch: max(entry.mtime, stats?.lastEpoch ?? 0),
                hasRecentBubble: false,
                isMainConversation: true,
                telemetry: tel
            )
            convs.append(ConversationItem(
                id: "cb:\(entry.sid)",
                source: .workbuddy,
                title: title,
                preview: preview,
                isRunning: isLive,
                isUnread: false,
                isPinned: false,
                isSwarm: false,
                goalTitle: "",
                goalLine: "",
                stepCount: 0,
                updatedEpoch: max(entry.mtime, stats?.lastEpoch ?? 0),
                needsInput: false,
                needsInputReason: "",
                workspacePath: stats?.cwd ?? "",
                nativeSessionId: entry.sid,
                resumeCommand: "codebuddy --resume \(entry.sid)",
                telemetry: tel,
                workers: [worker]
            ))
        }
        return convs
    }

    private func indexProjectJsonls(root: URL) -> [String: URL] {
        let fm = FileManager.default
        guard let projDirs = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else {
            return [:]
        }
        var out: [String: URL] = [:]
        for pDir in projDirs {
            guard (try? pDir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
                  let files = try? fm.contentsOfDirectory(at: pDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
                continue
            }
            for f in files where f.pathExtension == "jsonl" {
                let sid = f.deletingPathExtension().lastPathComponent
                if !sid.isEmpty {
                    out[sid] = f
                }
            }
        }
        return out
    }

    private func inspectJsonlTail(url: URL) -> JsonlTailStats? {
        guard let stamp = TailFileReader.fileStamp(at: url) else { return nil }
        let key = url.path
        lock.lock()
        if let cached = jsonlCache[key], cached.mtimeNs == stamp.mtimeNs && cached.size == stamp.size {
            lock.unlock()
            return cached
        }
        lock.unlock()

        let tailLines = TailFileReader.readTailLines(at: url, maxBytes: 128 * 1024)
        var title = ""
        var preview = ""
        var cwd = ""
        var model = ""
        var contextTokens = 0
        var segments: [ContextSegment] = []
        var stopReason = ""
        var seenNewerTurnActivity = false
        var lastEpoch = Int(stamp.mtimeNs / 1_000_000_000)

        for line in tailLines.reversed() {
            guard let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            if cwd.isEmpty, let c = obj["cwd"] as? String, !c.isEmpty { cwd = c }
            if let ts = obj["timestamp"] as? String {
                let ep = NativeProbeHelpers.parseIsoEpoch(ts)
                if ep > lastEpoch { lastEpoch = ep }
            }
            let type = obj["type"] as? String ?? ""
            if title.isEmpty && type == "ai-title", let t = obj["aiTitle"] as? String {
                title = t
            }
            if stopReason.isEmpty && !seenNewerTurnActivity && type == "acp-terminal-state", let sr = obj["stopReason"] as? String {
                stopReason = sr
            }
            if type == "message" || type == "tool_call" || type == "tool-call" || type == "thinking" {
                seenNewerTurnActivity = true
            }
            if contextTokens == 0 && type == "context-usage" {
                contextTokens = (obj["contextTokens"] as? NSNumber)?.intValue ?? 0
                if let cats = obj["usageByCategory"] as? [String: Any] {
                    segments = Self.mapUsageSegments(cats, total: contextTokens)
                }
            }
            if model.isEmpty, let pd = obj["providerData"] as? [String: Any], let m = pd["model"] as? String, !m.isEmpty {
                model = m
            }
            if preview.isEmpty && type == "message" {
                if let content = obj["content"] as? [[String: Any]] {
                    for part in content {
                        if let t = part["text"] as? String, !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            preview = t
                            break
                        }
                    }
                } else if let t = obj["content"] as? String, !t.isEmpty {
                    preview = t
                }
            }
        }

        let stats = JsonlTailStats(
            mtimeNs: stamp.mtimeNs,
            size: stamp.size,
            title: title,
            preview: preview,
            cwd: cwd,
            model: model,
            contextTokens: contextTokens,
            segments: segments,
            terminalStopReason: stopReason,
            lastEpoch: lastEpoch
        )
        lock.lock()
        jsonlCache[key] = stats
        lock.unlock()
        return stats
    }

    public static func mapUsageSegments(_ usageByCategory: [String: Any], total: Int) -> [ContextSegment] {
        let defs: [(key: String, name: String, color: String)] = [
            ("systemPrompt", L10n.t("系统提示", "System Prompt"), "indigo"),
            ("conversation", L10n.t("对话内容", "Conversation"), "emerald"),
            ("tools", L10n.t("工具定义", "Tools"), "sky"),
            ("mcp", "MCP", "amber"),
            ("skills", L10n.t("技能", "Skills"), "pink")
        ]
        var sum = max(1, total)
        let rawSum = defs.reduce(0) { $0 + ((usageByCategory[$1.key] as? NSNumber)?.intValue ?? 0) }
        if rawSum > sum { sum = rawSum }
        return defs.compactMap { def in
            let tok = (usageByCategory[def.key] as? NSNumber)?.intValue ?? 0
            guard tok > 0 else { return nil }
            let pct = ((Double(tok) / Double(sum)) * 1000.0).rounded() / 10.0
            return ContextSegment(key: def.key, name: def.name, colorKey: def.color, tokens: tok, pct: pct)
        }
    }
}
