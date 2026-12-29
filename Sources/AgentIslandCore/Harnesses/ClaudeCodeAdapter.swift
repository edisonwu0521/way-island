import Darwin
import Foundation

/// Read-only adapter for Claude Code (`~/.claude/projects`, `subagents`, `teams`, `tasks`, and optional statusLine quota cache).
public final class ClaudeCodeAdapter: HarnessAdapter, @unchecked Sendable {
    public let kind: HarnessKind = .claudeCode

    private let claudeDir: URL
    private let projectsDir: URL
    private let teamsDir: URL
    private let tasksDir: URL
    private let customQuotaCacheURL: URL?
    private let lock = NSLock()

    private struct SessionTailInfo {
        let mtimeNs: Int64
        let size: Int64
        let cwd: String
        let title: String
        let preview: String
        let model: String
        let usedTokens: Int
        let limitTokens: Int
        let cacheHitPct: Double?
        let hasPendingToolUse: Bool
        let hasExplicitAskUserQuestion: Bool
        let lastRole: String
        let lastEpoch: Int
    }

    public static func isExplicitUserPromptTool(toolName: String) -> Bool {
        let lower = toolName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lower == "askuserquestion" || lower == "exitplanmode"
    }

    public static func evaluateNeedsInput(hasExplicitAskUserQuestion: Bool, hasPendingToolUse: Bool, lastEpoch: Int, nowEpoch: Int) -> (needsInput: Bool, reason: String) {
        // Without hooks, Claude Code JSONL cannot distinguish a running tool (Bash/WebFetch/Edit)
        // from a permission prompt. Trigger needsInput strictly on explicit user-prompt tools.
        if hasExplicitAskUserQuestion {
            if lastEpoch <= 0 || (nowEpoch - lastEpoch) <= 1800 {
                return (true, L10n.t("等待你回答提问", "Waiting for your answer"))
            }
            return (false, "")
        }
        return (false, "")
    }

    public static func computeIsRunning(needsInput: Bool, hasPendingToolUse: Bool, lastEpoch: Int, nowEpoch: Int, hasLiveProcess: Bool = false) -> Bool {
        !needsInput && (((nowEpoch - lastEpoch) < 35) || (hasPendingToolUse && (nowEpoch - lastEpoch) < 240) || (hasLiveProcess && (nowEpoch - lastEpoch) < 120))
    }

    private func readLiveSessionIds() -> Set<String> {
        let fm = FileManager.default
        let sessionsDir = claudeDir.appendingPathComponent("sessions")
        guard let items = try? fm.contentsOfDirectory(at: sessionsDir, includingPropertiesForKeys: nil) else {
            return []
        }
        var live = Set<String>()
        for url in items where url.pathExtension == "json" {
            guard let data = try? Data(contentsOf: url),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let sid = (obj["sessionId"] as? String) ?? (obj["session_id"] as? String) else { continue }
            let pid = (obj["pid"] as? NSNumber)?.int32Value ?? 0
            if pid > 0 && kill(pid, 0) == 0 {
                live.insert(sid)
            }
        }
        return live
    }

    private var sessionCache: [String: SessionTailInfo] = [:]

    public init(claudeDir: URL? = nil, quotaCacheURL: URL? = nil) {
        let base = claudeDir ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude")
        self.claudeDir = base
        self.projectsDir = base.appendingPathComponent("projects")
        self.teamsDir = base.appendingPathComponent("teams")
        self.tasksDir = base.appendingPathComponent("tasks")
        self.customQuotaCacheURL = quotaCacheURL
    }

    public func isInstalled() -> Bool {
        let fm = FileManager.default
        if fm.fileExists(atPath: projectsDir.path) || fm.fileExists(atPath: claudeDir.appendingPathComponent("settings.json").path) {
            return true
        }
        let home = fm.homeDirectoryForCurrentUser.path
        for cand in ["\(home)/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"] where fm.isExecutableFile(atPath: cand) {
            return true
        }
        return false
    }

    public func watchDirectories() -> [URL] {
        let fm = FileManager.default
        return [projectsDir, teamsDir, tasksDir].filter { fm.fileExists(atPath: $0.path) }
    }

    public func clearCaches() {
        lock.lock()
        sessionCache.removeAll()
        lock.unlock()
    }

