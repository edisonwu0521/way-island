import Foundation

/// Lightweight `(mtime, size)` signature used to skip re-reading unchanged files and SQLite DBs.
public struct FileMetaSignature: Equatable, Sendable {
    public let mtime: TimeInterval
    public let size: UInt64

    public init(mtime: TimeInterval, size: UInt64) {
        self.mtime = mtime
        self.size = size
    }

    public static func capture(atPath path: String) -> FileMetaSignature? {
        var st = stat()
        guard stat(path, &st) == 0 else { return nil }
        let secs = Double(st.st_mtimespec.tv_sec) + Double(st.st_mtimespec.tv_nsec) / 1_000_000_000.0
        return FileMetaSignature(mtime: secs, size: UInt64(max(0, st.st_size)))
    }
}

/// Thread-safe memoization cache keyed by file path + `(mtime, size)`.
public final class FileMemoCache<Value: Sendable>: @unchecked Sendable {
    private struct Entry {
        let signature: FileMetaSignature
        let value: Value
    }

    private let lock = NSLock()
    private let maxEntries: Int
    private var entries: [String: Entry] = [:]

    public init(maxEntries: Int = 256) {
        self.maxEntries = max(16, maxEntries)
    }

    public func get(path: String, signature: FileMetaSignature) -> Value? {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = entries[path], entry.signature == signature else { return nil }
        return entry.value
    }

    public func set(_ value: Value, forPath path: String, signature: FileMetaSignature) {
        lock.lock()
        defer { lock.unlock() }
        if entries.count >= maxEntries && entries[path] == nil {
            if let dropKey = entries.keys.first {
                entries.removeValue(forKey: dropKey)
            }
        }
        entries[path] = Entry(signature: signature, value: value)
    }

    public func removeAll() {
        lock.lock()
        entries.removeAll()
        lock.unlock()
    }
}

/// Shared bounded I/O and filtering helpers for harness adapters.
public enum HarnessPipeline {
    public static let defaultRecencyWindowSeconds: Int = 14 * 86400
    public static let defaultMaxFileBytes: Int = 256 * 1024
    public static let defaultMaxJSONBlobBytes: Int = 512 * 1024

    /// Reads up to `maxBytes` from a file without loading multi-MB logs into memory.
    public static func readBoundedData(atPath path: String, maxBytes: Int = defaultMaxFileBytes) -> Data? {
        guard let sig = FileMetaSignature.capture(atPath: path),
              sig.size > 0,
              sig.size <= UInt64(maxBytes) else {
            return nil
        }
        guard let fh = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? fh.close() }
        return try? fh.read(upToCount: maxBytes)
    }

    /// Reads at most `tailBytes` from the end of a potentially huge log file.
    public static func readTailData(atPath path: String, tailBytes: Int = 96 * 1024) -> Data? {
        guard let fh = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? fh.close() }
        let fileSize = (try? fh.seekToEnd()) ?? 0
        guard fileSize > 0 else { return nil }
        let offset = fileSize > UInt64(tailBytes) ? fileSize - UInt64(tailBytes) : 0
        try? fh.seek(toOffset: offset)
        return try? fh.read(upToCount: tailBytes)
    }

    /// Filters conversations by recency (always keeping running/unread/needs-input) and caps per-project count.
    public static func trimConversations(
        _ items: [ConversationItem],
        nowEpoch: Int,
        maxAgeSeconds: Int = defaultRecencyWindowSeconds,
        maxPerProject: Int = 8
    ) -> [ConversationItem] {
        let cutoff = nowEpoch - maxAgeSeconds
        let filtered = items.filter {
            $0.isRunning || $0.isUnread || $0.isWaitingInput || $0.updatedEpoch >= cutoff
        }
        let sorted = filtered.sorted { a, b in
            if a.isWaitingInput != b.isWaitingInput { return a.isWaitingInput }
            if a.isRunning != b.isRunning { return a.isRunning }
            if a.isUnread != b.isUnread { return a.isUnread }
            return a.updatedEpoch > b.updatedEpoch
        }
        return Array(sorted.prefix(maxPerProject))
    }

    /// Aggregates per-source non-fatal errors cleanly into one displayable summary string.
    public static func formatErrorSummary(_ errors: [HarnessKind: String]) -> String? {
        guard !errors.isEmpty else { return nil }
        return errors
            .sorted { $0.key.rawValue < $1.key.rawValue }
            .map { "\($0.key.shortCode): \($0.value)" }
            .joined(separator: " · ")
    }
}
