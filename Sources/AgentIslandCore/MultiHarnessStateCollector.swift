import CoreServices
import Foundation

/// Coordinates all pluggable HarnessAdapters, merges projects by normalized workspace path,
/// manages FSEvents watching, optional remote GPU probing, and pure-quota low-memory mode.
public final class MultiHarnessStateCollector: @unchecked Sendable {
    public var onSnapshot: ((IslandSnapshot) -> Void)?
    public var onError: ((String?) -> Void)?

    public let isDemoMode: Bool
    private let workQueue = DispatchQueue(label: "\(AppConstants.subsystem).coordinator", qos: .userInitiated)
    private let fastQuotaQueue = DispatchQueue(label: "\(AppConstants.subsystem).quota.fast", qos: .utility)
    private let fastQuotaQueueKey = DispatchSpecificKey<Bool>()
    private let agyQuotaQueue = DispatchQueue(label: "\(AppConstants.subsystem).quota.agy", qos: .utility)

    public let adapters: [HarnessAdapter]
    private let desktopProbe = NativeDesktopProbe()
    private var fileWatcher: NativeFileWatcher?
    private var fallbackTimer: DispatchSourceTimer?
    private var quotaTimer: DispatchSourceTimer?
    private final class WeakBox {
        weak var value: MultiHarnessStateCollector?
        init(_ value: MultiHarnessStateCollector) { self.value = value }
    }

    private var codexQuotaStream: FSEventStreamRef?
    private var codexQuotaBoxPtr: UnsafeMutableRawPointer?
    private var pendingCodexRolloutPaths = Set<String>()
    private var codexQuotaFlushWork: DispatchWorkItem?
    private var configObserver: NSObjectProtocol?

    private var isStarted = false
    private var runGeneration: UInt64 = 0
    private var isHUDExpanded = false
    private var isOfficeModeEnabled = true
    private var lastSnapshot: IslandSnapshot?
    private var lastQuotaSummary: QuotaSummary?
    private var lastAdaptiveHasRunning: Bool?
    private let quotaLock = NSLock()
    private let quotaCacheURL = AppConstants.cacheDir.appendingPathComponent("quota_cache_v2.json")

    public init(adapters: [HarnessAdapter]? = nil, isDemoMode: Bool = false, initialOfficeModeEnabled: Bool = true) {
        self.isDemoMode = isDemoMode
        self.isOfficeModeEnabled = initialOfficeModeEnabled
        self.fastQuotaQueue.setSpecific(key: fastQuotaQueueKey, value: true)
        self.adapters = adapters ?? [
            AntigravityAdapter(),
            CodexAdapter(),
            ClaudeCodeAdapter(),
            WorkBuddyAdapter(),
            CursorAdapter()
        ]
        for adapter in self.adapters {
            if let agy = adapter as? AntigravityAdapter {
                agy.onBatchUpdated = { [weak self] in
                    self?.workQueue.async {
                        guard let self, self.isStarted, self.isOfficeModeEnabled else { return }
                        self.collectAndEmit(reason: "telemetry_batch", forceEmit: false)
                    }
                }
            }
        }
        if let disk = loadQuotaCache(maxAgeSec: 12 * 3600) {
            self.lastQuotaSummary = disk
        }
        self.configObserver = NotificationCenter.default.addObserver(
            forName: AppConfig.didChangeNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.handleConfigChanged()
        }
    }

    deinit {
        stopCodexQuotaWatcher()
        if let obs = configObserver {
            NotificationCenter.default.removeObserver(obs)
        }
    }

    public func detectionStatus() -> [(kind: HarnessKind, installed: Bool, active: Bool)] {
        adapters.map { adapter in
            let installed = adapter.isInstalled()
            let active = AppConfig.shared.shouldActivate(adapter.kind, isInstalled: installed)
            return (adapter.kind, installed, active)
        }
    }

    public func activeAdapters() -> [HarnessAdapter] {
        adapters.filter { AppConfig.shared.shouldActivate($0.kind, isInstalled: $0.isInstalled()) }
    }

