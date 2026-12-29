import Foundation
import SQLite3

/// Safe, zero-write SQLite helper eliminating TOCTOU WAL races, shared-temp-dir staging
/// collisions, and silent SQLITE_BUSY/schema failures across all harness adapters.
public enum SQLiteReadOnlyHelper {
    public enum OpenError: Error, Sendable, CustomStringConvertible {
        case fileNotFound(String)
        case openFailed(code: Int32, message: String)
        case stagingFailed(String)

        public var description: String {
            switch self {
            case .fileNotFound(let p): return "SQLite DB not found: \(p)"
            case .openFailed(let c, let m): return "SQLite open failed (\(c)): \(m)"
            case .stagingFailed(let m): return "SQLite staging failed: \(m)"
            }
        }
    }

    public enum StepError: Error, Sendable, CustomStringConvertible {
        case busyOrLocked(Int32)
        case failed(code: Int32, message: String)

        public var description: String {
            switch self {
            case .busyOrLocked(let c): return "SQLite busy/locked (\(c))"
            case .failed(let c, let m): return "SQLite step failed (\(c)): \(m)"
            }
        }
    }

    public final class Connection {
        public let pointer: OpaquePointer
        private let cleanupDir: URL?

        init(pointer: OpaquePointer, cleanupDir: URL?) {
            self.pointer = pointer
            self.cleanupDir = cleanupDir
        }

        deinit {
            sqlite3_close(pointer)
            if let dir = cleanupDir {
                try? FileManager.default.removeItem(at: dir)
            }
        }

        /// Returns the set of column names present on `table` (lowercased), or empty if table is missing.
        public func tableColumns(for table: String) -> Set<String> {
            let safeTable = table.replacingOccurrences(of: "\"", with: "\"\"")
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(pointer, "PRAGMA table_info(\"\(safeTable)\");", -1, &stmt, nil) == SQLITE_OK,
                  let stmt else {
                return []
            }
            defer { sqlite3_finalize(stmt) }
            var cols = Set<String>()
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let cStr = sqlite3_column_text(stmt, 1) {
                    cols.insert(String(cString: cStr).lowercased())
                }
            }
            return cols
        }

        /// Returns true if a table exists in sqlite_master.
        public func tableExists(_ table: String) -> Bool {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(pointer, "SELECT 1 FROM sqlite_master WHERE type='table' AND name=? LIMIT 1;", -1, &stmt, nil) == SQLITE_OK,
                  let stmt else {
                return false
            }
            defer { sqlite3_finalize(stmt) }
            _ = table.withCString { cStr in
                sqlite3_bind_text(stmt, 1, cStr, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            }
            return sqlite3_step(stmt) == SQLITE_ROW
        }
    }

