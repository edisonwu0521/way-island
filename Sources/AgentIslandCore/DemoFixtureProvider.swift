import Foundation

/// 100% synthetic bilingual multi-harness demo data for `--demo`, screenshots & GIF recording.
/// Generates 6 balanced departments + Coffee Lounge filling the 2x4 Pixel Office floor cleanly.
public enum DemoFixtureProvider {
    public static func buildSnapshot(officeModeEnabled: Bool = true, isEnglish: Bool = L10n.isEnglish) -> IslandSnapshot {
        let now = Int(Date().timeIntervalSince1970)
        func t(_ zh: String, _ en: String) -> String { isEnglish ? en : zh }

        let quota = QuotaSummary(
            slots: [
                HarnessQuotaSlot(harness: .antigravity, remainingPct: 76.0, resetEpoch: now + 3 * 86400, resetLabel: t("3d后重置", "Resets in 3d"), source: "demo", available: true),
                HarnessQuotaSlot(harness: .codex, remainingPct: 62.0, resetEpoch: now + 2 * 86400, resetLabel: t("2d后重置", "Resets in 2d"), plan: "pro", source: "demo", available: true),
                HarnessQuotaSlot(harness: .claudeCode, remainingPct: 84.0, resetEpoch: now + 4 * 86400, resetLabel: t("7d · 4d后", "7d · 4d left"), plan: "Claude Max", source: "demo", available: true),
                HarnessQuotaSlot(harness: .cursor, remainingPct: nil, resetEpoch: nil, resetLabel: t("暂无本地额度", "No local quota"), source: "no_local_quota", available: false),
                HarnessQuotaSlot(harness: .workbuddy, remainingPct: nil, resetEpoch: nil, resetLabel: t("暂无本地额度", "No local quota"), source: "no_local_quota", available: false)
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
                ContextSegment(key: "sys", name: t("系统提示", "System"), colorKey: "indigo", tokens: 12_000, pct: 4.7),
                ContextSegment(key: "chat", name: t("对话内容", "Chat"), colorKey: "emerald", tokens: 68_000, pct: 26.6),
                ContextSegment(key: "tools", name: t("工具输出", "Tools"), colorKey: "sky", tokens: 38_000, pct: 14.8)
            ],
            cacheLastHitPct: 88.2, cacheSessionHitPct: 84.5, thinkingPct: 12.0,
            estimatedCostUsd: 0.42, subagentsCostUsd: 0.08,
            activeBgCount: 1,
            backgroundTasks: [BackgroundTaskItem(id: "demo-bg-1", kind: "run_command", title: "npm test", status: "running", commandOrPrompt: "npm test -- --watch=false", logTail: "42/48 passing...")],
            checkpointsCount: 3, activeCheckpointTitle: "Refactor header layout",
            lastActivity: t("正在调整窄屏响应布局", "Updating responsive navbar breakpoints"),
            codexActive: true, codexTask: t("审查鉴权逻辑", "Review auth middleware")
        )
        let webAgy = ConversationItem(
            id: "demo-agy-1", source: .antigravity,
            title: t("重构顶部导航与布局", "Refactor navbar layout"),
            preview: t("正在运行单元测试并调整窄屏折行", "Running unit tests and tweaking mobile breakpoints"),
            isRunning: true, isUnread: false, isPinned: true, isSwarm: true,
            goalTitle: "UI v2 Redesign", goalLine: "Complete header & dark mode tokens",
            stepCount: 28, updatedEpoch: now - 15, workspacePath: "~/projects/web-platform",
            nativeSessionId: "demo-agy-1", telemetry: agyTel,
            workers: [
                WorkerItem(id: "demo-agy-1:main", conversationId: "demo-agy-1", source: .antigravity, name: t("主对话", "Main"), role: t("主对话", "Main"), avatarKey: "blue", model: "Gemini 3 Pro", workspaceMode: "inherit", status: "working", actionPose: "coding", mentionTarget: "", stepCount: 28, assignedTask: t("重构顶部导航", "Refactor navbar"), latestPost: t("正在补齐窄屏测试", "Finishing responsive tests"), latestPostEpoch: now - 15, hasRecentBubble: true, isCallingCodex: true, codexTaskTitle: t("审查鉴权逻辑", "Review auth"), isMainConversation: true, telemetry: agyTel),
                WorkerItem(id: "demo-agy-1:css", conversationId: "demo-agy-1", source: .antigravity, name: "css-audit", role: "css-audit", avatarKey: "cyan", model: "Gemini Flash", workspaceMode: "inherit", status: "working", actionPose: "coding", mentionTarget: "", stepCount: 9, assignedTask: t("检查对比度", "Contrast audit"), latestPost: t("深色模式对比度全部达标", "Dark mode contrast checks pass"), latestPostEpoch: now - 30, hasRecentBubble: true, isMainConversation: false, telemetry: nil)
            ]
        )
        let codexTel = TelemetryInfo(
            model: "Codex", usedTokens: 92_000, limitTokens: 258_000, usedPct: 35.7, compacted: false, alertLevel: "ok",
            segments: [], cacheLastHitPct: nil, cacheSessionHitPct: nil, thinkingPct: nil,
            estimatedCostUsd: nil, subagentsCostUsd: nil, activeBgCount: 0, backgroundTasks: [],
            checkpointsCount: 0, activeCheckpointTitle: "",
            lastActivity: t("已完成鉴权中间件边界审查", "Finished middleware security review"),
            codexActive: false, codexTask: nil
        )
        let webCodex = ConversationItem(
            id: "codex:demo-cdx-1", source: .codex,
            title: t("审查鉴权中间件边界", "Audit auth middleware"),
            preview: t("已给出 3 条修复建议，有未读回复", "3 edge-case fixes ready to read"),
            isRunning: false, isUnread: true, isPinned: false, isSwarm: false,
            goalTitle: "", goalLine: "", stepCount: 0, updatedEpoch: now - 90,
            workspacePath: "~/projects/web-platform", nativeSessionId: "demo-cdx-1",
            resumeCommand: "codex resume demo-cdx-1", telemetry: codexTel,
            workers: [
                WorkerItem(id: "codex:demo-cdx-1:main", conversationId: "codex:demo-cdx-1", source: .codex, name: t("主线程", "Main"), role: t("主对话", "Main"), avatarKey: "green", model: "Codex", workspaceMode: "inherit", status: "unread", actionPose: "unread_sign", mentionTarget: "", stepCount: 0, assignedTask: t("审查鉴权中间件", "Audit auth middleware"), latestPost: t("发现 1 处 token 过期兜底缺失", "Found 1 missing token expiry fallback"), latestPostEpoch: now - 90, hasRecentBubble: true, isMainConversation: true, telemetry: codexTel)
            ]
        )

        // Room 2: ml-pipeline (Claude Code team: needs_reply + high-context warning)
        let ccTel = TelemetryInfo(
            model: "Claude Sonnet", usedTokens: 162_000, limitTokens: 200_000, usedPct: 81.0, compacted: false, alertLevel: "warn",
            segments: [
                ContextSegment(key: "sys", name: t("系统提示", "System"), colorKey: "indigo", tokens: 18_000, pct: 9.0),
                ContextSegment(key: "chat", name: t("对话内容", "Chat"), colorKey: "emerald", tokens: 102_000, pct: 51.0),
                ContextSegment(key: "tools", name: t("工具输出", "Tools"), colorKey: "sky", tokens: 42_000, pct: 21.0)
            ],
            cacheLastHitPct: 79.0, cacheSessionHitPct: 76.2, thinkingPct: nil,
            estimatedCostUsd: nil, subagentsCostUsd: nil, activeBgCount: 1,
            backgroundTasks: [BackgroundTaskItem(id: "cc-t1", kind: "subagent", title: t("验证数据集切片", "Validate dataset split"), status: "waiting", commandOrPrompt: "", logTail: "")],
            checkpointsCount: 0, activeCheckpointTitle: "",
            lastActivity: t("auth-fix 单元测试已通过，等待回复是否提交", "auth-fix unit tests passed — awaiting reply"),
            codexActive: false, codexTask: nil
        )
        let mlClaude = ConversationItem(
            id: "cc:demo-cc-1", source: .claudeCode,
            title: t("auth-fix 鉴权单元测试", "auth-fix unit tests"),
            preview: t("auth-fix 单元测试已通过，要不要顺手提交改动？", "auth-fix unit tests passed — ready to commit?"),
            isRunning: false, isUnread: false, isPinned: false, isSwarm: true,
            goalTitle: "Auth Fix v2", goalLine: "Verify edge-case unit tests",
            stepCount: 14, updatedEpoch: now - 45,
            needsInput: true, needsInputReason: t("正在等你回复是否提交 auth-fix 改动", "Waiting for reply to commit auth-fix changes"),
            workspacePath: "~/projects/ml-pipeline", nativeSessionId: "demo-cc-1",
            resumeCommand: "claude --resume demo-cc-1", telemetry: ccTel,
            workers: [
                WorkerItem(id: "cc:demo-cc-1:main", conversationId: "cc:demo-cc-1", source: .claudeCode, name: t("主对话", "Main"), role: t("主对话", "Main"), avatarKey: "amber", model: "Claude Sonnet", workspaceMode: "inherit", status: "needs_reply", actionPose: "needs_reply", mentionTarget: "", stepCount: 14, assignedTask: t("auth-fix 单元测试", "auth-fix unit tests"), latestPost: t("auth-fix 单元测试已通过，要不要顺手提交改动？", "auth-fix unit tests passed — ready to commit?"), latestPostEpoch: now - 45, hasRecentBubble: true, needsInput: true, needsInputReason: t("待回复 · 是否提交改动", "Reply · Ready to commit?"), isMainConversation: true, telemetry: ccTel),
                WorkerItem(id: "cc:demo-cc-1:eval", conversationId: "cc:demo-cc-1", source: .claudeCode, name: "sub-eval", role: t("分身", "Subagent"), avatarKey: "orange", model: "Claude Haiku", workspaceMode: "inherit", status: "waiting", actionPose: "waiting_bg", mentionTarget: "", stepCount: 5, assignedTask: t("基线对比", "Baseline eval"), latestPost: t("等待主线程确认参数", "Waiting on lead parameters"), latestPostEpoch: now - 60, hasRecentBubble: false, isMainConversation: false, telemetry: nil)
            ]
        )

        // Room 3: ops-automation (WorkBuddy active schedule + 5-segment context breakdown)
        let wbTel = TelemetryInfo(
            model: "WorkBuddy", usedTokens: 148_000, limitTokens: 300_000, usedPct: 49.3, compacted: false, alertLevel: "ok",
            segments: [
                ContextSegment(key: "systemPrompt", name: t("系统提示", "System"), colorKey: "indigo", tokens: 6_000, pct: 2.0),
                ContextSegment(key: "conversation", name: t("对话内容", "Chat"), colorKey: "emerald", tokens: 93_000, pct: 31.0),
                ContextSegment(key: "tools", name: t("工具定义", "Tools"), colorKey: "sky", tokens: 26_000, pct: 8.7),
                ContextSegment(key: "mcp", name: "MCP", colorKey: "amber", tokens: 21_000, pct: 7.0),
                ContextSegment(key: "skills", name: t("技能", "Skills"), colorKey: "pink", tokens: 2_000, pct: 0.7)
            ],
            cacheLastHitPct: nil, cacheSessionHitPct: nil, thinkingPct: nil,
            estimatedCostUsd: nil, subagentsCostUsd: nil, activeBgCount: 1,
            backgroundTasks: [BackgroundTaskItem(id: "wb-a1", kind: "schedule", title: t("每日巡检日报", "Daily health digest"), status: "running", commandOrPrompt: "", logTail: "")],
            checkpointsCount: 0, activeCheckpointTitle: "",
            lastActivity: t("正在汇总 12 项服务健康指标", "Aggregating 12 service health checks"),
            codexActive: false, codexTask: nil
        )
        let opsWB = ConversationItem(
            id: "wb:demo-wb-1", source: .workbuddy,
            title: t("每日发布巡检自动化", "Daily release patrol"),
            preview: t("定时任务执行中，已汇总 12 项服务指标", "Scheduled run checking 12 services"),
            isRunning: true, isUnread: false, isPinned: false, isSwarm: false,
            goalTitle: "", goalLine: t("每日巡检日报", "Daily health digest"), stepCount: 8, updatedEpoch: now - 25,
            workspacePath: "~/projects/ops-automation", nativeSessionId: "demo-wb-1", telemetry: wbTel,
            workers: [
                WorkerItem(id: "wb:demo-wb-1:main", conversationId: "wb:demo-wb-1", source: .workbuddy, name: t("定时任务", "Schedule"), role: t("自动化", "Automation"), avatarKey: "purple", model: "WorkBuddy", workspaceMode: "inherit", status: "working", actionPose: "coding", mentionTarget: "", stepCount: 8, assignedTask: t("每日巡检日报", "Daily health digest"), latestPost: t("正在汇总今日服务健康度", "Collecting uptime & latency metrics"), latestPostEpoch: now - 25, hasRecentBubble: true, isMainConversation: true, telemetry: wbTel)
            ]
        )

        // Room 4: mobile-sdk (Antigravity + Cursor collaborating in the same room)
        let mobTel = TelemetryInfo(
            model: "Gemini 3 Flash", usedTokens: 54_000, limitTokens: 256_000, usedPct: 21.1, compacted: false, alertLevel: "ok",
            segments: [
                ContextSegment(key: "sys", name: t("系统提示", "System"), colorKey: "indigo", tokens: 8_000, pct: 3.1),
                ContextSegment(key: "chat", name: t("对话内容", "Chat"), colorKey: "emerald", tokens: 46_000, pct: 18.0)
            ],
            cacheLastHitPct: 91.2, cacheSessionHitPct: 89.4, thinkingPct: 6.0,
            estimatedCostUsd: 0.05, subagentsCostUsd: nil, activeBgCount: 0, backgroundTasks: [],
            checkpointsCount: 1, activeCheckpointTitle: "Swift 6 migration",
            lastActivity: t("正在验证 macOS 26 向下兼容编译", "Verifying macOS 26 fallback build"),
            codexActive: false, codexTask: nil
        )
        let mobileAgy = ConversationItem(
            id: "demo-mob-1", source: .antigravity,
            title: t("SDK 向下兼容修复", "macOS SDK fallback"),
            preview: t("正在运行 swift test 与打包校验", "Running swift test & bundle verification"),
            isRunning: true, isUnread: false, isPinned: false, isSwarm: false,
            goalTitle: "", goalLine: "", stepCount: 12, updatedEpoch: now - 40,
            workspacePath: "~/projects/mobile-sdk", nativeSessionId: "demo-mob-1", telemetry: mobTel,
            workers: [
                WorkerItem(id: "demo-mob-1:main", conversationId: "demo-mob-1", source: .antigravity, name: t("主对话", "Main"), role: t("主对话", "Main"), avatarKey: "blue", model: "Gemini 3 Flash", workspaceMode: "inherit", status: "working", actionPose: "coding", mentionTarget: "", stepCount: 12, assignedTask: t("SDK 向下兼容", "SDK compatibility"), latestPost: t("swift test 全部通过", "swift test green"), latestPostEpoch: now - 40, hasRecentBubble: true, isMainConversation: true, telemetry: mobTel)
            ]
        )
        let curTel = TelemetryInfo(
            model: "Claude 3.7 Sonnet", usedTokens: 78_000, limitTokens: 200_000, usedPct: 39.0, compacted: false, alertLevel: "ok",
            segments: [], cacheLastHitPct: nil, cacheSessionHitPct: nil, thinkingPct: nil,
            estimatedCostUsd: 0.19, subagentsCostUsd: nil, activeBgCount: 0, backgroundTasks: [],
            checkpointsCount: 0, activeCheckpointTitle: "",
            lastActivity: t("正在补齐深色模式图标资源", "Refining dark-mode icon assets"),
            codexActive: false, codexTask: nil
        )
        let mobileCursor = ConversationItem(
            id: "cursor:demo-cur-1", source: .cursor,
            title: t("图标资源与暗色适配", "Dark-mode icon assets"),
            preview: t("正在检查 Composer diff 与导出脚本", "Checking Composer diff & asset export"),
            isRunning: true, isUnread: false, isPinned: false, isSwarm: false,
            goalTitle: "", goalLine: "", stepCount: 7, updatedEpoch: now - 20,
            workspacePath: "~/projects/mobile-sdk", nativeSessionId: "demo-cur-1", telemetry: curTel,
            workers: [
                WorkerItem(id: "cursor:demo-cur-1:main", conversationId: "cursor:demo-cur-1", source: .cursor, name: "Composer", role: "Cursor", avatarKey: "cyan", model: "Claude 3.7 Sonnet", workspaceMode: "inherit", status: "working", actionPose: "coding", mentionTarget: "", stepCount: 7, assignedTask: t("暗色图标适配", "Dark-mode icons"), latestPost: t("3 张矢量图已完成校验", "3 vector icons verified"), latestPostEpoch: now - 20, hasRecentBubble: true, isMainConversation: true, telemetry: curTel)
            ]
        )

        // Room 5: api-gateway (Codex unread audit)
        let gwCodex = ConversationItem(
            id: "codex:demo-gw-1", source: .codex,
            title: t("限流策略压测复核", "Rate-limit audit"),
            preview: t("压测报告已生成，无丢包异常", "Load-test report ready — zero drops"),
            isRunning: false, isUnread: true, isPinned: false, isSwarm: false,
            goalTitle: "", goalLine: "", stepCount: 0, updatedEpoch: now - 300,
            workspacePath: "~/projects/api-gateway", nativeSessionId: "demo-gw-1",
            resumeCommand: "codex resume demo-gw-1", telemetry: nil,
            workers: [
                WorkerItem(id: "codex:demo-gw-1:main", conversationId: "codex:demo-gw-1", source: .codex, name: t("主线程", "Main"), role: t("主对话", "Main"), avatarKey: "green", model: "Codex", workspaceMode: "inherit", status: "unread", actionPose: "unread_sign", mentionTarget: "", stepCount: 0, assignedTask: t("限流压测复核", "Rate-limit audit"), latestPost: t("报告已就绪，请查阅", "Report ready for review"), latestPostEpoch: now - 300, hasRecentBubble: true, isMainConversation: true, telemetry: nil)
            ]
        )

        // Room 6: docs-archive (all sleeping -> automatic lights-off room)
        let docsSleep = ConversationItem(
            id: "demo-docs-1", source: .codex,
            title: t("接口文档归档整理", "Archive API docs"),
            preview: t("全部章节已完成归档", "All sections archived"),
            isRunning: false, isUnread: false, isPinned: false, isSwarm: false,
            goalTitle: "", goalLine: "", stepCount: 0, updatedEpoch: now - 7200,
            workspacePath: "~/projects/docs-archive", nativeSessionId: "demo-docs-1", telemetry: nil,
            workers: [
                WorkerItem(id: "demo-docs-1:main", conversationId: "demo-docs-1", source: .codex, name: t("主线程", "Main"), role: t("主对话", "Main"), avatarKey: "green", model: "Codex", workspaceMode: "inherit", status: "idle", actionPose: "sleeping", mentionTarget: "", stepCount: 0, assignedTask: t("接口文档归档", "Archive API docs"), latestPost: t("全员休息中", "All idle — lights off"), latestPostEpoch: now - 7200, hasRecentBubble: false, isMainConversation: true, telemetry: nil)
            ]
        )

        let raw: [RawHarnessProject] = [
            RawHarnessProject(source: .antigravity, rawProjectId: "demo-web-a", name: "web-platform", workspacePath: "~/projects/web-platform", conversations: [webAgy]),
            RawHarnessProject(source: .codex, rawProjectId: "demo-web-c", name: "web-platform", workspacePath: "~/projects/web-platform", conversations: [webCodex]),
            RawHarnessProject(source: .claudeCode, rawProjectId: "demo-ml", name: "ml-pipeline", workspacePath: "~/projects/ml-pipeline", conversations: [mlClaude]),
            RawHarnessProject(source: .workbuddy, rawProjectId: "demo-ops", name: "ops-automation", workspacePath: "~/projects/ops-automation", conversations: [opsWB]),
            RawHarnessProject(source: .antigravity, rawProjectId: "demo-mob", name: "mobile-sdk", workspacePath: "~/projects/mobile-sdk", conversations: [mobileAgy]),
            RawHarnessProject(source: .cursor, rawProjectId: "demo-mob-cur", name: "mobile-sdk", workspacePath: "~/projects/mobile-sdk", conversations: [mobileCursor]),
            RawHarnessProject(source: .codex, rawProjectId: "demo-gw", name: "api-gateway", workspacePath: "~/projects/api-gateway", conversations: [gwCodex]),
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
