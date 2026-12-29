import CryptoKit
import Foundation
import SQLite3

final class NativeStateCollector: @unchecked Sendable {
    var onSnapshot: ((IslandSnapshot) -> Void)?
    var onError: ((String?) -> Void)?
    var onBatchUpdated: (() -> Void)?

    let workQueue = DispatchQueue(label: "\(AppConstants.subsystem).nativecollector", qos: .userInitiated)
    let batchQueue = DispatchQueue(label: "\(AppConstants.subsystem).telemetrybatch", qos: .utility)

    let agyDir: URL
    let summariesDB: URL
    let conversationsDir: URL
    let annotationsDir: URL
    let brainDir: URL
    let cacheDir: URL
    let telemetryCacheURL: URL
    let needsInputSignalsURL: URL
    let perfLogURL: URL

    let desktopProbe = NativeDesktopProbe()
    var fileWatcher: NativeFileWatcher?
    var fallbackTimer: DispatchSourceTimer?

    private var _isStarted = false
    var isStarted: Bool {
        get { cacheLock.lock(); defer { cacheLock.unlock() }; return _isStarted }
        set { cacheLock.lock(); _isStarted = newValue; cacheLock.unlock() }
    }
    var emitOnBatchCompletion = true
    var isHUDExpanded = false
    var isOfficeModeEnabled = true
    var lastSnapshot: IslandSnapshot?
    var lastGoodSummaryRows: [SummaryRow] = []
    var consecutiveDBFailures: Int = 0
    var transientRetryWorkItem: DispatchWorkItem?

    // In-memory metadata caches
    var annotationCache: [String: (stamp: (Int64, Int64), info: AnnotationInfo)] = [:]
    var swarmCache: [String: (stamp: String, info: SwarmParsedInfo)] = [:]
    var ftsProjectByConv: [String: String] = [:]
    var ftsArchivedByConv: [String: Int] = [:]
    var lastFtsSummariesStamp: DBFileStamp?
    var lastFtsRefreshUptime: TimeInterval = 0

    // Telemetry cache + batch state
    let cacheLock = NSLock()
    var telemetryCache: [String: TelemetryCacheEntry] = [:]
    var activeTelemetryIds: Set<String> = []
    var failedInspectBackoff: [String: (stamp: DBFileStamp, retryAfterUptime: TimeInterval)] = [:]
    var pendingBatchTargets: [String: (stamp: DBFileStamp, includeBgLogs: Bool)] = [:]
    var lastHeavyEnqueueAt: [String: TimeInterval] = [:]
    var wasRunningByConv: [String: Bool] = [:]
    var isBatchRunning = false
    var telemetryCacheLoaded = false
    var perfLogSeedLoaded = false
    var isStoppedFlag = false
    var telemetryCacheDirty = false
    var telemetryDiskFlushWork: DispatchWorkItem?
    var lastTelemetryDiskSaveUptime: TimeInterval = 0

    // Perf log ring buffer (throttled disk flush)
    let perfLock = NSLock()
    var perfLogLines: [String] = []
    var perfLogDirty = false
    var perfLogFlushWork: DispatchWorkItem?
    var lastPerfLogFlushUptime: TimeInterval = 0
    static let perfDateFormatter: ISO8601DateFormatter = {
        let df = ISO8601DateFormatter()
        return df
    }()

