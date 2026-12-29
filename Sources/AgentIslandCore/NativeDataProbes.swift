import Foundation

public enum NativeProbeHelpers {
    public static func guiSafeEnvironment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let extra = "\(home)/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        if let cur = env["PATH"], !cur.isEmpty {
            env["PATH"] = "\(extra):\(cur)"
        } else {
            env["PATH"] = extra
        }
        if (env["HOME"] ?? "").isEmpty {
            env["HOME"] = home
        }
        return env
    }

    private static let isoLock = NSLock()
    private static let isoFormatter: ISO8601DateFormatter = {
        let fmt = ISO8601DateFormatter()
        fmt.formatOptions = [.withInternetDateTime]
        return fmt
    }()

    public static func parseIsoEpoch(_ raw: String?) -> Int {
        guard let raw else { return 0 }
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return 0 }
        if let num = Double(s), num.isFinite, num > 1_000_000_000 {
            let normalizedNum = num > 10_000_000_000 ? num / 1000.0 : num
            guard normalizedNum.isFinite, normalizedNum > 0, normalizedNum < Double(Int.max) else {
                return 0
            }
            return Int(normalizedNum)
        }

        var normalized = s.replacingOccurrences(of: " ", with: "T")
        if normalized.hasSuffix("Z") {
            normalized = String(normalized.dropLast()) + "+00:00"
        }

        if let tIdx = normalized.firstIndex(of: "T"),
           let dotIdx = normalized[tIdx...].firstIndex(of: ".") {
            let afterDot = normalized.index(after: dotIdx)
            var endFrac = afterDot
            while endFrac < normalized.endIndex, normalized[endFrac].isNumber {
                endFrac = normalized.index(after: endFrac)
            }
            normalized.removeSubrange(dotIdx..<endFrac)
        }

        if let tIdx = normalized.firstIndex(of: "T") {
            let timePart = normalized[tIdx...]
            if !timePart.contains("+") && !timePart.contains("-") {
                normalized += "+00:00"
            }
        }

        isoLock.lock()
        let date = isoFormatter.date(from: normalized)
        isoLock.unlock()
        return date.map { Int($0.timeIntervalSince1970) } ?? 0
    }

    public static func runProcessSync(
        executable: String,
        arguments: [String],
        environment: [String: String]? = nil,
        timeout: TimeInterval
    ) -> (exitCode: Int32, stdout: Data) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments
        if let environment {
            proc.environment = environment
        }

        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice

        final class DataBox: @unchecked Sendable {
            private let lock = NSLock()
            private var data = Data()
            var count: Int {
                lock.lock()
                defer { lock.unlock() }
                return data.count
            }
            func appendUpTo(_ chunk: Data, maxBytes: Int) -> Bool {
                lock.lock()
                defer { lock.unlock() }
                let remaining = maxBytes - data.count
                guard remaining > 0 else { return false }
                if chunk.count <= remaining {
                    data.append(chunk)
                    return true
                }
                data.append(chunk.prefix(remaining))
                return false
            }
            func snapshot() -> Data {
                lock.lock()
                defer { lock.unlock() }
                return data
            }
        }
        let box = DataBox()
        let readGroup = DispatchGroup()
        let exitSem = DispatchSemaphore(value: 0)

        proc.terminationHandler = { _ in
            exitSem.signal()
        }

        do {
            try proc.run()
        } catch {
            try? outPipe.fileHandleForReading.close()
            try? outPipe.fileHandleForWriting.close()
            return (-1, Data())
        }
        // Close parent's write handle immediately so child exit reliably delivers EOF.
        try? outPipe.fileHandleForWriting.close()

        readGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            let maxBytes = 2 * 1024 * 1024 // 2 MB cap to prevent unbounded memory spikes
            let handle = outPipe.fileHandleForReading
            while box.count < maxBytes {
                do {
                    guard let chunk = try handle.read(upToCount: 65_536), !chunk.isEmpty else {
                        break
                    }
                    if !box.appendUpTo(chunk, maxBytes: maxBytes) { break }
                } catch {
                    break
                }
            }
            readGroup.leave()
        }

        let waitResult = exitSem.wait(timeout: .now() + timeout)
        if waitResult == .timedOut {
            proc.terminate()
            if exitSem.wait(timeout: .now() + 0.3) == .timedOut {
                if proc.isRunning {
                    kill(proc.processIdentifier, SIGKILL)
                }
                _ = exitSem.wait(timeout: .now() + 0.5)
            }
            _ = readGroup.wait(timeout: .now() + 0.5)
            try? outPipe.fileHandleForReading.close()
            return (-1, Data())
        }

        _ = readGroup.wait(timeout: .now() + 2.0)
        try? outPipe.fileHandleForReading.close()
        return (proc.terminationStatus, box.snapshot())
    }
}