    public func adapter(for kind: HarnessKind) -> HarnessAdapter? {
        adapters.first { $0.kind == kind }
    }

    public func start() {
        workQueue.async { [weak self] in
            guard let self, !self.isStarted else { return }
            self.isStarted = true
            self.runGeneration &+= 1
            self.lastAdaptiveHasRunning = nil

            if self.isDemoMode {
                let snap = DemoFixtureProvider.buildSnapshot(officeModeEnabled: self.isOfficeModeEnabled)
                self.lastSnapshot = snap
                self.onSnapshot?(snap)
                self.onError?(nil)
                return
            }

            self.startQuotaPolling()
            if self.isOfficeModeEnabled {
                self.startOfficeSubsystems()
            }
            self.collectAndEmit(reason: "startup", forceEmit: true)
            self.scheduleFallbackTimer(interval: self.isOfficeModeEnabled ? 20.0 : 60.0)
        }
    }

    public func stop() {
        workQueue.sync {
            guard self.isStarted else { return }
            self.isStarted = false
            self.runGeneration &+= 1
            self.lastAdaptiveHasRunning = nil
            self.fallbackTimer?.cancel()
            self.fallbackTimer = nil
            self.quotaTimer?.cancel()
            self.quotaTimer = nil
            self.fileWatcher?.stop()
            self.fileWatcher = nil
            self.desktopProbe.stop()
        }
        stopCodexQuotaWatcher()
    }

    public func setOfficeModeEnabled(_ enabled: Bool) {
        workQueue.async { [weak self] in
            guard let self else { return }
            if self.isOfficeModeEnabled == enabled && self.isStarted { return }
            self.isOfficeModeEnabled = enabled
            guard self.isStarted else { return }

            if self.isDemoMode {
                let snap = DemoFixtureProvider.buildSnapshot(officeModeEnabled: enabled)
                self.lastSnapshot = snap
                self.onSnapshot?(snap)
                return
            }

            if !enabled {
                self.fileWatcher?.stop()
                self.fileWatcher = nil
                self.desktopProbe.stop()
                self.lastAdaptiveHasRunning = nil
                for a in self.adapters { a.clearCaches() }
                self.scheduleQuotaTimer(interval: 120.0)
                self.scheduleFallbackTimer(interval: 120.0)
                self.collectAndEmit(reason: "office_mode_off", forceEmit: true)
            } else {
                self.startOfficeSubsystems()
                self.lastAdaptiveHasRunning = nil
                self.scheduleQuotaTimer(interval: 30.0)
                self.scheduleFallbackTimer(interval: 20.0)
                self.collectAndEmit(reason: "office_mode_on", forceEmit: true)
            }
        }
    }

    public func setHUDExpanded(_ expanded: Bool) {
        workQueue.async { [weak self] in
            guard let self else { return }
            let changed = (self.isHUDExpanded != expanded)
            self.isHUDExpanded = expanded
            guard !self.isDemoMode, self.isOfficeModeEnabled else { return }
            self.desktopProbe.setHUDExpanded(expanded)
            if expanded && changed {
                self.collectAndEmit(reason: "hud_expand", forceEmit: false)
            }
        }
    }

    public func forceRefresh(refreshQuotas: Bool = true) {
        if isDemoMode {
            workQueue.async { [weak self] in
                guard let self else { return }
                let snap = DemoFixtureProvider.buildSnapshot(officeModeEnabled: self.isOfficeModeEnabled)
                self.lastSnapshot = snap
                self.onSnapshot?(snap)
            }
            return
        }
        dispatchQuotaRefresh(force: refreshQuotas)
        workQueue.async { [weak self] in
            guard let self else { return }
            if self.isOfficeModeEnabled {
                self.desktopProbe.triggerRefreshAsync()
            }
            self.collectAndEmit(reason: "force_refresh", forceEmit: true)
        }
    }