    public func probeQuota(force: Bool) -> HarnessQuotaSlot {
        let targetURL = customQuotaCacheURL ?? AppConstants.claudeQuotaCacheURL
        guard let data = try? Data(contentsOf: targetURL),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return HarnessQuotaSlot(
                harness: .claudeCode,
                remainingPct: nil,
                resetEpoch: nil,
                resetLabel: L10n.t("需配置 statusLine", "Setup statusLine"),
                plan: nil,
                source: "statusline_not_configured",
                available: false
            )
        }
        return Self.parseQuotaCache(obj)
    }

    public static func parseQuotaCache(_ obj: [String: Any], nowEpoch: Int = Int(Date().timeIntervalSince1970)) -> HarnessQuotaSlot {
        // Prefer seven_day if present, fallback to five_hour
        let seven = obj["seven_day"] as? [String: Any]
        let five = obj["five_hour"] as? [String: Any]
        let chosen = seven ?? five
        let labelPrefix = seven != nil ? "7d " : "5h "
        guard let chosen, let used = (chosen["used_percentage"] as? NSNumber)?.doubleValue else {
            return HarnessQuotaSlot(
                harness: .claudeCode,
                remainingPct: nil,
                resetEpoch: nil,
                resetLabel: L10n.t("等待首次回复", "Awaiting reply"),
                plan: nil,
                source: "statusline_pending",
                available: false
            )
        }
        let resetEpoch = (chosen["resets_at"] as? NSNumber)?.intValue
        let remaining: Double
        if let resetEpoch, resetEpoch > 0, nowEpoch >= resetEpoch {
            remaining = 100.0
        } else {
            remaining = (max(0.0, min(100.0, 100.0 - used)) * 10.0).rounded() / 10.0
        }
        let resetStr = HarnessTextHelpers.formatResetCountdown(epoch: resetEpoch)
        return HarnessQuotaSlot(
            harness: .claudeCode,
            remainingPct: remaining,
            resetEpoch: resetEpoch,
            resetLabel: resetStr.isEmpty ? labelPrefix.trimmingCharacters(in: .whitespaces) : "\(labelPrefix)\(resetStr)",
            plan: obj["model"] as? String,
            source: "claude_statusline",
            available: true
        )
    }

    public func collectConversations(maxPerProject: Int, isHUDExpanded: Bool) -> HarnessCollectionResult {
        let fm = FileManager.default
        guard fm.fileExists(atPath: projectsDir.path),
              let projDirs = try? fm.contentsOfDirectory(at: projectsDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else {
            return HarnessCollectionResult(projects: [], error: nil)
        }

        let nowEpoch = Int(Date().timeIntervalSince1970)
        let cutoff = nowEpoch - (14 * 86400)
        let liveSessionIds = readLiveSessionIds()
        let teamInfo = readTeamsAndTasks(nowEpoch: nowEpoch)
        var usedCacheKeys = Set<String>()

        var buckets: [String: (name: String, path: String, convs: [ConversationItem])] = [:]

        for pDir in projDirs {
            guard (try? pDir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
                  let entries = try? fm.contentsOfDirectory(at: pDir, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]) else {
                continue
            }

            var sessionFiles = entries.filter { $0.pathExtension == "jsonl" }
                .map { (url: $0, mtime: TailFileReader.mtimeEpoch(at: $0)) }
                .filter { $0.mtime >= cutoff }
            sessionFiles.sort { $0.mtime > $1.mtime }

            for item in sessionFiles.prefix(max(4, maxPerProject)) {
                let sid = item.url.deletingPathExtension().lastPathComponent
                usedCacheKeys.insert(item.url.path)
                guard let info = inspectSession(url: item.url) else { continue }
                let mainNeeds = Self.evaluateNeedsInput(
                    hasExplicitAskUserQuestion: info.hasExplicitAskUserQuestion,
                    hasPendingToolUse: info.hasPendingToolUse,
                    lastEpoch: info.lastEpoch,
                    nowEpoch: nowEpoch
                )
                let mainIsRunning = Self.computeIsRunning(
                    needsInput: mainNeeds.needsInput,
                    hasPendingToolUse: info.hasPendingToolUse,
                    lastEpoch: info.lastEpoch,
                    nowEpoch: nowEpoch,
                    hasLiveProcess: liveSessionIds.contains(sid)
                )

                let normPath = WorkspaceNormalizer.normalizePath(info.cwd)
                let projName = WorkspaceNormalizer.displayName(for: normPath, fallback: pDir.lastPathComponent)
                let key = WorkspaceNormalizer.mergeKey(workspacePath: normPath, fallbackName: projName, fallbackId: pDir.lastPathComponent)

                // Subagents sibling folder: <sessionId>/subagents/agent-*.jsonl
                let subagentsDir = pDir.appendingPathComponent("\(sid)/subagents")
                var subWorkers: [WorkerItem] = []
                if fm.fileExists(atPath: subagentsDir.path),
                   let subFiles = try? fm.contentsOfDirectory(at: subagentsDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                    for sf in subFiles.filter({ $0.pathExtension == "jsonl" }).prefix(5) {
                        let aid = sf.deletingPathExtension().lastPathComponent
                        usedCacheKeys.insert(sf.path)
                        let sInfo = inspectSession(url: sf)
                        let sRun = sInfo.map {
                            let sNeeds = Self.evaluateNeedsInput(
                                hasExplicitAskUserQuestion: $0.hasExplicitAskUserQuestion,
                                hasPendingToolUse: $0.hasPendingToolUse,
                                lastEpoch: $0.lastEpoch,
                                nowEpoch: nowEpoch
                            )
                            return Self.computeIsRunning(
                                needsInput: sNeeds.needsInput,
                                hasPendingToolUse: $0.hasPendingToolUse,
                                lastEpoch: $0.lastEpoch,
                                nowEpoch: nowEpoch
                            )
                        } ?? false
                        subWorkers.append(WorkerItem(
                            id: "cc:\(sid):\(aid)",
                            conversationId: "cc:\(sid)",
                            source: .claudeCode,
                            name: aid.replacingOccurrences(of: "agent-", with: "sub-"),
                            role: L10n.t("分身", "Subagent"),
                            avatarKey: "amber",
                            model: sInfo?.model ?? info.model,
                            workspaceMode: "inherit",
                            status: sRun ? "working" : "idle",
                            actionPose: sRun ? "coding" : "sleeping",
                            mentionTarget: "",
                            stepCount: 0,
                            assignedTask: HarnessTextHelpers.compactTitle(sInfo?.title ?? aid, fallback: aid),
                            latestPost: HarnessTextHelpers.compactTitle(sInfo?.preview ?? L10n.t("子分身任务", "Subagent task"), fallback: L10n.t("子分身任务", "Subagent task"), maxLen: 120),
                            latestPostEpoch: sInfo?.lastEpoch ?? item.mtime,
                            hasRecentBubble: sRun,
                            isMainConversation: false,
                            telemetry: nil
                        ))
                    }
                }

                // Match team tasks strictly by session id (never broadcast unrelated tasks to all sessions)
                var bgTasks = teamInfo.tasksBySessionOrTeam[sid] ?? []
                for team in teamInfo.teams where team.leadSessionId == sid {
                    if let tTasks = teamInfo.tasksBySessionOrTeam[team.teamName] {
                        let existing = Set(bgTasks.map(\.id))
                        bgTasks.append(contentsOf: tTasks.filter { !existing.contains($0.id) })
                    }
                }
                let usedPct = info.limitTokens > 0 ? min(100.0, ((Double(info.usedTokens) / Double(info.limitTokens)) * 1000.0).rounded() / 10.0) : 0.0
                let isUnread = !mainIsRunning && !mainNeeds.needsInput && info.lastRole == "assistant" && (nowEpoch - info.lastEpoch) < 7200

                let tel = TelemetryInfo(
                    model: info.model,
                    usedTokens: info.usedTokens,
                    limitTokens: info.limitTokens,
                    usedPct: usedPct,
                    compacted: false,
                    alertLevel: HarnessTextHelpers.alertLevel(usedPct: usedPct),
                    segments: [],
                    cacheLastHitPct: info.cacheHitPct,
                    cacheSessionHitPct: info.cacheHitPct,
                    thinkingPct: nil,
                    estimatedCostUsd: nil,
                    subagentsCostUsd: nil,
                    activeBgCount: bgTasks.count,
                    backgroundTasks: Array(bgTasks.prefix(8)),
                    checkpointsCount: 0,
                    activeCheckpointTitle: "",
                    lastActivity: info.preview,
                    codexActive: false,
                    codexTask: nil
                )

                let mStatus = mainNeeds.needsInput ? "needs_reply" : (mainIsRunning ? "working" : (isUnread ? "unread" : (!bgTasks.isEmpty ? "waiting" : "idle")))
                let mPose = mainNeeds.needsInput ? "needs_reply" : (mainIsRunning ? "coding" : (isUnread ? "unread_sign" : (!bgTasks.isEmpty ? "waiting_bg" : "sleeping")))
                var workers: [WorkerItem] = [
                    WorkerItem(
                        id: "cc:\(sid):main",
                        conversationId: "cc:\(sid)",
                        source: .claudeCode,
                        name: L10n.t("主对话", "Main"),
                        role: L10n.t("主对话", "Main"),
                        avatarKey: "amber",
                        model: info.model,
                        workspaceMode: "inherit",
                        status: mStatus,
                        actionPose: mPose,
                        mentionTarget: "",
                        stepCount: 0,
                        assignedTask: info.title,
                        latestPost: info.preview,
                        latestPostEpoch: info.lastEpoch,
                        hasRecentBubble: isUnread || mainNeeds.needsInput,
                        needsInput: mainNeeds.needsInput,
                        needsInputReason: mainNeeds.reason,
                        isMainConversation: true,
                        telemetry: tel
                    )
                ]
                workers.append(contentsOf: subWorkers)

                let conv = ConversationItem(
                    id: "cc:\(sid)",
                    source: .claudeCode,
                    title: info.title,
                    preview: info.preview,
                    isRunning: mainIsRunning || subWorkers.contains(where: { $0.status == "working" }),
                    isUnread: isUnread,
                    isPinned: false,
                    isSwarm: workers.count > 1,
                    goalTitle: workers.count > 1 ? info.title : "",
                    goalLine: bgTasks.first?.title ?? "",
                    stepCount: 0,
                    updatedEpoch: info.lastEpoch,
                    needsInput: mainNeeds.needsInput,
                    needsInputReason: mainNeeds.reason,
                    workspacePath: normPath,
                    nativeSessionId: sid,
                    resumeCommand: "claude --resume \(sid)",
                    telemetry: tel,
                    workers: workers
                )

                if var b = buckets[key] {
                    b.convs.append(conv)
                    buckets[key] = b
                } else {
                    buckets[key] = (projName, normPath, [conv])
                }
            }
        }

        // Attach recent team members ONLY when matched by leadSessionId or normalized workspace cwd
        for team in teamInfo.teams where !team.members.isEmpty && (nowEpoch - team.mtimeEpoch) < 86_400 {
            let memberStatus = (nowEpoch - team.mtimeEpoch) < 120 ? "working" : "idle"
            let memberPose = memberStatus == "working" ? "coding" : "sleeping"
            var attached = false

            if let leadId = team.leadSessionId, !leadId.isEmpty {
                for (bKey, var bucket) in buckets {
                    if let idx = bucket.convs.firstIndex(where: { $0.nativeSessionId == leadId }) {
                        bucket.convs[idx] = Self.appendTeamMembers(to: bucket.convs[idx], team: team, status: memberStatus, pose: memberPose)
                        buckets[bKey] = bucket
                        attached = true
                        break
                    }
                }
            }

            if !attached {
                let candidateCwd = team.members.compactMap { $0.cwd.isEmpty ? nil : WorkspaceNormalizer.normalizePath($0.cwd) }.first ?? ""
                if !candidateCwd.isEmpty {
                    let targetKey = WorkspaceNormalizer.mergeKey(workspacePath: candidateCwd, fallbackName: "", fallbackId: "")
                    if var bucket = buckets[targetKey], !bucket.convs.isEmpty {
                        let sortedIndices = bucket.convs.indices.sorted { bucket.convs[$0].updatedEpoch > bucket.convs[$1].updatedEpoch }
                        if let idx = sortedIndices.first {
                            bucket.convs[idx] = Self.appendTeamMembers(to: bucket.convs[idx], team: team, status: memberStatus, pose: memberPose)
                            buckets[targetKey] = bucket
                        }
                    }
                }
            }
        }

        // Prune session cache to active keys only (fallback cap 1,000 by lastEpoch)
        lock.lock()
        if !usedCacheKeys.isEmpty {
            sessionCache = sessionCache.filter { usedCacheKeys.contains($0.key) }
        }
        if sessionCache.count > 1000 {
            let keep = sessionCache.sorted { $0.value.lastEpoch > $1.value.lastEpoch }.prefix(1000)
            sessionCache = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
        }
        lock.unlock()

        let projects = buckets.map { key, b in
            RawHarnessProject(
                source: .claudeCode,
                rawProjectId: "cc:\(key)",
                name: b.name,
                workspacePath: b.path,
                conversations: b.convs.sorted { $0.updatedEpoch > $1.updatedEpoch }
            )
        }
        return HarnessCollectionResult(projects: projects, error: nil)
    }

    private static func appendTeamMembers(to c: ConversationItem, team: TeamSummary, status: String, pose: String) -> ConversationItem {
        var existingIds = Set(c.workers.map(\.id))
        var extraWorkers: [WorkerItem] = []
        for tm in team.members where !existingIds.contains("cc:team:\(team.teamName):\(tm.name)") {
            existingIds.insert("cc:team:\(team.teamName):\(tm.name)")
            extraWorkers.append(WorkerItem(
                id: "cc:team:\(team.teamName):\(tm.name)",
                conversationId: c.id,
                source: .claudeCode,
                name: tm.name,
                role: tm.role,
                avatarKey: "orange",
                model: c.telemetry?.model ?? "Claude",
                workspaceMode: "inherit",
                status: status,
                actionPose: pose,
                mentionTarget: "",
                stepCount: 0,
                assignedTask: team.teamName,
                latestPost: L10n.t("协作群成员 · \(team.teamName)", "Team · \(team.teamName)"),
                latestPostEpoch: team.mtimeEpoch,
                hasRecentBubble: false,
                isMainConversation: false,
                telemetry: nil
            ))
        }
        guard !extraWorkers.isEmpty else { return c }
        let anyRunning = c.isRunning || extraWorkers.contains(where: { $0.status == "working" })
        return ConversationItem(
            id: c.id,
            source: c.source,
            title: c.title,
            preview: c.preview,
            isRunning: anyRunning,
            isUnread: c.isUnread,
            isPinned: c.isPinned,
            isSwarm: true,
            goalTitle: c.goalTitle.isEmpty ? c.title : c.goalTitle,
            goalLine: c.goalLine,
            stepCount: c.stepCount,
            updatedEpoch: c.updatedEpoch,
            needsInput: c.needsInput,
            needsInputReason: c.needsInputReason,
            workspacePath: c.workspacePath,
            nativeSessionId: c.nativeSessionId,
            resumeCommand: c.resumeCommand,
            telemetry: c.telemetry,
            workers: c.workers + extraWorkers
        )
    }

    public func jumpAction(for conversation: ConversationItem, worker: WorkerItem?, project: ProjectItem) -> HarnessJumpAction {
        let sid = conversation.nativeSessionId ?? conversation.id.replacingOccurrences(of: "cc:", with: "")
        let cmd = conversation.resumeCommand ?? "claude --resume \(sid)"
        return HarnessJumpAction(
            bundleIdentifiers: [],
            appPaths: [],
            workspacePath: conversation.workspacePath ?? project.workspacePath,
            copyText: cmd,
            toastMessage: L10n.t("已复制 \(cmd)（在终端粘贴即可恢复对话）", "Copied \(cmd) (paste in terminal to resume)"),
            cliProcessHint: "claude",
            cliSessionId: sid
        )
    }

    private func inspectSession(url: URL) -> SessionTailInfo? {
        guard let stamp = TailFileReader.fileStamp(at: url) else { return nil }
        let key = url.path
        lock.lock()
        if let cached = sessionCache[key], cached.mtimeNs == stamp.mtimeNs && cached.size == stamp.size {
            lock.unlock()
            return cached
        }
        lock.unlock()

        let headLines = TailFileReader.readHeadLines(at: url, maxBytes: 16 * 1024, maxLines: 12)
        let tailLines = TailFileReader.readTailLines(at: url, maxBytes: 96 * 1024)

        var cwd = ""
        var title = ""
        var preview = ""
        var model = "Claude"
        var usedTokens = 0
        var cacheHitPct: Double?
        var lastRole = ""
        var hasPendingToolUse = false
        var hasExplicitAskUserQuestion = false
        var lastEpoch = Int(stamp.mtimeNs / 1_000_000_000)

        for line in headLines {
            guard let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            if cwd.isEmpty, let c = obj["cwd"] as? String, !c.isEmpty { cwd = c }
            if title.isEmpty, (obj["type"] as? String) == "user" {
                let text = extractMessageText(from: obj["message"])
                if !text.isEmpty { title = HarnessTextHelpers.compactTitle(text, fallback: "") }
            }
        }

        var seenLatestToolState = false
        for line in tailLines.reversed() {
            guard let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            if cwd.isEmpty, let c = obj["cwd"] as? String, !c.isEmpty { cwd = c }
            if let ts = obj["timestamp"] as? String {
                let ep = NativeProbeHelpers.parseIsoEpoch(ts)
                if ep > lastEpoch { lastEpoch = ep }
            }
            let type = obj["type"] as? String ?? ""
            if type == "summary", let sum = obj["summary"] as? String, !sum.isEmpty {
                title = HarnessTextHelpers.compactTitle(sum, fallback: title)
            }
            if let msg = obj["message"] as? [String: Any] {
                if lastRole.isEmpty, let r = msg["role"] as? String { lastRole = r }
                if model == "Claude", let m = msg["model"] as? String, !m.isEmpty {
                    model = HarnessTextHelpers.humanizeModel(m)
                }
                if usedTokens == 0, let usage = msg["usage"] as? [String: Any] {
                    let inp = (usage["input_tokens"] as? NSNumber)?.intValue ?? 0
                    let cacheRead = (usage["cache_read_input_tokens"] as? NSNumber)?.intValue ?? 0
                    let cacheCreate = (usage["cache_creation_input_tokens"] as? NSNumber)?.intValue ?? 0
                    let out = (usage["output_tokens"] as? NSNumber)?.intValue ?? 0
                    let denom = inp + cacheRead + cacheCreate
                    usedTokens = denom + out
                    if denom > 0 {
                        cacheHitPct = ((Double(cacheRead) / Double(denom)) * 1000.0).rounded() / 10.0
                    }
                }
                if !seenLatestToolState {
                    let msgRole = (msg["role"] as? String) ?? type
                    if let content = msg["content"] as? [[String: Any]] {
                        for part in content.reversed() {
                            let pt = part["type"] as? String ?? ""
                            if pt == "tool_result" {
                                seenLatestToolState = true
                                break
                            }
                            if pt == "tool_use" {
                                seenLatestToolState = true
                                hasPendingToolUse = true
                                let toolName = (part["name"] as? String) ?? ""
                                if Self.isExplicitUserPromptTool(toolName: toolName) {
                                    hasExplicitAskUserQuestion = true
                                }
                                break
                            }
                        }
                        if !seenLatestToolState && (msgRole == "user" || msgRole == "assistant") {
                            let hasNonEmptyText = content.contains {
                                let t = ($0["text"] as? String) ?? ""
                                return !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            }
                            if hasNonEmptyText {
                                seenLatestToolState = true
                            }
                        }
                    } else if let textContent = msg["content"] as? String,
                              !textContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                              (msgRole == "user" || msgRole == "assistant") {
                        seenLatestToolState = true
                    }
                }
                if preview.isEmpty {
                    let t = extractMessageText(from: msg)
                    if !t.isEmpty { preview = HarnessTextHelpers.compactTitle(t, fallback: "", maxLen: 140) }
                }
            }
        }

        let limitTokens = (model.lowercased().contains("1m") || usedTokens > 200_000) ? 1_000_000 : 200_000
        let finalTitle = title.isEmpty ? "Claude-\(String(url.deletingPathExtension().lastPathComponent.prefix(6)))" : title
        let finalPreview = preview.isEmpty ? L10n.t("Claude Code 会话", "Claude Code session") : preview

        let info = SessionTailInfo(
            mtimeNs: stamp.mtimeNs,
            size: stamp.size,
            cwd: cwd,
            title: finalTitle,
            preview: finalPreview,
            model: model,
            usedTokens: usedTokens,
            limitTokens: limitTokens,
            cacheHitPct: cacheHitPct,
            hasPendingToolUse: hasPendingToolUse,
            hasExplicitAskUserQuestion: hasExplicitAskUserQuestion,
            lastRole: lastRole,
            lastEpoch: lastEpoch
        )
        lock.lock()
        sessionCache[key] = info
        lock.unlock()
        return info
    }

    private func extractMessageText(from message: Any?) -> String {
        guard let msg = message as? [String: Any] else { return "" }
        if let s = msg["content"] as? String { return s }
        if let arr = msg["content"] as? [[String: Any]] {
            for part in arr {
                if (part["type"] as? String) == "text", let t = part["text"] as? String, !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return t
                }
            }
        }
        return ""
    }

    private struct TeamMemberSummary {
        let name: String
        let role: String
        let cwd: String
    }

    private struct TeamSummary {
        let teamName: String
        let leadSessionId: String?
        let mtimeEpoch: Int
        let members: [TeamMemberSummary]
    }

    private func readTeamsAndTasks(nowEpoch: Int) -> (teams: [TeamSummary], tasksBySessionOrTeam: [String: [BackgroundTaskItem]]) {
        let fm = FileManager.default
        var teamsList: [TeamSummary] = []
        var tasksMap: [String: [BackgroundTaskItem]] = [:]

        if let teams = try? fm.contentsOfDirectory(at: teamsDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            for tDir in teams {
                let cfgURL = tDir.appendingPathComponent("config.json")
                guard let data = HarnessPipeline.readBoundedData(atPath: cfgURL.path, maxBytes: HarnessPipeline.defaultMaxFileBytes),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                let teamName = (obj["name"] as? String) ?? tDir.lastPathComponent
                let leadSessionId = (obj["leadSessionId"] as? String) ?? (obj["sessionId"] as? String)
                var latestMtime = TailFileReader.mtimeEpoch(at: cfgURL)
                let inboxDir = tDir.appendingPathComponent("inboxes")
                if let inboxes = try? fm.contentsOfDirectory(at: inboxDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                    for ib in inboxes {
                        latestMtime = max(latestMtime, TailFileReader.mtimeEpoch(at: ib))
                    }
                }
                var members: [TeamMemberSummary] = []
                if let rawMembers = obj["members"] as? [[String: Any]] {
                    for m in rawMembers {
                        let name = (m["name"] as? String) ?? "teammate"
                        let role = (m["agentType"] as? String) ?? L10n.t("成员", "Member")
                        let cwd = (m["cwd"] as? String) ?? ""
                        members.append(TeamMemberSummary(name: name, role: role, cwd: cwd))
                    }
                }
                if !members.isEmpty {
                    teamsList.append(TeamSummary(teamName: teamName, leadSessionId: leadSessionId, mtimeEpoch: latestMtime, members: members))
                }
            }
        }

        if let taskTeams = try? fm.contentsOfDirectory(at: tasksDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            for ttDir in taskTeams {
                guard let files = try? fm.contentsOfDirectory(at: ttDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { continue }
                var dirMtime = TailFileReader.mtimeEpoch(at: ttDir)
                let jsonFiles = files.filter { $0.pathExtension == "json" }
                for f in jsonFiles {
                    dirMtime = max(dirMtime, TailFileReader.mtimeEpoch(at: f))
                }
                guard (nowEpoch - dirMtime) <= 86_400 else { continue }
                var dirTasks: [BackgroundTaskItem] = []
                for f in jsonFiles {
                    guard let data = HarnessPipeline.readBoundedData(atPath: f.path, maxBytes: HarnessPipeline.defaultMaxFileBytes),
                          let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                    let st = (obj["status"] as? String ?? "").lowercased()
                    guard st != "completed" && st != "done" else { continue }
                    let id = (obj["id"] as? String) ?? f.deletingPathExtension().lastPathComponent
                    let subject = (obj["subject"] as? String) ?? (obj["title"] as? String) ?? id
                    dirTasks.append(BackgroundTaskItem(
                        id: "cc-task-\(ttDir.lastPathComponent)-\(id)",
                        kind: "subagent",
                        title: HarnessTextHelpers.compactTitle(subject, fallback: id),
                        status: st == "in_progress" ? "running" : "waiting",
                        commandOrPrompt: (obj["description"] as? String) ?? "",
                        logTail: ""
                    ))
                }
                if !dirTasks.isEmpty {
                    tasksMap[ttDir.lastPathComponent] = dirTasks
                }
            }
        }
        return (teamsList, tasksMap)
    }
}
