import AgentIslandCore
import Foundation
import Security

struct FlashLiteFeatureUsage: Codable, Equatable {
    var calls: Int = 0
    var inputTokens: Int = 0
    var outputTokens: Int = 0
    var thoughtTokens: Int = 0
    var estimatedUsd: Double = 0.0
}

struct FlashLiteUsageLedger: Codable, Equatable {
    var model: String = GeminiFlashLiteClient.modelId
    var gcpProject: String = GeminiFlashLiteClient.gcpProjectId
    var dailyCapCalls: Int = 150
    var dailyCapUsd: Double = 0.50
    var monthlyCapUsd: Double = 5.00

    var todayDate: String
    var todayCalls: Int = 0
    var todayInputTokens: Int = 0
    var todayOutputTokens: Int = 0
    var todayThoughtTokens: Int = 0
    var todayEstimatedUsd: Double = 0.0

    var monthKey: String
    var monthCalls: Int = 0
    var monthInputTokens: Int = 0
    var monthOutputTokens: Int = 0
    var monthThoughtTokens: Int = 0
    var monthEstimatedUsd: Double = 0.0

    var byFeature: [String: FlashLiteFeatureUsage] = [:]
    var lastCallEpoch: Int = 0
    var lastError: String = ""
    var fuseTripped: Bool = false
}

struct FlashLiteUsageSummary: Equatable {
    let hasKey: Bool
    let todayCalls: Int
    let dailyCapCalls: Int
    let monthCalls: Int
    let todayEstimatedUsd: Double
    let monthEstimatedUsd: Double
    let fuseTripped: Bool
    let lastError: String
}

struct FlashLiteResponseMetadata {
    let promptTokens: Int
    let candidatesTokens: Int
    let thoughtTokens: Int
    let estimatedUsd: Double
}

