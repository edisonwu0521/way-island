import Foundation
import SQLite3
import XCTest
@testable import AgentIslandCore

final class CoreHardeningTests: XCTestCase {
    func testStrictSemVerComparison() {
        XCTAssertTrue(UpdateChecker.isNewerVersion("v1.0.1+build.42", than: "1.0.0"))
        XCTAssertTrue(UpdateChecker.isNewerVersion("1.0.0-beta.2", than: "1.0.0-beta.1"))
        XCTAssertTrue(UpdateChecker.isNewerVersion("1.0.0", than: "1.0.0-beta.9"))
        XCTAssertFalse(UpdateChecker.isNewerVersion("1.0.0+build.99", than: "1.0.0"))
        XCTAssertFalse(UpdateChecker.isNewerVersion("invalid-tag", than: "1.0.0"))
        XCTAssertFalse(UpdateChecker.isNewerVersion("1.a.0", than: "1.0.0"))
        XCTAssertNil(SemanticVersion.parse("not-semver"))
        XCTAssertNotNil(SemanticVersion.parse("v1.2.3-rc.1+sha.abc"))
    }

    func testLoopbackOnlyPlainHTTP() {
        XCTAssertTrue(AISecretaryProtocol.isAllowedEndpointURL(URL(string: "http://localhost:11434/v1/chat/completions")!))
        XCTAssertTrue(AISecretaryProtocol.isAllowedEndpointURL(URL(string: "http://127.0.0.1:11434/v1/chat/completions")!))
        XCTAssertTrue(AISecretaryProtocol.isAllowedEndpointURL(URL(string: "http://[::1]:11434/v1/chat/completions")!))
        XCTAssertTrue(AISecretaryProtocol.isAllowedEndpointURL(URL(string: "https://api.example.com/v1/chat/completions")!))
        // Private LAN cleartext HTTP must be rejected now.
        XCTAssertFalse(AISecretaryProtocol.isAllowedEndpointURL(URL(string: "http://192.168.1.5:11434/v1/chat/completions")!))
        XCTAssertFalse(AISecretaryProtocol.isAllowedEndpointURL(URL(string: "http://10.0.0.5:8080/v1/chat/completions")!))
        XCTAssertFalse(AISecretaryProtocol.isAllowedEndpointURL(URL(string: "http://macmini.local:11434/v1/chat/completions")!))
        XCTAssertFalse(AISecretaryProtocol.isAllowedEndpointURL(URL(string: "http://api.openai.com/v1/chat/completions")!))
    }

    func testDemoFixtureIncludesAllFiveHarnesses() {
        let snap = DemoFixtureProvider.buildSnapshot(officeModeEnabled: true, isEnglish: true)
        let quotaHarnesses = Set((snap.quota?.slots ?? []).map(\.harness))
        XCTAssertEqual(quotaHarnesses, Set(HarnessKind.allCases))

        let workerHarnesses = Set(snap.projects.flatMap { p in
            p.conversations.flatMap { c in c.workers.map(\.source) }
        })
        XCTAssertEqual(workerHarnesses, Set(HarnessKind.allCases))
    }

    func testSQLiteReadOnlyHelperColumnProbeAndDiscovery() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("sqlite-helper-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let db5 = tmpDir.appendingPathComponent("state_5.sqlite")
        let db6 = tmpDir.appendingPathComponent("state_6.sqlite")
        for url in [db5, db6] {
            var handle: OpaquePointer?
            XCTAssertEqual(sqlite3_open(url.path, &handle), SQLITE_OK)
            sqlite3_exec(handle, "CREATE TABLE threads (id TEXT PRIMARY KEY, title TEXT);", nil, nil, nil)
            sqlite3_close(handle)
        }
        let discovered = SQLiteReadOnlyHelper.discoverHighestVersionedSQLite(in: tmpDir)
        XCTAssertEqual(discovered?.lastPathComponent, "state_6.sqlite")

        switch SQLiteReadOnlyHelper.open(at: db6.path) {
        case .success(let conn):
            XCTAssertTrue(conn.tableExists("threads"))
            XCTAssertEqual(conn.tableColumns(for: "threads"), Set(["id", "title"]))
        case .failure(let err):
            XCTFail("Expected read-only open to succeed, got \(err)")
        }
    }

    func testOfflineDesktopStatusDeterministicTimestamp() {
        let probe = NativeDesktopProbe()
        let cfg = RemoteGPUConfig(enabled: true, name: "rig", gpuName: "RTX", cpuName: "CPU", sshHost: "host")
        let s1 = probe.offlineStatus(cfg: cfg)
        let s2 = probe.offlineStatus(cfg: cfg)
        XCTAssertEqual(s1, s2)
        XCTAssertEqual(s1.updatedEpoch, 0)
    }

    func testPrivacyDefaultsAreOff() {
        let cfg = PersistedAppConfig()
        XCTAssertFalse(cfg.aiSecretaryEnabled)
        XCTAssertFalse(cfg.aiIncludeMessageSnippets)
        XCTAssertFalse(cfg.aiIncludeLogTail)
    }

