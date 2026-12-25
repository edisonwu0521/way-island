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
        XCTAssertEqual(demoEn.quota?.slots.count, 4)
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
}
