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
    public let openWorkspaceInApp: Bool
    public let cliProcessHint: String?
    public let cliSessionId: String?

    public init(
        bundleIdentifiers: [String] = [],
        appPaths: [String] = [],
        workspacePath: String? = nil,
        copyText: String? = nil,
        toastMessage: String,
        useAntigravityAX: Bool = false,
        openWorkspaceInApp: Bool = false,
        cliProcessHint: String? = nil,
        cliSessionId: String? = nil
    ) {
        self.bundleIdentifiers = bundleIdentifiers
        self.appPaths = appPaths
        self.workspacePath = workspacePath
        self.copyText = copyText
        self.toastMessage = toastMessage
        self.useAntigravityAX = useAntigravityAX
        self.openWorkspaceInApp = openWorkspaceInApp
        self.cliProcessHint = cliProcessHint
        self.cliSessionId = cliSessionId
    }
}

/// Pure, unit-testable read-only matcher for locating live terminal TTYs running CLI coding agents.
public enum TerminalProcessMatcher {
    public struct ProcessEntry: Sendable {
        public let pid: Int32
        public let tty: String
        public let args: String

        public init(pid: Int32, tty: String, args: String) {
            self.pid = pid
            self.tty = tty
            self.args = args
        }
    }

    public static func isSafeTTYDevice(_ tty: String) -> Bool {
        guard tty.hasPrefix("/dev/ttys") else { return false }
        let suffix = tty.dropFirst("/dev/ttys".count)
        return !suffix.isEmpty && suffix.allSatisfy { $0.isASCII && $0.isNumber }
    }

    public static func normalizeTTY(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "??", trimmed != "?" else { return nil }
        let full = trimmed.hasPrefix("/dev/") ? trimmed : "/dev/\(trimmed)"
        return isSafeTTYDevice(full) ? full : nil
    }

    /// Parses `ps -eo pid,tty,args` lines and keeps only interactive TTY entries whose executable matches `processHint`.
    public static func parseProcesses(psOutput: String, processHint: String) -> [ProcessEntry] {
        let hint = processHint.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !hint.isEmpty else { return [] }
        var results: [ProcessEntry] = []
        for rawLine in psOutput.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            let parts = line.split(maxSplits: 2, omittingEmptySubsequences: true, whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count >= 3, let pid = Int32(parts[0]), pid > 0 else { continue }
            guard let tty = normalizeTTY(String(parts[1])) else { continue }
            let args = String(parts[2])
            if commandMatchesHint(args: args, hint: hint) {
                results.append(ProcessEntry(pid: pid, tty: tty, args: args))
            }
        }
        return results
    }

    private static func commandMatchesHint(args: String, hint: String) -> Bool {
        let tokens = args.split(maxSplits: 2, omittingEmptySubsequences: true, whereSeparator: { $0 == " " || $0 == "\t" })
        guard let first = tokens.first else { return false }
        let exeBase = URL(fileURLWithPath: String(first)).lastPathComponent.lowercased()
        if exeBase == hint { return true }
        // Handle node/python wrappers such as "node /opt/homebrew/bin/codex ..."
        if (exeBase == "node" || exeBase == "bun" || exeBase == "python3" || exeBase == "python"), tokens.count >= 2 {
            let scriptBase = URL(fileURLWithPath: String(tokens[1])).lastPathComponent.lowercased()
            if scriptBase == hint || scriptBase == "\(hint).js" || scriptBase == "\(hint).mjs" {
                return true
            }
        }
        return false
    }

    /// Parses `lsof -a -p ... -d cwd -Fn` output into `[pid: normalizedCwd]`.
    public static func parseLsofCwds(_ lsofOutput: String) -> [Int32: String] {
        var result: [Int32: String] = [:]
        var currentPid: Int32?
        for line in lsofOutput.split(whereSeparator: \.isNewline) {
            guard let prefix = line.first else { continue }
            let rest = String(line.dropFirst())
            if prefix == "p" {
                currentPid = Int32(rest)
            } else if prefix == "n", let pid = currentPid, !rest.isEmpty {
                result[pid] = WorkspaceNormalizer.normalizePath(rest)
            }
        }
        return result
    }

