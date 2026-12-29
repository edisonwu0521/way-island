import CryptoKit
import Foundation
import SQLite3

struct DBFileStamp: Codable, Equatable {
    let mtimeNs: Int64
    let size: Int64
    let walMtimeNs: Int64
    let walSize: Int64

    var totalBytes: Int64 { size + walSize }
}

struct TelemetryCacheEntry: Codable {
    let stamp: DBFileStamp
    let telemetry: TelemetryInfo
    let lastStepCategory: String
    let pendingInputReason: String
}


struct SummaryRow {
    let id: String
    let title: String
    let preview: String
    let stepCount: Int
    let lastModifiedEpoch: Int
    let workspaceUris: String
    let status: String
    let projectId: String
    let agentName: String
    let parentId: String
    let notFullyIdle: Bool
    let killed: Bool
    let lastUserInputEpoch: Int
}

struct HookSignalEntry {
    let epoch: Int
    let reason: String
}


extension NativeStateCollector {
    // MARK: - Disk Telemetry Cache

    func loadTelemetryDiskCache() {
        guard let data = try? Data(contentsOf: telemetryCacheURL),
              let decoded = try? JSONDecoder().decode([String: TelemetryCacheEntry].self, from: data) else {
            return
        }
        cacheLock.lock()
        telemetryCache = decoded
        cacheLock.unlock()
    }

    func saveTelemetryDiskCache() {
        cacheLock.lock()
        let activeIds = activeTelemetryIds
        let dynamicCap = max(256, activeIds.count + 80)
        if telemetryCache.count > dynamicCap {
            // Protect all currently active/selected conversations from eviction so we never thrash
            let inactive = telemetryCache
                .filter { !activeIds.contains($0.key) }
                .sorted { $0.value.stamp.mtimeNs > $1.value.stamp.mtimeNs }
            let keepInactiveCount = max(0, dynamicCap - min(activeIds.count, telemetryCache.count))
            var nextCache: [String: TelemetryCacheEntry] = [:]
            nextCache.reserveCapacity(min(telemetryCache.count, dynamicCap))
            for id in activeIds {
                if let entry = telemetryCache[id] {
                    nextCache[id] = entry
                }
            }
            for (k, v) in inactive.prefix(keepInactiveCount) {
                nextCache[k] = v
            }
            telemetryCache = nextCache
        }
        let snapshotDict = telemetryCache
        telemetryCacheDirty = false
        lastTelemetryDiskSaveUptime = ProcessInfo.processInfo.systemUptime
        cacheLock.unlock()

        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(snapshotDict) {
            try? data.write(to: telemetryCacheURL, options: .atomic)
        }
    }

