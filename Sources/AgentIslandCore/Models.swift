import Foundation

public enum HarnessKind: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case antigravity
    case codex
    case claudeCode = "claude_code"
    case workbuddy
    case cursor

    public var id: String { rawValue }

    public var shortCode: String {
        switch self {
        case .antigravity: return "AGY"
        case .codex: return "CDX"
        case .claudeCode: return "CC"
        case .workbuddy: return "WB"
        case .cursor: return "CUR"
        }
    }

    public var displayName: String {
        switch self {
        case .antigravity: return "Antigravity"
        case .codex: return "Codex"
        case .claudeCode: return "Claude Code"
        case .workbuddy: return "WorkBuddy"
        case .cursor: return "Cursor"
        }
    }

    public var colorKey: String {
        switch self {
        case .antigravity: return "blue"
        case .codex: return "emerald"
        case .claudeCode: return "amber"
        case .workbuddy: return "violet"
        case .cursor: return "cyan"
        }
    }

    public var ringLetter: String {
        switch self {
        case .antigravity: return "A"
        case .codex: return "C"
        case .claudeCode: return "L"
        case .workbuddy: return "W"
        case .cursor: return "U"
        }
    }

    public var defaultAvatarKey: String {
        switch self {
        case .antigravity: return "blue"
        case .codex: return "green"
        case .claudeCode: return "amber"
        case .workbuddy: return "purple"
        case .cursor: return "cyan"
        }
    }

    public static func from(raw: String?) -> HarnessKind {
        guard let raw else { return .antigravity }
        if let k = HarnessKind(rawValue: raw) { return k }
        switch raw.lowercased() {
        case "agy", "antigravity": return .antigravity
        case "cdx", "codex": return .codex
        case "cc", "claude", "claudecode", "claude-code": return .claudeCode
        case "wb", "workbuddy", "codebuddy": return .workbuddy
        case "cur", "cursor": return .cursor
        default: return .antigravity
        }
    }
}

public struct HarnessQuotaSlot: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: String { harness.rawValue }
    public let harness: HarnessKind
    public let remainingPct: Double?
    public let resetEpoch: Int?
    public let resetLabel: String?
    public let plan: String?
    public let source: String
    public let available: Bool
    public let sampledEpoch: Int?

    public init(
        harness: HarnessKind,
        remainingPct: Double?,
        resetEpoch: Int? = nil,
        resetLabel: String? = nil,
        plan: String? = nil,
        source: String,
        available: Bool? = nil,
        sampledEpoch: Int? = nil
    ) {
        self.harness = harness
        self.remainingPct = remainingPct
        self.resetEpoch = resetEpoch
        self.resetLabel = resetLabel
        self.plan = plan
        self.source = source
        self.available = available ?? (remainingPct != nil)
        self.sampledEpoch = sampledEpoch
    }
}

public struct IslandSnapshot: Codable, Equatable, Sendable {
    public let generatedAtEpoch: Int
    public let engineError: String?
    public let summary: GlobalSummary
    public let projects: [ProjectItem]
    public let desktop: DesktopStatus?
    public let quota: QuotaSummary?

    public init(
        generatedAtEpoch: Int,
        engineError: String?,
        summary: GlobalSummary,
        projects: [ProjectItem],
        desktop: DesktopStatus?,
        quota: QuotaSummary?
    ) {
        self.generatedAtEpoch = generatedAtEpoch
        self.engineError = engineError
        self.summary = summary
        self.projects = projects
        self.desktop = desktop
        self.quota = quota
    }
}

public struct QuotaSummary: Codable, Equatable, Sendable {
    public let slots: [HarnessQuotaSlot]
    public let updatedEpoch: Int

    public init(slots: [HarnessQuotaSlot], updatedEpoch: Int = Int(Date().timeIntervalSince1970)) {
        self.slots = slots
        self.updatedEpoch = updatedEpoch
    }

    public func slot(for harness: HarnessKind) -> HarnessQuotaSlot? {
        slots.first { $0.harness == harness }
    }

    public var minRemainingPct: Double? {
        slots.compactMap(\.remainingPct).min()
    }

