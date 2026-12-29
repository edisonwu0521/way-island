import Foundation
import SQLite3

// MARK: - Minimal Wire-Format Protobuf Decoder

final class ProtoMsg {
    private enum FieldValue {
        case varint(UInt64)
        case bytes(Data)
    }

    private var fields: [Int: [FieldValue]] = [:]

    init(_ data: Data?) {
        guard let data, !data.isEmpty else { return }
        data.withUnsafeBytes { rawBuf in
            let n = rawBuf.count
            guard let ptr = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return }
            var pos = 0
            while pos < n {
                guard let (tag, nextPos) = Self.readVarint(ptr, n, pos) else { break }
                pos = nextPos
                let fn = Int(tag >> 3)
                let wt = tag & 7
                if fn <= 0 { break }
                switch wt {
                case 0:
                    guard let (v, p2) = Self.readVarint(ptr, n, pos) else { return }
                    pos = p2
                    fields[fn, default: []].append(.varint(v))
                case 2:
                    guard let (lenU64, p2) = Self.readVarint(ptr, n, pos) else { return }
                    guard lenU64 <= UInt64(n - p2) else { return }
                    let len = Int(lenU64)
                    let slice = Data(bytes: ptr.advanced(by: p2), count: len)
                    pos = p2 + len
                    fields[fn, default: []].append(.bytes(slice))
                case 1:
                    guard n - pos >= 8 else { return }
                    let slice = Data(bytes: ptr.advanced(by: pos), count: 8)
                    pos += 8
                    fields[fn, default: []].append(.bytes(slice))
                case 5:
                    guard n - pos >= 4 else { return }
                    let slice = Data(bytes: ptr.advanced(by: pos), count: 4)
                    pos += 4
                    fields[fn, default: []].append(.bytes(slice))
                default:
                    return
                }
            }
        }
    }

    private static func readVarint(_ ptr: UnsafePointer<UInt8>, _ count: Int, _ start: Int) -> (UInt64, Int)? {
        var val: UInt64 = 0
        var shift: UInt64 = 0
        var pos = start
        while pos < count {
            let b = ptr[pos]
            pos += 1
            if shift == 63 && b > 1 { return nil }
            val |= UInt64(b & 0x7F) << shift
            if (b & 0x80) == 0 {
                return (val, pos)
            }
            shift += 7
        }
        return nil
    }

    func has(_ fn: Int) -> Bool {
        fields[fn] != nil
    }

    var isEmpty: Bool {
        fields.isEmpty
    }

    func int(_ fn: Int, signed32: Bool = false) -> Int {
        guard let list = fields[fn], let last = list.last else { return 0 }
        guard case .varint(let raw) = last else { return 0 }
        let signed = Int64(bitPattern: raw)
        if signed32 {
            return Int(signed)
        }
        return raw <= UInt64(Int.max) ? Int(raw) : Int(clamping: signed)
    }

    func bytes(_ fn: Int) -> Data {
        guard let list = fields[fn], let last = list.last else { return Data() }
        guard case .bytes(let d) = last else { return Data() }
        return d
    }

    func str(_ fn: Int) -> String {
        let d = bytes(fn)
        guard !d.isEmpty else { return "" }
        return String(decoding: d, as: UTF8.self)
    }

    func msg(_ fn: Int) -> ProtoMsg? {
        guard let list = fields[fn] else { return nil }
        var byteVals: [Data] = []
        for v in list {
            if case .bytes(let d) = v {
                byteVals.append(d)
            }
        }
        guard !byteVals.isEmpty else { return nil }
        if byteVals.count == 1 {
            return ProtoMsg(byteVals[0])
        }
        var joined = Data()
        for d in byteVals { joined.append(d) }
        return ProtoMsg(joined)
    }

    func msgs(_ fn: Int) -> [ProtoMsg] {
        guard let list = fields[fn] else { return [] }
        var out: [ProtoMsg] = []
        for v in list {
            if case .bytes(let d) = v {
                out.append(ProtoMsg(d))
            }
        }
        return out
    }
}

// MARK: - Parsed Step & Native Telemetry Inspector

private struct ParsedStep {
    let pos: Int
    let idx: Int
    var pb: ProtoMsg
    var type: Int
    var status: Int
    var md: ProtoMsg
    let taskDetails: ProtoMsg?
    var viewFileOverride: ProtoMsg?
    var genericPB: ProtoMsg?

    init(pos: Int, idx: Int, payload: Data?, stepType: Int, status: Int, metadata: Data?, taskDetails: Data?) {
        self.pos = pos
        self.idx = idx
        self.pb = ProtoMsg(payload)
        self.type = self.pb.has(1) ? self.pb.int(1) : stepType
        self.status = self.pb.has(4) ? self.pb.int(4) : status
        self.md = self.pb.msg(5) ?? ProtoMsg(metadata)
        self.taskDetails = (taskDetails?.isEmpty == false) ? ProtoMsg(taskDetails) : nil
        self.viewFileOverride = nil
        self.genericPB = nil
        if self.type == 132 {
            rehydrate()
        }
    }

    private mutating func rehydrate() {
        guard let generic = pb.msg(140) else { return }
        genericPB = generic
        if let original = Self.packedOriginalStep(generic) {
            pb = ProtoMsg(original)
            type = pb.int(1)
            md = pb.msg(5) ?? ProtoMsg(nil)
            return
        }
        guard let tc = md.msg(4) else { return }
        let toolName = tc.str(2)
        guard toolName == "view_file" || toolName == "read_file" else { return }
        let args = NativeTelemetryInspector.parseJSONDict(tc.str(3))
        let path: String = {
            for k in ["AbsolutePath", "Path", "FilePath"] {
                if let s = args[k] as? String, !s.isEmpty { return s }
            }
            return ""
        }()
        if !path.isEmpty {
            let pBytes = Data(path.utf8)
            var buf = Data([0x0A])
            buf.append(Self.encodeVarint(UInt64(pBytes.count)))
            buf.append(pBytes)
            if path.replacingOccurrences(of: "\\", with: "/").hasSuffix("/SKILL.md") {
                buf.append(contentsOf: [0x88, 0x01, 0x01])
            }
            type = 8
            viewFileOverride = ProtoMsg(buf)
        }
    }

    private static func packedOriginalStep(_ generic: ProtoMsg) -> Data? {
        guard let result = generic.msg(2) else { return nil }
        if let payload = result.msg(6), payload.str(1).hasSuffix("/gemini_coder.Step") {
            return payload.bytes(2)
        }
        for entry in result.msgs(5) where entry.str(1) == "__original_cortex_step" {
            if let value = entry.msg(2), value.str(1).hasSuffix("/gemini_coder.Step") {
                return value.bytes(2)
            }
        }
        return nil
    }

    private static func encodeVarint(_ value: UInt64) -> Data {
        var n = value
        var out = Data()
        while true {
            var b = UInt8(n & 0x7F)
            n >>= 7
            if n != 0 {
                b |= 0x80
                out.append(b)
            } else {
                out.append(b)
                return out
            }
        }
    }

