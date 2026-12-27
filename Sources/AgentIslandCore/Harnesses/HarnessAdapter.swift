import Foundation
import SQLite3

public struct RawHarnessProject: Sendable {
    public let source: HarnessKind
    public let rawProjectId: String
    public let name: String
    public let workspacePath: String
    public let conversations: [ConversationItem]

    public init(
        source: HarnessKind,
        rawProjectId: String,
        name: String,
        workspacePath: String,
        conversations: [ConversationItem]
    ) {
        self.source = source
        self.rawProjectId = rawProjectId
        self.name = name
        self.workspacePath = workspacePath
        self.conversations = conversations
    }
}

public struct HarnessCollectionResult: Sendable {
    public let projects: [RawHarnessProject]
    public let error: String?

    public init(projects: [RawHarnessProject], error: String? = nil) {
        self.projects = projects
        self.error = error
    }
}

public struct HarnessJumpAction: Sendable {
    public let bundleIdentifiers: [String]
    public let appPaths: [String]
    public let workspacePath: String?
    public let copyText: String?
    public let toastMessage: String
    public let useAntigravityAX: Bool

    public init(
        bundleIdentifiers: [String] = [],
        appPaths: [String] = [],
        workspacePath: String? = nil,
        copyText: String? = nil,
        toastMessage: String,
        useAntigravityAX: Bool = false
    ) {
        self.bundleIdentifiers = bundleIdentifiers
        self.appPaths = appPaths
        self.workspacePath = workspacePath
        self.copyText = copyText
        self.toastMessage = toastMessage
        self.useAntigravityAX = useAntigravityAX
    }
}

public protocol HarnessAdapter: Sendable {
    var kind: HarnessKind { get }
    func isInstalled() -> Bool
    func watchDirectories() -> [URL]
    func collectConversations(maxPerProject: Int, isHUDExpanded: Bool) -> HarnessCollectionResult
    func probeQuota(force: Bool) -> HarnessQuotaSlot
    func clearCaches()
    func jumpAction(for conversation: ConversationItem, worker: WorkerItem?, project: ProjectItem) -> HarnessJumpAction
}

public enum WorkspaceNormalizer {
    public static func normalizePath(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("file://") {
            if let url = URL(string: s), url.isFileURL {
                s = url.path
            } else {
                s = String(s.dropFirst("file://".count)).removingPercentEncoding ?? s
            }
        }
        guard !s.isEmpty else { return "" }
        if s == "~" {
            s = FileManager.default.homeDirectoryForCurrentUser.path
        } else if s.hasPrefix("~/") {
            s = FileManager.default.homeDirectoryForCurrentUser.path + String(s.dropFirst(1))
        }
        let expanded = (s as NSString).standardizingPath
        if expanded.count > 1 && expanded.hasSuffix("/") {
            return String(expanded.dropLast())
        }
        return expanded
    }

    public static func mergeKey(workspacePath: String, fallbackName: String, fallbackId: String) -> String {
        let norm = normalizePath(workspacePath)
        if !norm.isEmpty && norm != "/" {
            return norm.lowercased()
        }
        let name = fallbackName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !name.isEmpty && name != "未分类对话" && name != "outside-of-project" {
            return "name:\(name)"
        }
        return "id:\(fallbackId)"
    }

    public static func displayName(for workspacePath: String, fallback: String) -> String {
        let norm = normalizePath(workspacePath)
        if !norm.isEmpty && norm != "/" {
            let last = URL(fileURLWithPath: norm).lastPathComponent
            if !last.isEmpty && last != "/" {
                return last
            }
        }
        let trimmed = fallback.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Unassigned" : trimmed
    }

    public static func shortenHome(_ path: String) -> String {
        let norm = normalizePath(path)
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if norm == home { return "~" }
        if norm.hasPrefix(home + "/") {
            return "~" + norm.dropFirst(home.count)
        }
        return norm
    }
}