    private func handleConfigChanged() {
        workQueue.async { [weak self] in
            guard let self, self.isStarted else { return }
            if self.isDemoMode {
                let snap = DemoFixtureProvider.buildSnapshot(officeModeEnabled: self.isOfficeModeEnabled)
                self.lastSnapshot = snap
                self.onSnapshot?(snap)
                return
            }
            if self.isOfficeModeEnabled {
                self.refreshWatchDirectories()
                if AppConfig.shared.remoteGPU?.isConfigured == true {
                    self.desktopProbe.start { [weak self] _ in
                        self?.workQueue.async {
                            self?.collectAndEmit(reason: "desktop", forceEmit: false)
                        }
                    }
                } else {
                    self.desktopProbe.stop()
                }
            }
            self.reconcileActiveQuotaSlots()
            self.dispatchQuotaRefresh(force: false)
            self.fastQuotaQueue.async { [weak self] in
                guard let self, self.isStarted else { return }
                let hasCodex = self.activeAdapters().contains(where: { $0.kind == .codex })
                if hasCodex {
                    self.startCodexQuotaWatcherOnQueue()
                } else {
                    self.tearDownCodexQuotaWatcherOnQueue()
                }
            }
            self.collectAndEmit(reason: "config_changed", forceEmit: true)
        }
    }

    private func startOfficeSubsystems() {
        if AppConfig.shared.remoteGPU?.isConfigured == true {
            desktopProbe.start { [weak self] _ in
                self?.workQueue.async {
                    self?.collectAndEmit(reason: "desktop", forceEmit: false)
                }
            }
        } else {
            desktopProbe.stop()
        }
        refreshWatchDirectories()
    }

    private func refreshWatchDirectories() {
        let dirs = activeAdapters().flatMap { $0.watchDirectories() }
        if fileWatcher == nil {
            fileWatcher = NativeFileWatcher(
                onFastChange: { [weak self] in
                    self?.workQueue.async {
                        self?.collectAndEmit(reason: "fsevent_fast", forceEmit: false)
                    }
                },
                onConversationDBChange: { [weak self] _ in
                    self?.workQueue.async {
                        self?.collectAndEmit(reason: "fsevent_db", forceEmit: false)
                    }
                },
                onQuotaFileChange: { [weak self] in
                    self?.fastQuotaQueue.async {
                        self?.refreshFastQuotasSync(force: true)
                    }
                }
            )
        }
        fileWatcher?.start(directories: dirs)
    }

    private func startQuotaPolling() {
        dispatchQuotaRefresh(force: false)
        fastQuotaQueue.async { [weak self] in
            self?.startCodexQuotaWatcherOnQueue()
        }
        scheduleQuotaTimer(interval: isOfficeModeEnabled ? 30.0 : 120.0)
    }

    private func scheduleQuotaTimer(interval: TimeInterval) {
        let t = DispatchSource.makeTimerSource(queue: fastQuotaQueue)
        t.schedule(deadline: .now() + interval, repeating: interval, leeway: .seconds(10))
        t.setEventHandler { [weak self] in
            self?.dispatchQuotaRefresh(force: false)
        }
        quotaTimer?.cancel()
        quotaTimer = t
        t.resume()
    }

    private func dispatchQuotaRefresh(force: Bool) {
        fastQuotaQueue.async { [weak self] in
            self?.refreshFastQuotasSync(force: force)
        }
        agyQuotaQueue.async { [weak self] in
            self?.refreshAgyQuotaSync(force: force)
        }
    }

    private func refreshFastQuotasSync(force: Bool) {
        let fastAdapters = activeAdapters().filter { $0.kind != .antigravity }
        guard !fastAdapters.isEmpty else {
            reconcileActiveQuotaSlots()
            return
        }
        let slots = fastAdapters.map { $0.probeQuota(force: force) }
        publishMergedQuotaSlots(slots)
    }

    private func refreshAgyQuotaSync(force: Bool) {
        guard let agy = activeAdapters().first(where: { $0.kind == .antigravity }) else {
            reconcileActiveQuotaSlots()
            return
        }
        let slot = agy.probeQuota(force: force)
        publishMergedQuotaSlots([slot])
    }

