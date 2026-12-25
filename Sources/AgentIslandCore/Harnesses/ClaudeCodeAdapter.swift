import Foundation

/// Read-only adapter for Claude Code (`~/.claude/projects`, `subagents`, `teams`, `tasks`, and optional statusLine quota cache).
public final class ClaudeCodeAdapter: HarnessAdapter, @unchecked Sendable {
    public let kind: HarnessKind = .claudeCode

    private let claudeDir: URL
    private let projectsDir: URL
    private let teamsDir: URL
    private let tasksDir: URL
    private let quotaCacheURL: URL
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
        let isRunning: Bool
        let needsInput: Bool
        let needsInputReason: String
        let lastRole: String
        let lastEpoch: Int
    }

    private var sessionCache: [String: SessionTailInfo] = [:]

    public init(claudeDir: URL? = nil, quotaCacheURL: URL? = nil) {
        let base = claudeDir ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude")
        self.claudeDir = base
        self.projectsDir = base.appendingPathComponent("projects")
        self.teamsDir = base.appendingPathComponent("teams")
        self.tasksDir = base.appendingPathComponent("tasks")
        self.quotaCacheURL = quotaCacheURL ?? AppConstants.claudeQuotaCacheURL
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
        guard let data = try? Data(contentsOf: quotaCacheURL),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return HarnessQuotaSlot(
                harness: .claudeCode,
                remainingPct: nil,
                resetEpoch: nil,
                resetLabel: "需配置 statusLine",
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
                resetLabel: "等待首次回复",
                plan: nil,
                source: "statusline_pending",
                available: false
            )
        }
        let resetEpoch = (chosen["resets_at"] as? NSNumber)?.intValue
        let remaining: Double
        if let resetEpoch, nowEpoch >= resetEpoch {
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
        let teamInfo = readTeamsAndTasks()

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
                guard let info = inspectSession(url: item.url, nowEpoch: nowEpoch) else { continue }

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
                        let sInfo = inspectSession(url: sf, nowEpoch: nowEpoch)
                        let sRun = sInfo?.isRunning ?? false
                        subWorkers.append(WorkerItem(
                            id: "cc:\(sid):\(aid)",
                            conversationId: "cc:\(sid)",
                            source: .claudeCode,
                            name: aid.replacingOccurrences(of: "agent-", with: "sub-"),
                            role: "分身",
                            avatarKey: "amber",
                            model: sInfo?.model ?? info.model,
                            workspaceMode: "inherit",
                            status: sRun ? "working" : "idle",
                            actionPose: sRun ? "coding" : "sleeping",
                            mentionTarget: "",
                            stepCount: 0,
                            assignedTask: HarnessTextHelpers.compactTitle(sInfo?.title ?? aid, fallback: aid),
                            latestPost: HarnessTextHelpers.compactTitle(sInfo?.preview ?? "子分身任务", fallback: "子分身任务", maxLen: 120),
                            latestPostEpoch: sInfo?.lastEpoch ?? item.mtime,
                            hasRecentBubble: sRun,
                            isMainConversation: false,
                            telemetry: nil
                        ))
                    }
                }

                // Match optional team tasks by cwd/session
                let bgTasks = teamInfo.tasksBySessionOrTeam[sid] ?? teamInfo.allOpenTasks
                let usedPct = info.limitTokens > 0 ? min(100.0, ((Double(info.usedTokens) / Double(info.limitTokens)) * 1000.0).rounded() / 10.0) : 0.0
                let isUnread = !info.isRunning && !info.needsInput && info.lastRole == "assistant" && (nowEpoch - info.lastEpoch) < 86400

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

                let mStatus = info.needsInput ? "needs_reply" : (info.isRunning ? "working" : (isUnread ? "unread" : (!bgTasks.isEmpty ? "waiting" : "idle")))
                let mPose = info.needsInput ? "needs_reply" : (info.isRunning ? "coding" : (isUnread ? "unread_sign" : (!bgTasks.isEmpty ? "waiting_bg" : "sleeping")))
                var workers: [WorkerItem] = [
                    WorkerItem(
                        id: "cc:\(sid):main",
                        conversationId: "cc:\(sid)",
                        source: .claudeCode,
                        name: "主对话",
                        role: "主对话",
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
                        hasRecentBubble: isUnread || info.needsInput,
                        needsInput: info.needsInput,
                        needsInputReason: info.needsInputReason,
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
                    isRunning: info.isRunning || subWorkers.contains(where: { $0.status == "working" }),
                    isUnread: isUnread,
                    isPinned: false,
                    isSwarm: workers.count > 1,
                    goalTitle: workers.count > 1 ? info.title : "",
                    goalLine: bgTasks.first?.title ?? "",
                    stepCount: 0,
                    updatedEpoch: info.lastEpoch,
                    needsInput: info.needsInput,
                    needsInputReason: info.needsInputReason,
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

        // Attach active team members to the first bucket if any teams exist without session match
        if !teamInfo.teammates.isEmpty, let firstKey = buckets.keys.sorted().first, var firstBucket = buckets[firstKey] {
            if let idx = firstBucket.convs.indices.first {
                let c = firstBucket.convs[idx]
                var existingIds = Set(c.workers.map(\.id))
                var extraWorkers: [WorkerItem] = []
                for tm in teamInfo.teammates where !existingIds.contains("cc:team:\(tm.name)") {
                    existingIds.insert("cc:team:\(tm.name)")
                    extraWorkers.append(WorkerItem(
                        id: "cc:team:\(tm.name)",
                        conversationId: c.id,
                        source: .claudeCode,
                        name: tm.name,
                        role: tm.role,
                        avatarKey: "orange",
                        model: c.telemetry?.model ?? "Claude",
                        workspaceMode: "inherit",
                        status: "working",
                        actionPose: "coding",
                        mentionTarget: "",
                        stepCount: 0,
                        assignedTask: tm.teamName,
                        latestPost: "协作群成员 · \(tm.teamName)",
                        latestPostEpoch: nowEpoch,
                        hasRecentBubble: false,
                        isMainConversation: false,
                        telemetry: nil
                    ))
                }
                if !extraWorkers.isEmpty {
                    firstBucket.convs[idx] = ConversationItem(
                        id: c.id,
                        source: c.source,
                        title: c.title,
                        preview: c.preview,
                        isRunning: c.isRunning,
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
                    buckets[firstKey] = firstBucket
                }
            }
        }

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

    public func jumpAction(for conversation: ConversationItem, worker: WorkerItem?, project: ProjectItem) -> HarnessJumpAction {
        let sid = conversation.nativeSessionId ?? conversation.id.replacingOccurrences(of: "cc:", with: "")
        let cmd = conversation.resumeCommand ?? "claude --resume \(sid)"
        return HarnessJumpAction(
            bundleIdentifiers: [],
            appPaths: [],
            workspacePath: conversation.workspacePath ?? project.workspacePath,
            copyText: cmd,
            toastMessage: "已复制 \(cmd)（在终端粘贴即可恢复对话）"
        )
    }

    private func inspectSession(url: URL, nowEpoch: Int) -> SessionTailInfo? {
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
        var needsInput = false
        var needsInputReason = ""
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
                if !seenLatestToolState, let content = msg["content"] as? [[String: Any]] {
                    for part in content.reversed() {
                        let pt = part["type"] as? String ?? ""
                        if pt == "tool_result" {
                            seenLatestToolState = true
                            break
                        }
                        if pt == "tool_use" {
                            seenLatestToolState = true
                            hasPendingToolUse = true
                            if (part["name"] as? String) == "AskUserQuestion" {
                                needsInput = true
                                needsInputReason = "等待你回答提问"
                            }
                            break
                        }
                    }
                }
                if preview.isEmpty {
                    let t = extractMessageText(from: msg)
                    if !t.isEmpty { preview = HarnessTextHelpers.compactTitle(t, fallback: "", maxLen: 140) }
                }
            }
        }

        let limitTokens = model.lowercased().contains("1m") ? 1_000_000 : 200_000
        let isRunning = !needsInput && (((nowEpoch - lastEpoch) < 15) || (hasPendingToolUse && (nowEpoch - lastEpoch) < 180))
        let finalTitle = title.isEmpty ? "Claude-\(String(url.deletingPathExtension().lastPathComponent.prefix(6)))" : title
        let finalPreview = preview.isEmpty ? "Claude Code 会话" : preview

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
            isRunning: isRunning,
            needsInput: needsInput,
            needsInputReason: needsInputReason,
            lastRole: lastRole,
            lastEpoch: lastEpoch
        )
        lock.lock()
        sessionCache[key] = info
        if sessionCache.count > 200 { sessionCache.removeAll() }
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
        let teamName: String
    }

    private func readTeamsAndTasks() -> (teammates: [TeamMemberSummary], allOpenTasks: [BackgroundTaskItem], tasksBySessionOrTeam: [String: [BackgroundTaskItem]]) {
        let fm = FileManager.default
        var teammates: [TeamMemberSummary] = []
        var openTasks: [BackgroundTaskItem] = []

        if let teams = try? fm.contentsOfDirectory(at: teamsDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            for tDir in teams {
                let cfgURL = tDir.appendingPathComponent("config.json")
                guard let data = try? Data(contentsOf: cfgURL),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                let teamName = (obj["name"] as? String) ?? tDir.lastPathComponent
                if let members = obj["members"] as? [[String: Any]] {
                    for m in members {
                        let name = (m["name"] as? String) ?? "teammate"
                        let role = (m["agentType"] as? String) ?? "成员"
                        teammates.append(TeamMemberSummary(name: name, role: role, teamName: teamName))
                    }
                }
            }
        }

        if let taskTeams = try? fm.contentsOfDirectory(at: tasksDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            for ttDir in taskTeams {
                guard let files = try? fm.contentsOfDirectory(at: ttDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { continue }
                for f in files where f.pathExtension == "json" {
                    guard let data = try? Data(contentsOf: f),
                          let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                    let st = (obj["status"] as? String ?? "").lowercased()
                    guard st != "completed" && st != "done" else { continue }
                    let id = (obj["id"] as? String) ?? f.deletingPathExtension().lastPathComponent
                    let subject = (obj["subject"] as? String) ?? (obj["title"] as? String) ?? id
                    openTasks.append(BackgroundTaskItem(
                        id: "cc-task-\(ttDir.lastPathComponent)-\(id)",
                        kind: "subagent",
                        title: HarnessTextHelpers.compactTitle(subject, fallback: id),
                        status: st == "in_progress" ? "running" : "waiting",
                        commandOrPrompt: (obj["description"] as? String) ?? "",
                        logTail: ""
                    ))
                }
            }
        }
        return (teammates, openTasks, [:])
    }
}