public enum TailFileReader {
    /// Reads up to `maxBytes` from the end of a file without loading large logs into memory.
    public static func readTailLines(at url: URL, maxBytes: Int = 96 * 1024) -> [String] {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? fh.close() }
        let fileSize = (try? fh.seekToEnd()) ?? 0
        guard fileSize > 0 else { return [] }
        let start = fileSize > UInt64(maxBytes) ? fileSize - UInt64(maxBytes) : 0
        do {
            try fh.seek(toOffset: start)
            let data = try fh.readToEnd() ?? Data()
            guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
                return []
            }
            var lines = text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
            if start > 0 && lines.count > 1 {
                lines.removeFirst() // drop partial leading line
            }
            return lines
        } catch {
            return []
        }
    }

    public static func readHeadLines(at url: URL, maxBytes: Int = 24 * 1024, maxLines: Int = 20) -> [String] {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? fh.close() }
        guard let data = try? fh.read(upToCount: maxBytes), !data.isEmpty,
              let text = String(data: data, encoding: .utf8) else {
            return []
        }
        return text.split(separator: "\n", omittingEmptySubsequences: true)
            .prefix(maxLines)
            .map(String.init)
    }

    public static func fileStamp(at url: URL) -> (mtimeNs: Int64, size: Int64)? {
        var st = stat()
        guard stat(url.path, &st) == 0 else { return nil }
        let ns = Int64(st.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(st.st_mtimespec.tv_nsec)
        return (ns, Int64(st.st_size))
    }

    public static func mtimeEpoch(at url: URL) -> Int {
        var st = stat()
        guard stat(url.path, &st) == 0 else { return 0 }
        return Int(st.st_mtimespec.tv_sec)
    }
}

public enum SQLiteReadOnly {
    private static let strictURIPathAllowed: CharacterSet = {
        var set = CharacterSet.urlPathAllowed
        set.remove(charactersIn: "?#;")
        return set
    }()