    func testClosedWALLeavesNoSourceSidecarsAndCleansUpTempStage() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("closed-wal-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let dbURL = tmpDir.appendingPathComponent("closed.sqlite")
        var handle: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbURL.path, &handle), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(handle, "PRAGMA journal_mode=WAL; CREATE TABLE t (id INTEGER PRIMARY KEY); INSERT INTO t VALUES (1);", nil, nil, nil), SQLITE_OK)
        sqlite3_close(handle)

        // Ensure closed WAL without sidecars leaves source dir completely clean on read-only open.
        let fm = FileManager.default
        try? fm.removeItem(atPath: dbURL.path + "-wal")
        try? fm.removeItem(atPath: dbURL.path + "-shm")

        let stageRoot = AppConstants.cacheDir.appendingPathComponent("ro_sqlite", isDirectory: true)
        let beforeDirs = Set((try? fm.contentsOfDirectory(atPath: stageRoot.path)) ?? [])

        let ro = SQLiteReadOnly.open(path: dbURL.path)
        XCTAssertNotNil(ro)
        SQLiteReadOnly.close(ro)

        let afterDirs = Set((try? fm.contentsOfDirectory(atPath: stageRoot.path)) ?? [])
        XCTAssertTrue(afterDirs.subtracting(beforeDirs).isEmpty, "SQLiteReadOnly.close must remove its staged temp dir immediately (leaked: \(afterDirs.subtracting(beforeDirs)))")
        XCTAssertFalse(fm.fileExists(atPath: dbURL.path + "-wal"))
        XCTAssertFalse(fm.fileExists(atPath: dbURL.path + "-shm"))
    }

    func testClaudeCodeAdapterOnlyExplicitPromptsTriggerNeedsInput() {
        let baseEpoch = 1_700_000_000
        for age in [5, 20, 50, 200] {
            let res = ClaudeCodeAdapter.evaluateNeedsInput(
                hasExplicitAskUserQuestion: false,
                hasPendingToolUse: true,
                lastEpoch: baseEpoch,
                nowEpoch: baseEpoch + age
            )
            XCTAssertFalse(res.needsInput, "Generic pending tool_use at age=\(age)s must not guess approval")
            XCTAssertTrue(ClaudeCodeAdapter.computeIsRunning(
                needsInput: res.needsInput,
                hasPendingToolUse: true,
                lastEpoch: baseEpoch,
                nowEpoch: baseEpoch + age
            ))
        }

        let explicit = ClaudeCodeAdapter.evaluateNeedsInput(
            hasExplicitAskUserQuestion: true,
            hasPendingToolUse: true,
            lastEpoch: baseEpoch,
            nowEpoch: baseEpoch + 1
        )
        XCTAssertTrue(explicit.needsInput)

        let expiredExplicit = ClaudeCodeAdapter.evaluateNeedsInput(
            hasExplicitAskUserQuestion: true,
            hasPendingToolUse: true,
            lastEpoch: baseEpoch,
            nowEpoch: baseEpoch + 1805
        )
        XCTAssertFalse(expiredExplicit.needsInput)
    }

    func testNativeFileWatcherStopIsSafeAndIdempotent() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("watcher-stop-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let watcher = NativeFileWatcher(
            onFastChange: {},
            onConversationDBChange: { _ in }
        )
        watcher.start(directories: [tmpDir])
        try Data("x".utf8).write(to: tmpDir.appendingPathComponent("trigger.jsonl"))

        let exp = expectation(description: "stop twice on background queue")
        DispatchQueue.global(qos: .userInitiated).async {
            watcher.stop()
            watcher.stop()
            exp.fulfill()
        }
        wait(for: [exp], timeout: 3.0)
    }

    func testCodexAdapterParsesTokenCountAcrossLargeMessageBeyond96KB() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("codex-large-msg-\(UUID().uuidString)", isDirectory: true)
        let sessionsDir = tmpDir.appendingPathComponent("sessions", isDirectory: true)
        try FileManager.default.createDirectory(at: sessionsDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let rolloutURL = sessionsDir.appendingPathComponent("rollout-large.jsonl")
        let pad = String(repeating: "a", count: 112 * 1024)
        let nowIso = ISO8601DateFormatter().string(from: Date())
        let lines = [
            #"{"timestamp":"\#(nowIso)","type":"event_msg","payload":{"type":"task_started"}}"#,
            #"{"timestamp":"\#(nowIso)","type":"event_msg","payload":{"type":"token_count","info":{"model_context_window":258000,"last_token_usage":{"total_tokens":150000},"total_token_usage":{"total_tokens":1000000}}}}"#,
            #"{"timestamp":"\#(nowIso)","type":"response_item","payload":{"type":"message","content":[{"type":"text","text":"\#(pad)"}]}}"#,
            #"{"timestamp":"\#(nowIso)","type":"event_msg","payload":{"type":"task_complete"}}"#
        ]
        try lines.joined(separator: "\n").write(to: rolloutURL, atomically: true, encoding: .utf8)

        let dbURL = tmpDir.appendingPathComponent("state_5.sqlite")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbURL.path, &db), SQLITE_OK)
        let nowEpoch = Int(Date().timeIntervalSince1970)
        let schemaSQL = """
            CREATE TABLE projects (id TEXT PRIMARY KEY, name TEXT);
            CREATE TABLE thread_spawn_edges (parent_thread_id TEXT, child_thread_id TEXT, status TEXT);
            CREATE TABLE threads (
                id TEXT PRIMARY KEY, rollout_path TEXT, updated_at INTEGER, source TEXT,
                cwd TEXT, title TEXT, preview TEXT, model TEXT, agent_nickname TEXT,
                is_pinned INTEGER, project_id TEXT, tokens_used INTEGER, archived INTEGER
            );
            INSERT INTO threads VALUES (
                't1', '\(rolloutURL.path)', \(nowEpoch), 'cli', '/tmp/proj', 'Large Msg Test', 'Large Msg Test',
                'codex', '', 0, 'p1', 0, 0
            );
            """
        XCTAssertEqual(sqlite3_exec(db, schemaSQL, nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)

        let adapter = CodexAdapter(codexDir: tmpDir)
        let result = adapter.collectConversations(maxPerProject: 4, isHUDExpanded: true)
        let conv = result.projects.flatMap(\.conversations).first
        XCTAssertNotNil(conv)
        XCTAssertEqual(conv?.telemetry?.usedTokens, 150_000)
        XCTAssertEqual(conv?.telemetry?.cumulativeTokens, 1_000_000)
    }

    #if canImport(ActivityKit) && compiler(>=6.4)
    func testAgentIslandAttributesPreservesFiveQuotaSlots() {
        guard #available(macOS 27.3, *) else { return }
        let slots = (0..<5).map { idx in
            DynamicQuotaSlot(
                id: "s\(idx)",
                shortCode: "T\(idx)",
                letter: "T",
                displayName: "Tool \(idx)",
                remainingPct: 50 + idx,
                resetText: "1d",
                colorKey: "emerald"
            )
        }
        let state = AgentIslandAttributes.ContentState(
            totalRunning: 1,
            totalUnread: 0,
            totalProjects: 1,
            maxAlertLevel: "ok",
            quotaSlots: slots
        )
        XCTAssertEqual(state.quotaSlots.count, 5)
    }
    #endif

    func testTerminalProcessMatcherRanksSessionAndWorkspaceAndRejectsUnsafeTTY() {
        let ps = """
        101 ttys001 claude --resume abc123-def456
        102 ttys002 /opt/homebrew/bin/node /opt/homebrew/bin/codex resume xyz999
        103 ttys003 claude
        104 ?? claude --resume abc123-def456
        105 /dev/ttys004;rm claude --resume abc123-def456
        106 ttys005 vim /tmp/claude
        """
        let lsof = """
        p101
        n/Users/dev/other-repo
        p102
        n/Users/dev/my-repo
        p103
        n/Users/dev/my-repo/subdir
        """
        let claudeMatched = TerminalProcessMatcher.parseMatchingTTYs(
            psOutput: ps,
            lsofOutput: lsof,
            processHint: "claude",
            workspacePath: "/Users/dev/my-repo",
            sessionId: "abc123-def456"
        )
        XCTAssertEqual(claudeMatched, ["/dev/ttys001", "/dev/ttys003"])

        let codexMatched = TerminalProcessMatcher.parseMatchingTTYs(
            psOutput: ps,
            lsofOutput: lsof,
            processHint: "codex",
            workspacePath: "/Users/dev/my-repo",
            sessionId: nil
        )
        XCTAssertEqual(codexMatched, ["/dev/ttys002"])

        XCTAssertFalse(TerminalProcessMatcher.isSafeTTYDevice("/dev/ttys004;rm"))
        XCTAssertFalse(TerminalProcessMatcher.isSafeTTYDevice("/dev/ttys００１"))
        XCTAssertTrue(TerminalProcessMatcher.isSafeTTYDevice("/dev/ttys012"))
    }

    func testTerminalProcessMatcherRejectsExplicitMismatchedSessionFromCwdFallback() {
        let ps = """
        201 ttys003 codex resume 0195aaaa-0000-0000-0000-000000000001
        202 ttys004 claude --resume sess-aaaa-0001
        203 ttys005 claude
        204 ttys006 codex resume --last
        """
        let lsof = """
        p201
        n/Users/dev/my-repo
        p202
        n/Users/dev/my-repo
        p203
        n/Users/dev/my-repo
        p204
        n/Users/dev/my-repo
        """
        // Same workspace runs codex resume ...0001 and ...--last; requesting ...0002 must NOT return ttys003.
        let codexMatched = TerminalProcessMatcher.parseMatchingTTYs(
            psOutput: ps,
            lsofOutput: lsof,
            processHint: "codex",
            workspacePath: "/Users/dev/my-repo",
            sessionId: "0195aaaa-0000-0000-0000-000000000002"
        )
        XCTAssertEqual(codexMatched, ["/dev/ttys006"])

        // Same workspace runs claude --resume sess-aaaa-0001 and bare claude; requesting sess-aaaa-0002 must skip ttys004.
        let claudeMatched = TerminalProcessMatcher.parseMatchingTTYs(
            psOutput: ps,
            lsofOutput: lsof,
            processHint: "claude",
            workspacePath: "/Users/dev/my-repo",
            sessionId: "sess-aaaa-0002"
        )
        XCTAssertEqual(claudeMatched, ["/dev/ttys005"])

        // Regression tests for audit29 P1-1 & P1-2:
        let psEdge = """
        301 ttys010 claude --resume sess-bbbb-0002 "compare with sess-aaaa-0001"
        302 ttys011 codex -C /Users/dev/my-repo resume 0195aaaa-0000-0000-0000-000000000001
        303 ttys012 claude "please resume something-long"
        """
        let lsofEdge = """
        p301
        n/Users/dev/my-repo
        p302
        n/Users/dev/my-repo
        p303
        n/Users/dev/my-repo
        """
        // P1-1: prompt mentioning target session A while explicitly resuming B must NOT match A.
        let p11 = TerminalProcessMatcher.parseMatchingTTYs(
            psOutput: psEdge,
            lsofOutput: lsofEdge,
            processHint: "claude",
            workspacePath: "/Users/dev/my-repo",
            sessionId: "sess-aaaa-0001"
        )
        XCTAssertEqual(p11, ["/dev/ttys012"])

        // P1-2: codex global flag -C before resume <A> must reject mismatch B and match A directly.
        let p12Mismatch = TerminalProcessMatcher.parseMatchingTTYs(
            psOutput: psEdge,
            lsofOutput: lsofEdge,
            processHint: "codex",
            workspacePath: "/Users/dev/my-repo",
            sessionId: "0195aaaa-0000-0000-0000-000000000002"
        )
        XCTAssertEqual(p12Mismatch, [])

        let p12Match = TerminalProcessMatcher.parseMatchingTTYs(
            psOutput: psEdge,
            lsofOutput: lsofEdge,
            processHint: "codex",
            workspacePath: "/Users/dev/other-repo",
            sessionId: "0195aaaa-0000-0000-0000-000000000001"
        )
        XCTAssertEqual(p12Match, ["/dev/ttys011"])

        // Ensure "resume" inside a quoted prompt does not become a fake subcommand ID.
        XCTAssertEqual(TerminalProcessMatcher.explicitSessionIds(in: #"claude "please resume something-long""#), [])

        // Regression tests for audit30 P1-1 & P1-2 (quoted AND kernel-flattened unquoted ps forms):
        XCTAssertEqual(
            TerminalProcessMatcher.explicitSessionIds(in: #"claude --resume sess-bbbb-0002 "compare with --resume sess-aaaa-0001""#),
            ["sess-bbbb-0002"]
        )
        XCTAssertEqual(
            TerminalProcessMatcher.explicitSessionIds(in: "claude --resume sess-bbbb-0002 compare with --resume sess-aaaa-0001"),
            ["sess-bbbb-0002"]
        )
        XCTAssertEqual(
            TerminalProcessMatcher.explicitSessionIds(in: "claude compare with --resume sess-aaaa-0001"),
            []
        )

        let psRemote = """
        401 ttys020 claude --resume sess-bbbb-0002 compare with --resume sess-aaaa-0001
        402 ttys021 codex --remote ws://localhost:4500 --remote-auth-token-env MY_TOKEN resume 0195aaaa-0000-0000-0000-000000000001
        """
        let lsofRemote = """
        p401
        n/Users/dev/my-repo
        p402
        n/Users/dev/my-repo
        """
        XCTAssertEqual(
            TerminalProcessMatcher.parseMatchingTTYs(
                psOutput: psRemote,
                lsofOutput: lsofRemote,
                processHint: "claude",
                workspacePath: "/Users/dev/my-repo",
                sessionId: "sess-aaaa-0001"
            ),
            []
        )
        XCTAssertEqual(
            TerminalProcessMatcher.parseMatchingTTYs(
                psOutput: psRemote,
                lsofOutput: lsofRemote,
                processHint: "codex",
                workspacePath: "/Users/dev/my-repo",
                sessionId: "0195aaaa-0000-0000-0000-000000000002"
            ),
            []
        )
        XCTAssertEqual(
            TerminalProcessMatcher.parseMatchingTTYs(
                psOutput: psRemote,
                lsofOutput: lsofRemote,
                processHint: "codex",
                workspacePath: "/Users/dev/other-repo",
                sessionId: "0195aaaa-0000-0000-0000-000000000001"
            ),
            ["/dev/ttys021"]
        )

        // Regression tests for audit31 P1-1 & P1-2 (per-CLI flag map + exact KERN_PROCARGS2 argv):
        // P1-1: Claude `-c` is boolean (--continue), so prompt text after `-c` must never parse `--resume`.
        XCTAssertEqual(
            TerminalProcessMatcher.explicitSessionIds(in: "claude -c explain --resume sess-aaaa-0001", processHint: "claude"),
            []
        )
        XCTAssertNil(
            TerminalProcessMatcher.explicitSessionId(
                in: ["claude", "-c", "explain", "--resume", "sess-aaaa-0001"],
                processHint: "claude"
            )
        )

        // P1-2: Spaces inside `-C "/Users/dev/My Project"` decoded from binary KERN_PROCARGS2 buffer.
        func makeProcArgs2(execPath: String, argv: [String]) -> Data {
            var data = Data()
            var argc = Int32(argv.count).littleEndian
            withUnsafeBytes(of: &argc) { data.append(contentsOf: $0) }
            data.append(Data(execPath.utf8))
            data.append(contentsOf: [0, 0, 0]) // exec_path NUL + alignment padding
            for arg in argv {
                data.append(Data(arg.utf8))
                data.append(0)
            }
            return data
        }

        let codexArgv = ["codex", "-C", "/Users/dev/My Project", "resume", "0195aaaa-0000-0000-0000-000000000001"]
        let procBuf = makeProcArgs2(execPath: "/opt/homebrew/bin/codex", argv: codexArgv)
        XCTAssertEqual(TerminalProcessMatcher.parseProcArgs2(procBuf), codexArgv)

        // Empty argument preservation + truncated buffer rejection.
        let emptyArgBuf = makeProcArgs2(execPath: "/bin/echo", argv: ["echo", "", "ok"])
        XCTAssertEqual(TerminalProcessMatcher.parseProcArgs2(emptyArgBuf), ["echo", "", "ok"])
        XCTAssertNil(TerminalProcessMatcher.parseProcArgs2(Data([1, 2])))
        XCTAssertNil(TerminalProcessMatcher.parseProcArgs2(procBuf.dropLast(5)))

        let psSpace = "501 ttys030 codex -C /Users/dev/My Project resume 0195aaaa-0000-0000-0000-000000000001"
        let lsofSpace = "p501\nn/Users/dev/My Project"
        XCTAssertEqual(
            TerminalProcessMatcher.parseMatchingTTYs(
                psOutput: psSpace,
                lsofOutput: lsofSpace,
                processHint: "codex",
                workspacePath: "/Users/dev/My Project",
                sessionId: "0195aaaa-0000-0000-0000-000000000002",
                argvByPid: [501: codexArgv]
            ),
            []
        )
        XCTAssertEqual(
            TerminalProcessMatcher.parseMatchingTTYs(
                psOutput: psSpace,
                lsofOutput: lsofSpace,
                processHint: "codex",
                workspacePath: "/Users/dev/other-repo",
                sessionId: "0195aaaa-0000-0000-0000-000000000001",
                argvByPid: [501: codexArgv]
            ),
            ["/dev/ttys030"]
        )

        // Regression tests for audit32: Claude `--name` / `-n` and variadic `--add-dir`.
        let claudeNameArgv = ["claude", "--name", "review", "--resume", "sess-aaaa-0001"]
        let claudeAddDirArgv = ["claude", "--add-dir", "../apps", "../lib", "--resume", "sess-aaaa-0001"]
        XCTAssertEqual(TerminalProcessMatcher.explicitSessionId(in: claudeNameArgv, processHint: "claude"), "sess-aaaa-0001")
        XCTAssertEqual(TerminalProcessMatcher.explicitSessionId(in: claudeAddDirArgv, processHint: "claude"), "sess-aaaa-0001")

        let psClaudeFlags = """
        601 ttys031 claude --name review --resume sess-aaaa-0001
        602 ttys032 claude --add-dir ../apps ../lib --resume sess-aaaa-0001
        """
        let lsofClaudeFlags = "p601\nn/Users/dev/my-repo\np602\nn/Users/dev/my-repo"
        XCTAssertEqual(
            TerminalProcessMatcher.parseMatchingTTYs(
                psOutput: psClaudeFlags,
                lsofOutput: lsofClaudeFlags,
                processHint: "claude",
                workspacePath: "/Users/dev/my-repo",
                sessionId: "sess-bbbb-0002",
                argvByPid: [601: claudeNameArgv, 602: claudeAddDirArgv]
            ),
            []
        )
        XCTAssertEqual(
            TerminalProcessMatcher.parseMatchingTTYs(
                psOutput: psClaudeFlags,
                lsofOutput: lsofClaudeFlags,
                processHint: "claude",
                workspacePath: "/Users/dev/other-repo",
                sessionId: "sess-aaaa-0001",
                argvByPid: [601: claudeNameArgv, 602: claudeAddDirArgv]
            ),
            ["/dev/ttys031", "/dev/ttys032"]
        )
    }

    func testLegacyUserDefaultsMigrationCopiesOnlyMissingKnownKeysOnce() {
        let legacyDomain = "io.github.agent-island.test-legacy.\(UUID().uuidString)"
        let targetSuite = "io.github.way-island.test-target.\(UUID().uuidString)"
        guard let target = UserDefaults(suiteName: targetSuite) else {
            return XCTFail("Failed to create isolated UserDefaults suite")
        }
        defer {
            target.removePersistentDomain(forName: targetSuite)
            target.removePersistentDomain(forName: legacyDomain)
        }

        target.setPersistentDomain([
            "agentisland.officeModeEnabled": false,
            "flashLite.enabled": true,
            "unrelatedKey": "should-not-copy",
        ], forName: legacyDomain)
        target.set(true, forKey: "flashLite.enabled") // existing value should win

        let copiedFirst = AppConfig.migrateLegacyUserDefaultsIfNeeded(
            targetDefaults: target,
            legacyDomainName: legacyDomain,
            allowInTests: true
        )
        XCTAssertEqual(copiedFirst, 1)
        XCTAssertEqual(target.object(forKey: "agentisland.officeModeEnabled") as? Bool, false)
        XCTAssertEqual(target.object(forKey: "flashLite.enabled") as? Bool, true)
        XCTAssertNil(target.object(forKey: "unrelatedKey"))
        XCTAssertTrue(target.bool(forKey: AppConfig.legacyMigrationFlagKey))

        // Second run is a no-op.
        let copiedSecond = AppConfig.migrateLegacyUserDefaultsIfNeeded(
            targetDefaults: target,
            legacyDomainName: legacyDomain,
            allowInTests: true
        )
        XCTAssertEqual(copiedSecond, 0)
    }

    func testHarnessJumpActionsConfigureWorkspaceAndCLIHints() {
        let proj = ProjectItem(
            id: "p1", name: "demo", workspacePath: "/tmp/demo",
            runningCount: 0, unreadCount: 0, totalConversations: 0, swarmWorkerCount: 0,
            latestUpdatedEpoch: 1, latestSummary: "", estimatedCostUsd: 0, maxContextPct: 0,
            maxAlertLevel: "ok", previewAvatars: [], conversations: []
        )
        let curConv = ConversationItem(
            id: "cur:1", source: .cursor, title: "t", preview: "", isRunning: false, isUnread: false,
            isPinned: false, isSwarm: false, goalTitle: "", goalLine: "", stepCount: 1, updatedEpoch: 1,
            workspacePath: "/tmp/demo", nativeSessionId: "1", workers: []
        )
        let curAction = CursorAdapter().jumpAction(for: curConv, worker: nil, project: proj)
        XCTAssertTrue(curAction.openWorkspaceInApp)

        let ccConv = ConversationItem(
            id: "cc:sess-1", source: .claudeCode, title: "t", preview: "", isRunning: false, isUnread: false,
            isPinned: false, isSwarm: false, goalTitle: "", goalLine: "", stepCount: 1, updatedEpoch: 1,
            workspacePath: "/tmp/demo", nativeSessionId: "sess-1", workers: []
        )
        let ccAction = ClaudeCodeAdapter().jumpAction(for: ccConv, worker: nil, project: proj)
        XCTAssertEqual(ccAction.cliProcessHint, "claude")
        XCTAssertEqual(ccAction.cliSessionId, "sess-1")

        let codexConv = ConversationItem(
            id: "codex:cx-1", source: .codex, title: "t", preview: "", isRunning: false, isUnread: false,
            isPinned: false, isSwarm: false, goalTitle: "", goalLine: "", stepCount: 1, updatedEpoch: 1,
            workspacePath: "/tmp/demo", nativeSessionId: "cx-1", workers: []
        )
        let codexAction = CodexAdapter().jumpAction(for: codexConv, worker: nil, project: proj)
        XCTAssertEqual(codexAction.cliProcessHint, "codex")
        XCTAssertEqual(codexAction.cliSessionId, "cx-1")

        let agyCliConv = ConversationItem(
            id: "agy-cli-1", source: .antigravity, title: "t", preview: "", isRunning: false, isUnread: false,
            isPinned: false, isSwarm: false, goalTitle: "", goalLine: "", stepCount: 1, updatedEpoch: 1,
            workspacePath: "", nativeSessionId: "agy-cli-1", resumeCommand: "agy --resume agy-cli-1", workers: []
        )
        let agyCliAction = AntigravityAdapter().jumpAction(for: agyCliConv, worker: nil, project: proj)
        XCTAssertFalse(agyCliAction.useAntigravityAX)
        XCTAssertEqual(agyCliAction.cliProcessHint, "agy")
        XCTAssertEqual(agyCliAction.copyText, "agy --conversation agy-cli-1")
    }

    func testAntigravitySummariesFilterExcludesCliSourceAndDefaultCliProject() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("agy-filter-\(UUID().uuidString)")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        let dbURL = dir.appendingPathComponent("conversation_summaries.db")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbURL.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }

        let sql = """
        CREATE TABLE conversation_summaries (
            conversation_id TEXT PRIMARY KEY,
            title TEXT,
            preview TEXT,
            step_count INTEGER,
            last_modified_time TEXT,
            workspace_uris TEXT,
            status TEXT,
            project_id TEXT,
            agent_name TEXT,
            parent_conversation_id TEXT,
            not_fully_idle INTEGER,
            killed INTEGER,
            last_user_input_time TEXT,
            source TEXT
        );
        CREATE TABLE conversations_fts (
            conversation_id TEXT,
            project TEXT,
            archived INTEGER
        );
        INSERT INTO conversation_summaries VALUES
            ('real-1', 'Desktop Chat', 'hello', 5, '2026-12-29T00:00:00Z', 'file:///tmp/real', 'idle', 'proj-real', '', '', 0, 0, '2026-12-29T00:00:00Z', 'CORTEX_TRAJECTORY_SOURCE_DESKTOP'),
            ('cli-src', 'One Shot CLI', 'run', 1, '2026-12-29T00:00:00Z', 'file:///tmp/cli', 'idle', 'proj-cli', '', '', 0, 0, '2026-12-29T00:00:00Z', 'CORTEX_TRAJECTORY_SOURCE_CLI'),
            ('cli-proj', 'Default CLI Proj', 'run', 1, '2026-12-29T00:00:00Z', 'file:///tmp/cli2', 'idle', 'default-cli-project', '', '', 0, 0, '2026-12-29T00:00:00Z', '');
        """
        var errMsg: UnsafeMutablePointer<CChar>?
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, &errMsg), SQLITE_OK)

        let collector = NativeStateCollector(agyDir: dir)
        let attempt = collector.readSummariesDBAttempt()
        XCTAssertNil(attempt.error)
        let ids = (attempt.rows ?? []).map(\.id)
        XCTAssertEqual(ids, ["real-1"])
    }

    func testStabilizeResetJitterUpdatesCountdownAndPreservesPrefix() {
        let now = 1_800_000_000
        let prev = HarnessQuotaSlot(
            harness: .claudeCode,
            remainingPct: 80.0,
            resetEpoch: now + 7200,
            resetLabel: "7d 2h0m 后重置",
            plan: "Claude",
            source: "claude_statusline",
            available: true
        )
        // Same resetEpoch should adopt freshly computed label instead of freezing old text.
        let sameEpochNew = HarnessQuotaSlot(
            harness: .claudeCode,
            remainingPct: 79.0,
            resetEpoch: now + 7200,
            resetLabel: "7d 1h30m 后重置",
            plan: "Claude",
            source: "claude_statusline",
            available: true
        )
        let s1 = MultiHarnessStateCollector.stabilizeResetJitter(newSlot: sameEpochNew, previous: prev, nowEpoch: now + 1800)
        XCTAssertEqual(s1.resetLabel, "7d 1h30m 后重置")

        // Small <=60s jitter pins resetEpoch to prev.resetEpoch while recomputing fresh countdown and keeping "7d " prefix.
        let jittered = HarnessQuotaSlot(
            harness: .claudeCode,
            remainingPct: 78.0,
            resetEpoch: now + 7215,
            resetLabel: "7d 1h0m 后重置",
            plan: "Claude",
            source: "claude_statusline",
            available: true
        )
        let s2 = MultiHarnessStateCollector.stabilizeResetJitter(newSlot: jittered, previous: prev, nowEpoch: now + 3600)
        XCTAssertEqual(s2.resetEpoch, now + 7200)
        XCTAssertTrue(s2.resetLabel?.hasPrefix("7d ") == true, "Expected '7d ' prefix, got \(String(describing: s2.resetLabel))")
        XCTAssertNotEqual(s2.resetLabel, prev.resetLabel)
    }

    func testTailFileReaderHandlesMidUTF8CutWithoutMojibakeOrDrop() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("utf8-cut-\(UUID().uuidString).jsonl")
        defer { try? fm.removeItem(at: tmp) }
        let line1 = "{\"text\":\"你好世界测试中文字符😀\"}\n"
        let line2 = "{\"text\":\"第二行正常中文🚀\"}\n"
        let full = line1 + line2
        try Data(full.utf8).write(to: tmp)

        // Tail slice deliberately cuts inside multi-byte UTF-8 sequence in line 1.
        let tailMax = Data(line2.utf8).count + 5
        let tail = TailFileReader.readTailLines(at: tmp, maxBytes: tailMax)
        XCTAssertEqual(tail.count, 1)
        XCTAssertEqual(tail.first, line2.trimmingCharacters(in: .newlines))

        // Head slice deliberately cuts inside multi-byte UTF-8 sequence in line 2.
        let headMax = Data(line1.utf8).count + 5
        let head = TailFileReader.readHeadLines(at: tmp, maxBytes: headMax, maxLines: 5)
        XCTAssertEqual(head.count, 1)
        XCTAssertEqual(head.first, line1.trimmingCharacters(in: .newlines))
    }

    func testParseIsoEpochRejectsNonFiniteAndOverflow() {
        XCTAssertEqual(NativeProbeHelpers.parseIsoEpoch("inf"), 0)
        XCTAssertEqual(NativeProbeHelpers.parseIsoEpoch("infinity"), 0)
        XCTAssertEqual(NativeProbeHelpers.parseIsoEpoch("1e30"), 0)
        XCTAssertEqual(NativeProbeHelpers.parseIsoEpoch("1700000000"), 1_700_000_000)
    }

    func testClaudeAskUserQuestionExpiresAfter30Min() {
        let base = 1_700_000_000
        XCTAssertTrue(ClaudeCodeAdapter.evaluateNeedsInput(
            hasExplicitAskUserQuestion: true,
            hasPendingToolUse: false,
            lastEpoch: base,
            nowEpoch: base + 60
        ).needsInput)
        XCTAssertFalse(ClaudeCodeAdapter.evaluateNeedsInput(
            hasExplicitAskUserQuestion: true,
            hasPendingToolUse: false,
            lastEpoch: base,
            nowEpoch: base + 1805
        ).needsInput)
    }

    func testAISecretaryProtocolHardening() throws {
        // 1. Query strings (?key=...) and fragments are stripped from resolved Gemini URLs.
        let resolved = AISecretaryProtocol.resolveEndpointURL(
            provider: .gemini,
            baseURL: "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent?key=SECRET123#frag",
            model: "gemini-2.5-flash"
        )
        XCTAssertNotNil(resolved)
        XCTAssertNil(resolved?.query)
        XCTAssertNil(resolved?.fragment)

        // 2. Unclosed <think> block is stripped completely.
        XCTAssertEqual(
            AISecretaryProtocol.stripThinkBlocks("Answer<think>reasoning cut off mid-sentence"),
            "Answer"
        )

        // 3. OpenAI-compatible reasoning_tokens are not double-counted with completion_tokens.
        let sampleJSON = """
        {"choices":[{"message":{"content":"OK"}}],"usage":{"prompt_tokens":100,"completion_tokens":50,"completion_tokens_details":{"reasoning_tokens":30}}}
        """
        let parsed = AISecretaryProtocol.parseResponse(data: Data(sampleJSON.utf8), provider: .openai)
        XCTAssertNotNil(parsed)
        XCTAssertEqual(parsed?.completionTokens, 20)
        XCTAssertEqual(parsed?.thoughtTokens, 30)
        XCTAssertEqual((parsed?.completionTokens ?? 0) + (parsed?.thoughtTokens ?? 0), 50)
    }

    func testPersistedAppConfigPreservesChinesePrivacyDefaultsWhenOmitted() throws {
        let data = Data("{\"buildingName\":\"Test HQ\"}".utf8)
        let decoded = try JSONDecoder().decode(PersistedAppConfig.self, from: data)
        XCTAssertTrue(decoded.privacyBlockedKeywords.contains("私人"))
        XCTAssertTrue(decoded.privacyBlockedKeywords.contains("个人"))
        XCTAssertTrue(decoded.privacyBlockedKeywords.contains("健康"))
        XCTAssertTrue(decoded.privacyBlockedKeywords.contains("private"))
    }

    func testClaudeToolApprovalClassification() {
        XCTAssertTrue(ClaudeCodeAdapter.isExplicitUserPromptTool(toolName: "AskUserQuestion"))
        XCTAssertTrue(ClaudeCodeAdapter.isExplicitUserPromptTool(toolName: "ExitPlanMode"))
        XCTAssertFalse(ClaudeCodeAdapter.isExplicitUserPromptTool(toolName: "Bash"))
        XCTAssertFalse(ClaudeCodeAdapter.isExplicitUserPromptTool(toolName: "WebFetch"))
        XCTAssertFalse(ClaudeCodeAdapter.isExplicitUserPromptTool(toolName: "Read"))
    }

    func testMultiHarnessCollectorFiltersStaleQuotaWhenAllToolsDisabled() {
        final class FakeQuotaAdapter: HarnessAdapter, @unchecked Sendable {
            let kind: HarnessKind
            var installed: Bool
            let slot: HarnessQuotaSlot
            init(kind: HarnessKind, installed: Bool, pct: Double) {
                self.kind = kind
                self.installed = installed
                self.slot = HarnessQuotaSlot(
                    harness: kind,
                    remainingPct: pct,
                    resetEpoch: nil,
                    resetLabel: "ok",
                    plan: nil,
                    source: "fake",
                    available: true
                )
            }
            func isInstalled() -> Bool { installed }
            func watchDirectories() -> [URL] { [] }
            func clearCaches() {}
            func collectConversations(maxPerProject: Int, isHUDExpanded: Bool) -> HarnessCollectionResult {
                HarnessCollectionResult(projects: [], error: nil)
            }
            func probeQuota(force: Bool) -> HarnessQuotaSlot { slot }
            func jumpAction(for conversation: ConversationItem, worker: WorkerItem?, project: ProjectItem) -> HarnessJumpAction {
                HarnessJumpAction(toastMessage: "")
            }
        }

        let codex = FakeQuotaAdapter(kind: .codex, installed: true, pct: 77.0)
        // Temporarily override codex mode via isolated check: disable when installed=false
        let prevMode = AppConfig.shared.mode(for: .codex)
        defer { AppConfig.shared.setMode(prevMode, for: .codex) }
        AppConfig.shared.setMode(.auto, for: .codex)

        let collector = MultiHarnessStateCollector(adapters: [codex], isDemoMode: false, initialOfficeModeEnabled: false)
        // Populate cache via direct publish? Use currentQuota filtering behavior by simulating disable.
        codex.installed = false
        collector.reconcileActiveQuotaSlots()
        let q = collector.currentQuota()
        XCTAssertTrue(q.slots.isEmpty, "Expected empty quota slots when all adapters are disabled, got \(q.slots)")
    }

    func testResolveMatchingTTYsFlagsAmbiguousDirectoryWithoutFocusingWrongTab() {
        let psTwoBare = """
        701 ttys041 claude
        702 ttys042 claude
        """
        let lsofTwoBare = "p701\nn/Users/dev/shared-repo\np702\nn/Users/dev/shared-repo"
        XCTAssertEqual(
            TerminalProcessMatcher.resolveMatchingTTYs(
                psOutput: psTwoBare,
                lsofOutput: lsofTwoBare,
                processHint: "claude",
                workspacePath: "/Users/dev/shared-repo",
                sessionId: "sess-target-1234",
                argvByPid: [701: ["claude"], 702: ["claude"]]
            ),
            .ambiguousDirectory(["/dev/ttys041", "/dev/ttys042"])
        )

        let psSingleBare = "701 ttys041 claude"
        let lsofSingleBare = "p701\nn/Users/dev/shared-repo"
        XCTAssertEqual(
            TerminalProcessMatcher.resolveMatchingTTYs(
                psOutput: psSingleBare,
                lsofOutput: lsofSingleBare,
                processHint: "claude",
                workspacePath: "/Users/dev/shared-repo",
                sessionId: "sess-target-1234",
                argvByPid: [701: ["claude"]]
            ),
            .uniqueDirectory("/dev/ttys041")
        )

        let psExact = """
        701 ttys041 claude --resume sess-target-1234
        702 ttys042 claude
        """
        XCTAssertEqual(
            TerminalProcessMatcher.resolveMatchingTTYs(
                psOutput: psExact,
                lsofOutput: lsofTwoBare,
                processHint: "claude",
                workspacePath: "/Users/dev/shared-repo",
                sessionId: "sess-target-1234",
                argvByPid: [701: ["claude", "--resume", "sess-target-1234"], 702: ["claude"]]
            ),
            .exactSession(["/dev/ttys041"])
        )
    }
}
