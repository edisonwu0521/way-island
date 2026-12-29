#if AGENT_ISLAND_PRO
import AgentIslandCore
import AgentIslandPro
import Foundation

/// Thin adapter connecting the standalone private `AgentIslandPro` package
/// to the MIT-licensed `ProAddonProviding` protocol in `AgentIslandCore`.
final class ProAddonBridge: ProAddonProviding, @unchecked Sendable {
    let isProBundled = true
    private let live = ProAddonLiveProvider()

    var licenseState: ProLicenseState {
        mapLicense(live.licenseStatus)
    }

    var dailyCapUsd: Double? {
        get { live.dailyCapUsd }
        set { live.dailyCapUsd = newValue }
    }

    var weeklyCapUsd: Double? {
        get { live.weeklyCapUsd }
        set { live.weeklyCapUsd = newValue }
    }

    func evaluateCosts(from snapshot: IslandSnapshot) -> CostOverviewSnapshot? {
        let allConvs = snapshot.projects.flatMap(\.conversations)
        if !allConvs.isEmpty && allConvs.allSatisfy({ $0.id.hasPrefix("demo-") || $0.id.contains(":demo-") }) {
            return nil
        }
        var samples: [ProSessionSample] = []
        for proj in snapshot.projects {
            for conv in proj.conversations where !conv.id.hasPrefix("demo-") && !conv.id.contains(":demo-") {
                let reported = (conv.telemetry?.estimatedCostUsd ?? 0) + (conv.telemetry?.subagentsCostUsd ?? 0)
                let cumulative = conv.telemetry?.cumulativeTokens ?? 0
                let hasCumulative = cumulative > 0
                let used = hasCumulative ? cumulative : (conv.telemetry?.usedTokens ?? 0)
                let model = conv.telemetry?.model ?? ""
                guard reported > 0 || used > 0 else { continue }
                samples.append(ProSessionSample(
                    id: conv.id,
                    harnessRaw: conv.source.rawValue,
                    model: model,
                    usedTokens: used,
                    reportedCostUsd: reported,
                    updatedEpoch: conv.updatedEpoch,
                    isCumulativeTokens: hasCumulative
                ))
            }
        }
        guard let res = live.evaluateCosts(samples: samples) else { return nil }
        return CostOverviewSnapshot(
            todayTotalUsd: res.todayTotalUsd,
            weekTotalUsd: res.weekTotalUsd,
            dailyCapUsd: res.dailyCapUsd,
            weeklyCapUsd: res.weeklyCapUsd,
            dailyAlertLevel: mapAlert(res.dailyAlert),
            weeklyAlertLevel: mapAlert(res.weeklyAlert),
            perHarness: res.perHarness.compactMap { item in
                guard let kind = HarnessKind(rawValue: item.harnessRaw) else { return nil }
                return HarnessCostItem(
                    harness: kind,
                    todayUsd: item.todayUsd,
                    weekUsd: item.weekUsd,
                    sessionCount: item.sessionCount
                )
            },
            isEstimated: res.isEstimated,
            updatedAtEpoch: res.updatedAtEpoch
        )
    }

    func activateLicense(key: String) async -> Result<ProLicenseState, Error> {
        switch await live.activateLicense(key: key) {
        case .success(let status):
            return .success(mapLicense(status))
        case .failure(let err):
            return .failure(err)
        }
    }

    func validateCachedLicense() async {
        await live.validateCachedLicense()
    }

    func deactivateLicense() async -> Result<Void, Error> {
        await live.deactivateLicense()
    }

    private func mapAlert(_ a: ProAlertLevel) -> SpendAlertLevel {
        switch a {
        case .ok: return .ok
        case .warn: return .warn
        case .exceeded: return .exceeded
        }
    }

    private func mapLicense(_ s: ProLicenseStatus) -> ProLicenseState {
        switch s {
        case .unlicensed: return .unlicensed
        case .active(let masked, let inst, let at): return .active(maskedKey: masked, instanceId: inst, validatedAt: at)
        case .expiredOrInvalid(let r): return .expiredOrInvalid(reason: r)
        }
    }
}
#endif