    /// Parses a macOS `sysctl([CTL_KERN, KERN_PROCARGS2, pid])` buffer into exact NUL-delimited `argv` elements.
    /// Preserves empty arguments, spaces in paths, and literal quotes with zero shell-flattening loss.
    public static func parseProcArgs2(_ data: Data) -> [String]? {
        guard data.count >= MemoryLayout<Int32>.size else { return nil }
        return data.withUnsafeBytes { rawBuf -> [String]? in
            let argc = Int(rawBuf.loadUnaligned(as: Int32.self))
            guard argc >= 1 && argc <= 4096 else { return nil }

            let bytes = rawBuf.bindMemory(to: UInt8.self)
            var idx = MemoryLayout<Int32>.size

            // Skip exec_path through its terminating NUL.
            while idx < bytes.count && bytes[idx] != 0 {
                idx += 1
            }
            guard idx < bytes.count else { return nil }

            // Skip NUL padding between exec_path and argv[0].
            while idx < bytes.count && bytes[idx] == 0 {
                idx += 1
            }
            guard idx < bytes.count else { return nil }

            var argv: [String] = []
            argv.reserveCapacity(argc)
            for _ in 0..<argc {
                let start = idx
                while idx < bytes.count && bytes[idx] != 0 {
                    idx += 1
                }
                guard idx < bytes.count else { return nil }
                let slice = UnsafeRawBufferPointer(rebasing: rawBuf[start..<idx])
                argv.append(String(decoding: slice.bindMemory(to: UInt8.self), as: UTF8.self))
                idx += 1 // advance past the single terminating NUL (preserves empty argv entries)
            }
            return argv.count == argc ? argv : nil
        }
    }

