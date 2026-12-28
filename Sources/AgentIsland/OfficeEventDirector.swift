import AgentIslandCore
import Foundation

/// Lightweight event bus that diffs consecutive Pixel Office snapshots into discrete,
/// cooldown-gated theatrical events so lighting, approval alerts, and handoffs animate smoothly.
enum OfficeTheaterEvent: Equatable {
    case approvalStarted(convId: String, projectId: String, projectName: String, source: HarnessKind, startedAt: Date)
    case approvalResolved(convId: String, projectId: String)
    case roomLightsChanged(projectId: String, isLit: Bool)
    case collabHandoff(workerId: String, label: String)
}

final class OfficeEventDirector {
    private var waitingSinceByConv: [String: (projectId: String, startedAt: Date)] = [:]
    private var roomLitState: [String: Bool] = [:]
    private var lastCollabEventAt: [String: TimeInterval] = [:]
    private var hasInitialized = false

    func reset() {
        waitingSinceByConv.removeAll()
        roomLitState.removeAll()
        lastCollabEventAt.removeAll()
        hasInitialized = false
    }

    func waitingSince(for convId: String) -> Date? {
        waitingSinceByConv[convId]?.startedAt
    }

    func longestWaitingConvId() -> String? {
        waitingSinceByConv.min { $0.value.startedAt < $1.value.startedAt }?.key
    }

    func longestWaitingConvId(among visibleIds: Set<String>) -> String? {
        waitingSinceByConv
            .filter { visibleIds.contains($0.key) }
            .min { $0.value.startedAt < $1.value.startedAt }?.key
    }

    func ingest(projects: [ProjectItem], now: Date = Date()) -> [OfficeTheaterEvent] {
        var events: [OfficeTheaterEvent] = []
        let nowMono = ProcessInfo.processInfo.systemUptime

        var currentWaiting: [String: (projectId: String, projectName: String, source: HarnessKind)] = [:]
        for p in projects {
            let isLit = p.conversations.contains { $0.isRunning || $0.isUnread || $0.isWaitingInput }
            if hasInitialized, let prevLit = roomLitState[p.id], prevLit != isLit {
                events.append(.roomLightsChanged(projectId: p.id, isLit: isLit))
            }
            roomLitState[p.id] = isLit

            for c in p.conversations {
                if c.isWaitingInput {
                    currentWaiting[c.id] = (p.id, p.name, c.source)
                }
                for w in c.workers where w.callingCodex {
                    let prev = lastCollabEventAt[w.id] ?? 0
                    if nowMono - prev >= 45.0 {
                        lastCollabEventAt[w.id] = nowMono
                        events.append(.collabHandoff(workerId: w.id, label: "→ CDX"))
                    }
                }
            }
        }

        // Detect newly resolved approvals
        for (oldConv, oldMeta) in waitingSinceByConv where currentWaiting[oldConv] == nil {
            events.append(.approvalResolved(convId: oldConv, projectId: oldMeta.projectId))
        }
        // Remove resolved entries
        waitingSinceByConv = waitingSinceByConv.filter { currentWaiting[$0.key] != nil }

        // Detect newly started approvals
        for (convId, meta) in currentWaiting where waitingSinceByConv[convId] == nil {
            waitingSinceByConv[convId] = (meta.projectId, now)
            events.append(.approvalStarted(
                convId: convId,
                projectId: meta.projectId,
                projectName: meta.projectName,
                source: meta.source,
                startedAt: now
            ))
        }

        hasInitialized = true
        return events
    }
}