    // Compiled regex helpers
    static let rxTitle = try! NSRegularExpression(pattern: #"title:"((?:[^"\\]|\\.)*)""#)
    static let rxArchived = try! NSRegularExpression(pattern: #"\barchived\s*:\s*true\b"#)
    static let rxPinned = try! NSRegularExpression(pattern: #"\bpinned\s*:\s*true\b"#)
    static let rxViewSec = try! NSRegularExpression(pattern: #"last_user_view_time\s*:\s*\{\s*seconds\s*:\s*(\d+)"#)
    static let rxMention = try! NSRegularExpression(pattern: #"@([a-zA-Z0-9_-]+)"#)
    static let rxLeadingMentions = try! NSRegularExpression(pattern: #"^(?:@[a-zA-Z0-9_-]+\s+){3,}"#)
    static let rxLeadingTag = try! NSRegularExpression(pattern: #"^\s*\[(?:done|ok|completed|info|warn|todo)\]\s*"#, options: [.caseInsensitive])
    static let rxHeading = try! NSRegularExpression(pattern: #"#{1,6}\s*"#)
    static let rxMultiSpace = try! NSRegularExpression(pattern: #"\s+"#)

    static let heavyDBBytes: Int64 = 8 * 1024 * 1024
    static let telemetryDiskSaveInterval: TimeInterval = 180.0
    static let perfLogFlushInterval: TimeInterval = 120.0

    init(agyDir: URL? = nil) {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let baseDir = agyDir ?? home.appendingPathComponent(".gemini/antigravity")
        self.agyDir = baseDir
        self.summariesDB = baseDir.appendingPathComponent("conversation_summaries.db")
        self.conversationsDir = baseDir.appendingPathComponent("conversations")
        self.annotationsDir = baseDir.appendingPathComponent("annotations")
        self.brainDir = baseDir.appendingPathComponent("brain")
        self.cacheDir = AppConstants.cacheDir
        self.telemetryCacheURL = cacheDir.appendingPathComponent("telemetry_cache.json")
        self.needsInputSignalsURL = cacheDir.appendingPathComponent("needs_input_signals.json")
        self.perfLogURL = cacheDir.appendingPathComponent("native_collector_perf.log")
        // Office caches load lazily when Office Mode is active
    }

    func start() {
        workQueue.async { [weak self] in
            guard let self, !self.isStarted else { return }
            self.isStarted = true
            self.cacheLock.lock()
            self.isStoppedFlag = false
            self.cacheLock.unlock()

            if self.isOfficeModeEnabled {
                self.startOfficeSubsystems()
            }

            self.collectAndEmit(reason: "startup", forceEmit: true)
            self.scheduleFallbackTimer(interval: self.isOfficeModeEnabled ? 20.0 : 60.0)
        }
    }

    func startOfficeSubsystems() {
        self.ensureOfficeCachesLoaded()
        self.desktopProbe.start { [weak self] _ in
            self?.workQueue.async {
                self?.collectAndEmit(reason: "desktop", forceEmit: false)
            }
        }
        if self.fileWatcher == nil {
            let watcher = NativeFileWatcher(
                onFastChange: { [weak self] in
                    self?.workQueue.async {
                        self?.collectAndEmit(reason: "fsevent_fast", forceEmit: false)
                    }
                },
                onConversationDBChange: { [weak self] convIds in
                    self?.workQueue.async {
                        self?.handleConversationDBEvents(convIds)
                    }
                }
            )
            watcher.start(directories: [self.agyDir])
            self.fileWatcher = watcher
        }
    }

    func setOfficeModeEnabled(_ enabled: Bool) {
        workQueue.async { [weak self] in
            guard let self else { return }
            if self.isOfficeModeEnabled == enabled && self.isStarted {
                return
            }
            self.isOfficeModeEnabled = enabled
            guard self.isStarted else { return }
            if !enabled {
                self.fileWatcher?.stop()
                self.fileWatcher = nil
                self.desktopProbe.stop()
                self.transientRetryWorkItem?.cancel()
                self.transientRetryWorkItem = nil
                self.cacheLock.lock()
                self.isStoppedFlag = true
                self.pendingBatchTargets.removeAll()
                self.cacheLock.unlock()
                self.lastAdaptiveHasRunning = nil
                self.clearOfficeCaches()
                self.scheduleFallbackTimer(interval: 60.0)
                self.collectAndEmit(reason: "office_mode_off", forceEmit: true)
            } else {
                self.cacheLock.lock()
                self.isStoppedFlag = false
                self.cacheLock.unlock()
                self.startOfficeSubsystems()
                self.lastAdaptiveHasRunning = nil
                self.scheduleFallbackTimer(interval: 20.0)
                self.collectAndEmit(reason: "office_mode_on", forceEmit: true)
            }
        }
    }

    func stop() {
        cacheLock.lock()
        isStoppedFlag = true
        cacheLock.unlock()
        workQueue.sync {
            guard self.isStarted else { return }
            self.isStarted = false
            self.fallbackTimer?.cancel()
            self.fallbackTimer = nil
            self.transientRetryWorkItem?.cancel()
            self.transientRetryWorkItem = nil
            self.fileWatcher?.stop()
            self.fileWatcher = nil
            self.desktopProbe.stop()
            self.flushTelemetryDiskCacheIfDirty(force: true)
            self.flushPerfLogIfDirty(force: true)
        }
    }

    func setHUDExpanded(_ expanded: Bool) {
        workQueue.async { [weak self] in
            guard let self else { return }
            let changed = (self.isHUDExpanded != expanded)
            self.isHUDExpanded = expanded
            guard self.isOfficeModeEnabled else { return }
            self.desktopProbe.setHUDExpanded(expanded)
            if expanded && changed {
                self.collectAndEmit(reason: "hud_expand", forceEmit: false)
            }
        }
    }

    func forceRefresh() {
        workQueue.async { [weak self] in
            guard let self else { return }
            if self.isOfficeModeEnabled {
                self.desktopProbe.triggerRefreshAsync()
            }
            self.collectAndEmit(reason: "force_refresh", forceEmit: true)
        }
    }

    func scheduleFallbackTimer(interval: TimeInterval) {
        guard isStarted else { return }
        let t = DispatchSource.makeTimerSource(queue: workQueue)
        t.schedule(deadline: .now() + interval, repeating: interval, leeway: .seconds(1))
        t.setEventHandler { [weak self] in
            guard let self, self.isStarted else { return }
            self.collectAndEmit(reason: "fallback_timer", forceEmit: false)
        }
        fallbackTimer?.cancel()
        fallbackTimer = t
        t.resume()
    }

    func handleConversationDBEvents(_ convIds: Set<String>) {
        guard isStarted else { return }
        // Trigger fast rebuild (also reads tail steps & triggers batch telemetry for active selected chats)
        collectAndEmit(reason: "fsevent_db(\(convIds.count))", forceEmit: false)
    }


    // MARK: - Core Snapshot Assembly

    func collectAndEmit(reason: String, forceEmit: Bool) {
        guard isStarted else { return }
        if !self.isOfficeModeEnabled {
            let q = QuotaSummary(slots: [], updatedEpoch: Int(Date().timeIntervalSince1970))
            let snap = IslandSnapshot(
                generatedAtEpoch: Int(Date().timeIntervalSince1970),
                engineError: nil,
                summary: GlobalSummary(
                    totalProjects: 0,
                    totalRunning: 0,
                    totalUnread: 0,
                    totalOnlineWorkers: 0,
                    totalActiveBgTasks: 0,
                    totalEstimatedCostUsd: 0,
                    avgCacheHitPct: nil,
                    contextWarnCount: 0,
                    contextDangerCount: 0,
                    maxAlertLevel: "ok",
                    totalNeedsInput: 0,
                    totalCodexActive: 0
                ),
                projects: [],
                desktop: nil,
                quota: q
            )
            let changed = (lastSnapshot == nil)
                || (lastSnapshot?.quota != snap.quota)
                || (lastSnapshot?.projects.isEmpty == false)
            if forceEmit || changed {
                lastSnapshot = snap
                onSnapshot?(snap)
                onError?(nil)
                recordPerfLog("quota_only reason=\(reason)")
            }
            return
        }

        let t0 = DispatchTime.now().uptimeNanoseconds
        let (snap, batchTargets) = buildFastSnapshot(maxPerProject: 8)
        let elapsedMs = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1_000_000.0

        let hasChanged: Bool = {
            guard let prev = lastSnapshot else { return true }
            return prev.summary != snap.summary
                || prev.engineError != snap.engineError
                || prev.projects != snap.projects
                || prev.desktop != snap.desktop
                || prev.quota != snap.quota
        }()

        if forceEmit || hasChanged || reason == "startup" {
            lastSnapshot = snap
            onSnapshot?(snap)
            onError?(snap.engineError)
            recordPerfLog(String(format: "fast reason=%@ ms=%.1f run=%d unread=%d projects=%d queued=%d", reason, elapsedMs, snap.summary.totalRunning, snap.summary.totalUnread, snap.summary.totalProjects, batchTargets.count))
        }

        // Adapt fallback timer interval cleanly (5s when running, 20s when idle)
        updateAdaptiveFallbackIfNeeded(hasRunning: snap.summary.totalRunning > 0)

        if !batchTargets.isEmpty {
            enqueueBatchInspection(batchTargets)
        }
    }

    var lastAdaptiveHasRunning: Bool?
    func updateAdaptiveFallbackIfNeeded(hasRunning: Bool) {
        guard isStarted else { return }
        if lastAdaptiveHasRunning == hasRunning { return }
        lastAdaptiveHasRunning = hasRunning
        scheduleFallbackTimer(interval: hasRunning ? 5.0 : 20.0)
    }

    func buildFastSnapshot(maxPerProject: Int, allowBatchEnqueue: Bool = true) -> (IslandSnapshot, [(convId: String, stamp: DBFileStamp, includeBgLogs: Bool)]) {
        let nowEpoch = Int(Date().timeIntervalSince1970)
        let hookSignals = loadNeedsInputSignals(nowEpoch: nowEpoch)
        let (rows, dbErr) = readSummariesDB()

        var rowById: [String: SummaryRow] = [:]
        rowById.reserveCapacity(rows.count)
        var topLevelRows: [SummaryRow] = []
        for r in rows {
            rowById[r.id] = r
            if r.parentId.isEmpty {
                topLevelRows.append(r)
            }
        }

        struct RawConvMeta {
            let rec: SummaryRow
            let title: String
            let preview: String
            let isRunning: Bool
            let isBgWaiting: Bool
            let isUnread: Bool
            let isPinned: Bool
            let updatedEpoch: Int
        }

        struct RawProjectBucket {
            let id: String
            var name: String
            let workspacePath: String
            var allConvs: [RawConvMeta]
        }

        var projectsMap: [String: RawProjectBucket] = [:]

        for rec in topLevelRows {
            let cid = rec.id
            let ann = readAnnotation(convId: cid)
            if ann.archived || (ftsArchivedByConv[cid] ?? 0) > 0 {
                continue
            }

            let pidKey = rec.projectId.isEmpty ? "outside-of-project" : rec.projectId
            let (pname, wpath) = resolveProjectName(
                projectId: pidKey,
                ftsProject: ftsProjectByConv[cid] ?? "",
                workspaceUrisRaw: rec.workspaceUris
            )

            let isRunning = (rec.status == "CASCADE_RUN_STATUS_RUNNING")
            let isBgWaiting = rec.notFullyIdle && !isRunning
            let isPinned = ann.pinned
            let lastMod = rec.lastModifiedEpoch
            let lastView = ann.lastViewEpoch
            let lastInput = rec.lastUserInputEpoch

            let isUnread: Bool
            if isRunning {
                isUnread = false
            } else if lastView > 0 {
                isUnread = lastMod > max(lastView, lastInput) + 2
            } else {
                isUnread = (lastInput > 0 && lastMod > lastInput + 5 && (nowEpoch - lastMod) < 7 * 86400)
            }

            let rawTitle = !ann.title.isEmpty ? ann.title : (!rec.title.isEmpty ? rec.title : String(cid.prefix(8)))
            let title = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            let previewClean = cleanHumanText(rec.preview, maxLen: 180)

            let meta = RawConvMeta(
                rec: rec,
                title: title,
                preview: previewClean,
                isRunning: isRunning,
                isBgWaiting: isBgWaiting,
                isUnread: isUnread,
                isPinned: isPinned,
                updatedEpoch: lastMod
            )

            if var bucket = projectsMap[pidKey] {
                if bucket.name == String(pidKey.prefix(12)) && pname != String(pidKey.prefix(12)) {
                    bucket.name = pname
                }
                bucket.allConvs.append(meta)
                projectsMap[pidKey] = bucket
            } else {
                projectsMap[pidKey] = RawProjectBucket(
                    id: pidKey,
                    name: pname,
                    workspacePath: wpath,
                    allConvs: [meta]
                )
            }
        }

        var projectItems: [ProjectItem] = []
        var globalRunning = 0
        var globalUnread = 0
        var globalOnlineWorkers = 0
        var globalBgTasks = 0
        var globalNeedsInput = 0
        var globalCodexActive = 0
        var globalCostUsd = 0.0
        var cacheRates: [Double] = []
        var warnCount = 0
        var dangerCount = 0

        var batchTargets: [(convId: String, stamp: DBFileStamp, includeBgLogs: Bool)] = []
        var seenBatchIds = Set<String>()
        var referencedTelemetryIds = Set<String>()
        let nowUptime = ProcessInfo.processInfo.systemUptime

        func checkAndQueueTelemetry(convId: String, isRunning: Bool, isUnread: Bool) -> TelemetryCacheEntry? {
            referencedTelemetryIds.insert(convId)
            let prevRunning = wasRunningByConv[convId] ?? false
            wasRunningByConv[convId] = isRunning
            let justFinished = prevRunning && !isRunning
            let dbPath = conversationsDir.appendingPathComponent("\(convId).db")
            guard let stamp = dbStamp(at: dbPath) else { return nil }

            cacheLock.lock()
            let cached = telemetryCache[convId]
            let failed = failedInspectBackoff[convId]
            cacheLock.unlock()

            if cached?.stamp == stamp {
                return cached
            }
            if let failed, failed.stamp == stamp, nowUptime < failed.retryAfterUptime {
                return cached
            }

            if allowBatchEnqueue && !seenBatchIds.contains(convId) {
                let canEnqueue: Bool
                if cached == nil || justFinished {
                    canEnqueue = true
                } else {
                    let isHeavy = stamp.totalBytes >= Self.heavyDBBytes
                    let cooldown: TimeInterval = isHUDExpanded
                        ? (isHeavy ? 6.0 : 3.0)
                        : (isHeavy ? 15.0 : 10.0)
                    let lastAt = lastHeavyEnqueueAt[convId] ?? 0
                    canEnqueue = (nowUptime - lastAt) >= cooldown
                }
                if canEnqueue {
                    seenBatchIds.insert(convId)
                    lastHeavyEnqueueAt[convId] = nowUptime
                    batchTargets.append((convId, stamp, isRunning || isUnread))
                }
            } else if !allowBatchEnqueue,
                      let cached,
                      cached.stamp != stamp,
                      !(cached.pendingInputReason.isEmpty),
                      !seenBatchIds.contains(convId) {
                // Collapsed HUD: refresh ONLY entries whose stale cached pendingInputReason needs clearing.
                seenBatchIds.insert(convId)
                lastHeavyEnqueueAt[convId] = nowUptime
                batchTargets.append((convId, stamp, false))
            }
            return cached
        }

        for (pidKey, pdata) in projectsMap {
            let convsRaw = pdata.allConvs.sorted { a, b in
                if a.isRunning != b.isRunning { return a.isRunning && !b.isRunning }
                if a.isUnread != b.isUnread { return a.isUnread && !b.isUnread }
                if a.isPinned != b.isPinned { return a.isPinned && !b.isPinned }
                return a.updatedEpoch > b.updatedEpoch
            }

            var selected: [RawConvMeta] = []
            for c in convsRaw {
                if c.isRunning || c.isUnread || c.isPinned || c.isBgWaiting || selected.count < maxPerProject {
                    selected.append(c)
                }
                if selected.count >= max(maxPerProject, 18) {
                    break
                }
            }

            var projRunning = 0
            var projUnread = 0
            let projTotal = convsRaw.count
            let projLatest = convsRaw.map(\.updatedEpoch).max() ?? 0
            var selectedIds = Set<String>()

            var convItems: [ConversationItem] = []
            var projSwarmWorkers = 0
            var projCost = 0.0
            var projMaxPct = 0.0
            var projMaxAlert = "ok"
            var projAvatarKeys: [String] = []

            for c in selected {
                let cid = c.rec.id
                let telEntry = checkAndQueueTelemetry(convId: cid, isRunning: c.isRunning, isUnread: c.isUnread)
                let tel = telEntry?.telemetry

                if let tel {
                    if !tel.compacted {
                        if tel.alertLevel == "danger" {
                            dangerCount += 1
                            projMaxAlert = "danger"
                        } else if tel.alertLevel == "warn" {
                            warnCount += 1
                            if projMaxAlert != "danger" {
                                projMaxAlert = "warn"
                            }
                        }
                    }
                    projMaxPct = max(projMaxPct, tel.usedPct)
                    if let cost = tel.estimatedCostUsd {
                        projCost += cost
                        globalCostUsd += cost
                    }
                    if let crHit = tel.cacheSessionHitPct {
                        cacheRates.append(crHit)
                    }
                }

                let swarm = readSwarmInfo(convId: cid)
                var isSwarm = swarm.isSwarm
                var workers: [WorkerItem] = []

                if isSwarm {
                    let living = swarm.members.keys.filter { !(swarm.members[$0]?.killed ?? true) }
                    let coordKey = living.first {
                        let m = swarm.members[$0]
                        return m?.role == "coordinator" || m?.conversationId == cid
                    }
                    let teammateKeys = living.filter { $0 != coordKey }.sorted()
                    if teammateKeys.isEmpty {
                        isSwarm = false
                    } else {
                        var leadEntries: [(name: String, member: SwarmMemberRaw?, isMain: Bool)] = [
                            (coordKey ?? "coordinator", coordKey.flatMap { swarm.members[$0] }, true)
                        ]
                        for k in teammateKeys {
                            leadEntries.append((k, swarm.members[k], false))
                        }

                        for entry in leadEntries {
                            let mname = entry.name
                            let m = entry.member
                            let isMainConv = entry.isMain
                            let mcid = isMainConv ? cid : (m?.conversationId ?? "")
                            let mrow = !mcid.isEmpty ? rowById[mcid] : nil

                            let mRunning: Bool
                            let mBgWaiting: Bool
                            if isMainConv || mcid == cid {
                                mRunning = c.isRunning
                                mBgWaiting = c.isBgWaiting
                            } else if let mrow {
                                mRunning = (mrow.status == "CASCADE_RUN_STATUS_RUNNING")
                                mBgWaiting = mrow.notFullyIdle && !mRunning
                            } else {
                                mRunning = false
                                mBgWaiting = false
                            }

                            var wStatus: String
                            if mRunning {
                                wStatus = "working"
                            } else if mBgWaiting {
                                wStatus = "waiting"
                            } else {
                                wStatus = "idle"
                            }

                            if wStatus == "working" {
                                globalOnlineWorkers += 1
                            }

                            let wTelEntry: TelemetryCacheEntry?
                            if isMainConv || mcid == cid {
                                wTelEntry = telEntry
                            } else if !mcid.isEmpty {
                                wTelEntry = checkAndQueueTelemetry(convId: mcid, isRunning: mRunning, isUnread: false)
                            } else {
                                wTelEntry = nil
                            }
                            let wTel = wTelEntry?.telemetry

                            let postInfo = swarm.latestPosts[mname]
                            let postEpoch = postInfo?.epoch ?? 0
                            let hasBubble = postEpoch > 0 && (nowEpoch - postEpoch) < 600
                            let mentionTarget = postInfo?.mentionTarget ?? ""
                            let wStepCat = wTelEntry?.lastStepCategory ?? "other"
                            let wBgCnt = wTel?.activeBgCount ?? 0

                            let wCodex = wTel?.codexActive ?? false
                            if wCodex {
                                globalCodexActive += 1
                            }

                            let effectiveCid = mcid.isEmpty ? cid : mcid
                            var wSig = hookSignals[effectiveCid]
                            let wLastIn = mrow?.lastUserInputEpoch ?? c.rec.lastUserInputEpoch
                            if let sig = wSig, wLastIn > sig.epoch + 2 {
                                wSig = nil
                            }

                            // Live fast-path tail check for pendingInputReason when DB updated or active
                            let wPendingReason = resolveLivePendingInputReason(
                                convId: effectiveCid,
                                isRunning: mRunning,
                                isRecentUnread: isMainConv && c.isUnread && (nowEpoch - c.updatedEpoch) < 1800,
                                cachedEntry: wTelEntry
                            )

                            let wNeedsInput: Bool
                            let wInputReason: String
                            if let wSig {
                                wNeedsInput = true
                                wInputReason = wSig.reason.isEmpty ? L10n.t("有提问等待你选择或回答", "Waiting for your answer") : wSig.reason
                            } else if !wPendingReason.isEmpty {
                                wNeedsInput = true
                                wInputReason = wPendingReason
                            } else if isMainConv && c.isUnread && (nowEpoch - c.updatedEpoch) < 1800 && (
                                hasPromptCue(wTel?.lastActivity ?? "") || hasPromptCue(c.preview)
                            ) {
                                wNeedsInput = true
                                wInputReason = L10n.t("等待你回复确认", "Waiting for your confirmation")
                            } else {
                                wNeedsInput = false
                                wInputReason = ""
                            }

                            let actionPose: String
                            if wNeedsInput {
                                wStatus = "needs_reply"
                                actionPose = "needs_reply"
                            } else if wStatus == "working" {
                                actionPose = "coding"
                            } else if (isMainConv && c.isUnread) || (wStepCat == "approval" && wStatus != "working") {
                                wStatus = "unread"
                                actionPose = "unread_sign"
                            } else if !mentionTarget.isEmpty && postEpoch > 0 && (nowEpoch - postEpoch) < 60 {
                                actionPose = "walking"
                            } else if wStatus == "waiting" || wBgCnt > 0 || (isMainConv && c.isBgWaiting) {
                                wStatus = "waiting"
                                actionPose = "waiting_bg"
                            } else {
                                actionPose = "sleeping"
                            }

                            let rawModel = m?.model ?? ""
                            let avatarKey = isMainConv ? "coordinator" : mapAvatarKey(name: mname, role: "worker", seed: mname)
                            projAvatarKeys.append(avatarKey)

                            var rawPost = postInfo?.text ?? ""
                            if rawPost.isEmpty {
                                let wAct = wTel?.lastActivity ?? ""
                                if isMainConv {
                                    rawPost = (!c.preview.isEmpty && c.preview != c.title) ? c.preview : wAct
                                } else {
                                    rawPost = wAct
                                }
                            }
                            let cleanPost = cleanHumanText(rawPost, maxLen: 180)
                            let finalPost = cleanPost.isEmpty ? L10n.t("当前正在工位待命中", "Standing by at desk") : cleanPost
                            let taskRaw = swarm.tasksMap[mname] ?? (!swarm.goalTitle.isEmpty ? swarm.goalTitle : c.title)
                            let cleanTask = cleanHumanText(taskRaw, maxLen: 120)

                            let roleDisplay = isMainConv ? L10n.t("主对话", "Main") : mname
                            let modelDisplay = wTel?.model ?? (rawModel.isEmpty ? "Default" : humanizeModel(rawModel))

                            workers.append(WorkerItem(
                                id: isMainConv ? "\(cid):main" : "\(cid):\(mname)",
                                conversationId: mcid.isEmpty ? cid : mcid,
                                name: roleDisplay,
                                role: roleDisplay,
                                avatarKey: avatarKey,
                                model: modelDisplay,
                                workspaceMode: (m?.workspaceMode.isEmpty == false) ? m!.workspaceMode : "inherit",
                                status: wStatus,
                                actionPose: actionPose,
                                mentionTarget: mentionTarget,
                                stepCount: mrow?.stepCount ?? c.rec.stepCount,
                                assignedTask: cleanTask,
                                latestPost: finalPost,
                                latestPostEpoch: postEpoch > 0 ? postEpoch : c.updatedEpoch,
                                hasRecentBubble: hasBubble,
                                isCallingCodex: wCodex,
                                codexTaskTitle: wTel?.codexTask ?? "",
                                needsInput: wNeedsInput,
                                needsInputReason: wInputReason,
                                isMainConversation: isMainConv,
                                telemetry: wTel
                            ))
                        }
                        projSwarmWorkers += teammateKeys.count
                    }
                }

                let soloPreview: String
                if !isSwarm {
                    if c.isRunning {
                        globalOnlineWorkers += 1
                    }
                    let soloAvatar = mapAvatarKey(name: c.title, role: c.rec.agentName, seed: pdata.name)
                    projAvatarKeys.append(soloAvatar)

                    let sStepCat = telEntry?.lastStepCategory ?? "other"
                    let sBgCnt = tel?.activeBgCount ?? 0

                    var rawSoloPost = ""
                    if !c.preview.isEmpty && c.preview != c.title {
                        rawSoloPost = c.preview
                    } else if let tel {
                        rawSoloPost = tel.lastActivity ?? tel.activeCheckpointTitle
                    }
                    let cleanedSolo = cleanHumanText(rawSoloPost, maxLen: 180)
                    let cleanSoloPost = cleanedSolo.isEmpty ? L10n.t("当前工位待命中", "Standing by at desk") : cleanedSolo
                    soloPreview = (c.preview.isEmpty || c.preview == c.title) ? cleanSoloPost : c.preview

                    let soloCodex = tel?.codexActive ?? false
                    if soloCodex {
                        globalCodexActive += 1
                    }

                    var soloSig = hookSignals[cid]
                    if let sig = soloSig, c.rec.lastUserInputEpoch > sig.epoch + 2 {
                        soloSig = nil
                    }

                    let soloPendingReason = resolveLivePendingInputReason(
                        convId: cid,
                        isRunning: c.isRunning,
                        isRecentUnread: c.isUnread && (nowEpoch - c.updatedEpoch) < 1800,
                        cachedEntry: telEntry
                    )

                    let soloNeedsInput: Bool
                    let soloInputReason: String
                    if let soloSig {
                        soloNeedsInput = true
                        soloInputReason = soloSig.reason.isEmpty ? L10n.t("有提问等待你选择或回答", "Waiting for your answer") : soloSig.reason
                    } else if !soloPendingReason.isEmpty {
                        soloNeedsInput = true
                        soloInputReason = soloPendingReason
                    } else if c.isUnread && (nowEpoch - c.updatedEpoch) < 1800 && (
                        hasPromptCue(tel?.lastActivity ?? "") || hasPromptCue(c.preview)
                    ) {
                        soloNeedsInput = true
                        soloInputReason = L10n.t("等待你回复确认", "Waiting for your confirmation")
                    } else {
                        soloNeedsInput = false
                        soloInputReason = ""
                    }

                    let wStatus: String
                    let soloPose: String
                    if soloNeedsInput {
                        wStatus = "needs_reply"
                        soloPose = "needs_reply"
                    } else if c.isRunning {
                        wStatus = "working"
                        soloPose = "coding"
                    } else if c.isUnread || sStepCat == "approval" {
                        wStatus = "unread"
                        soloPose = "unread_sign"
                    } else if sBgCnt > 0 || c.isBgWaiting || c.rec.status.uppercased().contains("WAIT") {
                        wStatus = "waiting"
                        soloPose = "waiting_bg"
                    } else {
                        wStatus = "idle"
                        soloPose = "sleeping"
                    }

                    workers.append(WorkerItem(
                        id: "\(cid):main",
                        conversationId: cid,
                        name: L10n.t("主对话", "Main"),
                        role: L10n.t("主对话", "Main"),
                        avatarKey: soloAvatar,
                        model: tel?.model ?? "Default",
                        workspaceMode: "inherit",
                        status: wStatus,
                        actionPose: soloPose,
                        mentionTarget: "",
                        stepCount: c.rec.stepCount,
                        assignedTask: c.title,
                        latestPost: cleanSoloPost,
                        latestPostEpoch: c.updatedEpoch,
                        hasRecentBubble: c.isUnread,
                        isCallingCodex: soloCodex,
                        codexTaskTitle: tel?.codexTask ?? "",
                        needsInput: soloNeedsInput,
                        needsInputReason: soloInputReason,
                        isMainConversation: true,
                        telemetry: tel
                    ))
                } else {
                    soloPreview = c.preview
                }

                selectedIds.insert(cid)

                var convNeedsInput = workers.contains(where: \.isWaitingInput)
                var convInputReason = workers.first(where: \.isWaitingInput)?.waitingInputReason ?? ""
                if !convNeedsInput,
                   let telEntry,
                   let pr = Optional(telEntry.pendingInputReason),
                   !pr.isEmpty,
                   dbStamp(at: conversationsDir.appendingPathComponent("\(cid).db")) == telEntry.stamp {
                    convNeedsInput = true
                    convInputReason = pr
                }
                let convEffectiveRunning = !convNeedsInput && (
                    workers.contains(where: { $0.status == "working" }) || (workers.isEmpty && c.isRunning)
                )
                let convEffectiveUnread = !convEffectiveRunning && !convNeedsInput && c.isUnread
                let convEffectiveWaitingBg = !convEffectiveRunning && !convNeedsInput && (
                    workers.contains(where: { $0.status == "waiting" }) || (tel?.activeBgCount ?? 0) > 0 || c.isBgWaiting
                )

                if convNeedsInput {
                    globalNeedsInput += 1
                } else if convEffectiveRunning {
                    projRunning += 1
                } else if convEffectiveUnread {
                    projUnread += 1
                }
                if convEffectiveWaitingBg {
                    globalBgTasks += 1
                }

                convItems.append(ConversationItem(
                    id: cid,
                    title: c.title,
                    preview: soloPreview,
                    isRunning: convEffectiveRunning,
                    isUnread: convEffectiveUnread,
                    isPinned: c.isPinned,
                    isSwarm: isSwarm,
                    goalTitle: swarm.goalTitle,
                    goalLine: swarm.goalLine,
                    stepCount: c.rec.stepCount,
                    updatedEpoch: c.updatedEpoch,
                    needsInput: convNeedsInput,
                    needsInputReason: convInputReason,
                    telemetry: tel,
                    workers: workers
                ))
            }

            for c in convsRaw where !selectedIds.contains(c.rec.id) {
                if c.isRunning {
                    projRunning += 1
                } else if c.isUnread {
                    projUnread += 1
                } else if c.isBgWaiting {
                    globalBgTasks += 1
                }
            }
            globalRunning += projRunning
            globalUnread += projUnread

            let seenAv = Array(projAvatarKeys.prefix(5))
            var latestSummary = convItems.first?.title ?? pdata.name
            if let first = convItems.first, first.isSwarm, !first.goalTitle.isEmpty {
                latestSummary = first.goalTitle
            }

            projectItems.append(ProjectItem(
                id: pidKey,
                name: pdata.name,
                workspacePath: pdata.workspacePath,
                runningCount: projRunning,
                unreadCount: projUnread,
                totalConversations: projTotal,
                swarmWorkerCount: projSwarmWorkers,
                latestUpdatedEpoch: projLatest,
                latestSummary: latestSummary,
                estimatedCostUsd: (projCost * 1000.0).rounded() / 1000.0,
                maxContextPct: (projMaxPct * 10.0).rounded() / 10.0,
                maxAlertLevel: projMaxAlert,
                previewAvatars: seenAv,
                conversations: convItems
            ))
        }

        projectItems.sort { a, b in
            let aRun = a.runningCount > 0
            let bRun = b.runningCount > 0
            if aRun != bRun { return aRun && !bRun }
            let aUnr = a.unreadCount > 0
            let bUnr = b.unreadCount > 0
            if aUnr != bUnr { return aUnr && !bUnr }
            return a.latestUpdatedEpoch > b.latestUpdatedEpoch
        }

        let maxAlert = dangerCount > 0 ? "danger" : (warnCount > 0 ? "warn" : "ok")
        let avgCache: Double? = cacheRates.isEmpty ? nil : ((cacheRates.reduce(0, +) / Double(cacheRates.count)) * 10.0).rounded() / 10.0

        let summary = GlobalSummary(
            totalProjects: projectItems.count,
            totalRunning: globalRunning,
            totalUnread: globalUnread,
            totalOnlineWorkers: globalOnlineWorkers,
            totalActiveBgTasks: globalBgTasks,
            totalEstimatedCostUsd: (globalCostUsd * 100.0).rounded() / 100.0,
            avgCacheHitPct: avgCache,
            contextWarnCount: warnCount,
            contextDangerCount: dangerCount,
            maxAlertLevel: maxAlert,
            totalNeedsInput: globalNeedsInput,
            totalCodexActive: globalCodexActive
        )

        cacheLock.lock()
        activeTelemetryIds = referencedTelemetryIds
        if lastHeavyEnqueueAt.count > 256 {
            lastHeavyEnqueueAt = lastHeavyEnqueueAt.filter { nowUptime - $0.value < 1800 }
        }
        if failedInspectBackoff.count > 256 {
            failedInspectBackoff = failedInspectBackoff.filter { $0.value.retryAfterUptime > nowUptime }
        }
        cacheLock.unlock()
        if wasRunningByConv.count > 256 {
            wasRunningByConv = wasRunningByConv.filter { referencedTelemetryIds.contains($0.key) }
        }

        let snap = IslandSnapshot(
            generatedAtEpoch: nowEpoch,
            engineError: dbErr,
            summary: summary,
            projects: projectItems,
            desktop: desktopProbe.currentDesktop(),
            quota: nil
        )
        return (snap, batchTargets)
    }


    // MARK: - Native In-Process Telemetry Batch

    func prepareForExternalPoll() {
        cacheLock.lock()
        isStoppedFlag = false
        cacheLock.unlock()
    }

    func stopBatchWork() {
        cacheLock.lock()
        isStoppedFlag = true
        pendingBatchTargets.removeAll()
        cacheLock.unlock()
        fallbackTimer?.cancel()
        fallbackTimer = nil
        transientRetryWorkItem?.cancel()
        transientRetryWorkItem = nil
    }

    func enqueueBatchInspection(_ targets: [(convId: String, stamp: DBFileStamp, includeBgLogs: Bool)]) {
        cacheLock.lock()
        for t in targets {
            pendingBatchTargets[t.convId] = (t.stamp, t.includeBgLogs)
        }
        let shouldStart = !isBatchRunning
        if shouldStart {
            isBatchRunning = true
        }
        cacheLock.unlock()

        if shouldStart {
            batchQueue.async { [weak self] in
                self?.runBatchLoop()
            }
        }
    }

    func runBatchLoop() {
        while true {
            cacheLock.lock()
            if isStoppedFlag {
                pendingBatchTargets.removeAll()
                isBatchRunning = false
                cacheLock.unlock()
                return
            }
            let batch = Array(pendingBatchTargets.prefix(12))
            for (cid, _) in batch {
                pendingBatchTargets.removeValue(forKey: cid)
            }
            if batch.isEmpty {
                isBatchRunning = false
                cacheLock.unlock()
                return
            }
            cacheLock.unlock()

            let t0 = DispatchTime.now().uptimeNanoseconds
            var results: [String: (telemetry: TelemetryInfo, lastStepCategory: String, pendingInputReason: String)?] = [:]
            results.reserveCapacity(batch.count)
            for (cid, item) in batch {
                cacheLock.lock()
                let stopped = isStoppedFlag
                cacheLock.unlock()
                if stopped {
                    cacheLock.lock()
                    isBatchRunning = false
                    cacheLock.unlock()
                    return
                }
                results[cid] = NativeTelemetryInspector.shared.inspect(convId: cid, includeBgLogs: item.includeBgLogs)
            }
            let batchMs = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1_000_000.0

            let retryUntil = ProcessInfo.processInfo.systemUptime + 90.0
            var updated = 0
            cacheLock.lock()
            if isStoppedFlag {
                isBatchRunning = false
                cacheLock.unlock()
                return
            }
            for (cid, item) in batch {
                if let maybeRes = results[cid], let res = maybeRes {
                    telemetryCache[cid] = TelemetryCacheEntry(
                        stamp: item.stamp,
                        telemetry: res.telemetry,
                        lastStepCategory: res.lastStepCategory,
                        pendingInputReason: res.pendingInputReason
                    )
                    failedInspectBackoff.removeValue(forKey: cid)
                    updated += 1
                } else {
                    failedInspectBackoff[cid] = (stamp: item.stamp, retryAfterUptime: retryUntil)
                }
            }
            cacheLock.unlock()

            if updated > 0 {
                scheduleTelemetryDiskSave()
                recordPerfLog(String(format: "batch_native ms=%.1f requested=%d updated=%d", batchMs, batch.count, updated))
                if emitOnBatchCompletion && isStarted {
                    workQueue.async { [weak self] in
                        self?.collectAndEmit(reason: "batch", forceEmit: false)
                    }
                } else if let cb = onBatchUpdated {
                    cb()
                }
            }
        }
    }
}