    public var agyWeeklyRemainingPct: Double? { slot(for: .antigravity)?.remainingPct }
    public var agySource: String { slot(for: .antigravity)?.source ?? "unavailable" }
    public var agyResetEpoch: Int? { slot(for: .antigravity)?.resetEpoch }
    public var codexWeeklyRemainingPct: Double? { slot(for: .codex)?.remainingPct }
    public var codexResetEpoch: Int? { slot(for: .codex)?.resetEpoch }
    public var codexPlan: String? { slot(for: .codex)?.plan }
}

public struct DesktopStatus: Codable, Equatable, Sendable {
    public let name: String
    public let gpuName: String
    public let cpuName: String
    public let online: Bool
    public let gpuUtilPct: Double
    public let vramUsedGb: Double
    public let vramTotalGb: Double
    public let cpuUtilPct: Double
    public let ramUsedGb: Double
    public let ramTotalGb: Double
    public let workloadLabel: String
    public let activeProcesses: [String]
    public let updatedEpoch: Int

    public init(
        name: String,
        gpuName: String,
        cpuName: String,
        online: Bool,
        gpuUtilPct: Double,
        vramUsedGb: Double,
        vramTotalGb: Double,
        cpuUtilPct: Double,
        ramUsedGb: Double,
        ramTotalGb: Double,
        workloadLabel: String,
        activeProcesses: [String],
        updatedEpoch: Int
    ) {
        self.name = name
        self.gpuName = gpuName
        self.cpuName = cpuName
        self.online = online
        self.gpuUtilPct = gpuUtilPct
        self.vramUsedGb = vramUsedGb
        self.vramTotalGb = vramTotalGb
        self.cpuUtilPct = cpuUtilPct
        self.ramUsedGb = ramUsedGb
        self.ramTotalGb = ramTotalGb
        self.workloadLabel = workloadLabel
        self.activeProcesses = activeProcesses
        self.updatedEpoch = updatedEpoch
    }
}

public struct GlobalSummary: Codable, Equatable, Sendable {
    public let totalProjects: Int
    public let totalRunning: Int
    public let totalUnread: Int
    public let totalOnlineWorkers: Int
    public let totalActiveBgTasks: Int
    public let totalEstimatedCostUsd: Double
    public let avgCacheHitPct: Double?
    public let contextWarnCount: Int
    public let contextDangerCount: Int
    public let maxAlertLevel: String
    public let totalNeedsInput: Int?
    public let totalCodexActive: Int?
    public let activeHarnessCounts: [String: Int]?

    public var needsInputCount: Int { totalNeedsInput ?? 0 }
    public var codexActiveCount: Int { totalCodexActive ?? 0 }

    public init(
        totalProjects: Int,
        totalRunning: Int,
        totalUnread: Int,
        totalOnlineWorkers: Int,
        totalActiveBgTasks: Int,
        totalEstimatedCostUsd: Double,
        avgCacheHitPct: Double?,
        contextWarnCount: Int,
        contextDangerCount: Int,
        maxAlertLevel: String,
        totalNeedsInput: Int? = 0,
        totalCodexActive: Int? = 0,
        activeHarnessCounts: [String: Int]? = nil
    ) {
        self.totalProjects = totalProjects
        self.totalRunning = totalRunning
        self.totalUnread = totalUnread
        self.totalOnlineWorkers = totalOnlineWorkers
        self.totalActiveBgTasks = totalActiveBgTasks
        self.totalEstimatedCostUsd = totalEstimatedCostUsd
        self.avgCacheHitPct = avgCacheHitPct
        self.contextWarnCount = contextWarnCount
        self.contextDangerCount = contextDangerCount
        self.maxAlertLevel = maxAlertLevel
        self.totalNeedsInput = totalNeedsInput
        self.totalCodexActive = totalCodexActive
        self.activeHarnessCounts = activeHarnessCounts
    }
}