public enum CodexQuotaScanner {
    public struct RateLimitSample: Equatable, Sendable {
        public let eventEpoch: Int
        public let remainingPct: Double
        public let resetEpoch: Int?
        public let plan: String?
        public let limitId: String

        public init(eventEpoch: Int, remainingPct: Double, resetEpoch: Int?, plan: String?, limitId: String) {
            self.eventEpoch = eventEpoch
            self.remainingPct = remainingPct
            self.resetEpoch = resetEpoch
            self.plan = plan
            self.limitId = limitId
        }
    }

    public struct FileSignature: Equatable, Sendable {
        public let path: String
        public let mtime: TimeInterval
        public let size: Int64

        public init(path: String, mtime: TimeInterval, size: Int64) {
            self.path = path
            self.mtime = mtime
            self.size = size
        }
    }

    public struct ScanState: Sendable {
        public var topFilesSig: [FileSignature] = []
        public var lastEventEpoch: Int = 0
        public var lastIsCodex: Bool = false
        public var cachedResult: (remainingPct: Double?, resetEpoch: Int?, plan: String?) = (nil, nil, nil)

        public init() {}
    }

    public static func parseRateLimitsDetail(
        fromJSONLine line: String,
        fallbackEpoch: Int = 0,
        nowEpoch: Int = Int(Date().timeIntervalSince1970)
    ) -> RateLimitSample? {
        guard line.contains("rate_limits"),
              let lineData = line.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
            return nil
        }
        let payload = (obj["payload"] as? [String: Any]) ?? obj
        var rl = payload["rate_limits"] as? [String: Any]
        if rl == nil, let info = payload["info"] as? [String: Any] {
            rl = info["rate_limits"] as? [String: Any]
        }
        guard let rl else { return nil }

        let primary = rl["primary"] as? [String: Any]
        let secondary = rl["secondary"] as? [String: Any]
        var bucket: [String: Any]?
        for cand in [primary, secondary] {
            if let cand, let wm = (cand["window_minutes"] as? NSNumber)?.doubleValue, wm >= 10_000 {
                bucket = cand
                break
            }
        }
        if bucket == nil {
            bucket = primary ?? secondary
        }
        guard let bucket, let usedAny = bucket["used_percent"], let n = usedAny as? NSNumber else {
            return nil
        }
        let usedPct = n.doubleValue
        let resetsInt = (bucket["resets_at"] as? NSNumber)?.intValue
        let remaining: Double
        if let resetsInt, resetsInt > 0, nowEpoch >= resetsInt {
            remaining = 100.0
        } else {
            let clamped = max(0.0, min(100.0, 100.0 - usedPct))
            remaining = (clamped * 10.0).rounded() / 10.0
        }
        let planRaw = (rl["plan_type"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let plan = (planRaw?.isEmpty == false) ? planRaw : nil
        let tsEpoch = NativeProbeHelpers.parseIsoEpoch(obj["timestamp"] as? String)
        let eventEpoch = tsEpoch > 0 ? tsEpoch : fallbackEpoch
        let limitId = (rl["limit_id"] as? String)?.lowercased() ?? ""
        return RateLimitSample(
            eventEpoch: eventEpoch,
            remainingPct: remaining,
            resetEpoch: resetsInt,
            plan: plan,
            limitId: limitId
        )
    }

    public static func parseRateLimits(fromJSONLine line: String, nowEpoch: Int = Int(Date().timeIntervalSince1970)) -> (remainingPct: Double, resetEpoch: Int?, plan: String?)? {
        guard let detail = parseRateLimitsDetail(fromJSONLine: line, fallbackEpoch: 0, nowEpoch: nowEpoch) else {
            return nil
        }
        return (detail.remainingPct, detail.resetEpoch, detail.plan)
    }

    public static func extractLatestRateLimit(
        from url: URL,
        fileSize: Int64,
        fileMtime: Date,
        nowEpoch: Int
    ) -> RateLimitSample? {
        let windows: [Int64] = fileSize > 131_072 ? [131_072, 1_048_576] : [131_072]
        let fallbackEpoch = Int(fileMtime.timeIntervalSince1970)
        var fallbackHit: RateLimitSample?
        for windowBytes in windows {
            guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
            var skipFirstLine = false
            if fileSize > windowBytes {
                try? fh.seek(toOffset: UInt64(fileSize - windowBytes))
                skipFirstLine = true
            }
            let rawData = fh.readDataToEndOfFile()
            try? fh.close()

            let text = String(decoding: rawData, as: UTF8.self)
            var lines = text.split(separator: "\n", omittingEmptySubsequences: true)
            if skipFirstLine && !lines.isEmpty {
                lines.removeFirst()
            }

            for subline in lines.reversed() {
                guard let hit = parseRateLimitsDetail(
                    fromJSONLine: String(subline),
                    fallbackEpoch: fallbackEpoch,
                    nowEpoch: nowEpoch
                ) else { continue }
                if hit.limitId == "codex" {
                    return hit
                }
                if fallbackHit == nil {
                    fallbackHit = hit
                }
            }
        }
        return fallbackHit
    }

    public static func scanHintRollouts(
        _ hintPaths: Set<String>,
        state: inout ScanState,
        nowEpoch: Int = Int(Date().timeIntervalSince1970)
    ) -> (Double?, Int?, String?) {
        let res = scanHintRolloutsWithStatus(hintPaths, state: &state, nowEpoch: nowEpoch)
        return (res.remainingPct, res.resetEpoch, res.plan)
    }

    public static func scanHintRolloutsWithStatus(
        _ hintPaths: Set<String>,
        state: inout ScanState,
        nowEpoch: Int = Int(Date().timeIntervalSince1970)
    ) -> (remainingPct: Double?, resetEpoch: Int?, plan: String?, didUpdate: Bool) {
        var hintFiles: [(url: URL, mtime: Date, size: Int64)] = []
        hintFiles.reserveCapacity(hintPaths.count)
        for path in hintPaths where !path.isEmpty {
            let url = URL(fileURLWithPath: path)
            if let vals = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey, .fileSizeKey]),
               vals.isRegularFile == true {
                hintFiles.append((url, vals.contentModificationDate ?? .distantPast, Int64(vals.fileSize ?? 0)))
            }
        }
        guard !hintFiles.isEmpty else {
            return (nil, nil, nil, false)
        }
        hintFiles.sort { $0.mtime > $1.mtime }