    /// Filters cached quota slots strictly to currently active adapters (clearing them when all tools are disabled).
    public func reconcileActiveQuotaSlots() {
        let orderedKinds = activeAdapters().map(\.kind)
        let activeSet = Set(orderedKinds)
        let nowEpoch = Int(Date().timeIntervalSince1970)

        quotaLock.lock()
        let prev = lastQuotaSummary
        let filteredSlots: [HarnessQuotaSlot]
        if let prev {
            var byKind: [HarnessKind: HarnessQuotaSlot] = [:]
            for s in prev.slots where activeSet.contains(s.harness) {
                byKind[s.harness] = s
            }
            filteredSlots = orderedKinds.compactMap { byKind[$0] }
        } else {
            filteredSlots = []
        }
        let changed: Bool
        if let prev {
            changed = prev.slots != filteredSlots
        } else {
            changed = false
        }
        let nextSummary = QuotaSummary(slots: filteredSlots, updatedEpoch: nowEpoch)
        if changed {
            lastQuotaSummary = nextSummary
        }
        quotaLock.unlock()

        if changed {
            saveQuotaCache(nextSummary)
            workQueue.async { [weak self] in
                guard let self, self.isStarted else { return }
                self.collectAndEmit(reason: "quota_reconcile", forceEmit: false)
            }
        }
    }

    public static func stabilizeResetJitter(newSlot: HarnessQuotaSlot, previous: HarnessQuotaSlot?, nowEpoch: Int = Int(Date().timeIntervalSince1970)) -> HarnessQuotaSlot {
        guard let prevReset = previous?.resetEpoch,
              let newReset = newSlot.resetEpoch,
              abs(newReset - prevReset) <= 60 else {
            return newSlot
        }
        // When resetEpoch is unchanged, keep the freshly computed resetLabel from newSlot directly.
        if newReset == prevReset {
            return newSlot
        }
        // Within ±60s jitter: pin resetEpoch to prevReset, always recompute a fresh countdown for `nowEpoch`,
        // and preserve any leading window prefix such as "5h " or "7d ".
        let freshCountdown = HarnessTextHelpers.formatResetCountdown(epoch: prevReset, nowEpoch: nowEpoch)
        let prefix: String = {
            for cand in [newSlot.resetLabel, previous?.resetLabel] {
                guard let cand else { continue }
                if cand.hasPrefix("7d ") { return "7d " }
                if cand.hasPrefix("5h ") { return "5h " }
            }
            return ""
        }()
        let stabilizedLabel = freshCountdown.isEmpty ? newSlot.resetLabel : "\(prefix)\(freshCountdown)"
        return HarnessQuotaSlot(
            harness: newSlot.harness,
            remainingPct: newSlot.remainingPct,
            resetEpoch: prevReset,
            resetLabel: stabilizedLabel,
            plan: newSlot.plan,
            source: newSlot.source,
            available: newSlot.available,
            sampledEpoch: newSlot.sampledEpoch
        )
    }