public struct ProjectItem: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let workspacePath: String
    public let runningCount: Int
    public let unreadCount: Int
    public let totalConversations: Int
    public let swarmWorkerCount: Int
    public let latestUpdatedEpoch: Int
    public let latestSummary: String
    public let estimatedCostUsd: Double
    public let maxContextPct: Double
    public let maxAlertLevel: String
    public let previewAvatars: [String]
    public let sources: [HarnessKind]
    public let conversations: [ConversationItem]

    public init(
        id: String,
        name: String,
        workspacePath: String,
        runningCount: Int,
        unreadCount: Int,
        totalConversations: Int,
        swarmWorkerCount: Int,
        latestUpdatedEpoch: Int,
        latestSummary: String,
        estimatedCostUsd: Double,
        maxContextPct: Double,
        maxAlertLevel: String,
        previewAvatars: [String],
        sources: [HarnessKind]? = nil,
        conversations: [ConversationItem]
    ) {
        self.id = id
        self.name = name
        self.workspacePath = workspacePath
        self.runningCount = runningCount
        self.unreadCount = unreadCount
        self.totalConversations = totalConversations
        self.swarmWorkerCount = swarmWorkerCount
        self.latestUpdatedEpoch = latestUpdatedEpoch
        self.latestSummary = latestSummary
        self.estimatedCostUsd = estimatedCostUsd
        self.maxContextPct = maxContextPct
        self.maxAlertLevel = maxAlertLevel
        self.previewAvatars = previewAvatars
        if let sources, !sources.isEmpty {
            self.sources = sources
        } else {
            var ordered: [HarnessKind] = []
            for c in conversations where !ordered.contains(c.source) {
                ordered.append(c.source)
            }
            self.sources = ordered.isEmpty ? [.antigravity] : ordered
        }
        self.conversations = conversations
    }
}

public struct ConversationItem: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let source: HarnessKind
    public let title: String
    public let preview: String
    public let isRunning: Bool
    public let isUnread: Bool
    public let isPinned: Bool
    public let isSwarm: Bool
    public let goalTitle: String
    public let goalLine: String
    public let stepCount: Int
    public let updatedEpoch: Int
    public let needsInput: Bool?
    public let needsInputReason: String?
    public let workspacePath: String?
    public let nativeSessionId: String?
    public let resumeCommand: String?
    public let telemetry: TelemetryInfo?
    public let workers: [WorkerItem]

    public var isWaitingInput: Bool { needsInput ?? false }
    public var waitingInputReason: String {
        let r = needsInputReason ?? ""
        return r.isEmpty ? "等待你确认或回复" : r
    }

    public init(
        id: String,
        source: HarnessKind = .antigravity,
        title: String,
        preview: String,
        isRunning: Bool,
        isUnread: Bool,
        isPinned: Bool,
        isSwarm: Bool,
        goalTitle: String,
        goalLine: String,
        stepCount: Int,
        updatedEpoch: Int,
        needsInput: Bool? = false,
        needsInputReason: String? = "",
        workspacePath: String? = nil,
        nativeSessionId: String? = nil,
        resumeCommand: String? = nil,
        telemetry: TelemetryInfo? = nil,
        workers: [WorkerItem]
    ) {
        self.id = id
        self.source = source
        self.title = title
        self.preview = preview
        self.isRunning = isRunning
        self.isUnread = isUnread
        self.isPinned = isPinned
        self.isSwarm = isSwarm
        self.goalTitle = goalTitle
        self.goalLine = goalLine
        self.stepCount = stepCount
        self.updatedEpoch = updatedEpoch
        self.needsInput = needsInput
        self.needsInputReason = needsInputReason
        self.workspacePath = workspacePath
        self.nativeSessionId = nativeSessionId
        self.resumeCommand = resumeCommand
        self.telemetry = telemetry
        self.workers = workers
    }
}

public struct WorkerItem: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let conversationId: String
    public let source: HarnessKind
    public let name: String
    public let role: String
    public let avatarKey: String
    public let model: String
    public let workspaceMode: String
    public let status: String
    public let actionPose: String
    public let mentionTarget: String
    public let stepCount: Int
    public let assignedTask: String
    public let latestPost: String
    public let latestPostEpoch: Int
    public let hasRecentBubble: Bool
    public let isCallingCodex: Bool?
    public let codexTaskTitle: String?
    public let needsInput: Bool?
    public let needsInputReason: String?
    public let isMainConversation: Bool?
    public let telemetry: TelemetryInfo?

    public var callingCodex: Bool { isCallingCodex ?? false }
    public var codexTask: String { codexTaskTitle ?? "" }
    public var isMain: Bool { isMainConversation ?? (role == "主对话") }
    public var isWaitingInput: Bool { needsInput ?? false }
    public var waitingInputReason: String {
        let r = needsInputReason ?? ""
        return r.isEmpty ? "等待你确认或回复" : r
    }

    public init(
        id: String,
        conversationId: String,
        source: HarnessKind = .antigravity,
        name: String,
        role: String,
        avatarKey: String,
        model: String,
        workspaceMode: String,
        status: String,
        actionPose: String,
        mentionTarget: String,
        stepCount: Int,
        assignedTask: String,
        latestPost: String,
        latestPostEpoch: Int,
        hasRecentBubble: Bool,
        isCallingCodex: Bool? = false,
        codexTaskTitle: String? = "",
        needsInput: Bool? = false,
        needsInputReason: String? = "",
        isMainConversation: Bool? = nil,
        telemetry: TelemetryInfo? = nil
    ) {
        self.id = id
        self.conversationId = conversationId
        self.source = source
        self.name = name
        self.role = role
        self.avatarKey = avatarKey
        self.model = model
        self.workspaceMode = workspaceMode
        self.status = status
        self.actionPose = actionPose
        self.mentionTarget = mentionTarget
        self.stepCount = stepCount
        self.assignedTask = assignedTask
        self.latestPost = latestPost
        self.latestPostEpoch = latestPostEpoch
        self.hasRecentBubble = hasRecentBubble
        self.isCallingCodex = isCallingCodex
        self.codexTaskTitle = codexTaskTitle
        self.needsInput = needsInput
        self.needsInputReason = needsInputReason
        self.isMainConversation = isMainConversation
        self.telemetry = telemetry
    }
}