        var bestCodex: RateLimitSample?
        var bestFallback: RateLimitSample?
        for item in hintFiles.prefix(6) {
            if let currentBest = bestCodex, Int(item.mtime.timeIntervalSince1970) < currentBest.eventEpoch {
                break
            }
            if let parsed = extractLatestRateLimit(
                from: item.url,
                fileSize: item.size,
                fileMtime: item.mtime,
                nowEpoch: nowEpoch
            ) {
                if parsed.limitId == "codex" {
                    if let currentBest = bestCodex {
                        if parsed.eventEpoch > currentBest.eventEpoch {
                            bestCodex = parsed
                        }
                    } else {
                        bestCodex = parsed
                    }
                } else {
                    if let currentBest = bestFallback {
                        if parsed.eventEpoch > currentBest.eventEpoch {
                            bestFallback = parsed
                        }
                    } else {
                        bestFallback = parsed
                    }
                }
            }
        }

        if let best = bestCodex ?? bestFallback {
            let bestIsCodex = (best.limitId == "codex")
            let shouldUpdate =
                state.cachedResult.remainingPct == nil
                || (bestIsCodex && (!state.lastIsCodex || best.eventEpoch >= state.lastEventEpoch))
                || (!state.lastIsCodex && best.eventEpoch >= state.lastEventEpoch)
            if shouldUpdate {
                state.lastEventEpoch = best.eventEpoch
                state.lastIsCodex = bestIsCodex
                state.cachedResult = (best.remainingPct, best.resetEpoch, best.plan)
                state.topFilesSig = []
                return (state.cachedResult.0, state.cachedResult.1, state.cachedResult.2, true)
            }
        }