    private func publishMergedQuotaSlots(_ updated: [HarnessQuotaSlot]) {
        guard !updated.isEmpty else { return }
        let orderedKinds = activeAdapters().map(\.kind)
        let nowEpoch = Int(Date().timeIntervalSince1970)

        quotaLock.lock()
        let prev = lastQuotaSummary
        var byKind: [HarnessKind: HarnessQuotaSlot] = [:]
        if let prev {
            for s in prev.slots {
                byKind[s.harness] = s
            }
        }
        for s in updated {
            byKind[s.harness] = Self.stabilizeResetJitter(newSlot: s, previous: byKind[s.harness], nowEpoch: nowEpoch)
        }
        // Keep any previously cached Antigravity countdown fresh & invalidate if past reset time.
        if let agyPrev = byKind[.antigravity], agyPrev.available,
           let refreshedAgy = AntigravityAdapter.resolveCachedSlot(
               cached: agyPrev,
               sampledEpoch: agyPrev.sampledEpoch ?? prev?.updatedEpoch ?? 0,
               nowEpoch: nowEpoch,
               probeFailed: false
           ) {
            byKind[.antigravity] = refreshedAgy
        }
        var mergedSlots: [HarnessQuotaSlot] = orderedKinds.compactMap { byKind[$0] }
        for s in updated where !mergedSlots.contains(where: { $0.harness == s.harness }) {
            if let kept = byKind[s.harness] {
                mergedSlots.append(kept)
            }
        }
        let summary = QuotaSummary(slots: mergedSlots, updatedEpoch: nowEpoch)
        let changed = (prev?.slots != summary.slots)
        if changed || prev == nil {
            lastQuotaSummary = summary
        }
        quotaLock.unlock()

        if changed {
            saveQuotaCache(summary)
            workQueue.async { [weak self] in
                guard let self, self.isStarted else { return }
                self.collectAndEmit(reason: "quota", forceEmit: false)
            }
        }
    }

    private func startCodexQuotaWatcherOnQueue() {
        guard codexQuotaStream == nil else { return }
        guard activeAdapters().contains(where: { $0.kind == .codex }) else { return }
        let fm = FileManager.default
        let sessionsPath = fm.homeDirectoryForCurrentUser.appendingPathComponent(".codex/sessions").path
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: sessionsPath, isDirectory: &isDir), isDir.boolValue else { return }

