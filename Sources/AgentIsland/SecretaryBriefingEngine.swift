import AgentIslandCore
import Foundation
import SwiftUI

enum SecretaryPriority: Int, Equatable {
    case urgent = 0
    case warn = 1
    case active = 2
    case calm = 3

    var accentColor: Color {
        switch self {
        case .urgent: return Color(red: 0.98, green: 0.42, blue: 0.38)
        case .warn:   return Color(red: 0.98, green: 0.74, blue: 0.28)
        case .active: return Color(red: 0.36, green: 0.86, blue: 0.98)
        case .calm:   return Color(red: 0.42, green: 0.90, blue: 0.66)
        }
    }

    var mood: SecretaryMood {
        switch self {
        case .urgent: return .urgent
        case .warn:   return .alert
        case .active: return .speaking
        case .calm:   return .calm
        }
    }

    var moodTitle: String {
        switch self {
        case .urgent: return L10n.t("需要关注", "Needs Attention")
        case .warn:   return L10n.t("容量预警", "Context High")
        case .active: return L10n.t("实时值守", "Monitoring")
        case .calm:   return L10n.t("全部空闲", "All Idle")
        }
    }
}

struct SecretaryBriefingItem: Identifiable, Equatable {
    let id: String
    let priority: SecretaryPriority
    let tag: String
    let projectName: String
    let headline: String
    let detail: String
    let timestampEpoch: Int
    let targetProjectId: String?
    let targetConversationId: String?
    let actionLabel: String
    var needsCompact: Bool = false
    var quickReplies: [String] = []
    var isAIEnhanced: Bool = false
    var dismissKey: String? = nil
    var isNeedsInput: Bool = false
}

