import CoreServices
import Foundation

public final class NativeFileWatcher {
    private let queue = DispatchQueue(label: "\(AppConstants.subsystem).fsevents", qos: .userInitiated)
    private let queueKey = DispatchSpecificKey<Void>()
    private let lifecycleLock = NSLock()
    private var stream: FSEventStreamRef?
    private var selfPtr: UnsafeMutableRawPointer?

    private var fastDebounceWork: DispatchWorkItem?
    private var dbDebounceWork: DispatchWorkItem?
    private var pendingConvIds = Set<String>()
    private var activeWatchPaths: [String] = []

    private let onFastChange: () -> Void
    private let onConversationDBChange: (Set<String>) -> Void

    public init(
        onFastChange: @escaping () -> Void,
        onConversationDBChange: @escaping (Set<String>) -> Void
    ) {
        self.onFastChange = onFastChange
        self.onConversationDBChange = onConversationDBChange
        queue.setSpecific(key: queueKey, value: ())
    }

    deinit {
        stop()
    }

    public func start(directories: [URL]) {
        let fm = FileManager.default
        let cacheDir = AppConstants.cacheDir
        try? fm.createDirectory(at: cacheDir, withIntermediateDirectories: true)

        var pathsToWatch: [String] = []
        var seen = Set<String>()
        for url in directories + [cacheDir] {
            let p = url.path
            if !seen.contains(p), fm.fileExists(atPath: p) {
                seen.insert(p)
                pathsToWatch.append(p)
            }
        }
        pathsToWatch.sort()

        lifecycleLock.lock()
        let alreadyWatching = (stream != nil && pathsToWatch == activeWatchPaths)
        lifecycleLock.unlock()
        if alreadyWatching {
            return
        }
        stop()
        guard !pathsToWatch.isEmpty else { return }

        lifecycleLock.lock()
        defer { lifecycleLock.unlock() }
        activeWatchPaths = pathsToWatch

        let retained = Unmanaged.passRetained(self).toOpaque()
        selfPtr = retained
        var context = FSEventStreamContext(
            version: 0,
            info: retained,
            retain: nil,
            release: nil,
            copyDescription: nil
        )

        let callback: FSEventStreamCallback = { _, clientInfo, numEvents, eventPaths, _, _ in
            guard let clientInfo else { return }
            let watcher = Unmanaged<NativeFileWatcher>.fromOpaque(clientInfo).takeUnretainedValue()
            let cfArray = unsafeBitCast(eventPaths, to: NSArray.self)
            var paths: [String] = []
            paths.reserveCapacity(numEvents)
            for idx in 0..<numEvents {
                if let p = cfArray[idx] as? String {
                    paths.append(p)
                }
            }
            watcher.handlePaths(paths)
        }

        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes
        )
        guard let created = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &context,
            pathsToWatch as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.18,
            flags
        ) else {
            Unmanaged<NativeFileWatcher>.fromOpaque(retained).release()
            selfPtr = nil
            return
        }

        stream = created
        FSEventStreamSetDispatchQueue(created, queue)
        FSEventStreamStart(created)
    }

    public func stop() {
        lifecycleLock.lock()
        let existingStream = stream
        stream = nil
        let existingPtr = selfPtr
        selfPtr = nil
        activeWatchPaths = []
        lifecycleLock.unlock()

        // Tear down the FSEventStream FIRST so no further callbacks can be enqueued on `queue`.
        if let s = existingStream {
            FSEventStreamStop(s)
            FSEventStreamInvalidate(s)
            FSEventStreamRelease(s)
        }

        // Drain `queue` and cancel pending debounces before releasing the retained `self` pointer.
        let clearState = {
            self.fastDebounceWork?.cancel()
            self.fastDebounceWork = nil
            self.dbDebounceWork?.cancel()
            self.dbDebounceWork = nil
            self.pendingConvIds.removeAll()
        }
        if DispatchQueue.getSpecific(key: queueKey) != nil {
            clearState()
        } else {
            queue.sync(execute: clearState)
        }

        if let ptr = existingPtr {
            Unmanaged<NativeFileWatcher>.fromOpaque(ptr).release()
        }
    }

    private func handlePaths(_ paths: [String]) {
        var fastTriggered = false
        var changedConvIds = Set<String>()

        for path in paths {
            if path.hasSuffix(".tmp")
                || path.contains("live_activity_status.log")
                || path.contains("desktop_cache.json")
                || path.contains("telemetry_cache.json")
                || path.contains("native_collector_perf.log")
                || path.contains("flash_lite_usage.json")
                || path.contains("transcript.jsonl")
                || path.contains("transcript_full.jsonl")
                || path.contains("/scratch/")
                || path.contains("/logs/")
                || path.contains("/cache/")
                || path.contains("/GPUCache/")
                || path.contains("/shell-snapshots/") {
                continue
            }

            if path.contains("conversation_summaries.db")
                || path.contains("/annotations/")
                || path.contains("/swarm/")
                || path.hasSuffix("needs_input_signals.json")
                || path.hasSuffix("claude_quota_cache.json")
                || path.contains("state_5.sqlite")
                || path.contains("goals_1.sqlite")
                || path.contains("workbuddy.db")
                || path.contains("state.vscdb")
                || path.contains("/.codex/sessions/")
                || path.contains("/.claude/projects/")
                || path.contains("/.claude/teams/")
                || path.contains("/.claude/tasks/")
                || path.contains("/.workbuddy/projects/")
                || path.contains("/.codebuddy/projects/")
                || path.contains("/.codebuddy/sessions/") {
                fastTriggered = true
                continue
            }

            if path.contains("/conversations/") {
                let filename = (path as NSString).lastPathComponent
                let cid: String?
                if filename.hasSuffix(".db") {
                    cid = String(filename.dropLast(3))
                } else if filename.hasSuffix(".db-wal") {
                    cid = String(filename.dropLast(7))
                } else {
                    cid = nil
                }
                if let cid, !cid.isEmpty {
                    changedConvIds.insert(cid)
                }
            }
        }

        if fastTriggered {
            // Coalesce bursty streaming writes (>= 1.5s) instead of 0.2s storms that repeatedly re-sweep all adapters.
            if fastDebounceWork == nil {
                let work = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    self.fastDebounceWork = nil
                    self.onFastChange()
                }
                fastDebounceWork = work
                queue.asyncAfter(deadline: .now() + 1.5, execute: work)
            }
        }

        if !changedConvIds.isEmpty {
            pendingConvIds.formUnion(changedConvIds)
            if dbDebounceWork == nil {
                let work = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    self.dbDebounceWork = nil
                    let batch = self.pendingConvIds
                    self.pendingConvIds.removeAll()
                    if !batch.isEmpty {
                        self.onConversationDBChange(batch)
                    }
                }
                dbDebounceWork = work
                queue.asyncAfter(deadline: .now() + 0.8, execute: work)
            }
        }
    }
}