    private static func globalValueFlags(for processHint: String) -> Set<String> {
        switch processHint.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "codex":
            return [
                "-C", "-c", "-m", "-p", "-s", "-a", "-i",
                "--cd", "--model", "--config", "--profile", "--sandbox",
                "--ask-for-approval", "--add-dir", "--image", "--local-provider",
                "--remote", "--remote-auth-token-env", "--env",
                "--color", "--output-schema", "--output-last-message",
                "--enable", "--disable",
            ]
        case "claude":
            // Note: `-c` (--continue) and `-p` (--print) are BOOLEAN flags in Claude Code.
            return [
                "-n", "--name", "--teammate-mode", "--sdk-url",
                "--model", "--effort", "--permission-mode",
                "--allowedTools", "--allowed-tools", "--disallowedTools", "--disallowed-tools",
                "--append-system-prompt", "--append-system-prompt-file",
                "--system-prompt", "--system-prompt-file",
                "--max-turns", "--max-budget-usd", "--output-format", "--input-format",
                "--mcp-config", "--settings", "--setting-sources", "--add-dir",
                "--agent", "--agents", "--betas", "--fallback-model", "--file",
                "--from-pr", "--json-schema", "--plugin-dir", "--tools", "--debug-file",
            ]
        default:
            return [
                "-m", "--model", "--cwd", "--dir", "--working-directory",
                "--config", "--profile", "--add-dir", "--output-format",
            ]
        }
    }

    private static func variadicValueFlags(for processHint: String) -> Set<String> {
        switch processHint.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "claude":
            return [
                "--add-dir", "--tools", "--allowedTools", "--allowed-tools",
                "--disallowedTools", "--disallowed-tools", "--betas", "--file",
                "--plugin-dir", "--mcp-config", "--setting-sources",
            ]
        case "codex":
            return ["-i", "--image"]
        default:
            return []
        }
    }

    /// Extracts the single explicit session ID from an exact `argv` array before any positional prompt text.
    public static func explicitSessionId(in argv: [String], processHint: String) -> String? {
        guard !argv.isEmpty else { return nil }

        let exeBase = URL(fileURLWithPath: argv[0]).lastPathComponent.lowercased()
        let isWrapper = (exeBase == "node" || exeBase == "bun" || exeBase == "python3" || exeBase == "python")
        let startIndex = (isWrapper && argv.count >= 2) ? 2 : 1

        var hint = processHint.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if hint.isEmpty {
            hint = isWrapper && argv.count >= 2
                ? URL(fileURLWithPath: argv[1]).deletingPathExtension().lastPathComponent.lowercased()
                : exeBase
        }

        let eqPrefixes = ["--resume=", "--conversation=", "--session-id=", "-r="]
        let sessionValueFlags: Set<String> = ["--resume", "--conversation", "--session-id", "-r"]
        let valueFlags = globalValueFlags(for: hint)
        let variadicFlags = variadicValueFlags(for: hint)

        var i = startIndex
        while i < argv.count {
            let tok = argv[i]
            if tok == "--" { return nil }
            let lower = tok.lowercased()

            for prefix in eqPrefixes where lower.hasPrefix(prefix) {
                let value = String(tok.dropFirst(prefix.count))
                return (value.count >= 6 && !value.hasPrefix("-")) ? value : nil
            }

            if sessionValueFlags.contains(lower) {
                if i + 1 < argv.count {
                    let next = argv[i + 1]
                    if next.count >= 6 && !next.hasPrefix("-") {
                        return next
                    }
                }
                i += 1
                continue
            }

            if tok.hasPrefix("-") {
                if variadicFlags.contains(tok) {
                    i += 1
                    while i < argv.count && !argv[i].hasPrefix("-") {
                        if hint == "codex" && argv[i].lowercased() == "resume" { break }
                        i += 1
                    }
                } else if valueFlags.contains(tok) && i + 1 < argv.count && !argv[i + 1].hasPrefix("-") {
                    i += 2
                } else {
                    i += 1
                }
                continue
            }

            // First non-flag positional reached.
            if hint == "codex" && lower == "resume" {
                var j = i + 1
                while j < argv.count {
                    let subTok = argv[j]
                    if subTok == "--" { return nil }
                    if subTok.hasPrefix("-") {
                        if valueFlags.contains(subTok) && j + 1 < argv.count && !argv[j + 1].hasPrefix("-") {
                            j += 2
                        } else {
                            j += 1
                        }
                        continue
                    }
                    return subTok.count >= 6 ? subTok : nil
                }
                return nil
            }

            // Non-`resume` positional (prompt text or another subcommand): never scan past it.
            return nil
        }
        return nil
    }

    private static func tokenizeArgs(_ args: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var quote: Character?
        var escaped = false

        for ch in args {
            if escaped {
                current.append(ch)
                escaped = false
                continue
            }
            if ch == "\\" && quote != "'" {
                escaped = true
                continue
            }
            if let q = quote {
                if ch == q {
                    quote = nil
                } else {
                    current.append(ch)
                }
                continue
            }
            if ch == "\"" || ch == "'" {
                quote = ch
                continue
            }
            if ch == " " || ch == "\t" {
                if !current.isEmpty {
                    tokens.append(current)
                    current = ""
                }
                continue
            }
            current.append(ch)
        }
        if escaped { current.append("\\") }
        if !current.isEmpty { tokens.append(current) }
        return tokens
    }

    /// Convenience string wrapper for unit tests and fallbacks when exact `KERN_PROCARGS2` argv is unavailable.
    public static func explicitSessionIds(in args: String, processHint: String = "") -> [String] {
        let tokens = tokenizeArgs(args)
        guard let sid = explicitSessionId(in: tokens, processHint: processHint) else { return [] }
        return [sid]
    }

    public enum TerminalMatchResolution: Equatable, Sendable {
        case exactSession([String])
        case uniqueDirectory(String)
        case ambiguousDirectory([String])
        case none
    }

    private static func classifyMatches(
        psOutput: String,
        lsofOutput: String,
        processHint: String,
        workspacePath: String?,
        sessionId: String?,
        argvByPid: [Int32: [String]] = [:]
    ) -> (exactSession: [String], exactDir: [String], childDir: [String]) {
        let entries = parseProcesses(psOutput: psOutput, processHint: processHint)
        guard !entries.isEmpty else { return ([], [], []) }
        let sid = (sessionId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let sidLower = sid.lowercased()
        let hasTargetSession = sid.count >= 6
        let normWS = workspacePath.map { WorkspaceNormalizer.normalizePath($0) } ?? ""
        let cwds = parseLsofCwds(lsofOutput)

        var exactSessionMatches: [String] = []
        var exactDirMatches: [String] = []
        var childDirMatches: [String] = []

        for entry in entries {
            if hasTargetSession {
                let explicitId = argvByPid[entry.pid]
                    .map { explicitSessionId(in: $0, processHint: processHint) }
                    ?? explicitSessionId(in: tokenizeArgs(entry.args), processHint: processHint)
                if let explicitId {
                    if explicitId.lowercased() == sidLower {
                        if !exactSessionMatches.contains(entry.tty) {
                            exactSessionMatches.append(entry.tty)
                        }
                    }
                    // Process explicitly targets a session ID (matched or mismatched); never fall back to cwd.
                    continue
                }
            }
            if !normWS.isEmpty, let cwd = cwds[entry.pid] {
                if cwd == normWS {
                    if !exactDirMatches.contains(entry.tty) {
                        exactDirMatches.append(entry.tty)
                    }
                } else if cwd.hasPrefix(normWS + "/") {
                    if !childDirMatches.contains(entry.tty) {
                        childDirMatches.append(entry.tty)
                    }
                }
            }
        }
        return (exactSessionMatches, exactDirMatches, childDirMatches)
    }

    /// Distinguishes exact session-ID hits, a single unique directory match, ambiguous multi-tab directory matches, and no hit.
    public static func resolveMatchingTTYs(
        psOutput: String,
        lsofOutput: String,
        processHint: String,
        workspacePath: String?,
        sessionId: String?,
        argvByPid: [Int32: [String]] = [:]
    ) -> TerminalMatchResolution {
        let grouped = classifyMatches(
            psOutput: psOutput,
            lsofOutput: lsofOutput,
            processHint: processHint,
            workspacePath: workspacePath,
            sessionId: sessionId,
            argvByPid: argvByPid
        )
        if !grouped.exactSession.isEmpty {
            return .exactSession(grouped.exactSession)
        }
        if grouped.exactDir.count == 1 {
            return .uniqueDirectory(grouped.exactDir[0])
        }
        if grouped.exactDir.count > 1 {
            return .ambiguousDirectory(grouped.exactDir)
        }
        if grouped.childDir.count == 1 {
            return .uniqueDirectory(grouped.childDir[0])
        }
        if grouped.childDir.count > 1 {
            return .ambiguousDirectory(grouped.childDir)
        }
        return .none
    }

    /// Returns ranked safe `/dev/ttysNNN` devices matching `sessionId` (explicit session ID flag match) first, then `workspacePath` cwd.
    /// Processes explicitly bound to a *different* session ID are excluded from matching and cwd fallback so we never jump to the wrong session.
    /// When `argvByPid` provides exact kernel `KERN_PROCARGS2` argv arrays, those are always preferred over flattened `ps` strings.
    public static func parseMatchingTTYs(
        psOutput: String,
        lsofOutput: String,
        processHint: String,
        workspacePath: String?,
        sessionId: String?,
        argvByPid: [Int32: [String]] = [:]
    ) -> [String] {
        let grouped = classifyMatches(
            psOutput: psOutput,
            lsofOutput: lsofOutput,
            processHint: processHint,
            workspacePath: workspacePath,
            sessionId: sessionId,
            argvByPid: argvByPid
        )
        var ordered: [String] = []
        for tty in (grouped.exactSession + grouped.exactDir + grouped.childDir) where !ordered.contains(tty) {
            ordered.append(tty)
        }
        return ordered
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
            guard !data.isEmpty else { return [] }
            let text = String(decoding: data, as: UTF8.self)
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
        guard let data = try? fh.read(upToCount: maxBytes), !data.isEmpty else {
            return []
        }
        let text = String(decoding: data, as: UTF8.self)
        var lines = text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        if data.count == maxBytes && !text.hasSuffix("\n") && lines.count > 1 {
            lines.removeLast() // drop truncated trailing line
        }
        return Array(lines.prefix(maxLines))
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

    private static let cleanupLock = NSLock()
    private static var cleanupDirsByHandle: [UInt: URL] = [:]

    public static func close(_ db: OpaquePointer?) {
        guard let db else { return }
        sqlite3_close(db)
        let key = UInt(bitPattern: db)
        cleanupLock.lock()
        let dir = cleanupDirsByHandle.removeValue(forKey: key)
        cleanupLock.unlock()
        if let dir {
            try? FileManager.default.removeItem(at: dir)
        }
    }

    public static func open(path: String, busyTimeoutMs: Int32 = 1000) -> OpaquePointer? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: path) else { return nil }

        let isWAL = isWALModeDatabase(atPath: path)
        let walPath = path + "-wal"
        let hasWal = fm.fileExists(atPath: walPath)
        let walSize = hasWal ? (((try? fm.attributesOfItem(atPath: walPath)[.size]) as? NSNumber)?.int64Value ?? 0) : 0
        let hasShm = fm.fileExists(atPath: path + "-shm")

        let targetPath: String
        var cleanupDir: URL?
        var useImmutable = false
        if isWAL && !hasShm {
            if walSize > 0 {
                // Unrecovered non-empty WAL without -shm: stage an isolated temp copy so concurrent threads
                // never collide, source directories stay untouched, and SQLITE_CANTOPEN (14) never occurs.
                guard let staged = stageWALCopy(sourcePath: path) else { return nil }
                targetPath = staged.dbPath
                cleanupDir = staged.dir
            } else {
                // Cleanly closed WAL DB with no pending WAL frames: open directly read-only immutable (zero copy).
                targetPath = path
                useImmutable = true
            }
        } else {
            // Non-WAL DB or live WAL DB with -shm.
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
        } else if useImmutable {
            uri = "file:\(uriPath)?mode=ro&immutable=1"
            flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX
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
            cleanupLock.lock()
            cleanupDirsByHandle[UInt(bitPattern: handle)] = cleanupDir
            cleanupLock.unlock()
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

    public static func formatResetCountdown(epoch: Int?, nowEpoch: Int = Int(Date().timeIntervalSince1970)) -> String {
        guard let epoch, epoch > 0 else { return "" }
        let diff = epoch - nowEpoch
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