public struct TelemetryInfo: Codable, Equatable, Sendable {
    public let model: String
    public let usedTokens: Int
    public let cumulativeTokens: Int?
    public let limitTokens: Int
    public let usedPct: Double
    public let compacted: Bool
    public let alertLevel: String
    public let segments: [ContextSegment]
    public let cacheLastHitPct: Double?
    public let cacheSessionHitPct: Double?
    public let thinkingPct: Double?
    public let estimatedCostUsd: Double?
    public let subagentsCostUsd: Double?
    public let activeBgCount: Int
    public let backgroundTasks: [BackgroundTaskItem]
    public let checkpointsCount: Int
    public let activeCheckpointTitle: String
    public let lastActivity: String?
    public let codexActive: Bool?
    public let codexTask: String?

    public init(
        model: String,
        usedTokens: Int,
        limitTokens: Int,
        usedPct: Double,
        compacted: Bool,
        alertLevel: String,
        segments: [ContextSegment],
        cacheLastHitPct: Double?,
        cacheSessionHitPct: Double?,
        thinkingPct: Double?,
        estimatedCostUsd: Double?,
        subagentsCostUsd: Double?,
        activeBgCount: Int,
        backgroundTasks: [BackgroundTaskItem],
        checkpointsCount: Int,
        activeCheckpointTitle: String,
        lastActivity: String?,
        codexActive: Bool?,
        codexTask: String?,
        cumulativeTokens: Int? = nil
    ) {
        self.model = model
        self.usedTokens = usedTokens
        self.cumulativeTokens = cumulativeTokens
        self.limitTokens = limitTokens
        self.usedPct = usedPct
        self.compacted = compacted
        self.alertLevel = alertLevel
        self.segments = segments
        self.cacheLastHitPct = cacheLastHitPct
        self.cacheSessionHitPct = cacheSessionHitPct
        self.thinkingPct = thinkingPct
        self.estimatedCostUsd = estimatedCostUsd
        self.subagentsCostUsd = subagentsCostUsd
        self.activeBgCount = activeBgCount
        self.backgroundTasks = backgroundTasks
        self.checkpointsCount = checkpointsCount
        self.activeCheckpointTitle = activeCheckpointTitle
        self.lastActivity = lastActivity
        self.codexActive = codexActive
        self.codexTask = codexTask
    }
}

public struct ContextSegment: Codable, Identifiable, Equatable, Sendable {
    public var id: String { key }
    public let key: String
    public let name: String
    public let colorKey: String
    public let tokens: Int
    public let pct: Double

    public init(key: String, name: String, colorKey: String, tokens: Int, pct: Double) {
        self.key = key
        self.name = name
        self.colorKey = colorKey
        self.tokens = tokens
        self.pct = pct
    }
}

public struct BackgroundTaskItem: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let kind: String
    public let title: String
    public let status: String
    public let commandOrPrompt: String
    public let logTail: String

    public init(id: String, kind: String, title: String, status: String, commandOrPrompt: String, logTail: String) {
        self.id = id
        self.kind = kind
        self.title = title
        self.status = status
        self.commandOrPrompt = commandOrPrompt
        self.logTail = logTail
    }
}