    func scheduleTelemetryDiskSave() {
        let now = ProcessInfo.processInfo.systemUptime
        cacheLock.lock()
        telemetryCacheDirty = true
        let elapsed = now - lastTelemetryDiskSaveUptime
        let alreadyScheduled = (telemetryDiskFlushWork != nil)
        if elapsed >= Self.telemetryDiskSaveInterval && !alreadyScheduled {
            cacheLock.unlock()
            saveTelemetryDiskCache()
            return
        }
        guard !alreadyScheduled else {
            cacheLock.unlock()
            return
        }
        let delay = max(1.0, Self.telemetryDiskSaveInterval - elapsed)
        let work = DispatchWorkItem { [weak self] in
            self?.flushTelemetryDiskCacheIfDirty(force: false)
        }
        telemetryDiskFlushWork = work
        cacheLock.unlock()
        batchQueue.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func flushTelemetryDiskCacheIfDirty(force: Bool) {
        cacheLock.lock()
        if force {
            telemetryDiskFlushWork?.cancel()
        }
        telemetryDiskFlushWork = nil
        let isDirty = telemetryCacheDirty
        cacheLock.unlock()
        if isDirty {
            saveTelemetryDiskCache()
        }
    }

    func loadPerfLogSeed() {
        guard let existing = try? String(contentsOf: perfLogURL, encoding: .utf8) else { return }
        let lines = existing.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        perfLock.lock()
        perfLogLines = Array(lines.suffix(30))
        perfLock.unlock()
    }

    func recordPerfLog(_ line: String) {
        let now = ProcessInfo.processInfo.systemUptime
        perfLock.lock()
        let ts = Self.perfDateFormatter.string(from: Date())
        perfLogLines.append("[\(ts)] \(line)")
        if perfLogLines.count > 30 {
            perfLogLines.removeFirst(perfLogLines.count - 30)
        }
        perfLogDirty = true
        let shouldSchedule = (perfLogFlushWork == nil)
        let elapsed = now - lastPerfLogFlushUptime
        if shouldSchedule {
            let delay = max(2.0, Self.perfLogFlushInterval - elapsed)
            let work = DispatchWorkItem { [weak self] in
                self?.flushPerfLogIfDirty(force: false)
            }
            perfLogFlushWork = work
            perfLock.unlock()
            batchQueue.asyncAfter(deadline: .now() + delay, execute: work)
        } else {
            perfLock.unlock()
        }
    }

    func flushPerfLogIfDirty(force: Bool) {
        perfLock.lock()
        if force {
            perfLogFlushWork?.cancel()
        }
        perfLogFlushWork = nil
        guard perfLogDirty else {
            perfLock.unlock()
            return
        }
        let body = perfLogLines.joined(separator: "\n") + (perfLogLines.isEmpty ? "" : "\n")
        perfLogDirty = false
        lastPerfLogFlushUptime = ProcessInfo.processInfo.systemUptime
        perfLock.unlock()

        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        try? body.data(using: .utf8)?.write(to: perfLogURL, options: .atomic)
    }


    // MARK: - SQLite3 Direct Readers

    func openReadOnlySQLite(at url: URL, busyTimeoutMs: Int = 1500) -> OpaquePointer? {
        SQLiteReadOnly.open(path: url.path, busyTimeoutMs: Int32(busyTimeoutMs))
    }

    func columnString(_ stmt: OpaquePointer?, _ idx: Int32) -> String {
        guard sqlite3_column_type(stmt, idx) != SQLITE_NULL,
              let cStr = sqlite3_column_text(stmt, idx) else {
            return ""
        }
        return String(cString: cStr)
    }

    func readSummariesDBAttempt() -> (rows: [SummaryRow]?, stamp: DBFileStamp?, error: String?) {
        guard let sumStamp = dbStamp(at: summariesDB) else {
            return (nil, nil, "摘要数据库文件暂未就绪")
        }
        guard let db = openReadOnlySQLite(at: summariesDB, busyTimeoutMs: 1500) else {
            return (nil, sumStamp, "摘要数据库正在切换写入")
        }
        defer { SQLiteReadOnly.close(db) }

        let primarySql = """
        SELECT conversation_id, title, preview, step_count,
               IFNULL(CAST(unixepoch(last_modified_time) AS INTEGER), 0),
               workspace_uris, status, project_id, agent_name,
               parent_conversation_id, not_fully_idle, killed,
               IFNULL(CAST(unixepoch(last_user_input_time) AS INTEGER), 0)
        FROM conversation_summaries
        WHERE killed = 0
          AND IFNULL(source, '') != 'CORTEX_TRAJECTORY_SOURCE_CLI'
          AND IFNULL(project_id, '') != 'default-cli-project'
        ORDER BY last_modified_time DESC
        """
        let fallbackSql = """
        SELECT conversation_id, title, preview, step_count,
               IFNULL(CAST(unixepoch(last_modified_time) AS INTEGER), 0),
               workspace_uris, status, project_id, agent_name,
               parent_conversation_id, not_fully_idle, killed,
               IFNULL(CAST(unixepoch(last_user_input_time) AS INTEGER), 0)
        FROM conversation_summaries
        WHERE killed = 0
          AND IFNULL(project_id, '') != 'default-cli-project'
        ORDER BY last_modified_time DESC
        """

        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, primarySql, -1, &stmt, nil) != SQLITE_OK {
            stmt = nil
            guard sqlite3_prepare_v2(db, fallbackSql, -1, &stmt, nil) == SQLITE_OK, stmt != nil else {
                let err = String(cString: sqlite3_errmsg(db))
                return (nil, sumStamp, err)
            }
        }
        guard let stmt else {
            let err = String(cString: sqlite3_errmsg(db))
            return (nil, sumStamp, err)
        }
        defer { sqlite3_finalize(stmt) }

        var rows: [SummaryRow] = []
        var hasUnknownTopCid = false

        var stepRc: Int32 = SQLITE_ROW
        while true {
            stepRc = sqlite3_step(stmt)
            if stepRc != SQLITE_ROW { break }

            let cid = columnString(stmt, 0)
            let parentId = columnString(stmt, 9)
            let projId = columnString(stmt, 7)
            if parentId.isEmpty && !projId.isEmpty && projId != "outside-of-project" && ftsProjectByConv[cid] == nil {
                hasUnknownTopCid = true
            }

            rows.append(SummaryRow(
                id: cid,
                title: columnString(stmt, 1),
                preview: columnString(stmt, 2),
                stepCount: Int(sqlite3_column_int(stmt, 3)),
                lastModifiedEpoch: Int(sqlite3_column_int64(stmt, 4)),
                workspaceUris: columnString(stmt, 5),
                status: columnString(stmt, 6),
                projectId: projId,
                agentName: columnString(stmt, 8),
                parentId: parentId,
                notFullyIdle: sqlite3_column_int(stmt, 10) != 0,
                killed: sqlite3_column_int(stmt, 11) != 0,
                lastUserInputEpoch: Int(sqlite3_column_int64(stmt, 12))
            ))
        }

        guard stepRc == SQLITE_DONE else {
            let err = String(cString: sqlite3_errmsg(db))
            return (nil, sumStamp, err)
        }

        let nowUptime = ProcessInfo.processInfo.systemUptime
        let stampChanged = (lastFtsSummariesStamp != sumStamp)
        if lastFtsSummariesStamp == nil || hasUnknownTopCid || (stampChanged && (nowUptime - lastFtsRefreshUptime) >= 10.0) {
            let ftsSql = """
            SELECT conversation_id, MAX(project), MAX(archived)
            FROM conversations_fts
            GROUP BY conversation_id
            """
            var ftsStmt: OpaquePointer?
            if sqlite3_prepare_v2(db, ftsSql, -1, &ftsStmt, nil) == SQLITE_OK, let ftsStmt {
                var nextProj: [String: String] = [:]
                var nextArch: [String: Int] = [:]
                while sqlite3_step(ftsStmt) == SQLITE_ROW {
                    let cid = columnString(ftsStmt, 0)
                    let proj = columnString(ftsStmt, 1)
                    let arch = Int(sqlite3_column_int(ftsStmt, 2))
                    if !proj.isEmpty { nextProj[cid] = proj }
                    if arch > 0 { nextArch[cid] = arch }
                }
                sqlite3_finalize(ftsStmt)
                ftsProjectByConv = nextProj
                ftsArchivedByConv = nextArch
                lastFtsSummariesStamp = sumStamp
                lastFtsRefreshUptime = nowUptime
            }
        }

        return (rows, sumStamp, nil)
    }