    func payload(_ fn: Int) -> ProtoMsg? {
        if fn == 14, let ov = viewFileOverride { return ov }
        return pb.msg(fn)
    }
}

final class NativeTelemetryInspector: @unchecked Sendable {
    static let shared = NativeTelemetryInspector()

    private let conversationsDir: URL
    private let modelCatalogURL: URL
    private let catalogLock = NSLock()
    private var catalogMtimeNs: Int64 = 0
    private var catalogData: [String: Any] = [:]

    private static let warnThreshold = 160_000
    private static let dangerThreshold = 200_000

    private static let stepViewFile = 14
    private static let stepUserInput = 19
    private static let stepPlannerResponse = 20
    private static let stepCheckpoint = 30
    private static let stepGeneric = 140
    private static let statusDone = 3

    private static let tokenSystemPrompt = 1
    private static let tokenTools = 2
    private static let tokenRules = 3
    private static let tokenMcpTools = 4
    private static let tokenSkills = 5
    private static let tokenSubagents = 6
    private static let tokenChatMessages = 7
    private static let tokenWorkflows = 8
    private static let tokenPlugins = 9
    private static let tokenFlows = 10

    private static let nativeContextWindows: [(String, Int)] = [
        ("claude-opus-4-6", 250_000),
        ("claude-sonnet-4-6", 250_000),
        ("claude-", 1_000_000),
        ("gpt-oss-", 131_072),
        ("gemini-", 1_048_576),
    ]

    private static let stepTypes: [String: Int] = [
        "UNSPECIFIED": 0, "DUMMY": 1, "FINISH": 2, "PLAN_INPUT": 3, "MQUERY": 4, "CODE_ACTION": 5,
        "GIT_COMMIT": 6, "GREP_SEARCH": 7, "VIEW_FILE": 8, "LIST_DIRECTORY": 9, "COMPILE": 10,
        "VIEW_CODE_ITEM": 13, "USER_INPUT": 14, "PLANNER_RESPONSE": 15, "ERROR_MESSAGE": 17,
        "RUN_COMMAND": 21, "CHECKPOINT": 23, "PROPOSE_CODE": 24, "FIND": 25, "SUGGESTED_RESPONSES": 27,
        "COMMAND_STATUS": 28, "MEMORY": 29, "READ_URL_CONTENT": 31, "VIEW_CONTENT_CHUNK": 32,
        "SEARCH_WEB": 33, "RETRIEVE_MEMORY": 34, "MCP_TOOL": 38, "MANAGER_FEEDBACK": 39,
        "TOOL_CALL_PROPOSAL": 40, "TOOL_CALL_CHOICE": 41, "TRAJECTORY_CHOICE": 42, "CLIPBOARD": 45,
        "VIEW_FILE_OUTLINE": 47, "POST_PR_REVIEW": 49, "LIST_RESOURCES": 51, "READ_RESOURCE": 52,
        "LINT_DIFF": 53, "FIND_ALL_REFERENCES": 54, "BRAIN_UPDATE": 55, "OPEN_BROWSER_URL": 56,
        "RUN_EXTENSION_CODE": 57, "PROPOSAL_FEEDBACK": 59, "TRAJECTORY_SEARCH": 60,
        "EXECUTE_BROWSER_JAVASCRIPT": 61, "LIST_BROWSER_PAGES": 62, "CAPTURE_BROWSER_SCREENSHOT": 63,
        "CLICK_BROWSER_PIXEL": 64, "READ_TERMINAL": 65, "CAPTURE_BROWSER_CONSOLE_LOGS": 66,
        "READ_BROWSER_PAGE": 67, "BROWSER_GET_DOM": 68, "CODE_SEARCH": 73, "BROWSER_INPUT": 74,
        "BROWSER_MOVE_MOUSE": 75, "BROWSER_SELECT_OPTION": 76, "BROWSER_SCROLL_UP": 77,
        "BROWSER_SCROLL_DOWN": 78, "BROWSER_CLICK_ELEMENT": 79, "BROWSER_PRESS_KEY": 80,
        "TASK_BOUNDARY": 81, "NOTIFY_USER": 82, "CODE_ACKNOWLEDGEMENT": 83, "INTERNAL_SEARCH": 84,
        "BROWSER_SUBAGENT": 85, "FILE_CHANGE": 86, "MOVE": 87, "BROWSER_SCROLL": 88,
        "KNOWLEDGE_GENERATION": 89, "EPHEMERAL_MESSAGE": 90, "GENERATE_IMAGE": 91,
        "DELETE_DIRECTORY": 92, "COMPILE_APPLET": 93, "INSTALL_APPLET_DEPENDENCIES": 94,
        "INSTALL_APPLET_PACKAGE": 95, "BROWSER_RESIZE_WINDOW": 96, "BROWSER_DRAG_PIXEL_TO_PIXEL": 97,
        "CONVERSATION_HISTORY": 98, "KNOWLEDGE_ARTIFACTS": 99, "SEND_COMMAND_INPUT": 100,
        "SYSTEM_MESSAGE": 101, "WAIT": 102, "AGENCY_TOOL_CALL": 103, "CIDER_AGENT_DUMMY": 104,
        "BUILD_CLEANER": 105, "BLAZE_BUILD_TARGETS": 106, "BLAZE_TEST_TARGETS": 107,
        "SET_UP_FIREBASE": 108, "MOMA": 109, "RESTART_DEV_SERVER": 110, "DEPLOY_FIREBASE": 111,
        "SHELL_EXEC": 112, "BROWSER_MOUSE_WHEEL": 113, "LINT_APPLET": 114, "KI_INSERTION": 116,
        "RETRIEVE_CONTENT": 117, "CRITIQUE": 118, "FINDINGS": 119, "BROWSER_MOUSE_UP": 120,
        "BROWSER_MOUSE_DOWN": 121, "WORKSPACE_API": 122, "BROWSER_LIST_NETWORK_REQUESTS": 123,
        "BROWSER_GET_NETWORK_REQUEST": 124, "BROWSER_REFRESH_PAGE": 125, "EDIT_NOTEBOOK": 126,
        "INVOKE_SUBAGENT": 127, "WRITE_BLOB": 128, "READ_NOTEBOOK": 129, "PROPOSE_AI_COMMENTS": 130,
        "START_CODE_REVIEW": 131, "GENERIC": 132, "SET_UP_CLOUD_SQL": 133, "EXECUTE_NOTEBOOK": 134,
        "CLOUD_SQL_UPDATE_SCHEMA": 135, "RPC_ACTION": 136, "CLOUD_SQL_EXECUTE_SQL": 137,
        "ASK_QUESTION": 138, "DIRECTORY_RULES": 139, "TOOL_SEARCH": 140,
    ]

    private static let taskStatusNames: [Int: String] = [
        2: "running", 3: "done", 4: "error", 6: "cancelled",
    ]