    public static func open(path: String, busyTimeoutMs: Int32 = 1000) -> OpaquePointer? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: path) else { return nil }

        let isWAL = isWALModeDatabase(atPath: path)
        let hasShm = fm.fileExists(atPath: path + "-shm")

        let targetPath: String
        var cleanupDir: URL?
        if isWAL && !hasShm {
            // Closed or unrecovered WAL without -shm: stage an isolated temp copy so concurrent threads
            // never collide, source directories stay untouched, and SQLITE_CANTOPEN (14) never occurs.
            guard let staged = stageWALCopy(sourcePath: path) else { return nil }
            targetPath = staged.dbPath
            cleanupDir = staged.dir
        } else {
            // Non-WAL DB or WAL DB opened normally without TOCTOU immutable=1 race against live writers.
            targetPath = path
        }

        var db: OpaquePointer?
        let uriPath = targetPath.addingPercentEncoding(withAllowedCharacters: strictURIPathAllowed) ?? targetPath
        let uri: String
        let flags: Int32
        if cleanupDir != nil {
            // Private temp snapshot: open RW inside our isolated cache dir so SQLite can create its local -shm
            // and read both checkpointed and unrecovered WAL pages cleanly, then immediately lock PRAGMA query_only=ON.
            uri = "file:\(uriPath)?mode=rw"
            flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX
        } else {
            uri = "file:\(uriPath)?mode=ro"
            flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX
        }
        let rc = sqlite3_open_v2(uri, &db, flags, nil)
        guard rc == SQLITE_OK, let handle = db else {
            if let db { sqlite3_close(db) }
            if let cleanupDir { try? fm.removeItem(at: cleanupDir) }
            return nil
        }
        sqlite3_busy_timeout(handle, busyTimeoutMs)
        sqlite3_exec(handle, "PRAGMA query_only = ON;", nil, nil, nil)
        if let cleanupDir {
            // Best-effort cleanup of stale temp snapshots is handled when staging runs; remove after handle closes.
            _ = cleanupDir
        }
        return handle
    }

    private static func isWALModeDatabase(atPath path: String) -> Bool {
        guard let fh = FileHandle(forReadingAtPath: path) else { return false }
        defer { try? fh.close() }
        guard let header = try? fh.read(upToCount: 20), header.count >= 20 else { return false }
        let bytes = [UInt8](header)
        return bytes[18] == 2 || bytes[19] == 2
    }

    private static func stageWALCopy(sourcePath: String) -> (dbPath: String, dir: URL)? {
        let fm = FileManager.default
        let rootDir = AppConstants.cacheDir.appendingPathComponent("ro_sqlite", isDirectory: true)
        // Prune any previous staged snapshots older than 120 seconds.
        if let existing = try? fm.contentsOfDirectory(at: rootDir, includingPropertiesForKeys: [.contentModificationDateKey]) {
            let cutoff = Date().addingTimeInterval(-120)
            for url in existing {
                if let mdate = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
                   mdate < cutoff {
                    try? fm.removeItem(at: url)
                }
            }
        }
        let stageDir = rootDir.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try fm.createDirectory(at: stageDir, withIntermediateDirectories: true)
            let dstDB = stageDir.appendingPathComponent("db.sqlite")
            let dstWal = stageDir.appendingPathComponent("db.sqlite-wal")
            try fm.copyItem(atPath: sourcePath, toPath: dstDB.path)
            let srcWal = sourcePath + "-wal"
            if fm.fileExists(atPath: srcWal) {
                try fm.copyItem(atPath: srcWal, toPath: dstWal.path)
            }
            return (dstDB.path, stageDir)
        } catch {
            try? fm.removeItem(at: stageDir)
            return nil
        }
    }

    private static func stablePathHash(_ s: String) -> String {
        var h: UInt64 = 14695981039346656037
        for b in s.utf8 {
            h ^= UInt64(b)
            h &*= 1099511628211
        }
        return String(format: "%016llx", h)
    }

    public static func columnText(_ stmt: OpaquePointer?, _ index: Int32) -> String {
        guard let c = sqlite3_column_text(stmt, index) else { return "" }
        return String(cString: c)
    }

    public static func columnInt64(_ stmt: OpaquePointer?, _ index: Int32) -> Int64 {
        sqlite3_column_int64(stmt, index)
    }

    public static func columnOptionalInt64(_ stmt: OpaquePointer?, _ index: Int32) -> Int64? {
        guard sqlite3_column_type(stmt, index) != SQLITE_NULL else { return nil }
        return sqlite3_column_int64(stmt, index)
    }
}

public enum HarnessTextHelpers {
    public static func compactTitle(_ raw: String, fallback: String, maxLen: Int = 44) -> String {
        let cleaned = raw
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty { return fallback }
        if cleaned.count > maxLen {
            return String(cleaned.prefix(max(1, maxLen - 1))) + "…"
        }
        return cleaned
    }

    public static func formatResetCountdown(epoch: Int?) -> String {
        guard let epoch, epoch > 0 else { return "" }
        let diff = epoch - Int(Date().timeIntervalSince1970)
        if diff <= 0 { return L10n.t("即将重置", "Resets soon") }
        let days = diff / 86400
        let hours = (diff % 86400) / 3600
        let mins = (diff % 3600) / 60
        if days > 0 { return L10n.t("\(days)d\(hours)h 后重置", "\(days)d \(hours)h") }
        if hours > 0 { return L10n.t("\(hours)h\(mins)m 后重置", "\(hours)h \(mins)m") }
        return L10n.t("\(max(1, mins))m 后重置", "\(max(1, mins))m")
    }

    public static func alertLevel(usedPct: Double) -> String {
        if usedPct >= 85.0 { return "danger" }
        if usedPct >= 70.0 { return "warn" }
        return "ok"
    }

    public static func humanizeModel(_ raw: String) -> String {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return "Unknown" }
        return s.replacingOccurrences(of: "models/", with: "")
    }
}
