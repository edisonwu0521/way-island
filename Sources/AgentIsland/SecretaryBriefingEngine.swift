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
        case .urgent: return "需要关注"
        case .warn:   return "容量预警"
        case .active: return "实时值守"
        case .calm:   return "全楼待命"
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
                    tag: "同步中",
                    projectName: AppConfig.shared.buildingName,
                    headline: "我是你的 Agent HQ 看台秘书，正在同步各部门最新动态…",
                    detail: "零消耗实时监测本地工作区状态，随时响应。",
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
                    tag: "暗雷预警",
                    projectName: alert.projectName,
                    headline: alert.diagnosis,
                    detail: alert.title,
                    timestampEpoch: alert.detectedEpoch,
                    targetProjectId: alert.projectId,
                    targetConversationId: alert.conversationId,
                    actionLabel: alert.conversationId != nil ? "去叫停/查看" : "",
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
                    : "「\(c.title)」\(c.waitingInputReason)。"
                let detail = ins != nil
                    ? "「\(c.title)」 · \(c.waitingInputReason)"
                    : (c.preview.isEmpty ? "等待你选择或回复，点「切往处理」回到 Antigravity。" : c.preview)
                let tag: String
                if let ins {
                    tag = ins.category == "error" ? "翻车预警" : "待拍板"
                } else {
                    tag = "待回复"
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
                        actionLabel: "切往处理",
                        quickReplies: ins?.quickReplies ?? [],
                        isAIEnhanced: ins != nil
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
                    tag = "待拍板"
                case "error":
                    prio = .urgent
                    tag = "翻车预警"
                default:
                    prio = .active
                    tag = "已完工"
                }
                headline = ins.summary
                detail = "「\(hit.conv.title)」" + (rawDetail.isEmpty ? "" : " · \(rawDetail)")
            } else {
                prio = .active
                tag = "未读"
                headline = "「\(hit.conv.title)」已完成，有未读回复。"
                detail = rawDetail.isEmpty ? "点击卡片可切至对应部门，或直接跳转对话。" : rawDetail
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
                    actionLabel: prio == .urgent ? "切往处理" : "",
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
                    tag: hot.isDanger ? "容量告急" : "容量预警",
                    projectName: hot.project.name,
                    headline: "「\(hot.conv.title)」对话记忆已达 \(tokStr)/\(limStr)，建议清理压缩。",
                    detail: hot.isDanger ? "已超出 200K 红线，可一键复制 /compact 后前往压缩。" : "已过 160K 黄色警戒线，建议适时压缩。",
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
                            tag: "Codex 协同",
                            projectName: p.name,
                            headline: "「\(c.title)」正在调用外部 Codex 执行任务。",
                            detail: w.codexTask.isEmpty ? "外部 Codex CLI 正在后台协同工作。" : w.codexTask,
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
            let verb = post.worker.actionPose == "walking" ? "走动沟通" : "团队同步"
            items.append(
                SecretaryBriefingItem(
                    id: "p2::\(post.worker.id)",
                    priority: .active,
                    tag: verb,
                    projectName: post.project.name,
                    headline: "\(post.worker.name)：\(post.worker.latestPost)",
                    detail: post.conv.goalTitle.isEmpty ? post.conv.title : "团队目标：\(post.conv.goalTitle)",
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
                    tag: "后台运行 · \(s.totalActiveBgTasks)",
                    projectName: bgProj?.name ?? "全局",
                    headline: "当前有 \(s.totalActiveBgTasks) 个后台任务正在运行（\(bgTitle)）。",
                    detail: "点击本条可查看对应部门工位，悬停员工或工位看实时详情。",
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
            let cacheNote = s.avgCacheHitPct.map { String(format: " · 缓存命中 %.0f%%", $0) } ?? ""
            if s.totalRunning > 0 {
                items.append(
                    SecretaryBriefingItem(
                        id: "p4::digest",
                        priority: .active,
                        tag: "全楼简报",
                        projectName: topRunProj?.name ?? AppConfig.shared.buildingName,
                        headline: "全楼 \(s.totalRunning) 条主线（\(s.totalOnlineWorkers) 名员工）正在工位工作\(cacheNote)。",
                        detail: topRunProj.map { "最活跃部门：\($0.name) · \($0.latestSummary)" } ?? "悬停像素员工或工位可查看模型、记忆容量与最新进展。",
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
                        tag: "全楼待命",
                        projectName: AppConfig.shared.buildingName,
                        headline: "老板，全楼 \(s.totalProjects) 个部门均处于空闲值守状态，无待办积压。",
                        detail: "全楼 \(s.totalOnlineWorkers) 名员工待命中\(cacheNote) · 随时下达新任务。",
                        timestampEpoch: snap.generatedAtEpoch,
                        targetProjectId: nil,
                        targetConversationId: nil,
                        actionLabel: ""
                    )
                )
            }
        }

        return items
    }
}