    private static let rxLeadingMentions = try! NSRegularExpression(pattern: #"^(?:@[a-zA-Z0-9_-]+\s+){3,}"#)
    private static let rxLeadingTag = try! NSRegularExpression(pattern: #"^\s*\[(?:done|ok|completed|info|warn|todo)\]\s*"#, options: [.caseInsensitive])
    private static let rxHeading = try! NSRegularExpression(pattern: #"#{1,6}\s*"#)
    private static let rxMultiSpace = try! NSRegularExpression(pattern: #"\s+"#)
    private static let rxTimer = try! NSRegularExpression(pattern: #"^(?:(\d+)h\s*)?(?:(\d+)m\s*)?(?:(\d+)d\s*)?timer$"#, options: [.caseInsensitive])
    private static let rxCron = try! NSRegularExpression(pattern: #"^cron\s*\(([^)]+)\)$"#, options: [.caseInsensitive])
    private static let rxCronHourly = try! NSRegularExpression(pattern: #"every\s+hour\s+at\s+minute\s+(\d+)"#, options: [.caseInsensitive])
    private static let rxBracketPrefix = try! NSRegularExpression(pattern: #"^\[[^\]]+\]\s*"#)
    private static let rxCodexCmd = try! NSRegularExpression(pattern: #"(?:^|[\s"'/;&|])codex(?:\s+(?:exec|review|apply|chat|e)\b|\s+-[a-zA-Z])|codex-cli/CodexCLI"#, options: [.caseInsensitive])
    private static let rxConvId = try! NSRegularExpression(pattern: #""conversationId"\s*:\s*"([0-9a-fA-F-]+)""#)
    private static let rxUUID = try! NSRegularExpression(pattern: #"^[0-9a-fA-F-]+$"#)

    private init() {
        let agyDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gemini/antigravity")
        self.conversationsDir = agyDir.appendingPathComponent("conversations")
        self.modelCatalogURL = agyDir.appendingPathComponent("sidecar_data/antigravity-status-bar/context/data/model-catalog.json")
    }

    func inspect(convId: String, includeBgLogs: Bool) -> (telemetry: TelemetryInfo, lastStepCategory: String, pendingInputReason: String)? {
        let dbURL = conversationsDir.appendingPathComponent("\(convId).db")
        guard FileManager.default.fileExists(atPath: dbURL.path) else { return nil }
        guard let (steps, gens, pendingReason) = loadDB(at: dbURL) else { return nil }

        let catalog = loadCatalog()
        let activeGen = selectActiveGen(steps: steps, gens: gens)
        let catEntry = activeGen.flatMap { lookupCatalogEntry(catalog: catalog, gen: $0) } ?? [:]
        let catMax = safeMaxTokens(catEntry["maxTokens"])
        let limit = catMax > 0 ? catMax : contextLimit(gen: activeGen)
        let st = collectStats(steps: steps, gen: activeGen, limit: limit)

        let rawModel = {
            let catDisp = safeStr(catEntry["displayName"])
            if !catDisp.isEmpty { return catDisp }
            if let activeGen { return modelName(gen: activeGen) }
            return "Unknown"
        }()

        let used = st.total
        let usedPct = limit > 0 ? (min(100.0, Double(used) / Double(limit) * 100.0) * 10.0).rounded() / 10.0 : 0.0
        let alertLevel: String = {
            if st.compacted { return "ok" }
            if used >= Self.dangerThreshold { return "danger" }
            if used >= Self.warnThreshold { return "warn" }
            return "ok"
        }()

        var segMeta: [(String, String, String, Int)] = [
            ("system", "系统设定", "emerald", st.systemPrompt + st.systemTools + st.systemOverhead),
            ("user", "我的输入", "sky", st.user),
            ("agent", "助手回复", "indigo", st.agent),
            ("tools", "工具数据", "amber", st.tool),
            ("custom", "规则与技能", "pink", st.rules + st.skills + st.subagents + st.legacyWorkflows + st.workflows + st.plugins + st.mcpTools),
        ]
        if st.systemMessages > 0 {
            segMeta.append(("sysmsg", "系统消息", "slate", st.systemMessages))
        }
        let segments: [ContextSegment] = segMeta.compactMap { (key, label, colorKey, tok) in
            guard tok > 0 else { return nil }
            let pct = limit > 0 ? (Double(tok) / Double(limit) * 100.0 * 100.0).rounded() / 100.0 : 0.0
            return ContextSegment(key: key, name: label, colorKey: colorKey, tokens: tok, pct: pct)
        }

        let (cacheLast, cacheSession) = collectCacheStats(gens: gens)
        let thinkingPct = collectOutputStats(gens: gens)
        let (bgTasks, activeBgCount, codexActive, codexTask) = extractBackgroundTasks(steps: steps, dbURL: dbURL, includeLogs: includeBgLogs)

        let activeCkTitle: String = {
            guard st.activeCheckpoint >= 0,
                  let ck = st.checkpoints.first(where: { $0.index == st.activeCheckpoint }) else { return "" }
            let raw = !ck.intent.isEmpty ? ck.intent : ck.requestLabel
            return cleanHumanText(raw, maxLen: 100)
        }()

        var lastActivity = ""
        for item in steps.suffix(20).reversed() where item.type == 15 {
            if let pr = item.payload(Self.stepPlannerResponse) {
                let cleaned = cleanHumanText(pr.str(1), maxLen: 150)
                if !cleaned.isEmpty {
                    lastActivity = cleaned
                    break
                }
            }
        }
        if lastActivity.isEmpty, let latestBg = bgTasks.first(where: { $0.status == "running" || $0.status == "active" || $0.status == "waiting" }) ?? bgTasks.last {
            let prefix = (latestBg.status == "running" || latestBg.status == "active" || latestBg.status == "waiting") ? "正在执行：" : "最近完成："
            lastActivity = prefix + latestBg.title
        }
        if lastActivity.isEmpty {
            lastActivity = activeCkTitle
        }

        let lastStepCategory = classifyLastStepCategory(steps: steps)

        let info = TelemetryInfo(
            model: humanizeModel(rawModel),
            usedTokens: used,
            limitTokens: limit,
            usedPct: usedPct,
            compacted: st.compacted,
            alertLevel: alertLevel,
            segments: segments,
            cacheLastHitPct: cacheLast,
            cacheSessionHitPct: cacheSession,
            thinkingPct: thinkingPct,
            estimatedCostUsd: nil,
            subagentsCostUsd: nil,
            activeBgCount: activeBgCount,
            backgroundTasks: Array(bgTasks.suffix(6)),
            checkpointsCount: st.checkpoints.count,
            activeCheckpointTitle: activeCkTitle,
            lastActivity: lastActivity.isEmpty ? nil : lastActivity,
            codexActive: codexActive,
            codexTask: codexTask
        )
        return (info, lastStepCategory, pendingReason)
    }

    // MARK: - SQLite Reader

    private func openReadOnlyDB(at url: URL) -> OpaquePointer? {
        SQLiteReadOnly.open(path: url.path, busyTimeoutMs: 1500)
    }

    private func columnData(_ stmt: OpaquePointer?, _ idx: Int32) -> Data? {
        guard let raw = sqlite3_column_blob(stmt, idx) else { return nil }
        let count = Int(sqlite3_column_bytes(stmt, idx))
        guard count > 0 else { return nil }
        return Data(bytes: raw, count: count)
    }

    private func tableColumns(_ db: OpaquePointer, table: String) -> Set<String> {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "PRAGMA table_info(\(table))", -1, &stmt, nil) == SQLITE_OK else {
            return []
        }
        var cols = Set<String>()
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let c = sqlite3_column_text(stmt, 1) {
                cols.insert(String(cString: c))
            }
        }
        return cols
    }

    private func loadDB(at dbURL: URL) -> ([ParsedStep], [ProtoMsg], String)? {
        guard let db = openReadOnlyDB(at: dbURL) else { return nil }
        defer { SQLiteReadOnly.close(db) }

        sqlite3_exec(db, "BEGIN;", nil, nil, nil)
        defer { sqlite3_exec(db, "ROLLBACK;", nil, nil, nil) }

        let stepCols = tableColumns(db, table: "steps")
        guard !stepCols.isEmpty else { return nil }

        let colIdx = stepCols.contains("idx") ? "idx" : "rowid"
        let colType = stepCols.contains("step_type") ? "step_type" : "0"
        let colStatus = stepCols.contains("status") ? "status" : "0"
        let colMeta = stepCols.contains("metadata") ? "metadata" : "NULL"
        let colPayload = stepCols.contains("step_payload") ? "step_payload" : "NULL"
        let colTask = stepCols.contains("task_details") ? "task_details" : "NULL"
        let colPermLen = stepCols.contains("permissions") ? "length(permissions)" : "0"

        var steps: [ParsedStep] = []
        var tailInputRows: [(stepType: Int, status: Int, permLen: Int)] = []

        var stepStmt: OpaquePointer?
        let stepSQL = "SELECT \(colIdx), \(colType), \(colStatus), \(colMeta), \(colPayload), \(colTask), \(colPermLen) FROM steps ORDER BY 1"
        guard sqlite3_prepare_v2(db, stepSQL, -1, &stepStmt, nil) == SQLITE_OK else {
            return nil
        }
        defer { sqlite3_finalize(stepStmt) }

        var pos = 0
        var stepRC: Int32 = SQLITE_OK
        while true {
            stepRC = sqlite3_step(stepStmt)
            if stepRC == SQLITE_ROW {
                let idx = Int(sqlite3_column_int64(stepStmt, 0))
                let stType = Int(sqlite3_column_int(stepStmt, 1))
                let stStatus = Int(sqlite3_column_int(stepStmt, 2))
                let metaData = columnData(stepStmt, 3)
                let payloadData = columnData(stepStmt, 4)
                let taskData = columnData(stepStmt, 5)
                let permLen = Int(sqlite3_column_int(stepStmt, 6))
                steps.append(ParsedStep(pos: pos, idx: idx, payload: payloadData, stepType: stType, status: stStatus, metadata: metaData, taskDetails: taskData))
                tailInputRows.append((stType, stStatus, permLen))
                if tailInputRows.count > 6 {
                    tailInputRows.removeFirst()
                }
                pos += 1
            } else {
                break
            }
        }
        guard stepRC == SQLITE_DONE else {
            return nil
        }

        var gens: [ProtoMsg] = []
        let genCols = tableColumns(db, table: "gen_metadata")
        if genCols.contains("data") {
            let orderCol = genCols.contains("idx") ? "idx" : "rowid"
            var genStmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "SELECT data FROM gen_metadata ORDER BY \(orderCol)", -1, &genStmt, nil) == SQLITE_OK {
                defer { sqlite3_finalize(genStmt) }
                var genRC: Int32 = SQLITE_OK
                while true {
                    genRC = sqlite3_step(genStmt)
                    if genRC == SQLITE_ROW {
                        if let d = columnData(genStmt, 0) {
                            gens.append(ProtoMsg(d))
                        }
                    } else {
                        break
                    }
                }
                guard genRC == SQLITE_DONE else {
                    return nil
                }
            }
        }

        var pendingReason = ""
        for row in tailInputRows.reversed() {
            if row.stepType == 138 && row.status != 3 && row.status != 4 && row.status != 6 {
                pendingReason = "有提问等待你选择或回答"
                break
            }
            if (row.stepType == 40 || row.stepType == 41 || row.stepType == 82) && row.status != 3 && row.status != 4 && row.status != 6 {
                pendingReason = "等待你确认或审阅回复"
                break
            }
            if row.status == 9 || (row.status == 2 && row.permLen > 0 && (row.stepType == 21 || row.stepType == 132)) {
                pendingReason = "工具操作等待你授权批准"
                break
            }
        }

        return (steps, gens, pendingReason)
    }

    private func subagentDBStatus(dbURL: URL, subConvId: String) -> String {
        guard !subConvId.isEmpty, matchesRegex(Self.rxUUID, subConvId) else { return "unknown" }
        let subDB = dbURL.deletingLastPathComponent().appendingPathComponent("\(subConvId).db")
        guard FileManager.default.fileExists(atPath: subDB.path),
              let db = openReadOnlyDB(at: subDB) else {
            return "unknown"
        }
        defer { SQLiteReadOnly.close(db) }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT status FROM steps ORDER BY idx DESC LIMIT 5", -1, &stmt, nil) == SQLITE_OK else {
            return "unknown"
        }
        defer { sqlite3_finalize(stmt) }
        var statuses: [Int] = []
        var rc: Int32 = SQLITE_OK
        while true {
            rc = sqlite3_step(stmt)
            if rc == SQLITE_ROW {
                statuses.append(Int(sqlite3_column_int(stmt, 0)))
            } else {
                break
            }
        }
        guard rc == SQLITE_DONE else { return "unknown" }
        if statuses.isEmpty { return "running" }
        if statuses.contains(2) { return "running" }
        if statuses[0] == 4 { return "error" }
        if statuses[0] == 6 { return "cancelled" }
        return "done"
    }

    // MARK: - Stats Calculation

    private struct CheckpointEntry {
        let index: Int
        let intent: String
        let requestLabel: String
    }

    private struct StatsResult {
        var user = 0
        var agent = 0
        var tool = 0
        var checkpoint = 0
        var systemMessages = 0
        var systemPrompt = 0
        var systemTools = 0
        var systemOverhead = 0
        var rules = 0
        var skills = 0
        var subagents = 0
        var legacyWorkflows = 0
        var workflows = 0
        var plugins = 0
        var mcpTools = 0
        var compacted = false
        var activeCheckpoint = -1
        var total = 0
        var checkpoints: [CheckpointEntry] = []
    }

    private func selectActiveGen(steps: [ParsedStep], gens: [ProtoMsg]) -> ProtoMsg? {
        guard !gens.isEmpty else { return nil }
        guard let maxIdx = steps.map(\.idx).max() else { return gens.last }
        for g in gens.reversed() {
            if let lsi = genLastStepIndex(g) {
                if lsi <= maxIdx { return g }
            } else {
                return g
            }
        }
        return nil
    }

    private func genLastStepIndex(_ gen: ProtoMsg) -> Int? {
        guard let chat = gen.msg(1) else { return nil }
        for kv in chat.msgs(20) where kv.str(1) == "last_step_index" {
            let raw = kv.str(2).trimmingCharacters(in: .whitespacesAndNewlines)
            if let val = Int(raw), !raw.isEmpty { return val }
            return nil
        }
        return nil
    }

    private func stepCategory(_ stepType: Int) -> Int {
        if stepType == 14 { return 0 } // USER
        if stepType == 15 { return 1 } // AGENT
        if stepType == 23 { return 3 } // CHECKPOINT
        if stepType == 0 || stepType == 2 || stepType == 101 { return 4 } // SYSTEM
        return 2 // TOOL
    }

    private func estimateStepTokens(_ step: ParsedStep) -> Int {
        let byteLen: Int
        if let ui = step.payload(Self.stepUserInput) {
            byteLen = ui.bytes(2).count
        } else if let pr = step.payload(Self.stepPlannerResponse) {
            byteLen = pr.bytes(1).count
        } else {
            let tc = step.md.msg(4)
            let out = step.md.int(23, signed32: true)
            if out > 0 { return out }
            byteLen = tc?.bytes(3).count ?? 0
        }
        return byteLen == 0 ? 0 : max(1, byteLen / 4)
    }

    private func stepTokens(_ step: ParsedStep) -> Int {
        if let usage = step.md.msg(9) {
            return usage.int(3)
        }
        return estimateStepTokens(step)
    }

    private func compactionTokens(_ step: ParsedStep) -> Int {
        for ri in step.md.msgs(28).reversed() {
            guard let usage = ri.msg(2) else { continue }
            let resp = usage.int(10)
            if resp != 0 { return resp }
            let out = usage.int(3)
            let thinking = usage.int(9)
            return thinking < out ? (out - thinking) : 0
        }
        return 0
    }

    private func checkpointSummaryTokens(_ step: ParsedStep) -> Int {
        let t = compactionTokens(step)
        if t != 0 { return t }
        let ck = step.payload(Self.stepCheckpoint) ?? ProtoMsg(nil)
        return (ck.bytes(4).count + ck.bytes(5).count + ck.bytes(6).count) / 4
    }

    private func checkpointNewerThanGeneration(steps: [ParsedStep], chatStart: ProtoMsg?) -> (Int, ParsedStep?) {
        var i = steps.count - 1
        while i >= 0 {
            let s = steps[i]
            if s.payload(Self.stepCheckpoint) != nil && s.status == Self.statusDone {
                break
            }
            i -= 1
        }
        guard i >= 0 else { return (-1, nil) }
        for s in steps[(i + 1)...] {
            if s.payload(Self.stepPlannerResponse) != nil && s.status == Self.statusDone {
                return (-1, nil)
            }
        }
        let genCk = (chatStart?.has(2) == true) ? (chatStart?.int(2, signed32: true) ?? -1) : -1
        let ckIdx = steps[i].payload(Self.stepCheckpoint)?.int(1) ?? -1
        if genCk >= ckIdx { return (-1, nil) }
        return (i, steps[i])
    }

    private func chatTokensByCategory(_ items: [ProtoMsg]) -> (Bool, [Int]) {
        var out = [0, 0, 0, 0]
        guard !items.isEmpty else { return (false, out) }
        for it in items {
            let text = it.str(1)
            guard let rng = text.range(of: ": ") else { return (false, [0, 0, 0, 0]) }
            let left = String(text[..<rng.lowerBound])
            let right = String(text[rng.upperBound...])
            guard Int(left) != nil, let stepType = Self.stepTypes[right] else { return (false, [0, 0, 0, 0]) }
            let cat = stepCategory(stepType)
            let tok = it.int(3, signed32: true)
            if cat == 0 { out[0] += tok }
            else if cat == 1 || cat == 3 { out[1] += tok }
            else if cat == 2 { out[2] += tok }
            else { out[3] += tok }
        }
        return (true, out)
    }

    private func scaleChatCategories(_ st: inout StatsResult, targetTokens: Int) {
        let est = st.user + st.agent + st.tool + st.systemMessages
        guard est > 0 else {
            st.agent = targetTokens
            return
        }
        let vals = [st.user, st.agent, st.tool, st.systemMessages]
        let scaled = vals.map { Double($0) * Double(targetTokens) / Double(est) }
        var floored = scaled.map { Int($0) }
        var rem = targetTokens - floored.reduce(0, +)
        if rem > 0 {
            let order = (0..<4).sorted { (scaled[$0] - Double(floored[$0])) > (scaled[$1] - Double(floored[$1])) }
            for idx in order where rem > 0 && vals[idx] > 0 {
                floored[idx] += 1
                rem -= 1
            }
        }
        st.user = floored[0]
        st.agent = floored[1]
        st.tool = floored[2]
        st.systemMessages = floored[3]
    }

    private func checkpointRequestLabel(_ ck: ProtoMsg) -> String {
        let reqs = ck.msgs(30).map { replaceRegex(Self.rxMultiSpace, $0.str(1), " ").trimmingCharacters(in: .whitespacesAndNewlines) }
        for req in reqs.reversed() where !req.isEmpty && !req.hasPrefix("/") {
            return req
        }
        for req in reqs.reversed() where !req.isEmpty && !req.lowercased().hasPrefix("/compact") {
            return req
        }
        return ""
    }

    private func collectStats(steps: [ParsedStep], gen: ProtoMsg?, limit: Int) -> StatsResult {
        var st = StatsResult()
        let chat = gen?.msg(1)
        let chatStart = chat?.msg(9)
        let cwm = chatStart?.msg(10)
        let breakdown = cwm?.msg(3)
        let (newerPos, newerStep) = checkpointNewerThanGeneration(steps: steps, chatStart: chatStart)
        let hasNewer = (newerStep != nil)
        st.compacted = hasNewer

        let activeCkId = (chatStart?.has(2) == true) ? (chatStart?.int(2, signed32: true) ?? -1) : -1
        var activeCkPos = -1
        var activeCkStep: ParsedStep? = nil
        if breakdown == nil && !hasNewer && activeCkId >= 0 {
            for s in steps {
                if let ck = s.payload(Self.stepCheckpoint), s.status == Self.statusDone, ck.int(1) == activeCkId {
                    activeCkPos = s.pos
                    activeCkStep = s
                }
            }
        }

        let cutoffPos = hasNewer ? newerPos : activeCkPos
        for step in steps {
            let cat = stepCategory(step.type)
            let tok = stepTokens(step)
            let counted = (cutoffPos >= 0 && cutoffPos > step.pos) ? 0 : tok
            if cat == 0 {
                st.user += counted
            } else if cat == 1 {
                st.agent += counted
            } else if cat == 2 {
                st.tool += counted
            } else if cat == 3 {
                st.checkpoint += tok
                if let ck = step.payload(Self.stepCheckpoint), step.status == Self.statusDone {
                    st.checkpoints.append(CheckpointEntry(index: ck.int(1), intent: ck.str(4), requestLabel: checkpointRequestLabel(ck)))
                }
            } else {
                st.systemMessages += counted
            }
        }

        if let breakdown {
            var seenPrompt = false
            var seenTools = false
            var chatTok = 0
            var chatItems: [ProtoMsg] = []
            for g in breakdown.msgs(1) {
                let gtype = g.int(2)
                let gtok = g.int(4, signed32: true)
                switch gtype {
                case Self.tokenSystemPrompt:
                    var extracted = 0
                    for child in g.msgs(5) {
                        let name = child.str(1)
                        let ctok = child.int(3, signed32: true)
                        if name == "flows" { st.workflows += ctok }
                        else if name == "skills" { st.skills += ctok }
                        else if name == "subagents" { st.subagents += ctok }
                        else { continue }
                        extracted += ctok
                    }
                    st.systemPrompt = gtok - extracted
                    seenPrompt = true
                case Self.tokenTools: st.systemTools = gtok; seenTools = true
                case Self.tokenRules: st.rules += gtok
                case Self.tokenMcpTools: st.mcpTools += gtok
                case Self.tokenSkills: st.skills += gtok
                case Self.tokenSubagents: st.subagents += gtok
                case Self.tokenChatMessages:
                    chatTok = gtok
                    chatItems = g.msgs(5)
                case Self.tokenWorkflows: st.legacyWorkflows += gtok
                case Self.tokenPlugins: st.plugins += gtok
                case Self.tokenFlows: st.workflows += gtok
                default: break
                }
            }
            if !seenPrompt && !seenTools && chatTok != 0 {
                let apiInput = chat?.msg(4).map { $0.int(2) + $0.int(5) } ?? 0
                if chatTok < apiInput {
                    st.systemOverhead = apiInput - chatTok
                }
            }
            if chatTok != 0 && !hasNewer {
                let (ok, cats) = chatTokensByCategory(chatItems)
                if ok {
                    st.user = cats[0]
                    st.agent = cats[1]
                    st.tool = cats[2]
                    st.systemMessages = cats[3]
                } else {
                    scaleChatCategories(&st, targetTokens: chatTok)
                }
            }
        } else if !hasNewer && gen != nil {
            if let activeCkStep {
                st.agent += checkpointSummaryTokens(activeCkStep)
            }
            let cwmTotal = cwm?.int(1, signed32: true) ?? 0
            let apiInput = chat?.msg(4).map { $0.int(2) + $0.int(5) } ?? 0
            let targetTotal = cwmTotal > 0 ? cwmTotal : apiInput
            if targetTotal > 0 {
                let chatEst = st.user + st.agent + st.tool + st.systemMessages
                if chatEst < targetTotal {
                    st.systemOverhead = targetTotal - chatEst
                } else if chatEst > targetTotal {
                    scaleChatCategories(&st, targetTokens: targetTotal)
                }
            }
        }

        if let chatStart, chatStart.has(2) {
            st.activeCheckpoint = chatStart.int(2, signed32: true)
        }
        if let newerStep {
            st.agent += checkpointSummaryTokens(newerStep)
            st.activeCheckpoint = newerStep.payload(Self.stepCheckpoint)?.int(1) ?? st.activeCheckpoint
        }

        st.total = st.user + st.agent + st.tool + st.systemMessages + st.systemPrompt + st.systemTools + st.systemOverhead
            + st.rules + st.skills + st.subagents + st.legacyWorkflows + st.workflows + st.plugins + st.mcpTools
        return st
    }

    private func latestUsageGenIndex(_ gens: [ProtoMsg]) -> Int {
        var lastIdx = -1
        for (i, g) in gens.enumerated() {
            if let u = g.msg(1)?.msg(4), u.int(2) + u.int(5) + u.int(3) > 0 {
                lastIdx = i
            }
        }
        return lastIdx
    }

    private func collectCacheStats(gens: [ProtoMsg]) -> (Double?, Double?) {
        let latestIdx = latestUsageGenIndex(gens)
        var sessionIn = 0, sessionCache = 0
        var lastIn = 0, lastCache = 0
        for (i, g) in gens.enumerated() {
            guard let u = g.msg(1)?.msg(4) else { continue }
            let inp = u.int(2)
            let cr = u.int(5)
            if i == latestIdx { lastIn = inp; lastCache = cr }
            if inp + cr > 0 {
                sessionIn += inp
                sessionCache += cr
            }
        }
        let lastTot = lastIn + lastCache
        let sessTot = sessionIn + sessionCache
        let lastPct = lastTot > 0 ? (Double(lastCache) / Double(lastTot) * 1000.0).rounded() / 10.0 : nil
        let sessPct = sessTot > 0 ? (Double(sessionCache) / Double(sessTot) * 1000.0).rounded() / 10.0 : nil
        return (lastPct, sessPct)
    }

    private func collectOutputStats(gens: [ProtoMsg]) -> Double? {
        var sessionOut = 0, sessionThink = 0
        for g in gens {
            guard let u = g.msg(1)?.msg(4) else { continue }
            let out = u.int(3)
            guard out > 0 else { continue }
            sessionOut += out
            sessionThink += u.int(9)
        }
        return sessionOut > 0 ? (Double(sessionThink) / Double(sessionOut) * 1000.0).rounded() / 10.0 : nil
    }

    // MARK: - Background Tasks & Codex Detection

    private func extractBackgroundTasks(steps: [ParsedStep], dbURL: URL, includeLogs: Bool) -> ([BackgroundTaskItem], Int, Bool, String) {
        var killedSubagents: [String: Int] = [:]
        var latestKillAllIdx = -1
        for step in steps where step.status == Self.statusDone {
            guard let tc = step.md.msg(4), tc.str(2) == "manage_subagents" else { continue }
            let args = Self.parseJSONDict(tc.str(3))
            let action = args["Action"] as? String ?? ""
            if action == "kill_all" {
                latestKillAllIdx = max(latestKillAllIdx, step.idx)
            } else if action == "kill", let cids = args["ConversationIds"] as? [String] {
                for cid in cids where !cid.isEmpty {
                    killedSubagents[cid] = max(killedSubagents[cid] ?? -1, step.idx)
                }
            }
        }

        struct RawTask {
            let stepIdx: Int
            let id: String
            let kind: String
            let rawTitle: String
            let command: String
            let status: String
            let logPath: String
        }
        var rawTasks: [RawTask] = []

        for step in steps {
            let tc = step.md.msg(4)
            let toolName = tc?.str(2) ?? ""
            if let td = step.taskDetails, !td.isEmpty {
                let cmd = clipText(td.str(4).isEmpty ? fallbackCommand(from: tc) : td.str(4), limit: 32768)
                let logURI = td.str(2)
                let logPath = logURI.isEmpty ? "" : uriToPath(logURI)
                let status = Self.taskStatusNames[step.status] ?? "unknown"
                let isDaemon = td.int(6) != 0
                let kind = isDaemon ? "daemon" : (toolName.isEmpty ? "task" : toolName)
                let title = clipText(td.str(7), limit: 512)
                let tid = td.str(1)
                rawTasks.append(RawTask(
                    stepIdx: step.idx,
                    id: tid.isEmpty ? "\(step.idx)" : tid,
                    kind: kind,
                    rawTitle: title.isEmpty ? (toolName.isEmpty ? cmd : toolName) : title,
                    command: cmd,
                    status: status,
                    logPath: logPath
                ))
            } else if step.type == 127 || toolName == "invoke_subagent" {
                let args = Self.parseJSONDict(tc?.str(3) ?? "")
                let role = args["Role"] as? String ?? ""
                let typeName = args["TypeName"] as? String ?? ""
                let prompt = clipText(args["Prompt"] as? String ?? "", limit: 32768)
                let subConvId = subagentConvId(from: step)
                let status: String = {
                    if step.status == 2 { return "running" }
                    if step.status == 4 { return "error" }
                    if step.status == 6 { return "cancelled" }
                    if latestKillAllIdx > step.idx || (!subConvId.isEmpty && (killedSubagents[subConvId] ?? -1) > step.idx) {
                        return "cancelled"
                    }
                    return subagentDBStatus(dbURL: dbURL, subConvId: subConvId)
                }()
                let title = !role.isEmpty ? role : (!typeName.isEmpty ? typeName : "Subagent")
                rawTasks.append(RawTask(
                    stepIdx: step.idx,
                    id: subConvId.isEmpty ? "subagent-\(step.idx)" : subConvId,
                    kind: "subagent",
                    rawTitle: title,
                    command: prompt,
                    status: status,
                    logPath: ""
                ))
            }
        }

        rawTasks.sort {
            let aRun = ($0.status == "running")
            let bRun = ($1.status == "running")
            if aRun != bRun { return aRun && !bRun }
            return $0.stepIdx > $1.stepIdx
        }

        var items: [BackgroundTaskItem] = []
        var activeBgCount = 0
        var codexActive = false
        var codexTask = ""

        for t in rawTasks {
            let isActive = (t.status == "running" || t.status == "active" || t.status == "waiting")
            if isActive { activeBgCount += 1 }
            let title = humanizeBgTitle(t.rawTitle)
            if isActive && (t.kind == "run_command" || t.kind == "task" || t.kind == "daemon") {
                if matchesRegex(Self.rxCodexCmd, t.command) || matchesRegex(Self.rxCodexCmd, t.rawTitle) {
                    codexActive = true
                    codexTask = title
                }
            }
            if isActive || items.count < 4 {
                let tail = (includeLogs && isActive) ? tailLog(at: t.logPath) : ""
                items.append(BackgroundTaskItem(
                    id: t.id,
                    kind: t.kind,
                    title: title,
                    status: t.status,
                    commandOrPrompt: String(t.command.prefix(1200)),
                    logTail: tail
                ))
            }
        }
        return (items, activeBgCount, codexActive, codexTask)
    }

    private func subagentConvId(from step: ParsedStep) -> String {
        let genStep = step.pb.msg(Self.stepGeneric) ?? step.genericPB
        let resText = genStep?.msg(2)?.str(1) ?? ""
        guard !resText.isEmpty else { return "" }
        let stripped = resText.trimmingCharacters(in: .whitespacesAndNewlines)
        if stripped.hasPrefix("{") {
            let parsed = Self.parseJSONDict(stripped)
            if let cid = parsed["conversationId"] as? String, matchesRegex(Self.rxUUID, cid) {
                return cid
            }
        }
        let ns = resText as NSString
        if let m = Self.rxConvId.firstMatch(in: resText, range: NSRange(location: 0, length: ns.length)),
           m.numberOfRanges >= 2 {
            return ns.substring(with: m.range(at: 1))
        }
        return ""
    }

    private func classifyLastStepCategory(steps: [ParsedStep]) -> String {
        let codeTypes: Set<Int> = [5, 6, 10, 21, 24, 53, 86, 87]
        let researchTypes: Set<Int> = [7, 8, 9, 13, 25, 31, 32, 33, 34, 38, 47, 51, 52, 54, 60, 65, 67, 68, 73, 84, 85]
        let thinkingTypes: Set<Int> = [3, 15, 81, 89]
        let approvalTypes: Set<Int> = [40, 41, 82]
        for s in steps.suffix(10).reversed() {
            if approvalTypes.contains(s.type) { return "approval" }
            if codeTypes.contains(s.type) { return "code" }
            if researchTypes.contains(s.type) { return "research" }
            if thinkingTypes.contains(s.type) { return "thinking" }
        }
        return "other"
    }

    // MARK: - Model Catalog & Window Resolution

    private func loadCatalog() -> [String: Any] {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: modelCatalogURL.path),
              let mtime = attrs[.modificationDate] as? Date else {
            return [:]
        }
        let mtimeNs = Int64(mtime.timeIntervalSince1970 * 1_000_000_000)
        catalogLock.lock()
        if mtimeNs == catalogMtimeNs && !catalogData.isEmpty {
            let cached = catalogData
            catalogLock.unlock()
            return cached
        }
        catalogLock.unlock()

        guard let data = try? Data(contentsOf: modelCatalogURL),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }
        catalogLock.lock()
        catalogMtimeNs = mtimeNs
        catalogData = obj
        catalogLock.unlock()
        return obj
    }

    private func modelId(gen: ProtoMsg) -> String {
        gen.msg(3)?.str(28) ?? ""
    }

    private func modelSlugCandidates(gen: ProtoMsg) -> [String] {
        var out: [String] = []
        var seen = Set<String>()
        func add(_ val: String) {
            let v = val.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !v.isEmpty, seen.insert(v.lowercased()).inserted else { return }
            out.append(v)
        }
        add(modelId(gen: gen))
        if let chat = gen.msg(1) {
            let respMid = chat.str(19).trimmingCharacters(in: .whitespacesAndNewlines)
            if !respMid.isEmpty { add(respMid) }
            let disp = chat.str(21).trimmingCharacters(in: .whitespacesAndNewlines)
            if !disp.isEmpty { add(disp) }
        }
        return out
    }

    private func lookupCatalogEntry(catalog: [String: Any], gen: ProtoMsg) -> [String: Any] {
        guard !catalog.isEmpty else { return [:] }
        for slug in modelSlugCandidates(gen: gen) {
            if let raw = catalog[slug] as? [String: Any] {
                return raw
            }
        }
        let disp = gen.msg(1)?.str(21).trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !disp.isEmpty {
            let dispLow = disp.lowercased()
            let exact = catalog.values.compactMap { v -> [String: Any]? in
                guard let d = v as? [String: Any], safeStr(d["displayName"]).lowercased() == dispLow else { return nil }
                return d
            }
            if exact.count == 1 { return exact[0] }
            if exact.count > 1 {
                let maxes = Set(exact.map { safeMaxTokens($0["maxTokens"]) }.filter { $0 > 0 })
                if maxes.count == 1, let only = maxes.first {
                    return ["maxTokens": only, "displayName": disp]
                }
            }
        }
        return [:]
    }

    private func contextLimit(gen: ProtoMsg?) -> Int {
        guard let gen else { return 0 }
        for slug in modelSlugCandidates(gen: gen) {
            let low = slug.lowercased()
            for (prefix, tokens) in Self.nativeContextWindows where low.hasPrefix(prefix) {
                return tokens
            }
        }
        return gen.msg(1)?.msg(9)?.msg(10)?.int(4, signed32: true) ?? 0
    }

    private func modelName(gen: ProtoMsg) -> String {
        if let disp = gen.msg(1)?.str(21), !disp.isEmpty { return disp }
        let mid = modelId(gen: gen)
        if !mid.isEmpty { return mid }
        if let rm = gen.msg(1)?.str(19), !rm.isEmpty { return rm }
        return "Unknown Model"
    }

    // MARK: - Formatting Helpers

    static func parseJSONDict(_ raw: String) -> [String: Any] {
        guard !raw.isEmpty, let d = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else {
            return [:]
        }
        return obj
    }

    private func fallbackCommand(from tc: ProtoMsg?) -> String {
        guard let tc else { return "" }
        let args = Self.parseJSONDict(tc.str(3))
        if let cmd = args["CommandLine"] as? String, !cmd.isEmpty { return cmd }
        var parts: [String] = []
        if let ds = args["DurationSeconds"] { parts.append("Timer: \(ds)s") }
        if let ce = args["CronExpression"] as? String, !ce.isEmpty { parts.append("Cron: \(ce)") }
        if let pr = args["Prompt"] as? String, !pr.isEmpty { parts.append("Prompt: \(pr)") }
        return parts.joined(separator: ", ")
    }

    private func uriToPath(_ uri: String) -> String {
        guard uri.hasPrefix("file:") else { return uri }
        return URL(string: uri)?.path ?? uri
    }

    private func tailLog(at path: String, maxBytes: UInt64 = 3500) -> String {
        guard !path.isEmpty, FileManager.default.fileExists(atPath: path),
              let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let size = attrs[.size] as? UInt64,
              let fh = try? FileHandle(forReadingFrom: URL(fileURLWithPath: path)) else {
            return ""
        }
        defer { try? fh.close() }
        if size > maxBytes {
            try? fh.seek(toOffset: size - maxBytes)
        }
        let data = fh.readDataToEndOfFile()
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.split(separator: "\n", omittingEmptySubsequences: false).suffix(18).joined(separator: "\n")
    }

    private func safeStr(_ val: Any?) -> String {
        (val as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private func safeMaxTokens(_ val: Any?) -> Int {
        if let i = val as? Int, i > 0 { return i }
        if let n = val as? NSNumber, n.intValue > 0 { return n.intValue }
        return 0
    }

    private func clipText(_ text: String, limit: Int) -> String {
        guard text.count > limit else { return text }
        return String(text.prefix(max(1, limit - 1))) + "…"
    }

    private func matchesRegex(_ rx: NSRegularExpression, _ text: String) -> Bool {
        let ns = text as NSString
        return rx.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) != nil
    }

    private func replaceRegex(_ rx: NSRegularExpression, _ text: String, _ replacement: String) -> String {
        let ns = text as NSString
        return rx.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: ns.length), withTemplate: replacement)
    }

    private func cleanHumanText(_ raw: String, maxLen: Int) -> String {
        guard !raw.isEmpty else { return "" }
        var s = raw.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ")
        let ns = s as NSString
        if let m = Self.rxLeadingMentions.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) {
            s = "通知团队：" + ns.substring(from: m.range.upperBound)
        }
        s = replaceRegex(Self.rxLeadingTag, s, "")
        s = replaceRegex(Self.rxHeading, s, "")
        s = s.replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "`", with: "")
        s = replaceRegex(Self.rxMultiSpace, s, " ").trimmingCharacters(in: .whitespacesAndNewlines)
        if s.count > maxLen {
            return String(s.prefix(max(1, maxLen - 1))) + "…"
        }
        return s
    }

    private func humanizeBgTitle(_ rawTitle: String) -> String {
        let t = cleanHumanText(rawTitle, maxLen: 120)
        guard !t.isEmpty else { return "后台运行任务" }
        let ns = t as NSString
        if let m = Self.rxTimer.firstMatch(in: t, range: NSRange(location: 0, length: ns.length)) {
            var parts: [String] = []
            if m.range(at: 3).location != NSNotFound { parts.append("\(ns.substring(with: m.range(at: 3)))天") }
            if m.range(at: 1).location != NSNotFound { parts.append("\(ns.substring(with: m.range(at: 1)))小时") }
            if m.range(at: 2).location != NSNotFound { parts.append("\(ns.substring(with: m.range(at: 2)))分钟") }
            return parts.isEmpty ? "定时提醒" : (parts.joined() + "定时提醒")
        }
        if let m = Self.rxCron.firstMatch(in: t, range: NSRange(location: 0, length: ns.length)),
           m.range(at: 1).location != NSNotFound {
            let expr = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            let ens = expr as NSString
            if let mh = Self.rxCronHourly.firstMatch(in: expr, range: NSRange(location: 0, length: ens.length)),
               mh.range(at: 1).location != NSNotFound {
                return "每小时第\(ens.substring(with: mh.range(at: 1)))分例行巡检"
            }
            return "周期巡检（\(expr)）"
        }
        return replaceRegex(Self.rxBracketPrefix, t, "")
    }

    private func humanizeModel(_ raw: String) -> String {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return "Default" }
        let low = s.lowercased()
        let mapping: [String: String] = [
            "gemini-4-neon-high": "Neon High",
            "gemini-4-neon-medium": "Neon Medium",
            "gemini-4-neon-low": "Neon Low",
            "gemini-4-hydrogen-high": "Hydrogen High",
            "gemini-4-hydrogen-medium": "Hydrogen Med",
            "gemini-4-hydrogen-low": "Hydrogen Low",
            "gemini-3.5-pro": "Gemini 3.5 Pro",
            "gemini-3.5-flash": "Gemini 3.5 Flash",
            "flash": "Flash",
            "flash_lite": "Flash Lite",
            "pro": "Pro",
        ]
        if let hit = mapping[low] { return hit }
        if low.hasPrefix("claude-") {
            return s.replacingOccurrences(of: "claude-", with: "Claude ")
                .replacingOccurrences(of: "-medium", with: " Med")
                .replacingOccurrences(of: "-high", with: " High")
                .replacingOccurrences(of: "-low", with: " Low")
                .replacingOccurrences(of: "-", with: " ")
                .capitalized
        }
        if low.hasPrefix("gemini-") {
            return s.replacingOccurrences(of: "gemini-", with: "Gemini ")
                .replacingOccurrences(of: "-", with: " ")
                .capitalized
        }
        return s
    }
}