        let box = WeakBox(self)
        let boxPtr = Unmanaged.passRetained(box).toOpaque()
        codexQuotaBoxPtr = boxPtr
        var context = FSEventStreamContext(
            version: 0,
            info: boxPtr,
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        let callback: FSEventStreamCallback = { _, clientInfo, numEvents, eventPaths, _, _ in
            guard let clientInfo else { return }
            let box = Unmanaged<WeakBox>.fromOpaque(clientInfo).takeUnretainedValue()
            guard let collector = box.value else { return }
            let cfArray = unsafeBitCast(eventPaths, to: NSArray.self)
            var paths: [String] = []
            paths.reserveCapacity(numEvents)
            for idx in 0..<numEvents {
                if let p = cfArray[idx] as? String {
                    paths.append(p)
                }
            }
            collector.handleCodexQuotaFSEventPaths(paths)
        }
        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes
        )
        guard let created = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &context,
            [sessionsPath] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.6,
            flags
        ) else {
            Unmanaged<WeakBox>.fromOpaque(boxPtr).release()
            codexQuotaBoxPtr = nil
            return
        }
        codexQuotaStream = created
        FSEventStreamSetDispatchQueue(created, fastQuotaQueue)
        FSEventStreamStart(created)
    }

    private func stopCodexQuotaWatcher() {
        if DispatchQueue.getSpecific(key: fastQuotaQueueKey) == true {
            tearDownCodexQuotaWatcherOnQueue()
        } else {
            fastQuotaQueue.sync {
                self.tearDownCodexQuotaWatcherOnQueue()
            }
        }
    }

    private func tearDownCodexQuotaWatcherOnQueue() {
        codexQuotaFlushWork?.cancel()
        codexQuotaFlushWork = nil
        pendingCodexRolloutPaths.removeAll()

        if let s = codexQuotaStream {
            FSEventStreamStop(s)
            FSEventStreamInvalidate(s)
            FSEventStreamRelease(s)
            codexQuotaStream = nil
        }
        if let ptr = codexQuotaBoxPtr {
            codexQuotaBoxPtr = nil
            Unmanaged<WeakBox>.fromOpaque(ptr).release()
        }
    }

    private func handleCodexQuotaFSEventPaths(_ paths: [String]) {
        var added = false
        for path in paths {
            let name = (path as NSString).lastPathComponent
            if name.hasPrefix("rollout-") && name.hasSuffix(".jsonl") {
                pendingCodexRolloutPaths.insert(path)
                added = true
            }
        }
        // Leading-schedule trailing-flush 2.0s throttle: never starve updates during continuous Codex streaming
        guard added, codexQuotaFlushWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.codexQuotaFlushWork = nil
            let batch = self.pendingCodexRolloutPaths
            self.pendingCodexRolloutPaths.removeAll()
            guard !batch.isEmpty,
                  let codex = self.activeAdapters().first(where: { $0.kind == .codex }) as? CodexAdapter,
                  let slot = codex.probeQuotaFromHintPaths(batch) else {
                return
            }
            self.publishMergedQuotaSlots([slot])
        }
        codexQuotaFlushWork = work
        fastQuotaQueue.asyncAfter(deadline: .now() + 2.0, execute: work)
    }

    public func currentQuota() -> QuotaSummary {
        let orderedKinds = activeAdapters().map(\.kind)
        let activeSet = Set(orderedKinds)
        quotaLock.lock()
        let q = lastQuotaSummary
        quotaLock.unlock()
        if let q {
            var byKind: [HarnessKind: HarnessQuotaSlot] = [:]
            for s in q.slots where activeSet.contains(s.harness) {
                byKind[s.harness] = s
            }
            let filtered = orderedKinds.compactMap { byKind[$0] }
            return QuotaSummary(slots: filtered, updatedEpoch: q.updatedEpoch)
        }
        let slots = orderedKinds.map {
            HarnessQuotaSlot(harness: $0, remainingPct: nil, resetLabel: "加载中…", source: "pending", available: false)
        }
        return QuotaSummary(slots: slots, updatedEpoch: 0)
    }

    private func scheduleFallbackTimer(interval: TimeInterval) {
        guard isStarted else { return }
        let t = DispatchSource.makeTimerSource(queue: workQueue)
        t.schedule(deadline: .now() + interval, repeating: interval, leeway: .seconds(1))
        let myGen = runGeneration
        t.setEventHandler { [weak self] in
            guard let self, self.isStarted, self.runGeneration == myGen else { return }
            self.collectAndEmit(reason: "fallback_timer", forceEmit: false)
        }
        fallbackTimer?.cancel()
        fallbackTimer = t
        t.resume()
    }

    private func collectAndEmit(reason: String, forceEmit: Bool) {
        guard isStarted else { return }
        let nowEpoch = Int(Date().timeIntervalSince1970)
        if !isOfficeModeEnabled {
            let q = currentQuota()
            let snap = IslandSnapshot(
                generatedAtEpoch: nowEpoch,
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
                    totalCodexActive: 0,
                    activeHarnessCounts: [:]
                ),
                projects: [],
                desktop: nil,
                quota: q
            )
            let changed = (lastSnapshot?.quota != snap.quota) || (lastSnapshot?.projects.isEmpty == false) || (lastSnapshot == nil)
            if forceEmit || changed {
                lastSnapshot = snap
                onSnapshot?(snap)
                onError?(nil)
            }
            return
        }

        let enabled = activeAdapters()
        var allRawProjects: [RawHarnessProject] = []
        var errors: [String] = []
        for adapter in enabled {
            let res = adapter.collectConversations(maxPerProject: 8, isHUDExpanded: isHUDExpanded)
            allRawProjects.append(contentsOf: res.projects)
            if let err = res.error, !err.isEmpty {
                errors.append(err)
            }
        }

        let merged = Self.mergeProjects(allRawProjects)
        let (summary, _) = Self.buildSummary(projects: merged)
        let snap = IslandSnapshot(
            generatedAtEpoch: nowEpoch,
            engineError: errors.isEmpty ? nil : errors.joined(separator: " · "),
            summary: summary,
            projects: merged,
            desktop: desktopProbe.currentDesktop(),
            quota: currentQuota()
        )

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
        }

        let hasRunning = snap.summary.totalRunning > 0
        if lastAdaptiveHasRunning != hasRunning {
            lastAdaptiveHasRunning = hasRunning
            scheduleFallbackTimer(interval: hasRunning ? 5.0 : 20.0)
        }
    }

    /// Merges projects from different harnesses sharing the same normalized workspace path into one room (Option A).
    public static func mergeProjects(_ rawProjects: [RawHarnessProject]) -> [ProjectItem] {
        struct Bucket {
            let id: String
            var name: String
            var workspacePath: String
            var sources: [HarnessKind]
            var conversations: [ConversationItem]
        }

        var map: [String: Bucket] = [:]
        for rp in rawProjects {
            let normPath = WorkspaceNormalizer.normalizePath(rp.workspacePath)
            let key = WorkspaceNormalizer.mergeKey(workspacePath: normPath, fallbackName: rp.name, fallbackId: rp.rawProjectId)
            if var existing = map[key] {
                if !existing.sources.contains(rp.source) {
                    existing.sources.append(rp.source)
                }
                if existing.workspacePath.isEmpty && !normPath.isEmpty {
                    existing.workspacePath = normPath
                }
                existing.conversations.append(contentsOf: rp.conversations)
                map[key] = existing
            } else {
                map[key] = Bucket(
                    id: key,
                    name: rp.name.isEmpty ? WorkspaceNormalizer.displayName(for: normPath, fallback: rp.source.displayName) : rp.name,
                    workspacePath: normPath,
                    sources: [rp.source],
                    conversations: rp.conversations
                )
            }
        }

        var projects: [ProjectItem] = map.values.map { b in
            let sortedConvs = b.conversations.sorted { a, b in
                if a.isWaitingInput != b.isWaitingInput { return a.isWaitingInput && !b.isWaitingInput }
                if a.isRunning != b.isRunning { return a.isRunning && !b.isRunning }
                if a.isUnread != b.isUnread { return a.isUnread && !b.isUnread }
                if a.isPinned != b.isPinned { return a.isPinned && !b.isPinned }
                return a.updatedEpoch > b.updatedEpoch
            }
            let running = sortedConvs.filter(\.isRunning).count
            let unread = sortedConvs.filter { !$0.isRunning && !$0.isWaitingInput && $0.isUnread }.count
            let swarmCount = sortedConvs.reduce(0) { $0 + max(0, $1.workers.count - 1) }
            let latestEpoch = sortedConvs.map(\.updatedEpoch).max() ?? 0
            let maxPct = sortedConvs.compactMap { $0.telemetry?.usedPct }.max() ?? 0.0
            let hasDanger = sortedConvs.contains { ($0.telemetry?.compacted != true) && $0.telemetry?.alertLevel == "danger" }
            let hasWarn = sortedConvs.contains { ($0.telemetry?.compacted != true) && $0.telemetry?.alertLevel == "warn" }
            let maxAlert = hasDanger ? "danger" : (hasWarn ? "warn" : "ok")
            let totalCost = sortedConvs.compactMap { $0.telemetry?.estimatedCostUsd }.reduce(0, +)
            let avatars = Array(sortedConvs.flatMap { $0.workers.map(\.avatarKey) }.prefix(5))
            let summaryLine = sortedConvs.first?.title ?? b.name

            return ProjectItem(
                id: b.id,
                name: b.name,
                workspacePath: b.workspacePath,
                runningCount: running,
                unreadCount: unread,
                totalConversations: sortedConvs.count,
                swarmWorkerCount: swarmCount,
                latestUpdatedEpoch: latestEpoch,
                latestSummary: summaryLine,
                estimatedCostUsd: (totalCost * 1000.0).rounded() / 1000.0,
                maxContextPct: (maxPct * 10.0).rounded() / 10.0,
                maxAlertLevel: maxAlert,
                previewAvatars: avatars,
                sources: b.sources,
                conversations: sortedConvs
            )
        }

        projects.sort { a, b in
            let aNeeds = a.conversations.contains(where: \.isWaitingInput)
            let bNeeds = b.conversations.contains(where: \.isWaitingInput)
            if aNeeds != bNeeds { return aNeeds && !bNeeds }
            if (a.runningCount > 0) != (b.runningCount > 0) { return a.runningCount > 0 }
            if (a.unreadCount > 0) != (b.unreadCount > 0) { return a.unreadCount > 0 }
            return a.latestUpdatedEpoch > b.latestUpdatedEpoch
        }
        return projects
    }

    public static func buildSummary(projects: [ProjectItem]) -> (GlobalSummary, Int) {
        var totalRunning = 0
        var totalUnread = 0
        var totalWorkers = 0
        var totalBg = 0
        var totalCost = 0.0
        var totalNeedsInput = 0
        var totalCodexActive = 0
        var warnCount = 0
        var dangerCount = 0
        var cacheRates: [Double] = []
        var harnessCounts: [String: Int] = [:]

        for p in projects {
            totalRunning += p.runningCount
            totalUnread += p.unreadCount
            totalCost += p.estimatedCostUsd
            for c in p.conversations {
                harnessCounts[c.source.rawValue, default: 0] += 1
                if c.isWaitingInput { totalNeedsInput += 1 }
                if (c.telemetry?.activeBgCount ?? 0) > 0 || (!c.isRunning && !c.isWaitingInput && c.workers.contains { $0.status == "waiting" }) {
                    totalBg += max(1, c.telemetry?.activeBgCount ?? 1)
                }
                if let t = c.telemetry {
                    if !t.compacted {
                        if t.alertLevel == "danger" { dangerCount += 1 }
                        else if t.alertLevel == "warn" { warnCount += 1 }
                    }
                    if let cr = t.cacheSessionHitPct { cacheRates.append(cr) }
                    if t.codexActive == true { totalCodexActive += 1 }
                }
                totalWorkers += c.workers.filter { $0.status == "working" }.count
            }
        }

        let avgCache: Double? = cacheRates.isEmpty ? nil : ((cacheRates.reduce(0, +) / Double(cacheRates.count)) * 10.0).rounded() / 10.0
        let maxAlert = dangerCount > 0 ? "danger" : (warnCount > 0 ? "warn" : "ok")
        let summary = GlobalSummary(
            totalProjects: projects.count,
            totalRunning: totalRunning,
            totalUnread: totalUnread,
            totalOnlineWorkers: totalWorkers,
            totalActiveBgTasks: totalBg,
            totalEstimatedCostUsd: (totalCost * 100.0).rounded() / 100.0,
            avgCacheHitPct: avgCache,
            contextWarnCount: warnCount,
            contextDangerCount: dangerCount,
            maxAlertLevel: maxAlert,
            totalNeedsInput: totalNeedsInput,
            totalCodexActive: totalCodexActive,
            activeHarnessCounts: harnessCounts
        )
        return (summary, totalNeedsInput)
    }

    private func loadQuotaCache(maxAgeSec: Int) -> QuotaSummary? {
        guard let data = try? Data(contentsOf: quotaCacheURL),
              let decoded = try? JSONDecoder().decode(QuotaSummary.self, from: data) else {
            return nil
        }
        let nowEpoch = Int(Date().timeIntervalSince1970)
        let age = nowEpoch - decoded.updatedEpoch
        guard age >= 0 && age <= maxAgeSec else { return nil }
        let refreshedSlots = decoded.slots.map { slot -> HarnessQuotaSlot in
            if slot.harness == .antigravity, slot.available,
               let resolved = AntigravityAdapter.resolveCachedSlot(
                   cached: slot,
                   sampledEpoch: slot.sampledEpoch ?? decoded.updatedEpoch,
                   nowEpoch: nowEpoch,
                   probeFailed: false
               ) {
                return resolved
            }
            return slot
        }
        return QuotaSummary(slots: refreshedSlots, updatedEpoch: decoded.updatedEpoch)
    }

    private func saveQuotaCache(_ q: QuotaSummary) {
        try? FileManager.default.createDirectory(at: quotaCacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(q) {
            try? data.write(to: quotaCacheURL, options: .atomic)
        }
    }
}
