import CryptoKit
import Foundation
import SQLite3

struct AnnotationInfo {
    let title: String
    let archived: Bool
    let pinned: Bool
    let lastViewEpoch: Int
}

struct SwarmPostInfo {
    let seq: Int
    let text: String
    let epoch: Int
    let mentionTarget: String
}

struct SwarmMemberRaw {
    let name: String
    let conversationId: String
    let role: String
    let phase: String
    let desiredState: String
    let model: String
    let workspaceMode: String
    let killed: Bool
}

struct SwarmParsedInfo {
    let isSwarm: Bool
    let goalTitle: String
    let goalLine: String
    let members: [String: SwarmMemberRaw]
    let tasksMap: [String: String]
    let latestPosts: [String: SwarmPostInfo]
    let latestBoardAgent: (String, Int)
}


extension NativeStateCollector {
    // MARK: - Local File & Metadata Readers

    func fileStamp(at url: URL) -> (Int64, Int64)? {
        var st = stat()
        guard stat(url.path, &st) == 0 else { return nil }
        let sec = Int64(st.st_mtimespec.tv_sec)
        let nsec = Int64(st.st_mtimespec.tv_nsec)
        return (sec * 1_000_000_000 + nsec, Int64(st.st_size))
    }

    func dbStamp(at dbURL: URL) -> DBFileStamp? {
        guard let main = fileStamp(at: dbURL) else { return nil }
        let walURL = dbURL.deletingLastPathComponent().appendingPathComponent(dbURL.lastPathComponent + "-wal")
        if let wal = fileStamp(at: walURL) {
            return DBFileStamp(mtimeNs: main.0, size: main.1, walMtimeNs: wal.1 > 0 ? wal.0 : 0, walSize: wal.1)
        }
        return DBFileStamp(mtimeNs: main.0, size: main.1, walMtimeNs: 0, walSize: 0)
    }