    func readSummariesDB() -> ([SummaryRow], String?) {
        let backoffs: [TimeInterval] = [0.04, 0.10, 0.20]
        var lastErr: String? = nil

        for attempt in 0..<3 {
            let res = readSummariesDBAttempt()
            if let rows = res.rows {
                lastGoodSummaryRows = rows
                consecutiveDBFailures = 0
                transientRetryWorkItem?.cancel()
                transientRetryWorkItem = nil
                return (rows, nil)
            }
            lastErr = res.error
            if attempt < 2 {
                Thread.sleep(forTimeInterval: backoffs[attempt])
            }
        }

        consecutiveDBFailures += 1
        if !lastGoodSummaryRows.isEmpty && consecutiveDBFailures < 3 {
            transientRetryWorkItem?.cancel()
            let item = DispatchWorkItem { [weak self] in
                guard let self, self.isStarted else { return }
                self.collectAndEmit(reason: "db_retry", forceEmit: false)
            }
            transientRetryWorkItem = item
            workQueue.asyncAfter(deadline: .now() + 0.6, execute: item)
            return (lastGoodSummaryRows, nil)
        }

        return (lastGoodSummaryRows, lastErr)
    }

    func resolveLivePendingInputReason(
        convId: String,
        isRunning: Bool,
        isRecentUnread: Bool,
        cachedEntry: TelemetryCacheEntry?
    ) -> String {
        let dbPath = conversationsDir.appendingPathComponent("\(convId).db")
        guard let currentStamp = dbStamp(at: dbPath) else {
            return cachedEntry?.pendingInputReason ?? ""
        }
        if let cachedEntry, cachedEntry.stamp == currentStamp {
            return cachedEntry.pendingInputReason
        }
        guard isRunning || isRecentUnread else {
            return cachedEntry?.pendingInputReason ?? ""
        }

        guard let db = openReadOnlySQLite(at: dbPath, busyTimeoutMs: 300) else {
            return cachedEntry?.pendingInputReason ?? ""
        }
        defer { SQLiteReadOnly.close(db) }

        let sql = "SELECT step_type, status, IFNULL(length(permissions), 0) FROM steps ORDER BY idx DESC LIMIT 6"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return cachedEntry?.pendingInputReason ?? ""
        }
        defer { sqlite3_finalize(stmt) }

