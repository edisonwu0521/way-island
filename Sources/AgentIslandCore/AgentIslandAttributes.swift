import Foundation

public struct DynamicQuotaSlot: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var shortCode: String
    public var letter: String
    public var displayName: String
    public var remainingPct: Int // -1 means unavailable / not configured
    public var resetText: String
    public var colorKey: String

    public init(
        id: String,
        shortCode: String,
        letter: String,
        displayName: String,
        remainingPct: Int,
        resetText: String = "",
        colorKey: String = "blue"
    ) {
        self.id = id
        self.shortCode = shortCode
        self.letter = letter
        self.displayName = displayName
        self.remainingPct = remainingPct
        self.resetText = resetText
        self.colorKey = colorKey
    }
}

#if canImport(ActivityKit) && compiler(>=6.4)
import ActivityKit

@available(macOS 27.3, *)
public struct AgentIslandAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        public var totalRunning: Int
        public var totalUnread: Int
        public var totalProjects: Int
        public var maxAlertLevel: String
        public var quotaSlots: [DynamicQuotaSlot]
        public var needsInputCount: Int
        public var needsInputProject: String
        public var needsInputTitle: String
        public var needsInputReason: String
        public var needsInputSourceName: String
        public var highContextCount: Int
        public var bgTaskCount: Int
        public var officeModeEnabled: Bool
        public var isEnglish: Bool

        public init(
            totalRunning: Int,
            totalUnread: Int,
            totalProjects: Int,
            maxAlertLevel: String,
            quotaSlots: [DynamicQuotaSlot] = [],
            needsInputCount: Int = 0,
            needsInputProject: String = "",
            needsInputTitle: String = "",
            needsInputReason: String = "",
            needsInputSourceName: String = "Agent",
            highContextCount: Int = 0,
            bgTaskCount: Int = 0,
            officeModeEnabled: Bool = true,
            isEnglish: Bool = false
        ) {
            self.totalRunning = totalRunning
            self.totalUnread = totalUnread
            self.totalProjects = totalProjects
            self.maxAlertLevel = maxAlertLevel
            self.quotaSlots = Array(quotaSlots.prefix(4))
            self.needsInputCount = needsInputCount
            self.needsInputProject = needsInputProject
            self.needsInputTitle = needsInputTitle
            self.needsInputReason = needsInputReason
            self.needsInputSourceName = needsInputSourceName
            self.highContextCount = highContextCount
            self.bgTaskCount = bgTaskCount
            self.officeModeEnabled = officeModeEnabled
            self.isEnglish = isEnglish
        }

        private enum CodingKeys: String, CodingKey {
            case totalRunning
            case totalUnread
            case totalProjects
            case maxAlertLevel
            case quotaSlots
            case needsInputCount
            case needsInputProject
            case needsInputTitle
            case needsInputReason
            case needsInputSourceName
            case highContextCount
            case bgTaskCount
            case officeModeEnabled
            case isEnglish
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.totalRunning = try c.decodeIfPresent(Int.self, forKey: .totalRunning) ?? 0
            self.totalUnread = try c.decodeIfPresent(Int.self, forKey: .totalUnread) ?? 0
            self.totalProjects = try c.decodeIfPresent(Int.self, forKey: .totalProjects) ?? 0
            self.maxAlertLevel = try c.decodeIfPresent(String.self, forKey: .maxAlertLevel) ?? "ok"
            self.quotaSlots = try c.decodeIfPresent([DynamicQuotaSlot].self, forKey: .quotaSlots) ?? []
            self.needsInputCount = try c.decodeIfPresent(Int.self, forKey: .needsInputCount) ?? 0
            self.needsInputProject = try c.decodeIfPresent(String.self, forKey: .needsInputProject) ?? ""
            self.needsInputTitle = try c.decodeIfPresent(String.self, forKey: .needsInputTitle) ?? ""
            self.needsInputReason = try c.decodeIfPresent(String.self, forKey: .needsInputReason) ?? ""
            self.needsInputSourceName = try c.decodeIfPresent(String.self, forKey: .needsInputSourceName) ?? "Agent"
            self.highContextCount = try c.decodeIfPresent(Int.self, forKey: .highContextCount) ?? 0
            self.bgTaskCount = try c.decodeIfPresent(Int.self, forKey: .bgTaskCount) ?? 0
            self.officeModeEnabled = try c.decodeIfPresent(Bool.self, forKey: .officeModeEnabled) ?? true
            self.isEnglish = try c.decodeIfPresent(Bool.self, forKey: .isEnglish) ?? false
        }
    }

    public var workspaceName: String

    public init(workspaceName: String = "Agent HQ") {
        self.workspaceName = workspaceName
    }
}
#endif