enum PrivacyRedactor {
    private static let secretPatterns: [NSRegularExpression] = [
        try! NSRegularExpression(pattern: #"AIza[A-Za-z0-9_\-]{20,}"#),
        try! NSRegularExpression(pattern: #"sk-[A-Za-z0-9_\-]{16,}"#),
        try! NSRegularExpression(pattern: #"ghp_[A-Za-z0-9]{20,}"#),
        try! NSRegularExpression(pattern: #"Bearer\s+\S+"#, options: [.caseInsensitive]),
        try! NSRegularExpression(pattern: #"eyJ[A-Za-z0-9._\-]{20,}"#)
    ]

    static func isExcluded(projectName: String, projectId: String, workspacePath: String, privacyEnabled: Bool) -> Bool {
        guard privacyEnabled else { return false }
        let blocked = AppConfig.shared.privacyBlockedKeywords
        let hay = "\(projectName) \(projectId) \(workspacePath)".lowercased()
        return blocked.contains(where: { !$0.isEmpty && hay.contains($0.lowercased()) })
    }

    static func sanitize(_ raw: String, maxChars: Int = 360) -> String {
        guard !raw.isEmpty else { return "" }
        var out = raw.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ")
        for rx in secretPatterns {
            let ns = out as NSString
            out = rx.stringByReplacingMatches(in: out, range: NSRange(location: 0, length: ns.length), withTemplate: "[REDACTED]")
        }
        out = out.trimmingCharacters(in: .whitespacesAndNewlines)
        if out.count > maxChars {
            out = String(out.prefix(max(1, maxChars - 1))) + "…"
        }
        return out
    }
}

final class GeminiFlashLiteClient: @unchecked Sendable {
    static let modelId = "gemini-2.5-flash-lite"
    static let gcpProjectId = ""
    private static var endpointURL: URL {
        let model = AppConfig.shared.aiModelId
        return URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent")!
    }

    // Standard pricing estimate (per 1M tokens in USD)
    private static let inputUsdPerMillion: Double = 0.10
    private static let outputUsdPerMillion: Double = 0.40

    private static let keychainService = AppConstants.keychainService
    private static let keychainAccount = AppConstants.keychainAccount

    private let lock = NSLock()
    private let ledgerURL: URL
    private let session: URLSession
    private var ledger: FlashLiteUsageLedger
    private var cachedApiKey: String?
    private var checkedKeychainAt: TimeInterval = 0

    func saveApiKey(_ key: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.keychainService,
            kSecAttrAccount as String: Self.keychainAccount
        ]
        SecItemDelete(query as CFDictionary)
        var attrs = query
        attrs[kSecValueData as String] = data
        SecItemAdd(attrs as CFDictionary, nil)
        lock.lock()
        cachedApiKey = trimmed
        checkedKeychainAt = ProcessInfo.processInfo.systemUptime
        lock.unlock()
    }

    init() {
        let cacheDir = AppConstants.cacheDir
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        self.ledgerURL = cacheDir.appendingPathComponent("flash_lite_usage.json")

        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 10.0
        cfg.timeoutIntervalForResource = 12.0
        self.session = URLSession(configuration: cfg)

        self.ledger = Self.loadLedger(from: ledgerURL)
        self.cachedApiKey = readApiKeyFromKeychainOrEnv()
        self.checkedKeychainAt = ProcessInfo.processInfo.systemUptime
    }

    func hasConfiguredKey() -> Bool {
        !(resolveApiKey() ?? "").isEmpty
    }

    func currentSummary() -> FlashLiteUsageSummary {
        let hasKey = hasConfiguredKey()
        lock.lock()
        rollDatesLocked()
        let l = ledger
        lock.unlock()
        return FlashLiteUsageSummary(
            hasKey: hasKey,
            todayCalls: l.todayCalls,
            dailyCapCalls: l.dailyCapCalls,
            monthCalls: l.monthCalls,
            todayEstimatedUsd: l.todayEstimatedUsd,
            monthEstimatedUsd: l.monthEstimatedUsd,
            fuseTripped: l.fuseTripped,
            lastError: l.lastError
        )
    }

    func generateText(
        feature: String,
        systemInstruction: String,
        prompt: String,
        jsonMode: Bool = false,
        maxOutputTokens: Int = 512,
        temperature: Double = 0.25
    ) async -> (text: String, meta: FlashLiteResponseMetadata)? {
        guard let apiKey = resolveApiKey(), !apiKey.isEmpty else {
            return nil
        }

        guard checkBudgetAvailable() else {
            return nil
        }

        var genConfig: [String: Any] = [
            "temperature": temperature,
            "maxOutputTokens": maxOutputTokens,
            "thinkingConfig": [
                "thinkingLevel": "minimal"
            ]
        ]
        if jsonMode {
            genConfig["responseMimeType"] = "application/json"
        }

        let bodyDict: [String: Any] = [
            "systemInstruction": [
                "parts": [["text": systemInstruction]]
            ],
            "contents": [
                [
                    "role": "user",
                    "parts": [["text": prompt]]
                ]
            ],
            "generationConfig": genConfig
        ]

        guard let bodyData = try? JSONSerialization.data(withJSONObject: bodyDict) else {
            return nil
        }

        var req = URLRequest(url: Self.endpointURL)
        req.httpMethod = "POST"
        req.httpBody = bodyData
        req.timeoutInterval = 10.0
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")

        do {
            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse else {
                recordFailure(L10n.t("无效网络响应", "Invalid network response"))
                return nil
            }
            guard (200...299).contains(http.statusCode) else {
                let errPreview = extractApiError(from: data) ?? "HTTP \(http.statusCode)"
                recordFailure(errPreview)
                return nil
            }
            guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                recordFailure(L10n.t("响应 JSON 解析失败", "Failed to parse JSON response"))
                return nil
            }

            guard let candidates = obj["candidates"] as? [[String: Any]],
                  let first = candidates.first,
                  let content = first["content"] as? [String: Any],
                  let parts = content["parts"] as? [[String: Any]] else {
                recordFailure(L10n.t("响应缺少候选文本", "No candidate text in response"))
                return nil
            }

            let textParts = parts.compactMap { part -> String? in
                if let isThought = part["thought"] as? Bool, isThought { return nil }
                return part["text"] as? String
            }
            let fullText = textParts.joined().trimmingCharacters(in: .whitespacesAndNewlines)
            guard !fullText.isEmpty else {
                recordFailure(L10n.t("返回文本为空", "Empty response text"))
                return nil
            }

            let usage = obj["usageMetadata"] as? [String: Any]
            let promptTok = (usage?["promptTokenCount"] as? NSNumber)?.intValue ?? 0
            let candTok = (usage?["candidatesTokenCount"] as? NSNumber)?.intValue ?? 0
            let thoughtTok = (usage?["thoughtsTokenCount"] as? NSNumber)?.intValue ?? 0

            let costUsd = (Double(promptTok) * Self.inputUsdPerMillion + Double(candTok + thoughtTok) * Self.outputUsdPerMillion) / 1_000_000.0
            let meta = FlashLiteResponseMetadata(
                promptTokens: promptTok,
                candidatesTokens: candTok,
                thoughtTokens: thoughtTok,
                estimatedUsd: costUsd
            )
            recordSuccess(feature: feature, meta: meta)
            return (fullText, meta)
        } catch {
            recordFailure(error.localizedDescription)
            return nil
        }
    }

    // MARK: - Keychain & Ledger Internals

    private func checkBudgetAvailable() -> Bool {
        var snapshotToSave: FlashLiteUsageLedger?
        let allowed: Bool = lock.withLock {
            rollDatesLocked()
            let within = ledger.todayCalls < ledger.dailyCapCalls
                && ledger.todayEstimatedUsd < ledger.dailyCapUsd
                && ledger.monthEstimatedUsd < ledger.monthlyCapUsd
            if !within {
                ledger.fuseTripped = true
                ledger.lastError = L10n.t("达到每日/每月安全上限，已自动熔断并回退本地规则", "Daily/monthly safety cap reached; falling back to local rules")
                snapshotToSave = ledger
            }
            return within
        }
        if let snapshotToSave {
            saveLedger(snapshotToSave)
        }
        return allowed
    }

    private func resolveApiKey() -> String? {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        let cur = cachedApiKey
        let stale = (now - checkedKeychainAt) > 60.0
        lock.unlock()

        if let cur, !cur.isEmpty, !stale {
            return cur
        }
        let fresh = readApiKeyFromKeychainOrEnv()
        lock.lock()
        cachedApiKey = fresh
        checkedKeychainAt = now
        lock.unlock()
        return fresh
    }

    private func readApiKeyFromKeychainOrEnv() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.keychainService,
            kSecAttrAccount as String: Self.keychainAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess,
           let data = result as? Data,
           let str = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !str.isEmpty {
            return str
        }
        if let envKey = ProcessInfo.processInfo.environment["GEMINI_API_KEY"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !envKey.isEmpty {
            return envKey
        }
        return nil
    }

    private func extractApiError(from data: Data) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let err = obj["error"] as? [String: Any] else {
            return nil
        }
        let code = (err["code"] as? NSNumber)?.intValue
        let msg = (err["message"] as? String) ?? ""
        if let code {
            return "HTTP \(code): \(String(msg.prefix(100)))"
        }
        return msg.isEmpty ? nil : String(msg.prefix(100))
    }

    private func recordSuccess(feature: String, meta: FlashLiteResponseMetadata) {
        lock.lock()
        rollDatesLocked()
        ledger.todayCalls += 1
        ledger.todayInputTokens += meta.promptTokens
        ledger.todayOutputTokens += meta.candidatesTokens
        ledger.todayThoughtTokens += meta.thoughtTokens
        ledger.todayEstimatedUsd = ((ledger.todayEstimatedUsd + meta.estimatedUsd) * 1_000_000).rounded() / 1_000_000

        ledger.monthCalls += 1
        ledger.monthInputTokens += meta.promptTokens
        ledger.monthOutputTokens += meta.candidatesTokens
        ledger.monthThoughtTokens += meta.thoughtTokens
        ledger.monthEstimatedUsd = ((ledger.monthEstimatedUsd + meta.estimatedUsd) * 1_000_000).rounded() / 1_000_000

        var feat = ledger.byFeature[feature] ?? FlashLiteFeatureUsage()
        feat.calls += 1
        feat.inputTokens += meta.promptTokens
        feat.outputTokens += meta.candidatesTokens
        feat.thoughtTokens += meta.thoughtTokens
        feat.estimatedUsd = ((feat.estimatedUsd + meta.estimatedUsd) * 1_000_000).rounded() / 1_000_000
        ledger.byFeature[feature] = feat

        ledger.lastCallEpoch = Int(Date().timeIntervalSince1970)
        ledger.lastError = ""
        ledger.fuseTripped = ledger.todayCalls >= ledger.dailyCapCalls
            || ledger.todayEstimatedUsd >= ledger.dailyCapUsd
            || ledger.monthEstimatedUsd >= ledger.monthlyCapUsd
        let snapshotLedger = ledger
        lock.unlock()
        saveLedger(snapshotLedger)
    }

    private func recordFailure(_ message: String) {
        lock.lock()
        rollDatesLocked()
        ledger.lastCallEpoch = Int(Date().timeIntervalSince1970)
        ledger.lastError = String(message.prefix(160))
        let snapshotLedger = ledger
        lock.unlock()
        saveLedger(snapshotLedger)
    }

    private func rollDatesLocked() {
        let (today, month) = Self.currentDateKeys()
        if ledger.todayDate != today {
            ledger.todayDate = today
            ledger.todayCalls = 0
            ledger.todayInputTokens = 0
            ledger.todayOutputTokens = 0
            ledger.todayThoughtTokens = 0
            ledger.todayEstimatedUsd = 0.0
            ledger.fuseTripped = ledger.monthEstimatedUsd >= ledger.monthlyCapUsd
        }
        if ledger.monthKey != month {
            ledger.monthKey = month
            ledger.monthCalls = 0
            ledger.monthInputTokens = 0
            ledger.monthOutputTokens = 0
            ledger.monthThoughtTokens = 0
            ledger.monthEstimatedUsd = 0.0
            ledger.byFeature = [:]
            ledger.fuseTripped = false
        }
    }

    private static func currentDateKeys() -> (day: String, month: String) {
        let comps = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        let y = comps.year ?? 2026
        let m = comps.month ?? 1
        let d = comps.day ?? 1
        let month = String(format: "%04d-%02d", y, m)
        let day = String(format: "%04d-%02d-%02d", y, m, d)
        return (day, month)
    }

    private static func loadLedger(from url: URL) -> FlashLiteUsageLedger {
        let (day, month) = currentDateKeys()
        if let data = try? Data(contentsOf: url),
           var decoded = try? JSONDecoder().decode(FlashLiteUsageLedger.self, from: data) {
            if decoded.todayDate != day {
                decoded.todayDate = day
                decoded.todayCalls = 0
                decoded.todayInputTokens = 0
                decoded.todayOutputTokens = 0
                decoded.todayThoughtTokens = 0
                decoded.todayEstimatedUsd = 0.0
                decoded.fuseTripped = decoded.monthEstimatedUsd >= decoded.monthlyCapUsd
            }
            if decoded.monthKey != month {
                decoded.monthKey = month
                decoded.monthCalls = 0
                decoded.monthInputTokens = 0
                decoded.monthOutputTokens = 0
                decoded.monthThoughtTokens = 0
                decoded.monthEstimatedUsd = 0.0
                decoded.byFeature = [:]
                decoded.fuseTripped = false
            }
            return decoded
        }
        return FlashLiteUsageLedger(todayDate: day, monthKey: month)
    }

    private func saveLedger(_ snapshotLedger: FlashLiteUsageLedger) {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(snapshotLedger) {
            try? data.write(to: ledgerURL, options: .atomic)
        }
    }
}
