import Foundation
import SQLite3

/// Strictly read-only adapter for Cursor IDE on macOS.
/// Reads workspace metadata from `workspaceStorage/<hash>/{workspace.json,state.vscdb}`
/// and performs ONLY indexed primary-key lookups (`composerData:<id>`) against
/// `globalStorage/state.vscdb` — never scans large `bubbleId:*` or `agentKv:*` blobs.
public final class CursorAdapter: HarnessAdapter, @unchecked Sendable {
    public let kind: HarnessKind = .cursor

    private let userDir: URL
    private let workspaceStorageDir: URL
    private let globalStorageDir: URL
    private let globalStateDB: URL
    private let lock = NSLock()

    private struct WorkspaceComposerMeta {
        let id: String
        let name: String
        let subtitle: String
        let updatedEpoch: Int
        let mode: String
    }

    private struct CachedWorkspace {
        let stampSig: String
        let mtimeNs: Int64
        let size: Int64
        let workspacePath: String
        let composers: [WorkspaceComposerMeta]
    }

    private var workspaceCache: [String: CachedWorkspace] = [:]
    private var globalDBStampSig: String = ""
    private var globalComposerCache: [String: (status: String, modelName: String?, contextUsagePct: Double)] = [:]

    private func dbStampSignature(at dbURL: URL) -> (sig: String, mtimeNs: Int64, size: Int64, latestEpoch: Int)? {
        guard let mainStamp = TailFileReader.fileStamp(at: dbURL) else { return nil }
        let walURL = URL(fileURLWithPath: dbURL.path + "-wal")
        let walStamp = TailFileReader.fileStamp(at: walURL)
        let walM = walStamp?.mtimeNs ?? 0
        let walS = walStamp?.size ?? 0
        let latestNs = max(mainStamp.mtimeNs, walM)
        return ("\(mainStamp.mtimeNs):\(mainStamp.size):\(walM):\(walS)", latestNs, mainStamp.size + walS, Int(latestNs / 1_000_000_000))
    }

    public init(cursorUserDir: URL? = nil) {
        let base = cursorUserDir ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Cursor/User")
        self.userDir = base
        self.workspaceStorageDir = base.appendingPathComponent("workspaceStorage")
        self.globalStorageDir = base.appendingPathComponent("globalStorage")
        self.globalStateDB = globalStorageDir.appendingPathComponent("state.vscdb")
    }