    func loadNeedsInputSignals(nowEpoch: Int) -> [String: HookSignalEntry] {
        guard let data = try? Data(contentsOf: needsInputSignalsURL),
              let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }
        var out: [String: HookSignalEntry] = [:]
        for (cid, val) in raw {
            guard let entry = val as? [String: Any] else { continue }
            let ep = (entry["epoch"] as? NSNumber)?.intValue ?? 0
            if ep > 0 && (nowEpoch - ep) < 1800 {
                let reason = (entry["reason"] as? String) ?? ""
                out[cid] = HookSignalEntry(epoch: ep, reason: reason)
            }
        }
        return out
    }

    func readAnnotation(convId: String) -> AnnotationInfo {
        let path = annotationsDir.appendingPathComponent("\(convId).pbtxt")
        guard let stamp = fileStamp(at: path) else {
            return AnnotationInfo(title: "", archived: false, pinned: false, lastViewEpoch: 0)
        }
        if let cached = annotationCache[convId], cached.stamp == stamp {
            return cached.info
        }
        guard let text = try? String(contentsOf: path, encoding: .utf8) else {
            return AnnotationInfo(title: "", archived: false, pinned: false, lastViewEpoch: 0)
        }

        let ns = text as NSString
        let fullRange = NSRange(location: 0, length: ns.length)

        var title = ""
        if let m = Self.rxTitle.firstMatch(in: text, range: fullRange), m.numberOfRanges > 1 {
            let rawTitle = ns.substring(with: m.range(at: 1))
            title = unescapePbtxtString(rawTitle).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let archived = Self.rxArchived.firstMatch(in: text, range: fullRange) != nil
        let pinned = Self.rxPinned.firstMatch(in: text, range: fullRange) != nil

        var lastViewEpoch = 0
        if let m = Self.rxViewSec.firstMatch(in: text, range: fullRange), m.numberOfRanges > 1 {
            lastViewEpoch = Int(ns.substring(with: m.range(at: 1))) ?? 0
        }

        let info = AnnotationInfo(title: title, archived: archived, pinned: pinned, lastViewEpoch: lastViewEpoch)
        annotationCache[convId] = (stamp, info)
        return info
    }

    func unescapePbtxtString(_ raw: String) -> String {
        guard raw.contains("\\") else { return raw }
        var buf = Data()
        let chars = Array(raw)
        var i = 0
        let n = chars.count
        while i < n {
            let ch = chars[i]
            if ch == "\\" && i + 1 < n {
                let nxt = chars[i + 1]
                if nxt >= "0" && nxt <= "7",
                   i + 3 < n,
                   chars[i + 2] >= "0" && chars[i + 2] <= "7",
                   chars[i + 3] >= "0" && chars[i + 3] <= "7" {
                    let octStr = String(chars[(i + 1)...(i + 3)])
                    if let byteVal = UInt8(octStr, radix: 8) {
                        buf.append(byteVal)
                        i += 4
                        continue
                    }
                }
                let escByte: UInt8? = switch nxt {
                case "n": 10
                case "r": 13
                case "t": 9
                case "\"": 34
                case "'": 39
                case "\\": 92
                default: nil
                }
                if let escByte {
                    buf.append(escByte)
                    i += 2
                    continue
                }
            }
            if let utf8 = String(ch).data(using: .utf8) {
                buf.append(utf8)
            }
            i += 1
        }
        return String(data: buf, encoding: .utf8) ?? raw
    }

    func readSwarmInfo(convId: String) -> SwarmParsedInfo {
        let swarmDir = brainDir.appendingPathComponent(convId).appendingPathComponent(".system_generated/swarm")
        let membersFile = swarmDir.appendingPathComponent("members.json")
        guard let mStamp = fileStamp(at: membersFile) else {
            return SwarmParsedInfo(isSwarm: false, goalTitle: "", goalLine: "", members: [:], tasksMap: [:], latestPosts: [:], latestBoardAgent: ("", 0))
        }

        let planFile = swarmDir.appendingPathComponent("plan.json")
        let boardFile = swarmDir.appendingPathComponent("board.jsonl")
        let pStamp = fileStamp(at: planFile) ?? (0, 0)
        let bStamp = fileStamp(at: boardFile) ?? (0, 0)
        let combinedStamp = "\(mStamp.0):\(mStamp.1)|\(pStamp.0):\(pStamp.1)|\(bStamp.0):\(bStamp.1)"

        if let cached = swarmCache[convId], cached.stamp == combinedStamp {
            return cached.info
        }

        guard let mData = try? Data(contentsOf: membersFile),
              let mJson = try? JSONSerialization.jsonObject(with: mData) as? [String: Any],
              let rawMembers = mJson["members"] as? [String: Any],
              !rawMembers.isEmpty else {
            return SwarmParsedInfo(isSwarm: false, goalTitle: "", goalLine: "", members: [:], tasksMap: [:], latestPosts: [:], latestBoardAgent: ("", 0))
        }

        var members: [String: SwarmMemberRaw] = [:]
        for (name, val) in rawMembers {
            guard let d = val as? [String: Any] else { continue }
            members[name] = SwarmMemberRaw(
                name: name,
                conversationId: (d["conversation_id"] as? String) ?? "",
                role: (d["role"] as? String) ?? "",
                phase: (d["phase"] as? String) ?? "",
                desiredState: (d["desired_state"] as? String) ?? "",
                model: (d["applied_model"] as? String) ?? (d["model"] as? String) ?? "",
                workspaceMode: (d["workspace_mode"] as? String) ?? "inherit",
                killed: (d["killed"] as? Bool) ?? false
            )
        }
        guard !members.isEmpty else {
            return SwarmParsedInfo(isSwarm: false, goalTitle: "", goalLine: "", members: [:], tasksMap: [:], latestPosts: [:], latestBoardAgent: ("", 0))
        }

        var goalTitle = ""
        var goalLine = ""
        var tasksMap: [String: String] = [:]
        if let pData = try? Data(contentsOf: planFile),
           let pJson = try? JSONSerialization.jsonObject(with: pData) as? [String: Any] {
            if let goal = pJson["goal"] as? [String: Any] {
                goalTitle = (goal["title"] as? String) ?? ""
                goalLine = (goal["line"] as? String) ?? ""
            }
            if let tasks = pJson["tasks"] as? [String: Any] {
                for (k, v) in tasks {
                    tasksMap[k] = String(describing: v)
                }
            }
        }

        var latestPosts: [String: SwarmPostInfo] = [:]
        var latestBoardAgent = ("", 0)
        if let fh = try? FileHandle(forReadingFrom: boardFile) {
            defer { try? fh.close() }
            let size = bStamp.1
            var skipFirst = false
            if size > 262_144 {
                try? fh.seek(toOffset: UInt64(size - 262_144))
                skipFirst = true
            }
            let rawData = fh.readDataToEndOfFile()
            if !rawData.isEmpty {
                let text = String(decoding: rawData, as: UTF8.self)
                var lines = text.split(separator: "\n", omittingEmptySubsequences: true)
                if skipFirst && !lines.isEmpty {
                    lines.removeFirst()
                }
                for rawLine in lines {
                    let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty,
                          let lData = trimmed.data(using: .utf8),
                          let obj = try? JSONSerialization.jsonObject(with: lData) as? [String: Any] else {
                        continue
                    }
                    let agent = ((obj["agent"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !agent.isEmpty else { continue }
                    let postText = ((obj["text"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    let tsEpoch = NativeProbeHelpers.parseIsoEpoch(obj["time"] as? String)

                    var mention = ""
                    let nsPost = postText as NSString
                    let matches = Self.rxMention.matches(in: postText, range: NSRange(location: 0, length: nsPost.length))
                    for m in matches where m.numberOfRanges > 1 {
                        let cand = nsPost.substring(with: m.range(at: 1))
                        if cand != agent && members[cand] != nil {
                            mention = cand
                            break
                        }
                    }

                    let collapsed = Self.rxMultiSpace.stringByReplacingMatches(
                        in: postText,
                        range: NSRange(location: 0, length: nsPost.length),
                        withTemplate: " "
                    )
                    let seq = (obj["seq"] as? NSNumber)?.intValue ?? 0
                    latestPosts[agent] = SwarmPostInfo(
                        seq: seq,
                        text: String(collapsed.prefix(200)),
                        epoch: tsEpoch,
                        mentionTarget: mention
                    )
                    latestBoardAgent = (agent, tsEpoch)
                }
            }
        }

        let parsed = SwarmParsedInfo(
            isSwarm: true,
            goalTitle: goalTitle,
            goalLine: goalLine,
            members: members,
            tasksMap: tasksMap,
            latestPosts: latestPosts,
            latestBoardAgent: latestBoardAgent
        )
        swarmCache[convId] = (combinedStamp, parsed)
        return parsed
    }

    // MARK: - Formatting & Classification Helpers

    func resolveProjectName(projectId: String, ftsProject: String, workspaceUrisRaw: String) -> (String, String) {
        var workspacePath = ""
        if !workspaceUrisRaw.isEmpty,
           let data = workspaceUrisRaw.data(using: .utf8),
           let uris = try? JSONSerialization.jsonObject(with: data) as? [Any],
           let first = uris.first,
           let url = URL(string: String(describing: first)),
           url.scheme == "file" {
            workspacePath = url.path
        }

        if projectId.isEmpty || projectId == "outside-of-project" {
            return ("未分类对话", workspacePath)
        }

        let ftsTrimmed = ftsProject.trimmingCharacters(in: .whitespacesAndNewlines)
        if !ftsTrimmed.isEmpty {
            return (ftsTrimmed, workspacePath)
        }

        if !workspacePath.isEmpty {
            let base = URL(fileURLWithPath: workspacePath).lastPathComponent
            if !base.isEmpty && base != "/" {
                return (base, workspacePath)
            }
        }

        return (String(projectId.prefix(12)), workspacePath)
    }

    func cleanHumanText(_ raw: String, maxLen: Int) -> String {
        guard !raw.isEmpty else { return "" }
        var s = raw.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ")

        let ns1 = s as NSString
        if let m = Self.rxLeadingMentions.firstMatch(in: s, range: NSRange(location: 0, length: ns1.length)) {
            let rest = ns1.substring(from: m.range.upperBound)
            s = "通知团队：" + rest
        }

        s = Self.rxLeadingTag.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: (s as NSString).length), withTemplate: "")
        s = Self.rxHeading.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: (s as NSString).length), withTemplate: "")
        s = s.replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "`", with: "")
        s = Self.rxMultiSpace.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: (s as NSString).length), withTemplate: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if s.count > maxLen {
            return String(s.prefix(max(1, maxLen - 1))) + "…"
        }
        return s
    }

    func humanizeModel(_ raw: String) -> String {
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
            "pro": "Pro"
        ]
        if let mapped = mapping[low] { return mapped }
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

    func mapAvatarKey(name: String, role: String, seed: String) -> String {
        let text = "\(name) \(role) \(seed)".lowercased()
        let containsAny: ([String]) -> Bool = { keys in keys.contains(where: { text.contains($0) }) }

        if containsAny(["coordinator", "coord", "leader", "总监", "总控", "主控"]) { return "coordinator" }
        if containsAny(["theorist", "research", "quant", "analyst", "scientist", "研究", "理论", "分析", "学者"]) { return "theorist" }
        if containsAny(["coder", "dev", "eng", "fixer", "impl", "refactor", "build", "前端", "后端", "代码", "开发"]) { return "coder" }
        if containsAny(["audit", "risk", "review", "qa", "test", "verify", "风控", "审计", "测试", "验收"]) { return "auditor" }
        if containsAny(["producer", "pm", "design", "plan", "策划", "产品", "设计", "总裁"]) { return "producer" }

        if !seed.isEmpty {
            let pool = ["agent", "coder", "theorist", "auditor", "producer"]
            let digest = Insecure.MD5.hash(data: Data(seed.utf8))
            var rem = 0
            for byte in digest {
                rem = (rem * 256 + Int(byte)) % pool.count
            }
            return pool[rem]
        }
        return "agent"
    }

    func hasPromptCue(_ text: String) -> Bool {
        let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return false }
        if s.hasSuffix("?") || s.hasSuffix("？") { return true }
        let cues = ["请确认", "请选择", "需要你", "告诉我", "怎么决定", "是否继续", "请回复", "等待确认", "请拍板"]
        return cues.contains(where: { s.contains($0) })
    }
}
