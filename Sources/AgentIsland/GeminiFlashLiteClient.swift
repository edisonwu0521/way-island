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
    var gcpProject: String? = nil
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
        try! NSRegularExpression(pattern: #"-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----[\s\S]*?(?:-----END [A-Z0-9 ]*PRIVATE KEY-----|$)"#),
        try! NSRegularExpression(pattern: #"AIza[A-Za-z0-9_\-]{20,}"#),
        try! NSRegularExpression(pattern: #"sk-[A-Za-z0-9_\-]{16,}"#),
        try! NSRegularExpression(pattern: #"ghp_[A-Za-z0-9]{20,}"#),
        try! NSRegularExpression(pattern: #"gh[ousr]_[A-Za-z0-9]{20,}"#),
        try! NSRegularExpression(pattern: #"github_pat_[A-Za-z0-9_]{20,}"#),
        try! NSRegularExpression(pattern: #"AKIA[0-9A-Z]{16}"#),
        try! NSRegularExpression(pattern: #"xox[baprs]-[A-Za-z0-9\-]{10,}"#),
        try! NSRegularExpression(pattern: #"Bearer\s+\S+"#, options: [.caseInsensitive]),
        try! NSRegularExpression(pattern: #"x-api-key\s*[:=]\s*\S+"#, options: [.caseInsensitive]),
        try! NSRegularExpression(pattern: #"(?:api[_-]?key|access[_-]?token|secret|password|key)\s*[=:]\s*[^\s&"',;]+"#, options: [.caseInsensitive]),
        try! NSRegularExpression(pattern: #"https?://[^/\s:@]+:[^/\s@]+@"#, options: [.caseInsensitive]),
        try! NSRegularExpression(pattern: #"eyJ[A-Za-z0-9._\-]{20,}"#),
        try! NSRegularExpression(pattern: #"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#),
        try! NSRegularExpression(pattern: #"/Users/[^/\s]+/"#)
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

enum AIKeySource: Equatable, Sendable {
    case keychain
    case environment(String)
    case none
}

private final class OriginPinningRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let orig = task.originalRequest?.url,
              let next = request.url,
              let origScheme = orig.scheme?.lowercased(),
              let nextScheme = next.scheme?.lowercased(),
              let origHost = orig.host?.lowercased(),
              let nextHost = next.host?.lowercased() else {
            completionHandler(nil)
            return
        }
        let origPort = orig.port ?? (origScheme == "https" ? 443 : 80)
        let nextPort = next.port ?? (nextScheme == "https" ? 443 : 80)
        // Refuse redirects that change origin or downgrade HTTPS -> HTTP to avoid leaking credentials.
        if origScheme == nextScheme && origHost == nextHost && origPort == nextPort {
            completionHandler(request)
        } else {
            completionHandler(nil)
        }
    }
}

final class GeminiFlashLiteClient: @unchecked Sendable {
    static let modelId = AIProviderPreset.gemini.defaultModelId
    static let gcpProjectId = ""

    private static let keychainService = AppConstants.keychainService

    private enum KeychainReadResult {
        case found(String)
        case notFound
        case unavailable(OSStatus)
    }

    private let lock = NSLock()
    private let ledgerWriteQueue = DispatchQueue(label: "\(AppConstants.subsystem).ai.ledgerwrite", qos: .utility)
    private let keychainQueue = DispatchQueue(label: "\(AppConstants.subsystem).ai.keychain", qos: .utility)
    private let ledgerURL: URL
    private let session: URLSession
    private let redirectDelegate = OriginPinningRedirectDelegate()
    private var ledger: FlashLiteUsageLedger
    private var inFlightCalls: Int = 0
    private var cachedKeychainKeys: [String: String] = [:]
    private var checkedKeychainAt: [String: TimeInterval] = [:]
    private var keychainRetryBackoff: [String: TimeInterval] = [:]
    private var keychainRefreshInFlight = Set<String>()

    deinit {
        session.invalidateAndCancel()
    }

    private static func accountKey(for provider: AIProviderPreset, baseURL: String) -> String? {
        AISecretaryProtocol.keychainAccount(
            baseAccount: AppConstants.keychainAccount,
            provider: provider,
            baseURL: baseURL
        )
    }

    @discardableResult
    func saveApiKey(
        _ key: String,
        for provider: AIProviderPreset = AppConfig.shared.aiProvider,
        baseURL: String = AppConfig.shared.aiBaseURL
    ) -> Bool {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let data = trimmed.data(using: .utf8),
              let account = Self.accountKey(for: provider, baseURL: baseURL) else { return false }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.keychainService,
            kSecAttrAccount as String: account
        ]
        let updateAttrs: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        var status = SecItemUpdate(query as CFDictionary, updateAttrs as CFDictionary)
        if status == errSecItemNotFound {
            var addAttrs = query
            addAttrs[kSecValueData as String] = data
            addAttrs[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = SecItemAdd(addAttrs as CFDictionary, nil)
        }
        guard status == errSecSuccess else {
            return false
        }
        lock.lock()
        cachedKeychainKeys[account] = trimmed
        checkedKeychainAt[account] = ProcessInfo.processInfo.systemUptime
        lock.unlock()
        return true
    }

    @discardableResult
    func deleteApiKey(
        for provider: AIProviderPreset = AppConfig.shared.aiProvider,
        baseURL: String = AppConfig.shared.aiBaseURL
    ) -> Bool {
        guard let account = Self.accountKey(for: provider, baseURL: baseURL) else { return false }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.keychainService,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            return false
        }
        lock.lock()
        cachedKeychainKeys.removeValue(forKey: account)
        checkedKeychainAt[account] = ProcessInfo.processInfo.systemUptime
        lock.unlock()
        return true
    }

    init() {
        let cacheDir = AppConstants.cacheDir
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        self.ledgerURL = cacheDir.appendingPathComponent("flash_lite_usage.json")

        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 15.0
        cfg.timeoutIntervalForResource = 18.0
        self.session = URLSession(configuration: cfg, delegate: redirectDelegate, delegateQueue: nil)

        self.ledger = Self.loadLedger(from: ledgerURL)
        let activeProvider = AppConfig.shared.aiProvider
        let activeBaseURL = AppConfig.shared.aiBaseURL
        if let account = Self.accountKey(for: activeProvider, baseURL: activeBaseURL) {
            switch readKeychainKey(account: account) {
            case .found(let initialKey):
                self.cachedKeychainKeys[account] = initialKey
                self.checkedKeychainAt[account] = ProcessInfo.processInfo.systemUptime
            case .notFound:
                self.checkedKeychainAt[account] = ProcessInfo.processInfo.systemUptime
            case .unavailable:
                self.keychainRetryBackoff[account] = ProcessInfo.processInfo.systemUptime + 5.0
            }
        }
    }

    func hasKeychainKey(
        for provider: AIProviderPreset = AppConfig.shared.aiProvider,
        baseURL: String = AppConfig.shared.aiBaseURL,
        allowSyncRead: Bool = false
    ) -> Bool {
        !(resolveKeychainKey(for: provider, baseURL: baseURL, allowSyncRead: allowSyncRead) ?? "").isEmpty
    }

    func keySource(
        for provider: AIProviderPreset = AppConfig.shared.aiProvider,
        baseURL: String = AppConfig.shared.aiBaseURL
    ) -> AIKeySource {
        if let kc = resolveKeychainKey(for: provider, baseURL: baseURL), !kc.isEmpty {
            return .keychain
        }
        if AISecretaryProtocol.allowsEnvironmentKey(for: provider, baseURL: baseURL),
           let envName = provider.envVarName,
           let envKey = ProcessInfo.processInfo.environment[envName]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !envKey.isEmpty {
            return .environment(envName)
        }
        return .none
    }

    func hasStoredKey(
        for provider: AIProviderPreset = AppConfig.shared.aiProvider,
        baseURL: String = AppConfig.shared.aiBaseURL
    ) -> Bool {
        hasKeychainKey(for: provider, baseURL: baseURL)
    }

    func hasConfiguredKey(
        for provider: AIProviderPreset = AppConfig.shared.aiProvider,
        baseURL: String = AppConfig.shared.aiBaseURL
    ) -> Bool {
        let model = AppConfig.shared.aiModelId
        guard AISecretaryProtocol.resolveEndpointURL(provider: provider, baseURL: baseURL, model: model) != nil else {
            return false
        }
        if keySource(for: provider, baseURL: baseURL) != .none {
            return true
        }
        return !AISecretaryProtocol.requiresApiKey(for: provider, baseURL: baseURL)
    }

    func currentSummary() -> FlashLiteUsageSummary {
        let provider = AppConfig.shared.aiProvider
        let hasKey = hasConfiguredKey(for: provider, baseURL: AppConfig.shared.aiBaseURL)
        lock.lock()
        rollDatesLocked()
        let l = ledger
        lock.unlock()
        // Local keyless Ollama should never appear fuse-tripped by cloud USD/call limits.
        let effectiveFuse = (provider == .ollama) ? false : l.fuseTripped
        return FlashLiteUsageSummary(
            hasKey: hasKey,
            todayCalls: l.todayCalls,
            dailyCapCalls: l.dailyCapCalls,
            monthCalls: l.monthCalls,
            todayEstimatedUsd: l.todayEstimatedUsd,
            monthEstimatedUsd: l.monthEstimatedUsd,
            fuseTripped: effectiveFuse,
            lastError: l.lastError
        )
    }

    func testConnection() async -> Result<String, Error> {
        let provider = AppConfig.shared.aiProvider
        let baseURL = AppConfig.shared.aiBaseURL
        let model = AppConfig.shared.aiModelId
        let apiKey = resolveApiKey(for: provider, baseURL: baseURL)

        guard AISecretaryProtocol.resolveEndpointURL(provider: provider, baseURL: baseURL, model: model) != nil else {
            let msg = L10n.t("接口地址无效（仅允许 HTTPS，或本机回环地址 HTTP）", "Invalid endpoint URL (HTTPS required, or localhost/loopback HTTP)")
            return .failure(NSError(domain: AppConstants.subsystem, code: -1, userInfo: [NSLocalizedDescriptionKey: msg]))
        }
        if AISecretaryProtocol.requiresApiKey(for: provider, baseURL: baseURL), (apiKey ?? "").isEmpty {
            let msg = L10n.t("请先配置 API Key", "API key required for \(provider.displayName)")
            return .failure(NSError(domain: AppConstants.subsystem, code: -2, userInfo: [NSLocalizedDescriptionKey: msg]))
        }
        guard let req = AISecretaryProtocol.buildRequest(
            provider: provider,
            baseURL: baseURL,
            model: model,
            apiKey: apiKey,
            systemInstruction: "You are a connectivity check. Reply concisely with OK.",
            prompt: "Reply with OK.",
            jsonMode: false,
            maxOutputTokens: 16,
            temperature: 0.0,
            timeout: 12.0
        ) else {
            let msg = L10n.t("无法构建请求，请检查模型名与地址", "Could not build request. Check model and Base URL.")
            return .failure(NSError(domain: AppConstants.subsystem, code: -3, userInfo: [NSLocalizedDescriptionKey: msg]))
        }

        do {
            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse else {
                let msg = L10n.t("无效网络响应", "Invalid network response")
                recordFailure(msg)
                return .failure(NSError(domain: AppConstants.subsystem, code: -4, userInfo: [NSLocalizedDescriptionKey: msg]))
            }
            guard (200...299).contains(http.statusCode) else {
                let rawErr = AISecretaryProtocol.extractErrorMessage(from: data) ?? "HTTP \(http.statusCode)"
                let errPreview = PrivacyRedactor.sanitize(rawErr, maxChars: 160)
                recordFailure(errPreview)
                return .failure(NSError(domain: AppConstants.subsystem, code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: errPreview]))
            }
            guard let parsed = AISecretaryProtocol.parseResponse(data: data, provider: provider) else {
                let msg = L10n.t("响应解析失败，请检查协议与模型", "Failed to parse response for \(provider.displayName)")
                recordFailure(msg)
                return .failure(NSError(domain: AppConstants.subsystem, code: -5, userInfo: [NSLocalizedDescriptionKey: msg]))
            }
            clearLastError()
            let preview = String(parsed.text.prefix(40))
            return .success(L10n.t("连接成功（\(model)：\(preview)）", "Connected (\(model): \(preview))"))
        } catch {
            if Task.isCancelled || (error as? URLError)?.code == .cancelled {
                return .failure(CancellationError())
            }
            let safeErr = PrivacyRedactor.sanitize(error.localizedDescription, maxChars: 160)
            recordFailure(safeErr)
            return .failure(NSError(domain: AppConstants.subsystem, code: -6, userInfo: [NSLocalizedDescriptionKey: safeErr]))
        }
    }

    func generateText(
        feature: String,
        systemInstruction: String,
        prompt: String,
        jsonMode: Bool = false,
        maxOutputTokens: Int = 512,
        temperature: Double = 0.25
    ) async -> (text: String, meta: FlashLiteResponseMetadata)? {
        let provider = AppConfig.shared.aiProvider
        let baseURL = AppConfig.shared.aiBaseURL
        let model = AppConfig.shared.aiModelId
        let apiKey = resolveApiKey(for: provider, baseURL: baseURL)

        guard hasConfiguredKey(for: provider, baseURL: baseURL) else {
            return nil
        }

        let isLocalFree = (provider == .ollama)
        guard reserveBudgetSlot(bypassLimits: isLocalFree) else {
            return nil
        }
        defer {
            releaseBudgetSlot(bypassLimits: isLocalFree)
        }

        guard let req = AISecretaryProtocol.buildRequest(
            provider: provider,
            baseURL: baseURL,
            model: model,
            apiKey: apiKey,
            systemInstruction: systemInstruction,
            prompt: prompt,
            jsonMode: jsonMode,
            maxOutputTokens: maxOutputTokens,
            temperature: temperature,
            timeout: 15.0
        ) else {
            recordFailure(L10n.t("接口地址或模型配置无效", "Invalid AI endpoint or model configuration"))
            return nil
        }

        do {
            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse else {
                recordFailure(L10n.t("无效网络响应", "Invalid network response"))
                return nil
            }
            guard (200...299).contains(http.statusCode) else {
                let errPreview = AISecretaryProtocol.extractErrorMessage(from: data) ?? "HTTP \(http.statusCode)"
                recordFailure(errPreview)
                return nil
            }
            guard let parsed = AISecretaryProtocol.parseResponse(data: data, provider: provider) else {
                recordFailure(L10n.t("响应格式解析失败", "Failed to parse AI response"))
                return nil
            }

            let costUsd = isLocalFree ? 0.0 : ((Double(parsed.promptTokens) * provider.estimatedInputUsdPerMillion
                + Double(parsed.completionTokens + parsed.thoughtTokens) * provider.estimatedOutputUsdPerMillion) / 1_000_000.0)
            let meta = FlashLiteResponseMetadata(
                promptTokens: parsed.promptTokens,
                candidatesTokens: parsed.completionTokens,
                thoughtTokens: parsed.thoughtTokens,
                estimatedUsd: costUsd
            )
            recordSuccess(feature: feature, model: model, meta: meta, countsTowardBudget: !isLocalFree)
            return (parsed.text, meta)
        } catch {
            if Task.isCancelled || (error as? URLError)?.code == .cancelled {
                return nil
            }
            recordFailure(error.localizedDescription)
            return nil
        }
    }

    // MARK: - Keychain & Ledger Internals

    private func reserveBudgetSlot(bypassLimits: Bool) -> Bool {
        if bypassLimits { return true }
        var snapshotToSave: FlashLiteUsageLedger?
        let allowed: Bool = lock.withLock {
            rollDatesLocked()
            let within = (ledger.todayCalls + inFlightCalls) < ledger.dailyCapCalls
                && ledger.todayEstimatedUsd < ledger.dailyCapUsd
                && ledger.monthEstimatedUsd < ledger.monthlyCapUsd
            if within {
                inFlightCalls += 1
            } else {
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

    private func releaseBudgetSlot(bypassLimits: Bool) {
        if bypassLimits { return }
        lock.lock()
        inFlightCalls = max(0, inFlightCalls - 1)
        lock.unlock()
    }

    private func resolveKeychainKey(for provider: AIProviderPreset, baseURL: String, allowSyncRead: Bool = false) -> String? {
        guard let account = Self.accountKey(for: provider, baseURL: baseURL) else { return nil }
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        let cur = cachedKeychainKeys[account]
        let lastChecked = checkedKeychainAt[account] ?? 0
        let retryAfter = keychainRetryBackoff[account] ?? 0
        let stale = lastChecked == 0 || (now - lastChecked) > 60.0
        let canRetry = now >= retryAfter
        let onMain = Thread.isMainThread
        if !allowSyncRead && onMain && stale && canRetry && !keychainRefreshInFlight.contains(account) {
            keychainRefreshInFlight.insert(account)
            lock.unlock()
            keychainQueue.async { [weak self] in
                guard let self else { return }
                let res = self.readKeychainKey(account: account)
                let t = ProcessInfo.processInfo.systemUptime
                self.lock.lock()
                self.keychainRefreshInFlight.remove(account)
                self.applyKeychainReadResultLocked(res, account: account, now: t)
                self.lock.unlock()
            }
            return cur
        }
        lock.unlock()

        if !allowSyncRead && (!stale || !canRetry || onMain) {
            return cur
        }
        if allowSyncRead && !stale && cur != nil {
            return cur
        }
        let fresh = readKeychainKey(account: account)
        lock.lock()
        applyKeychainReadResultLocked(fresh, account: account, now: now)
        let out = cachedKeychainKeys[account]
        lock.unlock()
        return out
    }

    private func applyKeychainReadResultLocked(_ res: KeychainReadResult, account: String, now: TimeInterval) {
        switch res {
        case .found(let str):
            cachedKeychainKeys[account] = str
            checkedKeychainAt[account] = now
            keychainRetryBackoff.removeValue(forKey: account)
        case .notFound:
            cachedKeychainKeys.removeValue(forKey: account)
            checkedKeychainAt[account] = now
            keychainRetryBackoff.removeValue(forKey: account)
        case .unavailable:
            // Preserve existing cached key during transient lock-screen Keychain unavailability.
            keychainRetryBackoff[account] = now + 5.0
        }
    }

    private func resolveApiKey(
        for provider: AIProviderPreset = AppConfig.shared.aiProvider,
        baseURL: String = AppConfig.shared.aiBaseURL
    ) -> String? {
        if let kc = resolveKeychainKey(for: provider, baseURL: baseURL), !kc.isEmpty {
            return kc
        }
        if AISecretaryProtocol.allowsEnvironmentKey(for: provider, baseURL: baseURL),
           let envName = provider.envVarName,
           let envKey = ProcessInfo.processInfo.environment[envName]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !envKey.isEmpty {
            return envKey
        }
        return nil
    }

    private func readKeychainKey(account: String) -> KeychainReadResult {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.keychainService,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess,
           let data = result as? Data,
           let str = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !str.isEmpty {
            return .found(str)
        }
        if status == errSecItemNotFound {
            return .notFound
        }
        return .unavailable(status)
    }

    private func recordSuccess(feature: String, model: String, meta: FlashLiteResponseMetadata, countsTowardBudget: Bool) {
        lock.lock()
        rollDatesLocked()
        ledger.model = model
        if countsTowardBudget {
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
        }

        var feat = ledger.byFeature[feature] ?? FlashLiteFeatureUsage()
        feat.calls += 1
        feat.inputTokens += meta.promptTokens
        feat.outputTokens += meta.candidatesTokens
        feat.thoughtTokens += meta.thoughtTokens
        feat.estimatedUsd = ((feat.estimatedUsd + meta.estimatedUsd) * 1_000_000).rounded() / 1_000_000
        ledger.byFeature[feature] = feat

        ledger.lastCallEpoch = Int(Date().timeIntervalSince1970)
        ledger.lastError = ""
        if countsTowardBudget {
            ledger.fuseTripped = ledger.todayCalls >= ledger.dailyCapCalls
                || ledger.todayEstimatedUsd >= ledger.dailyCapUsd
                || ledger.monthEstimatedUsd >= ledger.monthlyCapUsd
        }
        let snapshotLedger = ledger
        lock.unlock()
        saveLedger(snapshotLedger)
    }

    private func clearLastError() {
        lock.lock()
        guard !ledger.lastError.isEmpty else {
            lock.unlock()
            return
        }
        ledger.lastError = ""
        let snapshotLedger = ledger
        lock.unlock()
        saveLedger(snapshotLedger)
    }

    private func recordFailure(_ message: String) {
        let safeMsg = PrivacyRedactor.sanitize(message, maxChars: 160)
        lock.lock()
        rollDatesLocked()
        ledger.lastCallEpoch = Int(Date().timeIntervalSince1970)
        ledger.lastError = safeMsg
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
        let url = ledgerURL
        ledgerWriteQueue.async {
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? enc.encode(snapshotLedger) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }
}