    public func isInstalled() -> Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: globalStateDB.path)
            || fm.fileExists(atPath: workspaceStorageDir.path)
            || fm.fileExists(atPath: "/Applications/Cursor.app")
    }

    public func watchDirectories() -> [URL] {
        let fm = FileManager.default
        return [workspaceStorageDir, globalStorageDir].filter { fm.fileExists(atPath: $0.path) }
    }

    public func clearCaches() {
        lock.lock()
        workspaceCache.removeAll()
        globalDBStampSig = ""
        globalComposerCache.removeAll()
        lock.unlock()
    }

    public func probeQuota(force: Bool) -> HarnessQuotaSlot {
        HarnessQuotaSlot(
            harness: .cursor,
            remainingPct: nil,
            resetEpoch: nil,
            resetLabel: L10n.t("暂无本地额度", "No local quota"),
            plan: nil,
            source: "no_local_quota",
            available: false
        )
    }

    public func collectConversations(maxPerProject: Int, isHUDExpanded: Bool) -> HarnessCollectionResult {
        let fm = FileManager.default
        guard fm.fileExists(atPath: workspaceStorageDir.path),
              let dirs = try? fm.contentsOfDirectory(at: workspaceStorageDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else {
            return HarnessCollectionResult(projects: [], error: nil)
        }

        let nowEpoch = Int(Date().timeIntervalSince1970)
        let cutoff = nowEpoch - (14 * 86_400)

        var wsEntries: [(dir: URL, db: URL, mtime: Int)] = []
        for d in dirs {
            guard (try? d.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
            let db = d.appendingPathComponent("state.vscdb")
            guard fm.fileExists(atPath: db.path) else { continue }
            let mtime = dbStampSignature(at: db)?.latestEpoch ?? TailFileReader.mtimeEpoch(at: db)
            guard mtime >= cutoff else { continue }
            wsEntries.append((d, db, mtime))
        }
        wsEntries.sort { $0.mtime > $1.mtime }

        let limitPerProj = max(4, min(maxPerProject, 8))
        var usedCacheKeys = Set<String>()
        var parsedWorkspaces: [(path: String, hash: String, composers: [WorkspaceComposerMeta])] = []

        for entry in wsEntries.prefix(24) {
            usedCacheKeys.insert(entry.db.path)
            guard let ws = readWorkspace(dir: entry.dir, dbURL: entry.db, cutoff: cutoff),
                  !ws.composers.isEmpty else { continue }
            parsedWorkspaces.append((ws.workspacePath, entry.dir.lastPathComponent, Array(ws.composers.prefix(limitPerProj))))
        }

        lock.lock()
        if !usedCacheKeys.isEmpty {
            workspaceCache = workspaceCache.filter { usedCacheKeys.contains($0.key) }
        }
        if workspaceCache.count > 1000 {
            let keep = workspaceCache.sorted { $0.value.mtimeNs > $1.value.mtimeNs }.prefix(1000)
            workspaceCache = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
        }
        lock.unlock()

        guard !parsedWorkspaces.isEmpty else {
            return HarnessCollectionResult(projects: [], error: nil)
        }

        // Single read-only handle for indexed PK lookups into globalStorage cursorDiskKV (skipped if empty)
        let globalSig = dbStampSignature(at: globalStateDB)?.sig ?? ""
        lock.lock()
        if globalSig != globalDBStampSig {
            globalDBStampSig = globalSig
            globalComposerCache.removeAll()
        }
        lock.unlock()

        var globalDB: OpaquePointer?
        var triedOpenGlobal = false
        defer { if let globalDB { SQLiteReadOnly.close(globalDB) } }

        var rawProjects: [RawHarnessProject] = []
        for ws in parsedWorkspaces {
            let normPath = WorkspaceNormalizer.normalizePath(ws.path)
            let projName = WorkspaceNormalizer.displayName(for: normPath, fallback: "Cursor")
            var convs: [ConversationItem] = []

            for meta in ws.composers {
                lock.lock()
                let cachedGlobal = globalComposerCache[meta.id]
                lock.unlock()
                let globalInfo: (status: String, modelName: String?, contextUsagePct: Double)?
                if let cachedGlobal {
                    globalInfo = cachedGlobal
                } else {
                    if !triedOpenGlobal {
                        triedOpenGlobal = true
                        if FileManager.default.fileExists(atPath: globalStateDB.path) {
                            globalDB = SQLiteReadOnly.open(path: globalStateDB.path)
                        }
                    }
                    let fetched = globalDB.flatMap { lookupGlobalComposer(db: $0, composerId: meta.id) }
                    if let fetched {
                        lock.lock()
                        if globalComposerCache.count > 512 { globalComposerCache.removeAll() }
                        globalComposerCache[meta.id] = fetched
                        lock.unlock()
                    }
                    globalInfo = fetched
                }
                let statusRaw = (globalInfo?.status ?? "").lowercased()
                let isNeedsInput = statusRaw == "waiting" || statusRaw == "needs_approval" || statusRaw == "waiting_for_approval"
                let updatedEpoch = meta.updatedEpoch
                let nowEpoch = Int(Date().timeIntervalSince1970)
                let isStaleRunning = updatedEpoch > 0 && (nowEpoch - updatedEpoch) > 600
                let isRunning = !isNeedsInput && !isStaleRunning && (statusRaw == "running" || statusRaw == "in_progress" || statusRaw == "generating")
                let modelName = HarnessTextHelpers.humanizeModel(globalInfo?.modelName ?? "Cursor")
                let usedPct = min(100.0, max(0.0, globalInfo?.contextUsagePct ?? 0.0))
                let usedTokens = usedPct > 0 ? Int((usedPct / 100.0) * 200_000.0) : 0
                let title = HarnessTextHelpers.compactTitle(meta.name, fallback: "Cursor-\(String(meta.id.prefix(6)))")
                let preview = HarnessTextHelpers.compactTitle(meta.subtitle, fallback: L10n.t("Cursor 会话", "Cursor session"), maxLen: 140)
                let waitReason = isNeedsInput ? L10n.t("等待你确认操作", "Waiting for approval") : ""

                let tel = TelemetryInfo(
                    model: modelName,
                    usedTokens: usedTokens,
                    limitTokens: 200_000,
                    usedPct: (usedPct * 10.0).rounded() / 10.0,
                    compacted: false,
                    alertLevel: HarnessTextHelpers.alertLevel(usedPct: usedPct),
                    segments: [],
                    cacheLastHitPct: nil,
                    cacheSessionHitPct: nil,
                    thinkingPct: nil,
                    estimatedCostUsd: nil,
                    subagentsCostUsd: nil,
                    activeBgCount: 0,
                    backgroundTasks: [],
                    checkpointsCount: 0,
                    activeCheckpointTitle: "",
                    lastActivity: preview,
                    codexActive: false,
                    codexTask: nil
                )

                let wStatus = isNeedsInput ? "needs_reply" : (isRunning ? "working" : "idle")
                let wPose = isNeedsInput ? "needs_reply" : (isRunning ? "coding" : "sleeping")
                let worker = WorkerItem(
                    id: "cur:\(meta.id):main",
                    conversationId: "cur:\(meta.id)",
                    source: .cursor,
                    name: L10n.t("主对话", "Main"),
                    role: meta.mode.isEmpty ? L10n.t("主对话", "Main") : meta.mode,
                    avatarKey: "cyan",
                    model: modelName,
                    workspaceMode: "inherit",
                    status: wStatus,
                    actionPose: wPose,
                    mentionTarget: "",
                    stepCount: 0,
                    assignedTask: title,
                    latestPost: preview,
                    latestPostEpoch: meta.updatedEpoch,
                    hasRecentBubble: isNeedsInput || isRunning,
                    needsInput: isNeedsInput,
                    needsInputReason: waitReason,
                    isMainConversation: true,
                    telemetry: tel
                )

                convs.append(ConversationItem(
                    id: "cur:\(meta.id)",
                    source: .cursor,
                    title: title,
                    preview: preview,
                    isRunning: isRunning,
                    isUnread: false,
                    isPinned: false,
                    isSwarm: false,
                    goalTitle: "",
                    goalLine: "",
                    stepCount: 0,
                    updatedEpoch: meta.updatedEpoch,
                    needsInput: isNeedsInput,
                    needsInputReason: waitReason,
                    workspacePath: normPath,
                    nativeSessionId: meta.id,
                    resumeCommand: nil,
                    telemetry: tel,
                    workers: [worker]
                ))
            }

            if !convs.isEmpty {
                rawProjects.append(RawHarnessProject(
                    source: .cursor,
                    rawProjectId: "cur:\(ws.hash)",
                    name: projName,
                    workspacePath: normPath,
                    conversations: convs.sorted { $0.updatedEpoch > $1.updatedEpoch }
                ))
            }
        }
        return HarnessCollectionResult(projects: rawProjects, error: nil)
    }

    public func jumpAction(for conversation: ConversationItem, worker: WorkerItem?, project: ProjectItem) -> HarnessJumpAction {
        HarnessJumpAction(
            bundleIdentifiers: ["com.todesktop.230313mzl4w4u92"],
            appPaths: ["/Applications/Cursor.app"],
            workspacePath: conversation.workspacePath ?? project.workspacePath,
            copyText: nil,
            toastMessage: L10n.t("已切回 Cursor 工作区", "Switched to Cursor workspace"),
            openWorkspaceInApp: true
        )
    }

    private func readWorkspace(dir: URL, dbURL: URL, cutoff: Int) -> CachedWorkspace? {
        guard let stamp = dbStampSignature(at: dbURL) else { return nil }
        lock.lock()
        if let cached = workspaceCache[dbURL.path], cached.stampSig == stamp.sig {
            lock.unlock()
            return cached
        }
        lock.unlock()

        // workspace.json -> folder URI
        var workspacePath = ""
        let wsJSON = dir.appendingPathComponent("workspace.json")
        if let data = try? Data(contentsOf: wsJSON),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let folder = obj["folder"] as? String {
            workspacePath = WorkspaceNormalizer.normalizePath(folder)
        }

        guard let db = SQLiteReadOnly.open(path: dbURL.path) else { return nil }
        defer { SQLiteReadOnly.close(db) }

        var composers: [WorkspaceComposerMeta] = []
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT value FROM ItemTable WHERE key = 'composer.composerData' LIMIT 1", -1, &stmt, nil) == SQLITE_OK,
              let stmt else {
            return nil
        }
        defer { sqlite3_finalize(stmt) }
        var stepRC: Int32 = SQLITE_OK
        switch SQLiteReadOnlyHelper.stepWithRetry(stmt, db: db, maxRetries: 2) {
        case .success(let rc):
            stepRC = rc
        case .failure:
            return nil
        }
        if stepRC == SQLITE_ROW {
            let raw = SQLiteReadOnly.columnText(stmt, 0)
            if let data = raw.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let list = obj["allComposers"] as? [[String: Any]] {
                for item in list {
                    if let archived = item["isArchived"] as? Bool, archived { continue }
                    guard let cid = item["composerId"] as? String, !cid.isEmpty else { continue }
                    let rawTs = (item["lastUpdatedAt"] as? NSNumber)?.int64Value
                        ?? (item["createdAt"] as? NSNumber)?.int64Value
                        ?? 0
                    let epoch = rawTs > 10_000_000_000 ? Int(rawTs / 1000) : Int(rawTs)
                    guard epoch >= cutoff else { continue }
                    composers.append(WorkspaceComposerMeta(
                        id: cid,
                        name: (item["name"] as? String) ?? "",
                        subtitle: (item["subtitle"] as? String) ?? "",
                        updatedEpoch: epoch,
                        mode: (item["unifiedMode"] as? String) ?? ""
                    ))
                }
            }
        }
        composers.sort { $0.updatedEpoch > $1.updatedEpoch }
        let cached = CachedWorkspace(stampSig: stamp.sig, mtimeNs: stamp.mtimeNs, size: stamp.size, workspacePath: workspacePath, composers: composers)
        lock.lock()
        workspaceCache[dbURL.path] = cached
        lock.unlock()
        return cached
    }

    private func lookupGlobalComposer(db: OpaquePointer, composerId: String) -> (status: String, modelName: String?, contextUsagePct: Double)? {
        var stmt: OpaquePointer?
        let sql = "SELECT value FROM cursorDiskKV WHERE key = ? LIMIT 1"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        let key = "composerData:\(composerId)"
        _ = key.withCString { cStr in
            sqlite3_bind_text(stmt, 1, cStr, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        }
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        let byteLen = Int(sqlite3_column_bytes(stmt, 0))
        guard byteLen > 0, byteLen <= HarnessPipeline.defaultMaxJSONBlobBytes else { return nil }
        let raw = SQLiteReadOnly.columnText(stmt, 0)
        guard let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let status = (obj["status"] as? String) ?? ""
        let modelCfg = obj["modelConfig"] as? [String: Any]
        let modelName = (modelCfg?["modelName"] as? String) ?? (obj["modelName"] as? String)
        let ctxPct = (obj["contextUsagePercent"] as? NSNumber)?.doubleValue ?? 0.0
        return (status, modelName, ctxPct)
    }
}