        while sqlite3_step(stmt) == SQLITE_ROW {
            let stType = Int(sqlite3_column_int(stmt, 0))
            let stCode = Int(sqlite3_column_int(stmt, 1))
            let permLen = Int(sqlite3_column_int(stmt, 2))

            if stType == 138 && stCode != 3 && stCode != 4 && stCode != 6 {
                return "有提问等待你选择或回答"
            }
            if (stType == 40 || stType == 41 || stType == 82) && stCode != 3 && stCode != 4 && stCode != 6 {
                return "等待你确认或审阅回复"
            }
            if stCode == 9 || (stCode == 2 && permLen > 0 && (stType == 21 || stType == 132)) {
                return "工具操作等待你授权批准"
            }
        }
        return ""
    }


    func ensureOfficeCachesLoaded() {
        cacheLock.lock()
        let needTel = !telemetryCacheLoaded
        if needTel { telemetryCacheLoaded = true }
        cacheLock.unlock()
        if needTel {
            loadTelemetryDiskCache()
        }
        perfLock.lock()
        let needPerf = !perfLogSeedLoaded
        if needPerf { perfLogSeedLoaded = true }
        perfLock.unlock()
        if needPerf {
            loadPerfLogSeed()
        }
    }

    func clearOfficeCaches() {
        flushTelemetryDiskCacheIfDirty(force: true)
        flushPerfLogIfDirty(force: true)
        annotationCache.removeAll()
        swarmCache.removeAll()
        ftsProjectByConv.removeAll()
        ftsArchivedByConv.removeAll()
        lastFtsSummariesStamp = nil
        lastFtsRefreshUptime = 0
        lastGoodSummaryRows.removeAll()
        wasRunningByConv.removeAll()
        lastHeavyEnqueueAt.removeAll()
        cacheLock.lock()
        telemetryCache.removeAll()
        activeTelemetryIds.removeAll()
        failedInspectBackoff.removeAll()
        telemetryCacheLoaded = false
        cacheLock.unlock()
    }
}
