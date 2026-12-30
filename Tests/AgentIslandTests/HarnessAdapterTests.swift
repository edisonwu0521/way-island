import XCTest
import SQLite3
@testable import AgentIslandCore

final class HarnessAdapterTests: XCTestCase {

    private func makeTempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("agentisland-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func execSQL(_ dbPath: String, _ sql: String) throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbPath, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        var errMsg: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &errMsg)
        if rc != SQLITE_OK {
            let msg = errMsg.map { String(cString: $0) } ?? "unknown"
            sqlite3_free(errMsg)
            XCTFail("SQL failed: \(msg)")
        }
    }

    func testCodexFiltersGuardianAndParsesRateLimits() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let now = Int(Date().timeIntervalSince1970)
        let dbURL = dir.appendingPathComponent("state_5.sqlite")
        let rolloutURL = dir.appendingPathComponent("rollout-test.jsonl")
        let rolloutLines = [
            #"{"timestamp":"2026-12-26T00:00:00Z","type":"event_msg","payload":{"type":"task_started"}}"#,
            #"{"timestamp":"2026-12-26T00:00:05Z","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":12000,"output_tokens":3000},"model_context_window":200000},"rate_limits":{"primary":{"used_percent":38.0,"window_minutes":10080,"resets_at":\#(now + 86400)},"plan_type":"pro"}}}"#
        ].joined(separator: "\n")
        try rolloutLines.write(to: rolloutURL, atomically: true, encoding: .utf8)

        let sql = """
        CREATE TABLE projects (id TEXT PRIMARY KEY, name TEXT NOT NULL);
        INSERT INTO projects VALUES ('p1', 'demo-repo');
        CREATE TABLE threads (
            id TEXT PRIMARY KEY, rollout_path TEXT NOT NULL, updated_at INTEGER NOT NULL,
            source TEXT NOT NULL, cwd TEXT NOT NULL, title TEXT NOT NULL, preview TEXT NOT NULL,
            model TEXT, agent_nickname TEXT, is_pinned INTEGER DEFAULT 0, project_id TEXT,
            tokens_used INTEGER DEFAULT 0, archived INTEGER DEFAULT 0
        );
        CREATE TABLE thread_spawn_edges (parent_thread_id TEXT, child_thread_id TEXT PRIMARY KEY, status TEXT);
        INSERT INTO threads VALUES ('t-main', '\(rolloutURL.path)', \(now), 'vscode', '/tmp/demo-repo', 'Fix auth', 'Checking middleware', 'codex-model', '', 0, 'p1', 15000, 0);
        INSERT INTO threads VALUES ('t-guard', '', \(now), '{"subagent":{"other":"guardian"}}', '/tmp/demo-repo', 'Guardian', '', 'codex-model', 'Guard', 0, 'p1', 0, 0);
        INSERT INTO threads VALUES ('t-child', '', \(now), '{"subagent":{"thread_spawn":{"parent_thread_id":"t-main"}}}', '/tmp/demo-repo', 'Child audit', 'Sub task', 'codex-model', 'Euler', 0, 'p1', 0, 0);
        INSERT INTO thread_spawn_edges VALUES ('t-main', 't-child', 'open');
        """
        try execSQL(dbURL.path, sql)

        let adapter = CodexAdapter(codexDir: dir)
        XCTAssertTrue(adapter.isInstalled())

        let res = adapter.collectConversations(maxPerProject: 8, isHUDExpanded: true)
        XCTAssertNil(res.error)
        XCTAssertEqual(res.projects.count, 1)
        XCTAssertEqual(res.projects[0].conversations.count, 1)

        let conv = res.projects[0].conversations[0]
        XCTAssertEqual(conv.source, .codex)
        XCTAssertEqual(conv.workers.count, 2) // main + spawned child, guardian excluded!
        XCTAssertFalse(conv.workers.contains { $0.name == "Guard" })
        XCTAssertTrue(conv.isRunning)