    /// Opens a SQLite DB strictly read-only without risking TOCTOU `immutable=1` reads against live writers.
    /// When a `-wal` file exists without `-shm` (unrecovered WAL), stages an isolated per-call temp copy
    /// that is cleaned up automatically when the returned `Connection` deinitializes.
    public static func open(at path: String, busyTimeoutMs: Int32 = 1000) -> Result<Connection, OpenError> {
        let fm = FileManager.default
        guard fm.fileExists(atPath: path) else {
            return .failure(.fileNotFound(path))
        }

        let walPath = path + "-wal"
        let shmPath = path + "-shm"
        let hasWAL = fm.fileExists(atPath: walPath)
        let walSize = hasWAL ? (((try? fm.attributesOfItem(atPath: walPath)[.size]) as? NSNumber)?.int64Value ?? 0) : 0
        let hasSHM = fm.fileExists(atPath: shmPath)
        let isWALHeader = isWALModeDatabase(atPath: path)

        // When a WAL-mode database is cleanly closed (no `-shm` and no non-empty `-wal`),
        // open it directly with `immutable=1` to avoid copying multi-hundred-MB DBs on every poll.
        // Only stage a temp copy when a non-empty unrecovered `-wal` exists without `-shm`.
        var stagedDir: URL?
        var openPath = path
        var useImmutable = false
        if (hasWAL || isWALHeader) && !hasSHM {
            if walSize > 0 {
                let uniqueDir = fm.temporaryDirectory
                    .appendingPathComponent("way-island-sqlite-\(UUID().uuidString)", isDirectory: true)
                do {
                    try fm.createDirectory(at: uniqueDir, withIntermediateDirectories: true)
                    let dstDB = uniqueDir.appendingPathComponent("db.sqlite")
                    let dstWAL = uniqueDir.appendingPathComponent("db.sqlite-wal")
                    try fm.copyItem(atPath: path, toPath: dstDB.path)
                    try fm.copyItem(atPath: walPath, toPath: dstWAL.path)
                    stagedDir = uniqueDir
                    openPath = dstDB.path
                } catch {
                    try? fm.removeItem(at: uniqueDir)
                    return .failure(.stagingFailed(error.localizedDescription))
                }
            } else {
                useImmutable = true
            }
        }

        var db: OpaquePointer?
        let uri: String
        let flags: Int32
        if stagedDir != nil {
            flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX
            uri = fileURI(for: openPath, mode: "rw")
        } else if useImmutable {
            flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX
            uri = fileURI(for: openPath, mode: "ro") + "&immutable=1"
        } else {
            flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX
            uri = fileURI(for: openPath, mode: "ro")
        }
        let rc = sqlite3_open_v2(uri, &db, flags, nil)
        guard rc == SQLITE_OK, let opened = db else {
            let msg = db.map { String(cString: sqlite3_errmsg($0)) } ?? "unknown"
            if let db { sqlite3_close(db) }
            if let stagedDir { try? fm.removeItem(at: stagedDir) }
            return .failure(.openFailed(code: rc, message: msg))
        }

        sqlite3_busy_timeout(opened, busyTimeoutMs)
        sqlite3_exec(opened, "PRAGMA query_only = ON;", nil, nil, nil)
        return .success(Connection(pointer: opened, cleanupDir: stagedDir))
    }

    private static func isWALModeDatabase(atPath path: String) -> Bool {
        guard let fh = FileHandle(forReadingAtPath: path) else { return false }
        defer { try? fh.close() }
        guard let header = try? fh.read(upToCount: 20), header.count >= 20 else { return false }
        let bytes = [UInt8](header)
        return bytes[18] == 2 || bytes[19] == 2
    }

    /// Steps a prepared statement, retrying briefly on SQLITE_BUSY / SQLITE_LOCKED
    /// and explicitly distinguishing busy/error codes from SQLITE_DONE.
    public static func stepWithRetry(
        _ stmt: OpaquePointer,
        db: OpaquePointer,
        maxRetries: Int = 3
    ) -> Result<Int32, StepError> {
        var attempt = 0
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_ROW || rc == SQLITE_DONE {
                return .success(rc)
            }
            if rc == SQLITE_BUSY || rc == SQLITE_LOCKED {
                attempt += 1
                if attempt <= maxRetries {
                    usleep(useconds_t(25_000 * attempt))
                    continue
                }
                return .failure(.busyOrLocked(rc))
            }
            let msg = String(cString: sqlite3_errmsg(db))
            return .failure(.failed(code: rc, message: msg))
        }
    }

    /// Discovers versioned Codex SQLite DB files (`state_N.sqlite`), preferring the highest version number.
    public static func discoverHighestVersionedSQLite(
        in directory: URL,
        prefix: String = "state_",
        fallback: String = "state_5.sqlite"
    ) -> URL? {
        let fm = FileManager.default
        let candidates = (try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isRegularFileKey])) ?? []
        var best: (version: Int, url: URL)?
        for url in candidates {
            let name = url.lastPathComponent
            guard name.hasPrefix(prefix), name.hasSuffix(".sqlite") else { continue }
            let numStr = name.dropFirst(prefix.count).dropLast(".sqlite".count)
            guard let ver = Int(numStr), ver > 0 else { continue }
            if best == nil || ver > best!.version {
                best = (ver, url)
            }
        }
        if let best { return directory.appendingPathComponent(best.url.lastPathComponent) }
        let fb = directory.appendingPathComponent(fallback)
        return fm.fileExists(atPath: fb.path) ? fb : nil
    }

    private static func fileURI(for path: String, mode: String = "ro") -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "?#%&+")
        let encoded = path.addingPercentEncoding(withAllowedCharacters: allowed) ?? path
        return "file://\(encoded)?mode=\(mode)"
    }
}
