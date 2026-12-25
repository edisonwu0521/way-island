import Foundation

/// 100% synthetic multi-harness demo data for `--demo` screenshots & GIF recording.
public enum DemoFixtureProvider {
    public static func buildSnapshot(officeModeEnabled: Bool = true) -> IslandSnapshot {
        let now = Int(Date().timeIntervalSince1970)
        let quota = QuotaSummary(
            slots: [
                HarnessQuotaSlot(harness: .antigravity, remainingPct: 76.0, resetEpoch: now + 3 * 86400, resetLabel: "3d后重置", source: "demo", available: true),
                HarnessQuotaSlot(harness: .codex, remainingPct: 62.0, resetEpoch: now + 2 * 86400, resetLabel: "2d后重置", plan: "pro", source: "demo", available: true),
                HarnessQuotaSlot(harness: .claudeCode, remainingPct: 84.0, resetEpoch: now + 4 * 86400, resetLabel: "7d 4d后重置", plan: "Claude Max", source: "demo", available: true),
                HarnessQuotaSlot(harness: .workbuddy, remainingPct: nil, resetEpoch: nil, resetLabel: "暂无本地额度", source: "no_local_quota", available: false)
            ],
            updatedEpoch: now
        )

        guard officeModeEnabled else {
            return IslandSnapshot(
                generatedAtEpoch: now,
                engineError: nil,
                summary: GlobalSummary(
                    totalProjects: 0, totalRunning: 0, totalUnread: 0, totalOnlineWorkers: 0,
                    totalActiveBgTasks: 0, totalEstimatedCostUsd: 0, avgCacheHitPct: nil,
                    contextWarnCount: 0, contextDangerCount: 0, maxAlertLevel: "ok",
                    totalNeedsInput: 0, totalCodexActive: 0, activeHarnessCounts: [:]
                ),
                projects: [],
                desktop: nil,
                quota: quota
            )
        }

        // Room 1: web-platform (Antigravity + Codex collaborating in the same room)
        let agyTel = TelemetryInfo(
            model: "Gemini 3 Pro",
            usedTokens: 118_000, limitTokens: 256_000, usedPct: 46.1, compacted: false, alertLevel: "ok",
            segments: [
                ContextSegment(key: "sys", name: "系统提示", colorKey: "indigo", tokens: 12_000, pct: 4.7),
                ContextSegment(key: "chat", name: "对话内容", colorKey: "emerald", tokens: 68_000, pct: 26.6),
                ContextSegment(key: "tools", name: "工具输出", colorKey: "sky", tokens: 38_000, pct: 14.8)
            ],
            cacheLastHitPct: 88.2, cacheSessionHitPct: 84.5, thinkingPct: 12.0,
            estimatedCostUsd: 0.42, subagentsCostUsd: 0.08,
            activeBgCount: 1,
            backgroundTasks: [BackgroundTaskItem(id: "demo-bg-1", kind: "run_command", title: "npm test", status: "running", commandOrPrompt: "npm test -- --watch=false", logTail: "42/48 passing...")],
            checkpointsCount: 3, activeCheckpointTitle: "Refactor header layout",
            lastActivity: "Updating responsive navbar breakpoints", codexActive: true, codexTask: "Review auth middleware"
        )
        let webAgy = ConversationItem(
            id: "demo-agy-1", source: .antigravity, title: "重构顶部导航与响应布局", preview: "正在运行单元测试并调整窄屏折行",
            isRunning: true, isUnread: false, isPinned: true, isSwarm: true,
            goalTitle: "UI v2 Redesign", goalLine: "Complete header & dark mode tokens",
            stepCount: 28, updatedEpoch: now - 15, workspacePath: "~/projects/web-platform",
            nativeSessionId: "demo-agy-1", telemetry: agyTel,
            workers: [
                WorkerItem(id: "demo-agy-1:main", conversationId: "demo-agy-1", source: .antigravity, name: "主对话", role: "主对话", avatarKey: "blue", model: "Gemini 3 Pro", workspaceMode: "inherit", status: "working", actionPose: "coding", mentionTarget: "", stepCount: 28, assignedTask: "重构顶部导航", latestPost: "正在补齐窄屏测试", latestPostEpoch: now - 15, hasRecentBubble: true, isCallingCodex: true, codexTaskTitle: "审查鉴权逻辑", isMainConversation: true, telemetry: agyTel),
                WorkerItem(id: "demo-agy-1:css", conversationId: "demo-agy-1", source: .antigravity, name: "css-audit", role: "css-audit", avatarKey: "cyan", model: "Gemini Flash", workspaceMode: "inherit", status: "working", actionPose: "coding", mentionTarget: "", stepCount: 9, assignedTask: "检查对比度", latestPost: "深色模式对比度全部达标", latestPostEpoch: now - 30, hasRecentBubble: true, isMainConversation: false, telemetry: nil)
            ]
        )
        let codexTel = TelemetryInfo(
            model: "Codex", usedTokens: 92_000, limitTokens: 258_000, usedPct: 35.7, compacted: false, alertLevel: "ok",
            segments: [], cacheLastHitPct: nil, cacheSessionHitPct: nil, thinkingPct: nil,
            estimatedCostUsd: nil, subagentsCostUsd: nil, activeBgCount: 0, backgroundTasks: [],
            checkpointsCount: 0, activeCheckpointTitle: "", lastActivity: "Finished middleware security review", codexActive: false, codexTask: nil
        )
        let webCodex = ConversationItem(
            id: "codex:demo-cdx-1", source: .codex, title: "审查鉴权中间件边界", preview: "已给出 3 条修复建议，待确认",
            isRunning: false, isUnread: true, isPinned: false, isSwarm: false,
            goalTitle: "", goalLine: "", stepCount: 0, updatedEpoch: now - 90,
            workspacePath: "~/projects/web-platform", nativeSessionId: "demo-cdx-1",
            resumeCommand: "codex resume demo-cdx-1", telemetry: codexTel,
            workers: [
                WorkerItem(id: "codex:demo-cdx-1:main", conversationId: "codex:demo-cdx-1", source: .codex, name: "主线程", role: "主对话", avatarKey: "green", model: "Codex", workspaceMode: "inherit", status: "unread", actionPose: "unread_sign", mentionTarget: "", stepCount: 0, assignedTask: "审查鉴权中间件", latestPost: "发现 1 处 token 过期兜底缺失", latestPostEpoch: now - 90, hasRecentBubble: true, isMainConversation: true, telemetry: codexTel)
            ]
        )

        // Room 2: ml-pipeline (Claude Code team: needs_reply + high-context warning)
        let ccTel = TelemetryInfo(
            model: "Claude Sonnet", usedTokens: 162_000, limitTokens: 200_000, usedPct: 81.0, compacted: false, alertLevel: "warn",
            segments: [], cacheLastHitPct: 79.0, cacheSessionHitPct: 76.2, thinkingPct: nil,
            estimatedCostUsd: nil, subagentsCostUsd: nil, activeBgCount: 1,
            backgroundTasks: [BackgroundTaskItem(id: "cc-t1", kind: "subagent", title: "验证数据集切片", status: "waiting", commandOrPrompt: "", logTail: "")],
            checkpointsCount: 0, activeCheckpointTitle: "", lastActivity: "Waiting for confirmation on batch size", codexActive: false, codexTask: nil
        )
        let mlClaude = ConversationItem(
            id: "cc:demo-cc-1", source: .claudeCode, title: "特征管线提速与批量调整", preview: "请问是否切换为 64 batch size 重跑验证？",
            isRunning: false, isUnread: false, isPinned: false, isSwarm: true,
            goalTitle: "Feature Pipeline v3", goalLine: "Cut ETL runtime by 40%",
            stepCount: 0, updatedEpoch: now - 45, needsInput: true, needsInputReason: "等待你确认是否切换 batch size",
            workspacePath: "~/projects/ml-pipeline", nativeSessionId: "demo-cc-1",
            resumeCommand: "claude --resume demo-cc-1", telemetry: ccTel,
            workers: [
                WorkerItem(id: "cc:demo-cc-1:main", conversationId: "cc:demo-cc-1", source: .claudeCode, name: "主对话", role: "主对话", avatarKey: "amber", model: "Claude Sonnet", workspaceMode: "inherit", status: "needs_reply", actionPose: "needs_reply", mentionTarget: "", stepCount: 0, assignedTask: "特征管线提速", latestPost: "需要确认 batch size 是否调到 64", latestPostEpoch: now - 45, hasRecentBubble: true, needsInput: true, needsInputReason: "等待你确认 batch size", isMainConversation: true, telemetry: ccTel),
                WorkerItem(id: "cc:demo-cc-1:eval", conversationId: "cc:demo-cc-1", source: .claudeCode, name: "sub-eval", role: "分身", avatarKey: "orange", model: "Claude Haiku", workspaceMode: "inherit", status: "waiting", actionPose: "waiting_bg", mentionTarget: "", stepCount: 0, assignedTask: "基线对比", latestPost: "等待主线程确认参数", latestPostEpoch: now - 60, hasRecentBubble: false, isMainConversation: false, telemetry: nil)
            ]
        )

        // Room 3: ops-automation (WorkBuddy with active schedule + 5-segment context bar)
        let wbTel = TelemetryInfo(
            model: "WorkBuddy", usedTokens: 148_000, limitTokens: 300_000, usedPct: 49.3, compacted: false, alertLevel: "ok",
            segments: [
                ContextSegment(key: "systemPrompt", name: "系统提示", colorKey: "indigo", tokens: 6_000, pct: 2.0),
                ContextSegment(key: "conversation", name: "对话内容", colorKey: "emerald", tokens: 93_000, pct: 31.0),
                ContextSegment(key: "tools", name: "工具定义", colorKey: "sky", tokens: 26_000, pct: 8.7),
                ContextSegment(key: "mcp", name: "MCP", colorKey: "amber", tokens: 21_000, pct: 7.0),
                ContextSegment(key: "skills", name: "技能", colorKey: "pink", tokens: 2_000, pct: 0.7)
            ],
            cacheLastHitPct: nil, cacheSessionHitPct: nil, thinkingPct: nil,
            estimatedCostUsd: nil, subagentsCostUsd: nil, activeBgCount: 1,
            backgroundTasks: [BackgroundTaskItem(id: "wb-a1", kind: "schedule", title: "每日巡检日报", status: "running", commandOrPrompt: "", logTail: "")],
            checkpointsCount: 0, activeCheckpointTitle: "", lastActivity: "Generating daily summary report", codexActive: false, codexTask: nil
        )
        let opsWB = ConversationItem(
            id: "wb:demo-wb-1", source: .workbuddy, title: "每日发布巡检自动化", preview: "定时任务执行中，已汇总 12 项服务指标",
            isRunning: true, isUnread: false, isPinned: false, isSwarm: false,
            goalTitle: "", goalLine: "每日巡检日报", stepCount: 0, updatedEpoch: now - 25,
            workspacePath: "~/projects/ops-automation", nativeSessionId: "demo-wb-1", telemetry: wbTel,
            workers: [
                WorkerItem(id: "wb:demo-wb-1:main", conversationId: "wb:demo-wb-1", source: .workbuddy, name: "定时任务", role: "自动化", avatarKey: "purple", model: "WorkBuddy", workspaceMode: "inherit", status: "working", actionPose: "coding", mentionTarget: "", stepCount: 0, assignedTask: "每日巡检日报", latestPost: "正在汇总今日服务健康度", latestPostEpoch: now - 25, hasRecentBubble: true, isMainConversation: true, telemetry: wbTel)
            ]
        )

        // Room 4: docs-archive (all sleeping -> lights-off room demo)
        let docsSleep = ConversationItem(
            id: "demo-docs-1", source: .codex, title: "接口文档归档整理", preview: "全部章节已完成归档",
            isRunning: false, isUnread: false, isPinned: false, isSwarm: false,
            goalTitle: "", goalLine: "", stepCount: 0, updatedEpoch: now - 7200,
            workspacePath: "~/projects/docs-archive", nativeSessionId: "demo-docs-1", telemetry: nil,
            workers: [
                WorkerItem(id: "demo-docs-1:main", conversationId: "demo-docs-1", source: .codex, name: "主线程", role: "主对话", avatarKey: "green", model: "Codex", workspaceMode: "inherit", status: "idle", actionPose: "sleeping", mentionTarget: "", stepCount: 0, assignedTask: "接口文档归档", latestPost: "全员休息中", latestPostEpoch: now - 7200, hasRecentBubble: false, isMainConversation: true, telemetry: nil)
            ]
        )

        let raw: [RawHarnessProject] = [
            RawHarnessProject(source: .antigravity, rawProjectId: "demo-web-a", name: "web-platform", workspacePath: "~/projects/web-platform", conversations: [webAgy]),
            RawHarnessProject(source: .codex, rawProjectId: "demo-web-c", name: "web-platform", workspacePath: "~/projects/web-platform", conversations: [webCodex]),
            RawHarnessProject(source: .claudeCode, rawProjectId: "demo-ml", name: "ml-pipeline", workspacePath: "~/projects/ml-pipeline", conversations: [mlClaude]),
            RawHarnessProject(source: .workbuddy, rawProjectId: "demo-ops", name: "ops-automation", workspacePath: "~/projects/ops-automation", conversations: [opsWB]),
            RawHarnessProject(source: .codex, rawProjectId: "demo-docs", name: "docs-archive", workspacePath: "~/projects/docs-archive", conversations: [docsSleep])
        ]

        let projects = MultiHarnessStateCollector.mergeProjects(raw)
        let (summary, _) = MultiHarnessStateCollector.buildSummary(projects: projects)
        return IslandSnapshot(
            generatedAtEpoch: now,
            engineError: nil,
            summary: summary,
            projects: projects,
            desktop: nil,
            quota: quota
        )
    }
}