        let parsed = CodexQuotaScanner.parseRateLimits(fromJSONLine: rolloutLines.components(separatedBy: "\n")[1], nowEpoch: now)
        XCTAssertNotNil(parsed)
        XCTAssertEqual(parsed?.remainingPct ?? -1, 62.0, accuracy: 0.1)
        XCTAssertEqual(parsed?.plan, "pro")
    }

    func testWorkBuddyDBAndFiveSegmentContextMapping() throws {
        let wbDir = try makeTempDir()
        let cbDir = try makeTempDir()
        defer {
            try? FileManager.default.removeItem(at: wbDir)
            try? FileManager.default.removeItem(at: cbDir)
        }

        let now = Int(Date().timeIntervalSince1970)
        let dbURL = wbDir.appendingPathComponent("workbuddy.db")
        let projSlugDir = wbDir.appendingPathComponent("projects/tmp-demo-repo")
        try FileManager.default.createDirectory(at: projSlugDir, withIntermediateDirectories: true)
        let jsonl = projSlugDir.appendingPathComponent("wb-s1.jsonl")
        let lines = [
            #"{"type":"context-usage","contextTokens":100000,"usageByCategory":{"systemPrompt":5000,"conversation":55000,"tools":20000,"mcp":15000,"skills":5000},"cwd":"/tmp/demo-repo","timestamp":"2026-12-26T00:00:00Z"}"#,
            #"{"type":"acp-terminal-state","stopReason":"end_turn","cwd":"/tmp/demo-repo","timestamp":"2026-12-26T00:00:05Z"}"#
        ].joined(separator: "\n")
        try lines.write(to: jsonl, atomically: true, encoding: .utf8)

        let sql = """
        CREATE TABLE sessions (
            id TEXT PRIMARY KEY, cwd TEXT, title TEXT, custom_title TEXT, status TEXT,
            updated_at INTEGER, last_activity_at INTEGER, model TEXT, context_window INTEGER,
            unread INTEGER, is_background_automation INTEGER, deleted_at INTEGER
        );
        CREATE TABLE session_usage (session_id TEXT PRIMARY KEY, used INTEGER, size INTEGER);
        CREATE TABLE automations (id TEXT PRIMARY KEY, name TEXT, status TEXT, deleted_at INTEGER);
        CREATE TABLE automation_runtime_state (automation_id TEXT PRIMARY KEY, running INTEGER, last_error TEXT);
        INSERT INTO sessions VALUES ('wb-s1', '/tmp/demo-repo', 'Daily Check', '', 'active', \(now), \(now), 'wb-pro', 200000, 1, 1, NULL);
        INSERT INTO session_usage VALUES ('wb-s1', 100000, 200000);
        INSERT INTO automations VALUES ('a1', 'Nightly report', 'ACTIVE', NULL);
        INSERT INTO automation_runtime_state VALUES ('a1', 1, '');
        """
        try execSQL(dbURL.path, sql)

        let adapter = WorkBuddyAdapter(workbuddyDir: wbDir, codebuddyDir: cbDir)
        XCTAssertTrue(adapter.isInstalled())
        let res = adapter.collectConversations(maxPerProject: 8, isHUDExpanded: true)
        XCTAssertNil(res.error)
        XCTAssertEqual(res.projects.count, 1)
        let conv = res.projects[0].conversations[0]
        XCTAssertEqual(conv.source, .workbuddy)
        XCTAssertTrue(conv.isUnread)
        XCTAssertEqual(conv.telemetry?.segments.count, 5)
        XCTAssertEqual(conv.telemetry?.activeBgCount, 1)
        XCTAssertFalse(adapter.probeQuota(force: false).available)
    }

    func testClaudeCodeAdapterParsesSessionsSubagentsAndQuota() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let now = Int(Date().timeIntervalSince1970)
        let projDir = dir.appendingPathComponent("projects/-tmp-demo-repo")
        let subDir = projDir.appendingPathComponent("cc-123/subagents")
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)

        let sessionFile = projDir.appendingPathComponent("cc-123.jsonl")
        let mainLines = [
            #"{"type":"user","cwd":"/tmp/demo-repo","message":{"role":"user","content":"Optimize ETL pipeline"}}"#,
            #"{"type":"assistant","cwd":"/tmp/demo-repo","message":{"role":"assistant","model":"claude-sonnet-4","usage":{"input_tokens":10000,"cache_read_input_tokens":40000,"cache_creation_input_tokens":0,"output_tokens":2000},"content":[{"type":"tool_use","name":"AskUserQuestion"}]}}"#
        ].joined(separator: "\n")
        try mainLines.write(to: sessionFile, atomically: true, encoding: .utf8)

        let subFile = subDir.appendingPathComponent("agent-eval.jsonl")
        try #"{"type":"user","cwd":"/tmp/demo-repo","message":{"role":"user","content":"Run eval"}}"#.write(to: subFile, atomically: true, encoding: .utf8)

        let quotaURL = dir.appendingPathComponent("claude_quota_cache.json")
        let quotaJSON = #"{"seven_day":{"used_percentage":16.0,"resets_at":\#(now + 172800)},"model":"Claude Max"}"#
        try quotaJSON.write(to: quotaURL, atomically: true, encoding: .utf8)

        let adapter = ClaudeCodeAdapter(claudeDir: dir, quotaCacheURL: quotaURL)
        XCTAssertTrue(adapter.isInstalled())
        let res = adapter.collectConversations(maxPerProject: 8, isHUDExpanded: true)
        XCTAssertEqual(res.projects.count, 1)
        let conv = res.projects[0].conversations[0]
        XCTAssertEqual(conv.source, .claudeCode)
        XCTAssertEqual(conv.workers.count, 2)
        XCTAssertTrue(conv.isWaitingInput)
        XCTAssertEqual(conv.telemetry?.cacheSessionHitPct ?? 0, 80.0, accuracy: 0.1)

        let q = adapter.probeQuota(force: true)
        XCTAssertTrue(q.available)
        XCTAssertEqual(q.remainingPct ?? -1, 84.0, accuracy: 0.1)
    }

    func testMergeProjectsCombinesSameWorkspaceIntoSingleRoom() {
        let p1 = RawHarnessProject(
            source: .antigravity, rawProjectId: "a1", name: "shared-app", workspacePath: "/tmp/shared-app/",
            conversations: [ConversationItem(id: "agy1", source: .antigravity, title: "A", preview: "", isRunning: true, isUnread: false, isPinned: false, isSwarm: false, goalTitle: "", goalLine: "", stepCount: 1, updatedEpoch: 100, workers: [])]
        )
        let p2 = RawHarnessProject(
            source: .codex, rawProjectId: "c1", name: "shared-app", workspacePath: "/tmp/shared-app",
            conversations: [ConversationItem(id: "cdx1", source: .codex, title: "B", preview: "", isRunning: false, isUnread: true, isPinned: false, isSwarm: false, goalTitle: "", goalLine: "", stepCount: 0, updatedEpoch: 90, workers: [])]
        )
        let merged = MultiHarnessStateCollector.mergeProjects([p1, p2])
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged[0].sources, [.antigravity, .codex])
        XCTAssertEqual(merged[0].conversations.count, 2)
        XCTAssertEqual(merged[0].runningCount, 1)
        XCTAssertEqual(merged[0].unreadCount, 1)
    }

    func testAgyQuotaParserAndAttributesRoundTrip() throws {
        let sample: [String: Any] = [
            "command": [
                "data": [
                    "groups": [
                        [
                            "name": "Gemini",
                            "buckets": [
                                ["id": "weekly", "window": "weekly", "remaining_fraction": 0.76, "reset_time": "2026-12-30T00:00:00Z"]
                            ]
                        ]
                    ]
                ]
            ]
        ]
        let (rem, rst) = AgyQuotaParser.extractWeekly(from: sample)
        XCTAssertEqual(rem ?? -1, 76.0, accuracy: 0.1)
        XCTAssertNotNil(rst)

        let slot = DynamicQuotaSlot(id: "antigravity", shortCode: "AGY", letter: "A", displayName: "Antigravity", remainingPct: 76, resetText: "3d", colorKey: "blue")
        let slotData = try JSONEncoder().encode(slot)
        XCTAssertEqual(try JSONDecoder().decode(DynamicQuotaSlot.self, from: slotData), slot)

        #if canImport(ActivityKit) && compiler(>=6.4)
        if #available(macOS 27.3, *) {
            let state = AgentIslandAttributes.ContentState(
                totalRunning: 2,
                totalUnread: 1,
                totalProjects: 4,
                maxAlertLevel: "warn",
                quotaSlots: [
                    slot,
                    DynamicQuotaSlot(id: "codex", shortCode: "CDX", letter: "C", displayName: "Codex", remainingPct: 62, resetText: "2d", colorKey: "emerald"),
                    DynamicQuotaSlot(id: "claude_code", shortCode: "CC", letter: "L", displayName: "Claude Code", remainingPct: 84, resetText: "4d", colorKey: "amber"),
                    DynamicQuotaSlot(id: "workbuddy", shortCode: "WB", letter: "W", displayName: "WorkBuddy", remainingPct: -1, resetText: "", colorKey: "violet")
                ],
                needsInputCount: 1,
                needsInputProject: "ml-pipeline",
                needsInputTitle: "Batch size",
                needsInputReason: "Confirm 64?",
                needsInputSourceName: "Claude Code",
                highContextCount: 1,
                bgTaskCount: 2,
                officeModeEnabled: true
            )
            let data = try JSONEncoder().encode(state)
            let decoded = try JSONDecoder().decode(AgentIslandAttributes.ContentState.self, from: data)
            XCTAssertEqual(decoded, state)
        }
        #endif

        let demoEn = DemoFixtureProvider.buildSnapshot(officeModeEnabled: true, isEnglish: true)
        XCTAssertEqual(demoEn.projects.count, 6)
        XCTAssertEqual(demoEn.quota?.slots.count, 5)
        XCTAssertGreaterThanOrEqual(demoEn.summary.totalActiveBgTasks, 2)

        let demoZh = DemoFixtureProvider.buildSnapshot(officeModeEnabled: true, isEnglish: false)
        XCTAssertEqual(demoZh.projects.count, 6)
        XCTAssertEqual(demoZh.summary.needsInputCount, 1)

        L10n.cliOverride = .en
        XCTAssertEqual(L10n.t("运行", "Run"), "Run")
        L10n.cliOverride = .zh
        XCTAssertEqual(L10n.t("运行", "Run"), "运行")
        L10n.cliOverride = nil
    }

    func testClaudeCodeIsRunningDoesNotStickInCache() throws {
        let now = 1_800_000_000
        XCTAssertTrue(ClaudeCodeAdapter.computeIsRunning(needsInput: false, hasPendingToolUse: false, lastEpoch: now - 25, nowEpoch: now))
        XCTAssertFalse(ClaudeCodeAdapter.computeIsRunning(needsInput: false, hasPendingToolUse: false, lastEpoch: now - 40, nowEpoch: now))
        XCTAssertTrue(ClaudeCodeAdapter.computeIsRunning(needsInput: false, hasPendingToolUse: false, lastEpoch: now - 90, nowEpoch: now, hasLiveProcess: true))
        XCTAssertTrue(ClaudeCodeAdapter.computeIsRunning(needsInput: false, hasPendingToolUse: true, lastEpoch: now - 180, nowEpoch: now))
        XCTAssertFalse(ClaudeCodeAdapter.computeIsRunning(needsInput: false, hasPendingToolUse: true, lastEpoch: now - 260, nowEpoch: now))
        XCTAssertFalse(ClaudeCodeAdapter.computeIsRunning(needsInput: true, hasPendingToolUse: true, lastEpoch: now - 5, nowEpoch: now))

        // Verify 1M context window auto-detection when usedTokens > 200_000
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let projDir = dir.appendingPathComponent("projects/-tmp-bigctx")
        try FileManager.default.createDirectory(at: projDir, withIntermediateDirectories: true)
        let sessionFile = projDir.appendingPathComponent("cc-big.jsonl")
        let line = #"{"type":"assistant","cwd":"/tmp/bigctx","message":{"role":"assistant","model":"claude-sonnet-4","usage":{"input_tokens":250000,"cache_read_input_tokens":0,"cache_creation_input_tokens":0,"output_tokens":1000},"content":[{"type":"text","text":"Done"}]}}"#
        try line.write(to: sessionFile, atomically: true, encoding: .utf8)

        let adapter = ClaudeCodeAdapter(claudeDir: dir, quotaCacheURL: dir.appendingPathComponent("missing.json"))
        let res = adapter.collectConversations(maxPerProject: 8, isHUDExpanded: true)
        let conv = try XCTUnwrap(res.projects.first?.conversations.first)
        XCTAssertEqual(conv.telemetry?.limitTokens, 1_000_000)
        XCTAssertLessThan(conv.telemetry?.usedPct ?? 100, 30.0)
    }

    func testClaudeCodeTasksAndTeamsMatchOnlyTargetSession() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let projDir = dir.appendingPathComponent("projects/-tmp-team-demo")
        let taskDirA = dir.appendingPathComponent("tasks/cc-a")
        let staleTeamDir = dir.appendingPathComponent("teams/orphan-team")
        try FileManager.default.createDirectory(at: projDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: taskDirA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: staleTeamDir, withIntermediateDirectories: true)

        let sA = projDir.appendingPathComponent("cc-a.jsonl")
        let sB = projDir.appendingPathComponent("cc-b.jsonl")
        try #"{"type":"user","cwd":"/tmp/team-demo","message":{"role":"user","content":"Task A"}}"#.write(to: sA, atomically: true, encoding: .utf8)
        try #"{"type":"user","cwd":"/tmp/team-demo","message":{"role":"user","content":"Task B"}}"#.write(to: sB, atomically: true, encoding: .utf8)

        try #"{"id":"1","subject":"Run migration","status":"in_progress"}"#.write(to: taskDirA.appendingPathComponent("1.json"), atomically: true, encoding: .utf8)
        // Team whose leadSessionId does not match any session must NOT attach to random rooms
        try #"{"name":"orphan-team","leadSessionId":"cc-nonexistent","members":[{"name":"ghost","agentType":"reviewer"}]}"#.write(to: staleTeamDir.appendingPathComponent("config.json"), atomically: true, encoding: .utf8)

        let adapter = ClaudeCodeAdapter(claudeDir: dir, quotaCacheURL: dir.appendingPathComponent("missing.json"))
        let res = adapter.collectConversations(maxPerProject: 8, isHUDExpanded: true)
        let convs = try XCTUnwrap(res.projects.first?.conversations)
        let convA = try XCTUnwrap(convs.first { $0.nativeSessionId == "cc-a" })
        let convB = try XCTUnwrap(convs.first { $0.nativeSessionId == "cc-b" })
        XCTAssertEqual(convA.telemetry?.activeBgCount, 1)
        XCTAssertEqual(convB.telemetry?.activeBgCount, 0)
        XCTAssertFalse(convs.flatMap(\.workers).contains { $0.name == "ghost" })
    }

    func testCodexExcludesGuardianEdgesAndKeepsNewestFiveChildren() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let now = Int(Date().timeIntervalSince1970)
        let dbURL = dir.appendingPathComponent("state_5.sqlite")
        var sql = """
        CREATE TABLE projects (id TEXT PRIMARY KEY, name TEXT NOT NULL);
        INSERT INTO projects VALUES ('p1', 'codex-children');
        CREATE TABLE threads (
            id TEXT PRIMARY KEY, rollout_path TEXT NOT NULL, updated_at INTEGER NOT NULL,
            source TEXT NOT NULL, cwd TEXT NOT NULL, title TEXT NOT NULL, preview TEXT NOT NULL,
            model TEXT, agent_nickname TEXT, is_pinned INTEGER DEFAULT 0, project_id TEXT,
            tokens_used INTEGER DEFAULT 0, archived INTEGER DEFAULT 0
        );
        CREATE TABLE thread_spawn_edges (parent_thread_id TEXT, child_thread_id TEXT PRIMARY KEY, status TEXT);
        INSERT INTO threads VALUES ('t-main', '', \(now), 'vscode', '/tmp/codex-children', 'Main', '', 'codex', '', 0, 'p1', 0, 0);
        INSERT INTO threads VALUES ('t-guard', '', \(now), '{"subagent":{"other":"guardian"}}', '/tmp/codex-children', 'Guard', '', 'codex', 'Guard', 0, 'p1', 0, 0);
        INSERT INTO thread_spawn_edges VALUES ('t-main', 't-guard', 'open');
        INSERT INTO thread_spawn_edges VALUES ('t-main', 't-missing', 'open');
        """
        for i in 1...7 {
            sql += "\nINSERT INTO threads VALUES ('c\(i)', '', \(now - (100 - i * 10)), '{\"subagent\":{\"thread_spawn\":{\"parent_thread_id\":\"t-main\"}}}', '/tmp/codex-children', 'Child \(i)', '', 'codex', 'n\(i)', 0, 'p1', 0, 0);"
            sql += "\nINSERT INTO thread_spawn_edges VALUES ('t-main', 'c\(i)', 'open');"
        }
        try execSQL(dbURL.path, sql)

        let adapter = CodexAdapter(codexDir: dir)
        let res = adapter.collectConversations(maxPerProject: 8, isHUDExpanded: true)
        let conv = try XCTUnwrap(res.projects.first?.conversations.first)
        let subNames = Set(conv.workers.filter { !$0.isMain }.map(\.name))
        XCTAssertEqual(subNames.count, 5)
        XCTAssertFalse(subNames.contains("Guard"))
        XCTAssertFalse(subNames.contains("n1"))
        XCTAssertFalse(subNames.contains("n2"))
        XCTAssertTrue(subNames.contains("n7"))
        XCTAssertTrue(subNames.contains("n3"))
    }

    func testWorkBuddyDoesNotDuplicateAutomationsAcrossSessions() throws {
        let wbDir = try makeTempDir()
        let cbDir = try makeTempDir()
        defer {
            try? FileManager.default.removeItem(at: wbDir)
            try? FileManager.default.removeItem(at: cbDir)
        }

        let now = Int(Date().timeIntervalSince1970)
        let dbURL = wbDir.appendingPathComponent("workbuddy.db")
        let sql = """
        CREATE TABLE sessions (
            id TEXT PRIMARY KEY, cwd TEXT, title TEXT, custom_title TEXT, status TEXT,
            updated_at INTEGER, last_activity_at INTEGER, model TEXT, context_window INTEGER,
            unread INTEGER, is_background_automation INTEGER, deleted_at INTEGER
        );
        CREATE TABLE session_usage (session_id TEXT PRIMARY KEY, used INTEGER, size INTEGER);
        CREATE TABLE automations (id TEXT PRIMARY KEY, name TEXT, status TEXT, deleted_at INTEGER);
        CREATE TABLE automation_runtime_state (automation_id TEXT PRIMARY KEY, running INTEGER, last_error TEXT);
        INSERT INTO sessions VALUES ('s1', '/tmp/wb-dup', 'Auto 1', '', 'idle', \(now - 10), \(now - 10), 'wb', 200000, 0, 1, NULL);
        INSERT INTO sessions VALUES ('s2', '/tmp/wb-dup', 'Auto 2', '', 'idle', \(now - 20), \(now - 20), 'wb', 200000, 0, 1, NULL);
        INSERT INTO sessions VALUES ('s3', '/tmp/wb-dup', 'Auto 3', '', 'idle', \(now - 30), \(now - 30), 'wb', 200000, 0, 1, NULL);
        INSERT INTO automations VALUES ('a1', 'Job 1', 'ACTIVE', NULL);
        INSERT INTO automations VALUES ('a2', 'Job 2', 'ACTIVE', NULL);
        INSERT INTO automation_runtime_state VALUES ('a1', 0, '');
        INSERT INTO automation_runtime_state VALUES ('a2', 0, '');
        """
        try execSQL(dbURL.path, sql)

        let adapter = WorkBuddyAdapter(workbuddyDir: wbDir, codebuddyDir: cbDir)
        let res = adapter.collectConversations(maxPerProject: 8, isHUDExpanded: true)
        let totalBg = res.projects.flatMap(\.conversations).reduce(0) { $0 + ($1.telemetry?.activeBgCount ?? 0) }
        XCTAssertEqual(totalBg, 2)
    }

    func testSSHHostValidationRejectsLeadingDash() {
        XCTAssertFalse(NativeDesktopProbe.isValidSSHHost("-oProxyCommand=id"))
        XCTAssertFalse(NativeDesktopProbe.isValidSSHHost(" -v"))
        XCTAssertFalse(NativeDesktopProbe.isValidSSHHost("host with space"))
        XCTAssertFalse(NativeDesktopProbe.isValidSSHHost(""))
        XCTAssertTrue(NativeDesktopProbe.isValidSSHHost("gpu-box"))
        XCTAssertTrue(NativeDesktopProbe.isValidSSHHost("user@gpu.example.com"))
    }

    func testWorkBuddyDeduplicatesReleasedFromAutomationId() throws {
        let wbDir = try makeTempDir()
        let cbDir = try makeTempDir()
        defer {
            try? FileManager.default.removeItem(at: wbDir)
            try? FileManager.default.removeItem(at: cbDir)
        }

        let now = Int(Date().timeIntervalSince1970)
        let dbURL = wbDir.appendingPathComponent("workbuddy.db")
        let sql = """
        CREATE TABLE sessions (
            id TEXT PRIMARY KEY, cwd TEXT, title TEXT, custom_title TEXT, status TEXT,
            updated_at INTEGER, last_activity_at INTEGER, model TEXT, context_window INTEGER,
            unread INTEGER, is_background_automation INTEGER, deleted_at INTEGER,
            released_from_automation_id TEXT
        );
        CREATE TABLE session_usage (session_id TEXT PRIMARY KEY, used INTEGER, size INTEGER);
        CREATE TABLE automations (id TEXT PRIMARY KEY, name TEXT, status TEXT, deleted_at INTEGER);
        CREATE TABLE automation_runtime_state (automation_id TEXT PRIMARY KEY, running INTEGER, last_error TEXT, running_conversation_id TEXT);
        INSERT INTO sessions VALUES ('s1', '/tmp/wb-rel', 'Auto Run 1', '', 'idle', \(now - 10), \(now - 10), 'wb', 200000, 0, 1, NULL, 'a1');
        INSERT INTO sessions VALUES ('s2', '/tmp/wb-rel', 'Auto Run 2', '', 'idle', \(now - 20), \(now - 20), 'wb', 200000, 0, 1, NULL, 'a1');
        INSERT INTO sessions VALUES ('s3', '/tmp/wb-rel', 'Auto Run 3', '', 'idle', \(now - 30), \(now - 30), 'wb', 200000, 0, 1, NULL, 'a1');
        INSERT INTO automations VALUES ('a1', 'Daily Job', 'ACTIVE', NULL);
        INSERT INTO automation_runtime_state VALUES ('a1', 0, '', '');
        """
        try execSQL(dbURL.path, sql)

        let adapter = WorkBuddyAdapter(workbuddyDir: wbDir, codebuddyDir: cbDir)
        let res = adapter.collectConversations(maxPerProject: 8, isHUDExpanded: true)
        let totalBg = res.projects.flatMap(\.conversations).reduce(0) { $0 + ($1.telemetry?.activeBgCount ?? 0) }
        XCTAssertEqual(totalBg, 1)
    }

    func testCodexResolvesSqliteSubdirAndEnvOverride() throws {
        let dir = try makeTempDir()
        let envDir = try makeTempDir()
        let cfgDir = try makeTempDir()
        defer {
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.removeItem(at: envDir)
            try? FileManager.default.removeItem(at: cfgDir)
        }

        // 1. Default fallback
        XCTAssertEqual(CodexAdapter.resolveStateDB(codexDir: dir, env: [:]).path, dir.appendingPathComponent("state_5.sqlite").path)

        // 2. ~/.codex/sqlite/state_5.sqlite preferred when present
        let subDir = dir.appendingPathComponent("sqlite")
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
        let subDB = subDir.appendingPathComponent("state_5.sqlite")
        try Data().write(to: subDB)
        XCTAssertEqual(CodexAdapter.resolveStateDB(codexDir: dir, env: [:]).path, subDB.path)

        // 3. config.toml sqlite_home overrides sqlite/ subdir
        let cfgDB = cfgDir.appendingPathComponent("state_5.sqlite")
        try Data().write(to: cfgDB)
        try "sqlite_home = \"\(cfgDir.path)\"\n".write(to: dir.appendingPathComponent("config.toml"), atomically: true, encoding: .utf8)
        XCTAssertEqual(CodexAdapter.resolveStateDB(codexDir: dir, env: [:]).path, cfgDB.path)

        // 4. CODEX_SQLITE_HOME env overrides config.toml
        let envDB = envDir.appendingPathComponent("state_5.sqlite")
        try Data().write(to: envDB)
        XCTAssertEqual(CodexAdapter.resolveStateDB(codexDir: dir, env: ["CODEX_SQLITE_HOME": envDir.path]).path, envDB.path)
    }

    func testCursorAdapterReadsWorkspaceAndGlobalComposerData() throws {
        let userDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: userDir) }

        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let wsDir = userDir.appendingPathComponent("workspaceStorage/h1")
        let globalDir = userDir.appendingPathComponent("globalStorage")
        try FileManager.default.createDirectory(at: wsDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: globalDir, withIntermediateDirectories: true)

        try #"{"folder":"file:///tmp/cursor-demo"}"#.write(to: wsDir.appendingPathComponent("workspace.json"), atomically: true, encoding: .utf8)

        let composerPayload = """
        {"allComposers":[
          {"composerId":"cmp-active","name":"Refactor API","subtitle":"Editing handler","lastUpdatedAt":\(nowMs),"unifiedMode":"agent","isArchived":false},
          {"composerId":"cmp-old","name":"Archived chat","subtitle":"","lastUpdatedAt":\(nowMs),"unifiedMode":"chat","isArchived":true}
        ]}
        """
        let wsDB = wsDir.appendingPathComponent("state.vscdb")
        try execSQL(wsDB.path, """
            CREATE TABLE ItemTable (key TEXT PRIMARY KEY, value TEXT);
            INSERT INTO ItemTable VALUES ('composer.composerData', '\(composerPayload)');
            """)

        let globalPayload = #"{"status":"running","modelConfig":{"modelName":"claude-sonnet-4.5"},"contextUsagePercent":42.5}"#
        let globalDB = globalDir.appendingPathComponent("state.vscdb")
        try execSQL(globalDB.path, """
            CREATE TABLE cursorDiskKV (key TEXT PRIMARY KEY, value TEXT);
            INSERT INTO cursorDiskKV VALUES ('composerData:cmp-active', '\(globalPayload)');
            """)

        let adapter = CursorAdapter(cursorUserDir: userDir)
        XCTAssertTrue(adapter.isInstalled())
        XCTAssertFalse(adapter.probeQuota(force: false).available)

        let res = adapter.collectConversations(maxPerProject: 8, isHUDExpanded: true)
        XCTAssertNil(res.error)
        XCTAssertEqual(res.projects.count, 1)
        XCTAssertEqual(res.projects[0].name, "cursor-demo")
        XCTAssertEqual(res.projects[0].conversations.count, 1)
        let conv = res.projects[0].conversations[0]
        XCTAssertEqual(conv.source, .cursor)
        XCTAssertEqual(conv.title, "Refactor API")
        XCTAssertTrue(conv.isRunning)
        XCTAssertEqual(conv.telemetry?.model, "claude-sonnet-4.5")
        XCTAssertEqual(conv.telemetry?.usedPct ?? 0, 42.5, accuracy: 0.1)
    }

    func testCodexQuotaAdaptiveWindowReadsBeyond64KBAndHandlesUTF8() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let now = 1_800_000_000
        let iso = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: TimeInterval(now - 30)))
        let rolloutURL = dir.appendingPathComponent("rollout-large.jsonl")

        let quotaLine = #"{"timestamp":"\#(iso)","type":"event_msg","payload":{"type":"token_count","rate_limits":{"limit_id":"codex","primary":{"used_percent":12.0,"window_minutes":10080,"resets_at":\#(now + 86400)},"plan_type":"pro"}}}"#
        let utf8Filler = #"{"type":"response_item","payload":{"type":"output","text":"工具输出内容中文测试_\#(String(repeating: "日志", count: 500))"}}"#
        var lines = [quotaLine]
        // ~220 KB+ filler beyond the old 64 KB fixed window and beyond the 128 KB first window
        for _ in 0..<80 {
            lines.append(utf8Filler)
        }
        try (lines.joined(separator: "\n") + "\n").write(to: rolloutURL, atomically: true, encoding: .utf8)
        let size = (try FileManager.default.attributesOfItem(atPath: rolloutURL.path)[.size] as? NSNumber)?.int64Value ?? 0
        XCTAssertGreaterThan(size, 200_000)

        var state = CodexQuotaScanner.ScanState()
        let (rem, rst, plan) = CodexQuotaScanner.scanSessionsDir(dir, state: &state, nowEpoch: now)
        XCTAssertEqual(rem ?? -1, 88.0, accuracy: 0.1)
        XCTAssertEqual(rst, now + 86400)
        XCTAssertEqual(plan, "pro")
    }

    func testCodexQuotaSkipsEmptyPremiumAndPrioritizesCodexLimitId() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let now = 1_800_000_000
        let iso1 = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: TimeInterval(now - 100)))
        let iso2 = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: TimeInterval(now - 50)))
        let iso3 = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: TimeInterval(now - 10)))

        let codexRollout = dir.appendingPathComponent("rollout-codex.jsonl")
        let codexLines = [
            #"{"timestamp":"\#(iso1)","type":"event_msg","payload":{"type":"token_count","rate_limits":{"limit_id":"codex","primary":{"used_percent":25.0,"window_minutes":10080,"resets_at":\#(now + 3600)},"plan_type":"pro"}}}"#,
            #"{"timestamp":"\#(iso2)","type":"event_msg","payload":{"type":"token_count","rate_limits":{"limit_id":"other","primary":{"used_percent":60.0,"window_minutes":10080,"resets_at":\#(now + 3600)}}}}"#,
            #"{"timestamp":"\#(iso3)","type":"event_msg","payload":{"type":"token_count","rate_limits":{"limit_id":"premium","primary":null,"secondary":null}}}"#
        ].joined(separator: "\n") + "\n"
        try codexLines.write(to: codexRollout, atomically: true, encoding: .utf8)

        var state = CodexQuotaScanner.ScanState()
        let (rem, _, plan) = CodexQuotaScanner.scanSessionsDir(dir, state: &state, nowEpoch: now)
        XCTAssertEqual(rem ?? -1, 75.0, accuracy: 0.1)
        XCTAssertEqual(plan, "pro")

        // Fallback to non-codex valid record when no codex limit_id exists
        let fallbackDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: fallbackDir) }
        let fbRollout = fallbackDir.appendingPathComponent("rollout-fallback.jsonl")
        let fbLines = [
            #"{"timestamp":"\#(iso2)","type":"event_msg","payload":{"type":"token_count","rate_limits":{"limit_id":"other","primary":{"used_percent":60.0,"window_minutes":10080,"resets_at":\#(now + 3600)}}}}"#,
            #"{"timestamp":"\#(iso3)","type":"event_msg","payload":{"type":"token_count","rate_limits":{"limit_id":"premium","primary":null,"secondary":null}}}"#
        ].joined(separator: "\n") + "\n"
        try fbLines.write(to: fbRollout, atomically: true, encoding: .utf8)

        var fbState = CodexQuotaScanner.ScanState()
        let (fbRem, _, _) = CodexQuotaScanner.scanSessionsDir(fallbackDir, state: &fbState, nowEpoch: now)
        XCTAssertEqual(fbRem ?? -1, 40.0, accuracy: 0.1)
    }

    func testCodexQuotaMonotonicEventEpochPreventsStaleSessionRegression() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let now = 1_800_000_000
        let isoA = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: TimeInterval(now - 60)))
        let isoB = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: TimeInterval(now - 28_800)))

        let sessionA = dir.appendingPathComponent("rollout-a-new.jsonl")
        let sessionB = dir.appendingPathComponent("rollout-b-old.jsonl")

        let lineA = #"{"timestamp":"\#(isoA)","type":"event_msg","payload":{"type":"token_count","rate_limits":{"limit_id":"codex","primary":{"used_percent":2.0,"window_minutes":10080,"resets_at":\#(now + 86400)},"plan_type":"pro"}}}"# + "\n"
        let lineB = #"{"timestamp":"\#(isoB)","type":"event_msg","payload":{"type":"token_count","rate_limits":{"limit_id":"codex","primary":{"used_percent":100.0,"window_minutes":10080,"resets_at":\#(now + 86400)},"plan_type":"pro"}}}"# + "\n"
        try lineA.write(to: sessionA, atomically: true, encoding: .utf8)
        try lineB.write(to: sessionB, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: TimeInterval(now - 60))], ofItemAtPath: sessionA.path)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: TimeInterval(now - 28_800))], ofItemAtPath: sessionB.path)

        var state = CodexQuotaScanner.ScanState()
        let first = CodexQuotaScanner.scanSessionsDir(dir, state: &state, nowEpoch: now)
        XCTAssertEqual(first.0 ?? -1, 98.0, accuracy: 0.1)
        XCTAssertEqual(state.lastEventEpoch, now - 60)

        // Append > 1.2 MB of filler (no rate_limits) to Session A so its 1 MB tail misses lineA.
        let chunk = String(repeating: #"{"type":"response_item","payload":{"text":"output_padding_1234567890"}}"# + "\n", count: 18_000)
        XCTAssertGreaterThan(chunk.utf8.count, 1_200_000)
        let fh = try FileHandle(forWritingTo: sessionA)
        try fh.seekToEnd()
        try fh.write(contentsOf: Data(chunk.utf8))
        try fh.close()
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: TimeInterval(now - 5))], ofItemAtPath: sessionA.path)

        let second = CodexQuotaScanner.scanSessionsDir(dir, state: &state, nowEpoch: now)
        XCTAssertEqual(second.0 ?? -1, 98.0, accuracy: 0.1)
        XCTAssertEqual(state.lastEventEpoch, now - 60)
    }

    func testCodexQuotaSignatureCacheAndResetEpochFlipTo100() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let now = 1_800_000_000
        let resetAt = now + 60
        let iso = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: TimeInterval(now - 30)))
        let rollout = dir.appendingPathComponent("rollout-reset.jsonl")
        let line = #"{"timestamp":"\#(iso)","type":"event_msg","payload":{"type":"token_count","rate_limits":{"limit_id":"codex","primary":{"used_percent":80.0,"window_minutes":10080,"resets_at":\#(resetAt)},"plan_type":"pro"}}}"# + "\n"
        try line.write(to: rollout, atomically: true, encoding: .utf8)

        var state = CodexQuotaScanner.ScanState()
        let beforeReset = CodexQuotaScanner.scanSessionsDir(dir, state: &state, nowEpoch: now)
        XCTAssertEqual(beforeReset.0 ?? -1, 20.0, accuracy: 0.1)

        // Signature unchanged, nowEpoch past resets_at -> must flip to 100.0
        let afterResetCached = CodexQuotaScanner.scanSessionsDir(dir, state: &state, nowEpoch: now + 120)
        XCTAssertEqual(afterResetCached.0 ?? -1, 100.0, accuracy: 0.1)

        // Monotonic fallback path (file overwritten with filler & newer mtime) -> must still flip to 100.0
        let filler = String(repeating: #"{"type":"response_item","payload":{"text":"x"}}"# + "\n", count: 20)
        try filler.write(to: rollout, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: TimeInterval(now + 130))], ofItemAtPath: rollout.path)
        let afterResetFallback = CodexQuotaScanner.scanSessionsDir(dir, state: &state, nowEpoch: now + 150)
        XCTAssertEqual(afterResetFallback.0 ?? -1, 100.0, accuracy: 0.1)
    }

    func testCodexQuotaTracksResumedSessionOutsideNewestThreeDayDirs() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let now = 1_800_000_000
        let isoOld = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: TimeInterval(now - 3600)))
        let isoNew1 = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: TimeInterval(now - 30)))
        let isoNew2 = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: TimeInterval(now - 5)))

        let d01 = dir.appendingPathComponent("2026/12/01")
        for day in ["01", "24", "25", "26"] {
            try FileManager.default.createDirectory(at: dir.appendingPathComponent("2026/12/\(day)"), withIntermediateDirectories: true)
        }
        for (idx, day) in ["24", "25", "26"].enumerated() {
            let f = dir.appendingPathComponent("2026/12/\(day)/rollout-new-\(day).jsonl")
            let line = #"{"timestamp":"\#(isoOld)","type":"event_msg","payload":{"type":"token_count","rate_limits":{"limit_id":"codex","primary":{"used_percent":25.0,"window_minutes":10080,"resets_at":\#(now + 86400)},"plan_type":"pro"}}}"# + "\n"
            try line.write(to: f, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: TimeInterval(now - 3600 + idx))], ofItemAtPath: f.path)
        }

        let resumed = d01.appendingPathComponent("rollout-resumed.jsonl")
        let line1 = #"{"timestamp":"\#(isoNew1)","type":"event_msg","payload":{"type":"token_count","rate_limits":{"limit_id":"codex","primary":{"used_percent":25.0,"window_minutes":10080,"resets_at":\#(now + 86400)},"plan_type":"pro"}}}"# + "\n"
        try line1.write(to: resumed, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: TimeInterval(now - 30))], ofItemAtPath: resumed.path)

        var state = CodexQuotaScanner.ScanState()
        let first = CodexQuotaScanner.scanSessionsDir(dir, state: &state, nowEpoch: now)
        XCTAssertEqual(first.0 ?? -1, 75.0, accuracy: 0.1)

        // Append newer usage to the resumed session in 2026/12/01 -> must invalidate cache and update to 20.0%
        let line2 = #"{"timestamp":"\#(isoNew2)","type":"event_msg","payload":{"type":"token_count","rate_limits":{"limit_id":"codex","primary":{"used_percent":80.0,"window_minutes":10080,"resets_at":\#(now + 86400)},"plan_type":"pro"}}}"# + "\n"
        try (line1 + line2).write(to: resumed, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: TimeInterval(now - 5))], ofItemAtPath: resumed.path)

        let second = CodexQuotaScanner.scanSessionsDir(dir, state: &state, nowEpoch: now)
        XCTAssertEqual(second.0 ?? -1, 20.0, accuracy: 0.1)
    }

    func testCodexQuotaPrefersCodexIn1MBWindowOverNonCodexIn128KB() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let now = 1_800_000_000
        let isoCodex = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: TimeInterval(now - 100)))
        let isoOther = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: TimeInterval(now - 10)))

        let rollout = dir.appendingPathComponent("rollout-mixed.jsonl")
        let codexLine = #"{"timestamp":"\#(isoCodex)","type":"event_msg","payload":{"type":"token_count","rate_limits":{"limit_id":"codex","primary":{"used_percent":25.0,"window_minutes":10080,"resets_at":\#(now + 86400)},"plan_type":"pro"}}}"#
        let padding = String(repeating: #"{"type":"response_item","payload":{"text":"padding_0123456789abcdef_0123456789abcdef"}}"# + "\n", count: 2_300)
        let otherLine = #"{"timestamp":"\#(isoOther)","type":"event_msg","payload":{"type":"token_count","rate_limits":{"limit_id":"other","primary":{"used_percent":60.0,"window_minutes":10080,"resets_at":\#(now + 86400)}}}}"#
        try (codexLine + "\n" + padding + otherLine + "\n").write(to: rollout, atomically: true, encoding: .utf8)
        XCTAssertGreaterThan(padding.utf8.count, 160_000)

        var state = CodexQuotaScanner.ScanState()
        let res = CodexQuotaScanner.scanSessionsDir(dir, state: &state, nowEpoch: now)
        XCTAssertEqual(res.0 ?? -1, 75.0, accuracy: 0.1)
        XCTAssertEqual(res.2, "pro")

        // Cross-file check: newer non-codex file must not beat older codex file
        let xdir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: xdir) }
        let fileOther = xdir.appendingPathComponent("rollout-other.jsonl")
        let fileCodex = xdir.appendingPathComponent("rollout-codex.jsonl")
        try (otherLine + "\n").write(to: fileOther, atomically: true, encoding: .utf8)
        try (codexLine + "\n").write(to: fileCodex, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: TimeInterval(now - 5))], ofItemAtPath: fileOther.path)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: TimeInterval(now - 100))], ofItemAtPath: fileCodex.path)

        var xstate = CodexQuotaScanner.ScanState()
        let xres = CodexQuotaScanner.scanSessionsDir(xdir, state: &xstate, nowEpoch: now)
        XCTAssertEqual(xres.0 ?? -1, 75.0, accuracy: 0.1)
    }

    func testCodexAdapterLongRunningTaskBeyond96KBStaysRunning() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let now = Int(Date().timeIntervalSince1970)
        let isoStart = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: TimeInterval(now - 60)))
        let isoStream = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: TimeInterval(now - 5)))
        let dbURL = dir.appendingPathComponent("state_5.sqlite")
        let rolloutURL = dir.appendingPathComponent("rollout-long.jsonl")

        let startLine = #"{"timestamp":"\#(isoStart)","type":"event_msg","payload":{"type":"task_started"}}"# + "\n"
        let filler = String(repeating: #"{"timestamp":"\#(isoStream)","type":"response_item","payload":{"type":"output","text":"streaming_log_line_0123456789"}}"# + "\n", count: 1_200)
        XCTAssertGreaterThan(filler.utf8.count, 110_000)
        try (startLine + filler).write(to: rolloutURL, atomically: true, encoding: .utf8)

        let sql = """
        CREATE TABLE projects (id TEXT PRIMARY KEY, name TEXT NOT NULL);
        INSERT INTO projects VALUES ('p1', 'demo-long');
        CREATE TABLE threads (
            id TEXT PRIMARY KEY, rollout_path TEXT NOT NULL, updated_at INTEGER NOT NULL,
            source TEXT NOT NULL, cwd TEXT NOT NULL, title TEXT NOT NULL, preview TEXT NOT NULL,
            model TEXT, agent_nickname TEXT, is_pinned INTEGER DEFAULT 0, project_id TEXT,
            tokens_used INTEGER DEFAULT 0, archived INTEGER DEFAULT 0
        );
        CREATE TABLE thread_spawn_edges (parent_thread_id TEXT, child_thread_id TEXT PRIMARY KEY, status TEXT);
        INSERT INTO threads VALUES ('t-long', '\(rolloutURL.path)', \(now), 'vscode', '/tmp/demo-long', 'Long stream', 'Streaming', 'codex-model', '', 0, 'p1', 0, 0);
        """
        try execSQL(dbURL.path, sql)

        let adapter = CodexAdapter(codexDir: dir)
        let runningRes = adapter.collectConversations(maxPerProject: 8, isHUDExpanded: true)
        XCTAssertEqual(runningRes.projects.count, 1)
        XCTAssertTrue(runningRes.projects[0].conversations[0].isRunning)

        // Append task_complete -> must flip isRunning=false and isUnread=true
        let doneLine = #"{"timestamp":"\#(isoStream)","type":"event_msg","payload":{"type":"task_complete"}}"# + "\n"
        let fh = try FileHandle(forWritingTo: rolloutURL)
        try fh.seekToEnd()
        try fh.write(contentsOf: Data(doneLine.utf8))
        try fh.close()

        let doneRes = adapter.collectConversations(maxPerProject: 8, isHUDExpanded: true)
        XCTAssertFalse(doneRes.projects[0].conversations[0].isRunning)
        XCTAssertTrue(doneRes.projects[0].conversations[0].isUnread)
    }

    func testCodexQuotaPureQuotaModeFindsOlderMonthResumedSession() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let now = Int(Date().timeIntervalSince1970)
        let isoOld = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: TimeInterval(now - 3600)))
        let isoNew = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: TimeInterval(now - 10)))

        let sessionsDir = dir.appendingPathComponent("sessions")
        for ym in ["09/05", "10/01", "11/01", "12/01"] {
            try FileManager.default.createDirectory(at: sessionsDir.appendingPathComponent("2026/\(ym)"), withIntermediateDirectories: true)
        }
        for ym in ["10/01", "11/01", "12/01"] {
            let f = sessionsDir.appendingPathComponent("2026/\(ym)/rollout-m.jsonl")
            let line = #"{"timestamp":"\#(isoOld)","type":"event_msg","payload":{"type":"token_count","rate_limits":{"limit_id":"codex","primary":{"used_percent":25.0,"window_minutes":10080,"resets_at":\#(now + 86400)},"plan_type":"pro"}}}"# + "\n"
            try line.write(to: f, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: TimeInterval(now - 3600))], ofItemAtPath: f.path)
        }

        let sepFile = sessionsDir.appendingPathComponent("2026/09/05/rollout-sep.jsonl")
        let sepLine = #"{"timestamp":"\#(isoNew)","type":"event_msg","payload":{"type":"token_count","rate_limits":{"limit_id":"codex","primary":{"used_percent":82.0,"window_minutes":10080,"resets_at":\#(now + 86400)},"plan_type":"pro"}}}"# + "\n"
        try sepLine.write(to: sepFile, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: TimeInterval(now - 10))], ofItemAtPath: sepFile.path)

        let dbURL = dir.appendingPathComponent("state_5.sqlite")
        try execSQL(dbURL.path, """
            CREATE TABLE projects (id TEXT PRIMARY KEY, name TEXT NOT NULL);
            CREATE TABLE threads (
                id TEXT PRIMARY KEY, rollout_path TEXT NOT NULL, updated_at INTEGER NOT NULL,
                source TEXT NOT NULL, cwd TEXT NOT NULL, title TEXT NOT NULL, preview TEXT NOT NULL,
                model TEXT, agent_nickname TEXT, is_pinned INTEGER DEFAULT 0, project_id TEXT,
                tokens_used INTEGER DEFAULT 0, archived INTEGER DEFAULT 0
            );
            CREATE TABLE thread_spawn_edges (parent_thread_id TEXT, child_thread_id TEXT PRIMARY KEY, status TEXT);
            INSERT INTO threads VALUES ('t-sep', '\(sepFile.path)', \(now - 10), 'vscode', '/tmp/sep', 'Resumed Sep', '', 'codex', '', 0, '', 0, 0);
            """)

        // Simulate Pure Quota Mode: call probeQuota WITHOUT ever calling collectConversations()
        let adapter = CodexAdapter(codexDir: dir)
        let slot = adapter.probeQuota(force: true)
        XCTAssertTrue(slot.available)
        XCTAssertEqual(slot.remainingPct ?? -1, 18.0, accuracy: 0.1)
    }

    func testCodexAdapterSingleOversizedRecordBeyond512KBStaysRunning() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let now = Int(Date().timeIntervalSince1970)
        let isoStart = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: TimeInterval(now - 30)))
        let dbURL = dir.appendingPathComponent("state_5.sqlite")
        let rolloutURL = dir.appendingPathComponent("rollout-huge-single.jsonl")

        let startLine = #"{"timestamp":"\#(isoStart)","type":"event_msg","payload":{"type":"task_started"}}"# + "\n"
        let hugeBlob = String(repeating: "A", count: 600_000)
        let hugeLine = #"{"timestamp":"\#(isoStart)","type":"response_item","payload":{"type":"output","data":"\#(hugeBlob)"}}"# + "\n"
        try (startLine + hugeLine).write(to: rolloutURL, atomically: true, encoding: .utf8)

        try execSQL(dbURL.path, """
            CREATE TABLE projects (id TEXT PRIMARY KEY, name TEXT NOT NULL);
            INSERT INTO projects VALUES ('p1', 'demo-huge');
            CREATE TABLE threads (
                id TEXT PRIMARY KEY, rollout_path TEXT NOT NULL, updated_at INTEGER NOT NULL,
                source TEXT NOT NULL, cwd TEXT NOT NULL, title TEXT NOT NULL, preview TEXT NOT NULL,
                model TEXT, agent_nickname TEXT, is_pinned INTEGER DEFAULT 0, project_id TEXT,
                tokens_used INTEGER DEFAULT 0, archived INTEGER DEFAULT 0
            );
            CREATE TABLE thread_spawn_edges (parent_thread_id TEXT, child_thread_id TEXT PRIMARY KEY, status TEXT);
            INSERT INTO threads VALUES ('t-huge', '\(rolloutURL.path)', \(now), 'vscode', '/tmp/demo-huge', 'Huge output', 'Image payload', 'codex-model', '', 0, 'p1', 0, 0);
            """)

        let adapter = CodexAdapter(codexDir: dir)
        let res = adapter.collectConversations(maxPerProject: 8, isHUDExpanded: true)
        XCTAssertEqual(res.projects.count, 1)
        XCTAssertTrue(res.projects[0].conversations[0].isRunning)
    }

    func testUpdateCheckerSemanticVersionComparison() {
        XCTAssertTrue(UpdateChecker.isNewerVersion("v1.0.1", than: "1.0.0"))
        XCTAssertTrue(UpdateChecker.isNewerVersion("v1.1.0", than: "1.0.9"))
        XCTAssertTrue(UpdateChecker.isNewerVersion("1.0.0", than: "1.0.0-beta.1"))
        XCTAssertFalse(UpdateChecker.isNewerVersion("v1.0.0", than: "1.0.0"))
        XCTAssertFalse(UpdateChecker.isNewerVersion("v0.9.9", than: "1.0.0"))
        XCTAssertFalse(UpdateChecker.isNewerVersion("v1.0.0-beta.1", than: "1.0.0"))
    }

    func testSQLiteReadOnlyDoesNotCreateWalOrShmFilesInClosedWalDirectory() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let dbURL = dir.appendingPathComponent("closed_wal.sqlite")
        try execSQL(dbURL.path, """
            PRAGMA journal_mode=WAL;
            CREATE TABLE notes (id INTEGER PRIMARY KEY, body TEXT);
            INSERT INTO notes VALUES (1, 'checkpointed');
            PRAGMA wal_checkpoint(TRUNCATE);
            """)

        let fm = FileManager.default
        try? fm.removeItem(atPath: dbURL.path + "-shm")
        try? fm.removeItem(atPath: dbURL.path + "-wal")
        XCTAssertFalse(fm.fileExists(atPath: dbURL.path + "-shm"))
        XCTAssertFalse(fm.fileExists(atPath: dbURL.path + "-wal"))

        guard let db = SQLiteReadOnly.open(path: dbURL.path) else {
            return XCTFail("Expected SQLiteReadOnly.open to succeed on cleanly closed WAL DB")
        }
        defer { sqlite3_close(db) }

        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        XCTAssertEqual(sqlite3_prepare_v2(db, "SELECT body FROM notes WHERE id = 1", -1, &stmt, nil), SQLITE_OK)
        XCTAssertEqual(sqlite3_step(stmt), SQLITE_ROW)
        XCTAssertEqual(SQLiteReadOnly.columnText(stmt, 0), "checkpointed")
        XCTAssertFalse(fm.fileExists(atPath: dbURL.path + "-shm"))
        XCTAssertFalse(fm.fileExists(atPath: dbURL.path + "-wal"))
    }

    func testSQLiteReadOnlyReadsUnrecoveredWalWithoutWritingSourceDirectory() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let dbURL = dir.appendingPathComponent("live_wal.sqlite")
        var writer: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbURL.path, &writer), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(writer, "PRAGMA journal_mode=WAL; CREATE TABLE notes (id INTEGER PRIMARY KEY, body TEXT); INSERT INTO notes VALUES (1, 'in-wal');", nil, nil, nil), SQLITE_OK)

        // Simulate an uncheckpointed WAL left behind without a -shm file by copying DB + WAL to a separate folder.
        let srcDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: srcDir) }
        let copiedDB = srcDir.appendingPathComponent("state.sqlite")
        let fm = FileManager.default
        try fm.copyItem(at: dbURL, to: copiedDB)
        if fm.fileExists(atPath: dbURL.path + "-wal") {
            try fm.copyItem(atPath: dbURL.path + "-wal", toPath: copiedDB.path + "-wal")
        }
        sqlite3_close(writer)

        XCTAssertFalse(fm.fileExists(atPath: copiedDB.path + "-shm"))

        guard let db = SQLiteReadOnly.open(path: copiedDB.path) else {
            return XCTFail("Expected SQLiteReadOnly.open to succeed on staged WAL copy")
        }
        defer { sqlite3_close(db) }

        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        XCTAssertEqual(sqlite3_prepare_v2(db, "SELECT body FROM notes WHERE id = 1", -1, &stmt, nil), SQLITE_OK)
        XCTAssertEqual(sqlite3_step(stmt), SQLITE_ROW)
        XCTAssertEqual(SQLiteReadOnly.columnText(stmt, 0), "in-wal")
        XCTAssertFalse(fm.fileExists(atPath: copiedDB.path + "-shm"))
    }

    func testCodexAdapterExcludesHeadlessExecFromUnreadAndEnforcesTwoHourWindow() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let now = Int(Date().timeIntervalSince1970)
        let isoRecent = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: TimeInterval(now - 10)))
        let isoOld = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: TimeInterval(now - 10800)))

        let execRollout = dir.appendingPathComponent("rollout-exec.jsonl")
        let recentRollout = dir.appendingPathComponent("rollout-recent.jsonl")
        let oldRollout = dir.appendingPathComponent("rollout-old.jsonl")

        let recentLine = #"{"timestamp":"\#(isoRecent)","type":"event_msg","payload":{"type":"task_complete"}}"# + "\n"
        let oldLine = #"{"timestamp":"\#(isoOld)","type":"event_msg","payload":{"type":"task_complete"}}"# + "\n"
        try recentLine.write(to: execRollout, atomically: true, encoding: .utf8)
        try recentLine.write(to: recentRollout, atomically: true, encoding: .utf8)
        try oldLine.write(to: oldRollout, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: TimeInterval(now - 10))], ofItemAtPath: execRollout.path)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: TimeInterval(now - 10))], ofItemAtPath: recentRollout.path)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: TimeInterval(now - 10800))], ofItemAtPath: oldRollout.path)

        let dbURL = dir.appendingPathComponent("state_5.sqlite")
        try execSQL(dbURL.path, """
            CREATE TABLE projects (id TEXT PRIMARY KEY, name TEXT NOT NULL);
            CREATE TABLE threads (
                id TEXT PRIMARY KEY, rollout_path TEXT NOT NULL, updated_at INTEGER NOT NULL,
                source TEXT NOT NULL, cwd TEXT NOT NULL, title TEXT NOT NULL, preview TEXT NOT NULL,
                model TEXT, agent_nickname TEXT, is_pinned INTEGER DEFAULT 0, project_id TEXT,
                tokens_used INTEGER DEFAULT 0, archived INTEGER DEFAULT 0
            );
            CREATE TABLE thread_spawn_edges (parent_thread_id TEXT, child_thread_id TEXT PRIMARY KEY, status TEXT);
            INSERT INTO threads VALUES ('t-exec', '\(execRollout.path)', \(now - 10), 'exec', '/tmp/p1', 'Headless', '', 'codex', '', 0, '', 0, 0);
            INSERT INTO threads VALUES ('t-recent', '\(recentRollout.path)', \(now - 10), 'vscode', '/tmp/p2', 'Recent UI', '', 'codex', '', 0, '', 0, 0);
            INSERT INTO threads VALUES ('t-old', '\(oldRollout.path)', \(now - 10800), 'vscode', '/tmp/p3', 'Old UI', '', 'codex', '', 0, '', 0, 0);
            """)

        let adapter = CodexAdapter(codexDir: dir)
        let res = adapter.collectConversations(maxPerProject: 8, isHUDExpanded: true)
        let byId = Dictionary(uniqueKeysWithValues: res.projects.flatMap(\.conversations).map { ($0.nativeSessionId ?? $0.id, $0) })

        XCTAssertEqual(byId["t-exec"]?.isUnread, false)
        XCTAssertEqual(byId["t-recent"]?.isUnread, true)
        XCTAssertEqual(byId["t-old"]?.isUnread, false)
    }

    func testClaudeCodeAdapterEnforcesTwoHourUnreadWindow() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let projDir = dir.appendingPathComponent("projects/demo-cc")
        try FileManager.default.createDirectory(at: projDir, withIntermediateDirectories: true)

        let now = Int(Date().timeIntervalSince1970)
        let isoRecent = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: TimeInterval(now - 60)))
        let isoOld = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: TimeInterval(now - 10800)))

        let recentFile = projDir.appendingPathComponent("cc-recent.jsonl")
        let oldFile = projDir.appendingPathComponent("cc-old.jsonl")

        let recentLine = #"{"timestamp":"\#(isoRecent)","type":"assistant","cwd":"/tmp/cc-r","message":{"role":"assistant","content":[{"type":"text","text":"Done recent"}]}}"# + "\n"
        let oldLine = #"{"timestamp":"\#(isoOld)","type":"assistant","cwd":"/tmp/cc-o","message":{"role":"assistant","content":[{"type":"text","text":"Done old"}]}}"# + "\n"
        try recentLine.write(to: recentFile, atomically: true, encoding: .utf8)
        try oldLine.write(to: oldFile, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: TimeInterval(now - 60))], ofItemAtPath: recentFile.path)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: TimeInterval(now - 10800))], ofItemAtPath: oldFile.path)

        let adapter = ClaudeCodeAdapter(claudeDir: dir, quotaCacheURL: dir.appendingPathComponent("missing.json"))
        let res = adapter.collectConversations(maxPerProject: 8, isHUDExpanded: true)
        let byId = Dictionary(uniqueKeysWithValues: res.projects.flatMap(\.conversations).map { ($0.nativeSessionId ?? $0.id, $0) })

        XCTAssertEqual(byId["cc-recent"]?.isUnread, true)
        XCTAssertEqual(byId["cc-old"]?.isUnread, false)
    }

    func testCodexQuotaHintScanUpdatesWithoutFullDirSweep() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let now = 1_800_000_000
        let iso1 = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: TimeInterval(now - 60)))
        let iso2 = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: TimeInterval(now - 5)))

        let rollout = dir.appendingPathComponent("rollout-hint.jsonl")
        let line1 = #"{"timestamp":"\#(iso1)","type":"event_msg","payload":{"type":"token_count","rate_limits":{"limit_id":"codex","primary":{"used_percent":40.0,"window_minutes":10080,"resets_at":\#(now + 86400)},"plan_type":"pro"}}}"# + "\n"
        try line1.write(to: rollout, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: TimeInterval(now - 60))], ofItemAtPath: rollout.path)

        var state = CodexQuotaScanner.ScanState()
        let first = CodexQuotaScanner.scanHintRollouts([rollout.path], state: &state, nowEpoch: now)
        XCTAssertEqual(first.0 ?? -1, 60.0, accuracy: 0.1)

        // Append reset signal (0% used -> 100% remaining)
        let line2 = #"{"timestamp":"\#(iso2)","type":"event_msg","payload":{"type":"token_count","rate_limits":{"limit_id":"codex","primary":{"used_percent":0.0,"window_minutes":10080,"resets_at":\#(now + 604800)},"plan_type":"pro"}}}"# + "\n"
        try (line1 + line2).write(to: rollout, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: TimeInterval(now - 5))], ofItemAtPath: rollout.path)

        let second = CodexQuotaScanner.scanHintRollouts([rollout.path], state: &state, nowEpoch: now)
        XCTAssertEqual(second.0 ?? -1, 100.0, accuracy: 0.1)
    }

    func testQuotaResetJitterWithin60SecondsPreservesPreviousReset() {
        let prev = HarnessQuotaSlot(
            harness: .codex, remainingPct: 62.0, resetEpoch: 1_800_000_000,
            resetLabel: "2d left", plan: "pro", source: "codex_rollout", available: true
        )
        let jitter = HarnessQuotaSlot(
            harness: .codex, remainingPct: 62.0, resetEpoch: 1_800_000_002,
            resetLabel: "2d left", plan: "pro", source: "codex_rollout", available: true
        )
        let stabilized = MultiHarnessStateCollector.stabilizeResetJitter(newSlot: jitter, previous: prev)
        XCTAssertEqual(stabilized.resetEpoch, 1_800_000_000)

        let realShift = HarnessQuotaSlot(
            harness: .codex, remainingPct: 100.0, resetEpoch: 1_800_604_800,
            resetLabel: "7d left", plan: "pro", source: "codex_rollout", available: true
        )
        let shifted = MultiHarnessStateCollector.stabilizeResetJitter(newSlot: realShift, previous: prev)
        XCTAssertEqual(shifted.resetEpoch, 1_800_604_800)
    }

    func testAntigravityResolveCachedSlotRecomputesCountdownAndMarksStale() {
        let sampled = 1_800_000_000
        let reset = sampled + 7200 // 2h after sampling
        let cached = HarnessQuotaSlot(
            harness: .antigravity,
            remainingPct: 74.0,
            resetEpoch: reset,
            resetLabel: "2h 0m",
            plan: nil,
            source: "agy_cli",
            available: true,
            sampledEpoch: sampled
        )

        // Fresh countdown recomputed as wall clock moves forward by 1 hour
        let oneHourLater = AntigravityAdapter.resolveCachedSlot(
            cached: cached,
            sampledEpoch: sampled,
            nowEpoch: sampled + 3600,
            probeFailed: false
        )
        XCTAssertEqual(oneHourLater?.available, true)
        XCTAssertEqual(oneHourLater?.remainingPct, 74.0)
        XCTAssertNotEqual(oneHourLater?.resetLabel, "2h 0m")

        // Transient failure >= 300s after sample marks stale and clears remainingPct
        let staleAfterFail = AntigravityAdapter.resolveCachedSlot(
            cached: cached,
            sampledEpoch: sampled,
            nowEpoch: sampled + 360,
            probeFailed: true
        )
        XCTAssertEqual(staleAfterFail?.available, false)
        XCTAssertNil(staleAfterFail?.remainingPct)
        XCTAssertEqual(staleAfterFail?.source, "stale")
        XCTAssertFalse((staleAfterFail?.resetLabel ?? "").isEmpty)

        // Even without probe failure, passing resetEpoch invalidates stale balance/countdown
        let pastReset = AntigravityAdapter.resolveCachedSlot(
            cached: cached,
            sampledEpoch: sampled,
            nowEpoch: reset + 10,
            probeFailed: false
        )
        XCTAssertEqual(pastReset?.available, false)
        XCTAssertNil(pastReset?.remainingPct)
        XCTAssertNil(pastReset?.resetEpoch)
        XCTAssertEqual(pastReset?.source, "stale")
        XCTAssertFalse((pastReset?.resetLabel ?? "").isEmpty)
    }
}