enum SecretaryBriefingEngine {
    static func buildBriefings(
        from snapshot: IslandSnapshot?,
        insights: [String: DecisionInsight]? = nil,
        alerts: [AnomalyAlert] = []
    ) -> [SecretaryBriefingItem] {
        guard let snap = snapshot else {
            return [
                SecretaryBriefingItem(
                    id: "loading",
                    priority: .calm,
                    tag: L10n.t("同步中", "Syncing"),
                    projectName: AppConfig.shared.buildingName,
                    headline: L10n.t("我是你的 \(AppConfig.shared.buildingName) AI 秘书，正在同步各房间最新动态…", "\(AppConfig.shared.buildingName) AI Secretary is syncing all active workspaces…"),
                    detail: L10n.t("零消耗实时监测本地工作区状态，随时响应。", "Read-only local monitoring · zero API cost."),
                    timestampEpoch: 0,
                    targetProjectId: nil,
                    targetConversationId: nil,
                    actionLabel: ""
                )
            ]
        }

        var items: [SecretaryBriefingItem] = []

        // -1. Anomaly sentinel alerts (highest urgency, dismissible)
        for alert in alerts.sorted(by: { $0.detectedEpoch > $1.detectedEpoch }) {
            items.append(
                SecretaryBriefingItem(
                    id: "alert::\(alert.id)",
                    priority: .urgent,
                    tag: L10n.t("暗雷预警", "Anomaly Alert"),
                    projectName: alert.projectName,
                    headline: alert.diagnosis,
                    detail: alert.title,
                    timestampEpoch: alert.detectedEpoch,
                    targetProjectId: alert.projectId,
                    targetConversationId: alert.conversationId,
                    actionLabel: alert.conversationId != nil ? L10n.t("去叫停/查看", "Inspect") : "",
                    isAIEnhanced: true,
                    dismissKey: alert.id
                )
            )
        }

        // 0. Highest priority: conversations waiting for user input / reply
        var inputSeen = Set<String>()
        for p in snap.projects {
            for c in p.conversations where c.isWaitingInput {
                guard inputSeen.insert(c.id).inserted else { continue }
                let ins = insights?[c.id]
                let headline = (ins?.summary.isEmpty == false)
                    ? ins!.summary
                    : L10n.t("「\(c.title)」\(c.waitingInputReason)。", "\"\(c.title)\" — \(c.waitingInputReason).")
                let detail = ins != nil
                    ? "「\(c.title)」 · \(c.waitingInputReason)"
                    : (c.preview.isEmpty ? L10n.t("等待你选择或回复，点「切往处理」返回。", "Waiting for your reply. Click Jump to respond.") : c.preview)
                let tag: String
                if let ins {
                    tag = ins.category == "error" ? L10n.t("翻车预警", "Alert") : L10n.t("待拍板", "Decision")
                } else {
                    tag = L10n.t("待回复", "Reply")
                }
                items.append(
                    SecretaryBriefingItem(
                        id: "input::\(c.id)",
                        priority: .urgent,
                        tag: tag,
                        projectName: p.name,
                        headline: headline,
                        detail: detail,
                        timestampEpoch: c.updatedEpoch,
                        targetProjectId: p.id,
                        targetConversationId: c.id,
                        actionLabel: L10n.t("切往处理", "Jump"),
                        quickReplies: ins?.quickReplies ?? [],
                        isAIEnhanced: ins != nil,
                        isNeedsInput: true
                    )
                )
            }
        }

        // 1. P0: Unread conversations waiting for user view (up to 4)
        var pendingHits: [(project: ProjectItem, conv: ConversationItem, worker: WorkerItem?)] = []
        for p in snap.projects {
            for c in p.conversations {
                if inputSeen.contains(c.id) { continue }
                if c.isUnread || c.workers.contains(where: { $0.actionPose == "unread_sign" }) {
                    pendingHits.append((p, c, c.workers.first))
                }
            }
        }
        pendingHits.sort { a, b in
            let aUrg = (insights?[a.conv.id]?.category == "decision" || insights?[a.conv.id]?.category == "error") ? 0 : 1
            let bUrg = (insights?[b.conv.id]?.category == "decision" || insights?[b.conv.id]?.category == "error") ? 0 : 1
            if aUrg != bUrg { return aUrg < bUrg }
            return a.conv.updatedEpoch > b.conv.updatedEpoch
        }
        for hit in pendingHits.prefix(4) {
            let ins = insights?[hit.conv.id]
            let rawDetail = (hit.worker?.latestPost ?? hit.conv.preview)
            let prio: SecretaryPriority
            let tag: String
            let headline: String
            let detail: String
            if let ins {
                switch ins.category {
                case "decision":
                    prio = .urgent
                    tag = L10n.t("待拍板", "Decision")
                case "error":
                    prio = .urgent
                    tag = L10n.t("翻车预警", "Alert")
                default:
                    prio = .active
                    tag = L10n.t("已完工", "Done")
                }
                headline = ins.summary
                detail = "「\(hit.conv.title)」" + (rawDetail.isEmpty ? "" : " · \(rawDetail)")
            } else {
                prio = .active
                tag = L10n.t("有未读", "Unread")
                headline = L10n.t("「\(hit.conv.title)」已完成，有未读回复。", "\"\(hit.conv.title)\" finished with unread updates.")
                detail = rawDetail.isEmpty ? L10n.t("点击卡片可切至对应部门，或直接跳转对话。", "Click to inspect or jump to the session.") : rawDetail
            }
            items.append(
                SecretaryBriefingItem(
                    id: "p0::\(hit.conv.id)",
                    priority: prio,
                    tag: tag,
                    projectName: hit.project.name,
                    headline: headline,
                    detail: detail,
                    timestampEpoch: hit.conv.updatedEpoch,
                    targetProjectId: hit.project.id,
                    targetConversationId: hit.conv.id,
                    actionLabel: prio == .urgent ? L10n.t("切往处理", "Jump") : "",
                    quickReplies: ins?.quickReplies ?? [],
                    isAIEnhanced: ins != nil
                )
            )
        }

        // 2. P1: High-watermark context alert (>=160K warn / >=200K danger, uncompacted, up to 3)
        var hotContexts: [(project: ProjectItem, conv: ConversationItem, usedTok: Int, limitTok: Int, isDanger: Bool)] = []
        for p in snap.projects {
            for c in p.conversations {
                guard let tel = c.telemetry, !tel.compacted else { continue }
                if tel.alertLevel == "danger" || tel.alertLevel == "warn" {
                    hotContexts.append((p, c, tel.usedTokens, tel.limitTokens, tel.alertLevel == "danger"))
                }
            }
        }
        hotContexts.sort { $0.usedTok > $1.usedTok }
        for hot in hotContexts.prefix(3) {
            let tokStr = Formatters.tokens(hot.usedTok)
            let limStr = Formatters.tokens(hot.limitTok)
            items.append(
                SecretaryBriefingItem(
                    id: "p1::\(hot.conv.id)",
                    priority: hot.isDanger ? .urgent : .warn,
                    tag: hot.isDanger ? L10n.t("容量告急", "Critical") : L10n.t("容量预警", "Context High"),
                    projectName: hot.project.name,
                    headline: L10n.t("「\(hot.conv.title)」对话记忆已达 \(tokStr)/\(limStr)，建议清理压缩。", "\"\(hot.conv.title)\" context is \(tokStr)/\(limStr). Consider compacting."),
                    detail: hot.isDanger
                        ? L10n.t("已超出红线，可一键复制 /compact 后前往压缩。", "Over limit — copy /compact and return to trim.")
                        : L10n.t("已过警戒线，建议适时压缩。", "Approaching context limit."),
                    timestampEpoch: hot.conv.updatedEpoch,
                    targetProjectId: hot.project.id,
                    targetConversationId: hot.conv.id,
                    actionLabel: "",
                    needsCompact: true
                )
            )
        }

        // 3. P2: Active Codex external calls & Swarm teammate board handoffs
        var codexSeen = Set<String>()
        for p in snap.projects {
            for c in p.conversations {
                for w in c.workers where w.callingCodex {
                    guard codexSeen.insert(c.id).inserted else { continue }
                    items.append(
                        SecretaryBriefingItem(
                            id: "codex::\(c.id)",
                            priority: .active,
                            tag: L10n.t("Codex 协同", "Codex Sync"),
                            projectName: p.name,
                            headline: L10n.t("「\(c.title)」正在调用外部 Codex 执行任务。", "\"\(c.title)\" is collaborating with Codex."),
                            detail: w.codexTask.isEmpty ? L10n.t("外部 Codex 正在后台协同工作。", "Codex task running in background.") : w.codexTask,
                            timestampEpoch: w.latestPostEpoch > 0 ? w.latestPostEpoch : c.updatedEpoch,
                            targetProjectId: p.id,
                            targetConversationId: c.id,
                            actionLabel: ""
                        )
                    )
                }
            }
        }

        // 3b. Recent Swarm teammate board handoffs / active runners (up to 3)
        var recentPosts: [(project: ProjectItem, conv: ConversationItem, worker: WorkerItem)] = []
        for p in snap.projects {
            for c in p.conversations where c.isSwarm {
                for w in c.workers where (w.hasRecentBubble || w.actionPose == "walking" || w.status == "working") && !w.latestPost.isEmpty {
                    recentPosts.append((p, c, w))
                }
            }
        }
        recentPosts.sort { $0.worker.latestPostEpoch > $1.worker.latestPostEpoch }
        var seenSwarmWorkers = Set<String>()
        for post in recentPosts where seenSwarmWorkers.count < 3 {
            guard seenSwarmWorkers.insert(post.worker.id).inserted else { continue }
            let verb = post.worker.actionPose == "walking" ? L10n.t("走动沟通", "Syncing") : L10n.t("团队同步", "Team Update")
            items.append(
                SecretaryBriefingItem(
                    id: "p2::\(post.worker.id)",
                    priority: .active,
                    tag: verb,
                    projectName: post.project.name,
                    headline: "\(post.worker.name)：\(post.worker.latestPost)",
                    detail: post.conv.goalTitle.isEmpty ? post.conv.title : L10n.t("团队目标：\(post.conv.goalTitle)", "Goal: \(post.conv.goalTitle)"),
                    timestampEpoch: post.worker.latestPostEpoch,
                    targetProjectId: post.project.id,
                    targetConversationId: post.conv.id,
                    actionLabel: ""
                )
            )
        }

        // 4. P3: Active background tasks
        let s = snap.summary
        if s.totalActiveBgTasks > 0 {
            let bgProj = snap.projects.first { p in
                p.conversations.contains { ($0.telemetry?.activeBgCount ?? 0) > 0 }
            }
            let bgConv = bgProj?.conversations.first { ($0.telemetry?.activeBgCount ?? 0) > 0 }
            let bgTitle = bgConv?.telemetry?.backgroundTasks.first(where: { $0.status == "running" || $0.status == "active" })?.title ?? (bgConv?.title ?? "后台任务")
            items.append(
                SecretaryBriefingItem(
                    id: "p3::bgtasks",
                    priority: .active,
                    tag: L10n.t("后台运行 · \(s.totalActiveBgTasks)", "BG · \(s.totalActiveBgTasks)"),
                    projectName: bgProj?.name ?? L10n.t("全局", "Global"),
                    headline: L10n.t("当前有 \(s.totalActiveBgTasks) 个后台任务正在运行（\(bgTitle)）。", "\(s.totalActiveBgTasks) background tasks active (\(bgTitle))."),
                    detail: L10n.t("点击本条可查看对应部门工位，悬停员工或工位看实时详情。", "Click to inspect or hover workers for live telemetry."),
                    timestampEpoch: snap.generatedAtEpoch,
                    targetProjectId: bgProj?.id,
                    targetConversationId: bgConv?.id,
                    actionLabel: ""
                )
            )
        }

        // 5. P4: Floor digest or calm standby
        if items.isEmpty || s.totalRunning > 0 {
            let topRunProj = snap.projects.first(where: { $0.runningCount > 0 })
            let cacheNote = s.avgCacheHitPct.map { L10n.t(String(format: " · 缓存命中 %.0f%%", $0), String(format: " · Cache %.0f%%", $0)) } ?? ""
            if s.totalRunning > 0 {
                items.append(
                    SecretaryBriefingItem(
                        id: "p4::digest",
                        priority: .active,
                        tag: L10n.t("办公室简报", "Office Digest"),
                        projectName: topRunProj?.name ?? AppConfig.shared.buildingName,
                        headline: L10n.t("办公室 \(s.totalRunning) 条主线（\(s.totalOnlineWorkers) 名员工）正在工位运行中\(cacheNote)。", "\(s.totalRunning) active threads (\(s.totalOnlineWorkers) workers) running\(cacheNote)."),
                        detail: topRunProj.map { L10n.t("最活跃部门：\($0.name) · \($0.latestSummary)", "Busiest: \($0.name) · \($0.latestSummary)") } ?? L10n.t("悬停像素员工或工位可查看模型、记忆容量与最新进展。", "Hover any worker for model, context & status."),
                        timestampEpoch: snap.generatedAtEpoch,
                        targetProjectId: topRunProj?.id,
                        targetConversationId: topRunProj?.conversations.first?.id,
                        actionLabel: ""
                    )
                )
            } else {
                items.append(
                    SecretaryBriefingItem(
                        id: "p4::calm",
                        priority: .calm,
                        tag: L10n.t("全部空闲", "Standby"),
                        projectName: AppConfig.shared.buildingName,
                        headline: L10n.t("办公室 \(s.totalProjects) 个房间均处于空闲状态，无待办积压。", "All \(s.totalProjects) rooms are idle with no pending queue."),
                        detail: L10n.t("共 \(s.totalOnlineWorkers) 名员工待命中\(cacheNote) · 随时下达新任务。", "\(s.totalOnlineWorkers) workers standing by\(cacheNote)."),
                        timestampEpoch: snap.generatedAtEpoch,
                        targetProjectId: nil,
                        targetConversationId: nil,
                        actionLabel: ""
                    )
                )
            }
        }

        return items.enumerated().sorted { a, b in
            if a.element.priority.rawValue != b.element.priority.rawValue {
                return a.element.priority.rawValue < b.element.priority.rawValue
            }
            return a.offset < b.offset
        }.map(\.element)
    }
}
