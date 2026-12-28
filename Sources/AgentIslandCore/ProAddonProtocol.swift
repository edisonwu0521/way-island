import Foundation

public enum SpendAlertLevel: String, Codable, Equatable, Sendable {
    case ok
    case warn     // >= 80% of configured cap
    case exceeded // >= 100% of configured cap
}

public struct HarnessCostItem: Codable, Equatable, Identifiable, Sendable {
    public var id: String { harness.rawValue }
    public let harness: HarnessKind
    public let todayUsd: Double
    public let weekUsd: Double
    public let sessionCount: Int

    public init(harness: HarnessKind, todayUsd: Double, weekUsd: Double, sessionCount: Int) {
        self.harness = harness
        self.todayUsd = todayUsd
        self.weekUsd = weekUsd
        self.sessionCount = sessionCount
    }
}

public struct CostOverviewSnapshot: Codable, Equatable, Sendable {
    public let todayTotalUsd: Double
    public let weekTotalUsd: Double
    public let dailyCapUsd: Double?
    public let weeklyCapUsd: Double?
    public let dailyAlertLevel: SpendAlertLevel
    public let weeklyAlertLevel: SpendAlertLevel
    public let perHarness: [HarnessCostItem]
    public let isEstimated: Bool
    public let updatedAtEpoch: Int

    public init(
        todayTotalUsd: Double,
        weekTotalUsd: Double,
        dailyCapUsd: Double?,
        weeklyCapUsd: Double?,
        dailyAlertLevel: SpendAlertLevel,
        weeklyAlertLevel: SpendAlertLevel,
        perHarness: [HarnessCostItem],
        isEstimated: Bool = true,
        updatedAtEpoch: Int = Int(Date().timeIntervalSince1970)
    ) {
        self.todayTotalUsd = todayTotalUsd
        self.weekTotalUsd = weekTotalUsd
        self.dailyCapUsd = dailyCapUsd
        self.weeklyCapUsd = weeklyCapUsd
        self.dailyAlertLevel = dailyAlertLevel
        self.weeklyAlertLevel = weeklyAlertLevel
        self.perHarness = perHarness
        self.isEstimated = isEstimated
        self.updatedAtEpoch = updatedAtEpoch
    }
}

public enum ProLicenseState: Equatable, Sendable {
    case notInstalled
    case unlicensed
    case active(maskedKey: String, instanceId: String, validatedAt: Date)
    case expiredOrInvalid(reason: String)

    public var isUnlocked: Bool {
        if case .active = self { return true }
        return false
    }
}

public struct ProAddonError: LocalizedError, Sendable {
    public let message: String
    public var errorDescription: String? { message }
    public init(_ message: String) { self.message = message }
}

/// Optional local Pro 1.x add-on contract kept cleanly MIT-licensed in AgentIslandCore.
/// The open-source repository ships ONLY `NoOpProAddonProvider` with zero DRM or network calls.
public protocol ProAddonProviding: AnyObject, Sendable {
    var isProBundled: Bool { get }
    var licenseState: ProLicenseState { get }
    var dailyCapUsd: Double? { get set }
    var weeklyCapUsd: Double? { get set }

    func evaluateCosts(from snapshot: IslandSnapshot) -> CostOverviewSnapshot?
    func activateLicense(key: String) async -> Result<ProLicenseState, Error>
    func validateCachedLicense() async
    func deactivateLicense() async -> Result<Void, Error>
}

/// Default MIT no-op implementation: zero network calls, zero license checks, zero nagware.
public final class NoOpProAddonProvider: ProAddonProviding, @unchecked Sendable {
    public let isProBundled = false
    public var licenseState: ProLicenseState { .notInstalled }
    public var dailyCapUsd: Double?
    public var weeklyCapUsd: Double?

    public init() {}

    public func evaluateCosts(from snapshot: IslandSnapshot) -> CostOverviewSnapshot? { nil }

    public func activateLicense(key: String) async -> Result<ProLicenseState, Error> {
        .failure(ProAddonError(L10n.t("当前为开源 MIT 核心版，未包含 Pro 1.x 扩展。", "This build is the MIT core without the Pro 1.x add-on.")))
    }

    public func validateCachedLicense() async {}

    public func deactivateLicense() async -> Result<Void, Error> {
        .success(())
    }
}