        if let rst = state.cachedResult.resetEpoch, rst > 0, nowEpoch >= rst {
            return (100.0, rst, state.cachedResult.plan, false)
        }
        return (state.cachedResult.0, state.cachedResult.1, state.cachedResult.2, false)
    }

    public static func scanSessionsDir(
        _ sessionsDir: URL,
        nowEpoch: Int = Int(Date().timeIntervalSince1970),
        extraRolloutPaths: [String] = []
    ) -> (Double?, Int?, String?) {
        var state = ScanState()
        return scanSessionsDir(sessionsDir, state: &state, nowEpoch: nowEpoch, extraRolloutPaths: extraRolloutPaths)
    }

    public static func scanSessionsDir(
        _ sessionsDir: URL,
        state: inout ScanState,
        nowEpoch: Int = Int(Date().timeIntervalSince1970),
        extraRolloutPaths: [String] = []
    ) -> (Double?, Int?, String?) {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: sessionsDir.path, isDirectory: &isDir), isDir.boolValue else {
            return (nil, nil, nil)
        }

        // Fast path: check cached top rollout file signature plus ancestor dir mtimes (midnight rollover safe)
        // and any extraRolloutPaths signatures before enumerating the full year/month/day tree.
        if let topCached = state.topFilesSig.first,
           state.cachedResult.remainingPct != nil,
           let topVals = try? URL(fileURLWithPath: topCached.path).resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]),
           topVals.isRegularFile == true {
            let curMtime = (topVals.contentModificationDate ?? .distantPast).timeIntervalSince1970
            let curSize = Int64(topVals.fileSize ?? 0)
            let dayURL = URL(fileURLWithPath: topCached.path).deletingLastPathComponent()
            let monthURL = dayURL.deletingLastPathComponent()
            let yearURL = monthURL.deletingLastPathComponent()
            func dirMtime(_ url: URL) -> TimeInterval {
                ((try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast).timeIntervalSince1970
            }
            let dirsUnchanged =
                dirMtime(dayURL) <= topCached.mtime + 2.0
                && dirMtime(monthURL) <= topCached.mtime + 2.0
                && dirMtime(yearURL) <= topCached.mtime + 2.0
                && dirMtime(sessionsDir) <= topCached.mtime + 2.0
            let sigMap = Dictionary(state.topFilesSig.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
            let extrasUnchanged = extraRolloutPaths.allSatisfy { raw in
                guard !raw.isEmpty else { return true }
                let stdPath = URL(fileURLWithPath: raw).standardizedFileURL.path
                guard let prev = sigMap[stdPath],
                      let vals = try? URL(fileURLWithPath: stdPath).resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]),
                      vals.isRegularFile == true else {
                    return false
                }
                let m = (vals.contentModificationDate ?? .distantPast).timeIntervalSince1970
                let s = Int64(vals.fileSize ?? 0)
                return abs(m - prev.mtime) < 0.001 && s == prev.size
            }
            if abs(curMtime - topCached.mtime) < 0.001 && curSize == topCached.size && dirsUnchanged && extrasUnchanged {
                if let rst = state.cachedResult.resetEpoch, rst > 0, nowEpoch >= rst {
                    return (100.0, rst, state.cachedResult.plan)
                }
                return state.cachedResult
            }
        }

        var files: [(url: URL, mtime: Date, size: Int64)] = []
        var seenPaths = Set<String>()
        func appendIfRollout(_ url: URL, requireRolloutName: Bool = true) {
            let name = url.lastPathComponent
            if requireRolloutName && !(name.hasPrefix("rollout-") && name.hasSuffix(".jsonl")) {
                return
            }
            let stdPath = url.standardizedFileURL.path
            guard !seenPaths.contains(stdPath) else { return }
            if let vals = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey, .fileSizeKey]),
               vals.isRegularFile == true {
                seenPaths.insert(stdPath)
                files.append((url, vals.contentModificationDate ?? .distantPast, Int64(vals.fileSize ?? 0)))
            }
        }
        func collectRollouts(in dir: URL) {
            guard let items = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
            ) else { return }
            for url in items {
                appendIfRollout(url)
            }
        }

        collectRollouts(in: sessionsDir)
        let yearDirs = ((try? fm.contentsOfDirectory(at: sessionsDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? [])
            .filter { url in
                (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                    && url.lastPathComponent.count == 4
                    && url.lastPathComponent.allSatisfy(\.isNumber)
            }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
            .prefix(2)

        for yDir in yearDirs {
            let monthDirs = ((try? fm.contentsOfDirectory(at: yDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? [])
                .filter { url in
                    (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                        && url.lastPathComponent.allSatisfy(\.isNumber)
                }
                .sorted { $0.lastPathComponent > $1.lastPathComponent }
            for mDir in monthDirs {
                let dayDirs = ((try? fm.contentsOfDirectory(at: mDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? [])
                    .filter { url in
                        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                            && url.lastPathComponent.allSatisfy(\.isNumber)
                    }
                    .sorted { $0.lastPathComponent > $1.lastPathComponent }
                for dDir in dayDirs {
                    collectRollouts(in: dDir)
                }
            }
        }

        for extra in extraRolloutPaths where !extra.isEmpty {
            appendIfRollout(URL(fileURLWithPath: extra), requireRolloutName: false)
        }

        if files.isEmpty,
           let enumerator = fm.enumerator(
               at: sessionsDir,
               includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey, .fileSizeKey],
               options: [.skipsHiddenFiles]
           ) {
            for case let url as URL in enumerator {
                appendIfRollout(url)
            }
        }

        files.sort { $0.mtime > $1.mtime }

        let topSig = files.prefix(4).map {
            FileSignature(path: $0.url.path, mtime: $0.mtime.timeIntervalSince1970, size: $0.size)
        }
        if topSig == state.topFilesSig && state.cachedResult.remainingPct != nil {
            if let rst = state.cachedResult.resetEpoch, nowEpoch >= rst {
                return (100.0, rst, state.cachedResult.plan)
            }
            return state.cachedResult
        }

        var bestCodex: RateLimitSample?
        var bestFallback: RateLimitSample?
        for item in files.prefix(6) {
            if let currentBest = bestCodex, Int(item.mtime.timeIntervalSince1970) < currentBest.eventEpoch {
                break
            }
            if let parsed = extractLatestRateLimit(
                from: item.url,
                fileSize: item.size,
                fileMtime: item.mtime,
                nowEpoch: nowEpoch
            ) {
                if parsed.limitId == "codex" {
                    if let currentBest = bestCodex {
                        if parsed.eventEpoch > currentBest.eventEpoch {
                            bestCodex = parsed
                        }
                    } else {
                        bestCodex = parsed
                    }
                } else {
                    if let currentBest = bestFallback {
                        if parsed.eventEpoch > currentBest.eventEpoch {
                            bestFallback = parsed
                        }
                    } else {
                        bestFallback = parsed
                    }
                }
            }
        }

        let best = bestCodex ?? bestFallback
        state.topFilesSig = topSig
        if let best {
            let bestIsCodex = (best.limitId == "codex")
            let shouldUpdate =
                state.cachedResult.remainingPct == nil
                || (bestIsCodex && (!state.lastIsCodex || best.eventEpoch >= state.lastEventEpoch))
                || (!state.lastIsCodex && best.eventEpoch >= state.lastEventEpoch)
            if shouldUpdate {
                state.lastEventEpoch = best.eventEpoch
                state.lastIsCodex = bestIsCodex
                state.cachedResult = (best.remainingPct, best.resetEpoch, best.plan)
                return state.cachedResult
            }
        }

        if let rst = state.cachedResult.resetEpoch, nowEpoch >= rst {
            return (100.0, rst, state.cachedResult.plan)
        }
        return state.cachedResult
    }
}

public enum AgyQuotaParser {
    public static func extractWeekly(from node: Any) -> (Double?, Int?) {
        if let dict = node as? [String: Any] {
            let cmdData = (dict["command"] as? [String: Any])?["data"] as? [String: Any]
            let groups = (cmdData?["groups"] as? [[String: Any]]) ?? (dict["groups"] as? [[String: Any]])
            if let groups, !groups.isEmpty {
                let ordered = groups.sorted { a, b in
                    let aGem = (a["name"] as? String ?? "").lowercased().contains("gemini")
                    let bGem = (b["name"] as? String ?? "").lowercased().contains("gemini")
                    return aGem && !bGem
                }
                for grp in ordered {
                    guard let buckets = grp["buckets"] as? [[String: Any]] else { continue }
                    for b in buckets {
                        if let disabled = b["disabled"] as? Bool, disabled { continue }
                        let win = (b["window"] as? String ?? "").lowercased()
                        let bid = (b["id"] as? String ?? "").lowercased()
                        if win == "weekly" || bid.contains("weekly") {
                            let frac = (b["remaining_fraction"] as? Double)
                                ?? (b["remainingFraction"] as? Double)
                                ?? (b["remaining_fraction"] as? NSNumber)?.doubleValue
                                ?? (b["remainingFraction"] as? NSNumber)?.doubleValue
                            if let frac {
                                let rem = (max(0.0, min(100.0, frac * 100.0)) * 10.0).rounded() / 10.0
                                let rstStr = (b["reset_time"] as? String) ?? (b["resetTime"] as? String)
                                let rst = NativeProbeHelpers.parseIsoEpoch(rstStr)
                                return (rem, rst > 0 ? rst : nil)
                            }
                        }
                    }
                }
            }

            for wkKey in ["weekly", "weeklyQuota", "weekly_quota", "week"] {
                if let sub = dict[wkKey] {
                    let res = extractWeekly(from: sub)
                    if res.0 != nil { return res }
                }
            }

            var remVal: Double?
            if let f = (dict["remainingFraction"] as? NSNumber)?.doubleValue {
                remVal = f * 100.0
            } else if let f = (dict["remaining_fraction"] as? NSNumber)?.doubleValue {
                remVal = f * 100.0
            } else if let p = (dict["remainingPercent"] as? NSNumber)?.doubleValue {
                remVal = p
            } else if let p = (dict["remaining_percent"] as? NSNumber)?.doubleValue {
                remVal = p
            } else if let u = (dict["usedPercent"] as? NSNumber)?.doubleValue {
                remVal = 100.0 - u
            } else if let u = (dict["used_percent"] as? NSNumber)?.doubleValue {
                remVal = 100.0 - u
            }

            if let remVal {
                let remClamped = (max(0.0, min(100.0, remVal)) * 10.0).rounded() / 10.0
                let rstRaw = (dict["resetsAt"] as? String)
                    ?? (dict["resets_at"] as? String)
                    ?? (dict["reset_time"] as? String)
                    ?? ((dict["resetEpoch"] as? NSNumber).map { String($0.intValue) })
                let rstInt = NativeProbeHelpers.parseIsoEpoch(rstRaw)
                return (remClamped, rstInt > 0 ? rstInt : nil)
            }

            for val in dict.values {
                if val is [String: Any] || val is [Any] {
                    let res = extractWeekly(from: val)
                    if res.0 != nil { return res }
                }
            }
        } else if let arr = node as? [Any] {
            for item in arr {
                let res = extractWeekly(from: item)
                if res.0 != nil { return res }
            }
        }
        return (nil, nil)
    }
}

/// Optional remote GPU monitor over SSH.
/// Completely inert (zero timers, zero SSH calls, returns nil) unless enabled in AppConfig.
public final class NativeDesktopProbe: @unchecked Sendable {
    private static let psScript: String = #"""
$ProgressPreference = "SilentlyContinue"
$ErrorActionPreference = "SilentlyContinue"
$c = (Get-Counter @("\GPU Engine(*)\Utilization Percentage", "\GPU Adapter Memory(*)\Dedicated Usage", "\Processor(_Total)\% Processor Time", "\Memory\Available MBytes")).CounterSamples
$byEng = @{}; $vram = 0.0; $cpu = 0.0; $availMb = 0.0
foreach ($s in $c) {
    if ($s.Path -like "*gpu engine*" -and $s.InstanceName -match "(luid_[^_]+_[^_]+).*engtype_([^_]+)$") {
        $k = $Matches[1] + "|" + $Matches[2]
        $byEng[$k] = [double]$byEng[$k] + [double]$s.CookedValue
    } elseif ($s.Path -like "*dedicated usage*") {
        if ([double]$s.CookedValue -gt $vram) { $vram = [double]$s.CookedValue }
    } elseif ($s.Path -like "*% processor time*") {
        $cpu = [double]$s.CookedValue
    } elseif ($s.Path -like "*available mbytes*") {
        $availMb = [double]$s.CookedValue
    }
}
$gpu = 0.0
foreach ($v in $byEng.Values) { if ($v -gt $gpu) { $gpu = $v } }
if ($gpu -gt 100.0) { $gpu = 100.0 }
$ramTot = [math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1GB, 1)
$ramUsed = [math]::Round($ramTot - ($availMb / 1024.0), 1)
$procs = @(Get-Process | Where-Object { $_.ProcessName -match "^(python|torch|train|ollama|llama|vmmem)" } | Select-Object -ExpandProperty ProcessName -Unique | Select-Object -First 4)
Write-Output ("GPU=" + [math]::Round($gpu,1) + "|VRAM_GB=" + [math]::Round($vram/1GB,2) + "|CPU=" + [math]::Round($cpu,1) + "|RAM=" + $ramUsed + "/" + $ramTot + "|PROCS=" + ($procs -join ","))
"""#

    private let encodedCommand: String
    private let cacheFileURL: URL
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "\(AppConstants.subsystem).remotegpu", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var cachedStatus: DesktopStatus?
    private var missCount = 0
    private var isHUDExpanded = false
    private var isProbing = false
    private var hasPendingRefresh = false
    private var isStopped = true
    private var generation: UInt64 = 0
    private var lastProbeAt: TimeInterval = 0
    private var onUpdate: ((DesktopStatus?) -> Void)?

    public init() {
        let data = Self.psScript.data(using: .utf16LittleEndian) ?? Data()
        self.encodedCommand = data.base64EncodedString()
        self.cacheFileURL = AppConstants.cacheDir.appendingPathComponent("desktop_cache.json")
    }

    public func start(onUpdate: @escaping (DesktopStatus?) -> Void) {
        lock.lock()
        self.onUpdate = onUpdate
        self.isStopped = false
        self.generation &+= 1
        lock.unlock()

        guard let cfg = AppConfig.shared.remoteGPU, cfg.isConfigured else {
            stopTimersOnly()
            lock.lock()
            cachedStatus = nil
            lock.unlock()
            onUpdate(nil)
            return
        }

        enqueueRefresh()
        rescheduleTimer(interval: max(10.0, cfg.pollIntervalSec * 4.0))
    }

    public func stop() {
        lock.lock()
        isStopped = true
        generation &+= 1
        hasPendingRefresh = false
        timer?.cancel()
        timer = nil
        onUpdate = nil
        cachedStatus = nil
        lock.unlock()
    }

    private func stopTimersOnly() {
        lock.lock()
        timer?.cancel()
        timer = nil
        lock.unlock()
    }

    public func setHUDExpanded(_ expanded: Bool) {
        guard let cfg = AppConfig.shared.remoteGPU, cfg.isConfigured else { return }
        lock.lock()
        let changed = (isHUDExpanded != expanded)
        isHUDExpanded = expanded
        let elapsed = ProcessInfo.processInfo.systemUptime - lastProbeAt
        lock.unlock()

        guard changed else { return }
        let base = max(10.0, cfg.pollIntervalSec)
        rescheduleTimer(interval: expanded ? base : base * 4.0)
        if expanded && elapsed > base * 0.8 {
            enqueueRefresh()
        }
    }

    public func triggerRefreshAsync() {
        guard AppConfig.shared.remoteGPU?.isConfigured == true else { return }
        enqueueRefresh()
    }

    private func enqueueRefresh() {
        lock.lock()
        if isStopped {
            lock.unlock()
            return
        }
        if hasPendingRefresh || isProbing {
            hasPendingRefresh = true
            lock.unlock()
            return
        }
        hasPendingRefresh = true
        lock.unlock()
        queue.async { [weak self] in
            self?.refreshSync()
        }
    }

    public func currentDesktop() -> DesktopStatus? {
        guard let cfg = AppConfig.shared.remoteGPU, cfg.isConfigured else {
            return nil
        }
        lock.lock()
        let st = cachedStatus
        lock.unlock()
        return st ?? offlineStatus(cfg: cfg)
    }

    private func rescheduleTimer(interval: TimeInterval) {
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + interval, repeating: interval, leeway: .seconds(3))
        t.setEventHandler { [weak self] in
            self?.refreshSync()
        }
        lock.lock()
        timer?.cancel()
        timer = t
        lock.unlock()
        t.resume()
    }

    public func offlineStatus(cfg: RemoteGPUConfig, epoch: Int = 0) -> DesktopStatus {
        DesktopStatus(
            name: cfg.name,
            gpuName: cfg.gpuName,
            cpuName: cfg.cpuName,
            online: false,
            gpuUtilPct: 0.0,
            vramUsedGb: 0.0,
            vramTotalGb: cfg.vramTotalGb,
            cpuUtilPct: 0.0,
            ramUsedGb: 0.0,
            ramTotalGb: cfg.ramTotalGb,
            workloadLabel: L10n.t("离线或休眠", "Offline"),
            activeProcesses: [],
            updatedEpoch: epoch
        )
    }

    private func refreshSync() {
        guard let cfg = AppConfig.shared.remoteGPU, cfg.isConfigured else {
            lock.lock()
            let cb = onUpdate
            cachedStatus = nil
            lock.unlock()
            cb?(nil)
            return
        }

        lock.lock()
        if isStopped || isProbing {
            lock.unlock()
            return
        }
        isProbing = true
        hasPendingRefresh = false
        let myGen = generation
        lastProbeAt = ProcessInfo.processInfo.systemUptime
        lock.unlock()

        defer {
            lock.lock()
            isProbing = false
            let runAgain = hasPendingRefresh && !isStopped
            lock.unlock()
            if runAgain {
                queue.async { [weak self] in
                    self?.refreshSync()
                }
            }
        }

        let probed = probeHost(cfg: cfg)
        lock.lock()
        guard !isStopped, generation == myGen else {
            lock.unlock()
            return
        }
        if probed.online {
            missCount = 0
            cachedStatus = probed
        } else {
            missCount += 1
            if cachedStatus == nil || cachedStatus?.online == false || missCount >= 2 {
                cachedStatus = probed
            }
        }
        let finalStatus = cachedStatus
        let cb = onUpdate
        lock.unlock()

        if probed.online {
            try? FileManager.default.createDirectory(at: cacheFileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let data = try? JSONEncoder().encode(probed) {
                try? data.write(to: cacheFileURL, options: .atomic)
            }
        }
        cb?(finalStatus)
    }

    public static func isValidSSHHost(_ raw: String) -> Bool {
        let host = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty, !host.hasPrefix("-") else { return false }
        return !host.contains(where: { $0.isWhitespace })
    }

    private static let linuxProbeScript: String = #"sh -c 'command -v nvidia-smi >/dev/null 2>&1 || exit 127; g=$(nvidia-smi --query-gpu=utilization.gpu,memory.used,memory.total --format=csv,noheader,nounits | head -n1); gu=$(echo "$g" | cut -d, -f1 | tr -d " "); vu=$(echo "$g" | cut -d, -f2 | awk "{printf \"%.2f\", \$1/1024}"); vt=$(echo "$g" | cut -d, -f3 | awk "{printf \"%.1f\", \$1/1024}"); cpu=$(awk "/^cpu /{t=\$2+\$3+\$4+\$5+\$6+\$7+\$8; i=\$5+\$6; if(t>0) printf \"%.1f\", (t-i)*100/t; else print \"0\"}" /proc/stat); ram=$(awk "/MemTotal/{t=\$2}/MemAvailable/{a=\$2}END{if(t>0) printf \"%.1f/%.1f\", (t-a)/1048576, t/1048576; else print \"0/0\"}" /proc/meminfo); procs=$(ps -eo comm= 2>/dev/null | grep -E "^(python|torch|train|ollama|llama)" | sort -u | head -n4 | paste -sd, -); echo "GPU=${gu:-0}|VRAM_GB=${vu:-0}|VRAM_TOT_GB=${vt:-0}|CPU=${cpu:-0}|RAM=${ram:-0/0}|PROCS=${procs}"'"#

    private func probeHost(cfg: RemoteGPUConfig) -> DesktopStatus {
        let nowEpoch = Int(Date().timeIntervalSince1970)
        let host = cfg.sshHost.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isValidSSHHost(host) else {
            return offlineStatus(cfg: cfg, epoch: nowEpoch)
        }
        let env = NativeProbeHelpers.guiSafeEnvironment()

        // 1. Try Linux NVIDIA (nvidia-smi + /proc) first
        let (linuxCode, linuxOut) = NativeProbeHelpers.runProcessSync(
            executable: "/usr/bin/ssh",
            arguments: ["-o", "BatchMode=yes", "-o", "ConnectTimeout=8", "--", host, Self.linuxProbeScript],
            environment: env,
            timeout: 15.0
        )
        if linuxCode == 0, let status = parseProbeOutput(linuxOut, cfg: cfg, nowEpoch: nowEpoch) {
            return status
        }

        // 2. Fallback to Windows PowerShell probe
        let (winCode, winOut) = NativeProbeHelpers.runProcessSync(
            executable: "/usr/bin/ssh",
            arguments: [
                "-o", "BatchMode=yes",
                "-o", "ConnectTimeout=8",
                "--",
                host,
                "powershell -NoProfile -EncodedCommand \(encodedCommand)"
            ],
            environment: env,
            timeout: 20.0
        )
        if winCode == 0, let status = parseProbeOutput(winOut, cfg: cfg, nowEpoch: nowEpoch) {
            return status
        }
        return offlineStatus(cfg: cfg, epoch: nowEpoch)
    }

    private func parseProbeOutput(_ stdout: Data, cfg: RemoteGPUConfig, nowEpoch: Int) -> DesktopStatus? {
        guard !stdout.isEmpty,
              let text = String(data: stdout, encoding: .utf8),
              let line = text.split(separator: "\n").reversed().first(where: { $0.contains("GPU=") && $0.contains("VRAM_GB=") }) else {
            return nil
        }

        var kv: [String: String] = [:]
        for part in line.split(separator: "|") {
            let pieces = part.split(separator: "=", maxSplits: 1)
            if pieces.count == 2 {
                kv[pieces[0].trimmingCharacters(in: .whitespaces)] = pieces[1].trimmingCharacters(in: .whitespaces)
            }
        }

        let gpuPct = (min(100.0, max(0.0, Double(kv["GPU"] ?? "0") ?? 0.0)) * 10.0).rounded() / 10.0
        let vramGb = (max(0.0, Double(kv["VRAM_GB"] ?? "0") ?? 0.0) * 100.0).rounded() / 100.0
        let reportedVramTot = Double(kv["VRAM_TOT_GB"] ?? "0") ?? 0.0
        let vramTot = reportedVramTot > 0.5 ? (reportedVramTot * 10.0).rounded() / 10.0 : cfg.vramTotalGb
        let cpuPct = (min(100.0, max(0.0, Double(kv["CPU"] ?? "0") ?? 0.0)) * 10.0).rounded() / 10.0
        let ramParts = (kv["RAM"] ?? "0/\(Int(cfg.ramTotalGb))").split(separator: "/")
        let ramUsed = ((Double(ramParts.first ?? "0") ?? 0.0) * 10.0).rounded() / 10.0
        let ramTot = ramParts.count > 1 ? (((Double(ramParts[1]) ?? cfg.ramTotalGb) * 10.0).rounded() / 10.0) : cfg.ramTotalGb

        var procs: [String] = []
        for rawProc in (kv["PROCS"] ?? "").split(separator: ",") {
            let ps = rawProc.trimmingCharacters(in: .whitespacesAndNewlines)
            if !ps.isEmpty {
                procs.append(ps.lowercased().contains("vmmem") ? "WSL2 Container" : ps)
            }
        }

        let label: String
        if gpuPct >= 60.0 {
            label = L10n.t("高负载运算中", "Heavy Load")
        } else if gpuPct >= 8.0 || vramGb >= 2.0 || procs.contains(where: { $0 != "WSL2 Container" }) {
            label = L10n.t("算力运行中", "Active Compute")
        } else {
            label = L10n.t("在线待机中", "Online Idle")
        }

        return DesktopStatus(
            name: cfg.name,
            gpuName: cfg.gpuName,
            cpuName: cfg.cpuName,
            online: true,
            gpuUtilPct: gpuPct,
            vramUsedGb: vramGb,
            vramTotalGb: vramTot,
            cpuUtilPct: cpuPct,
            ramUsedGb: ramUsed,
            ramTotalGb: ramTot,
            workloadLabel: label,
            activeProcesses: procs,
            updatedEpoch: nowEpoch
        )
    }
}
