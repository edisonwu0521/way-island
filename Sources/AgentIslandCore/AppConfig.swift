import Foundation

public enum AppConstants {
    public static let appName = "WayIsland"
    public static let displayName = "WayIsland"
    public static let defaultBuildingName = "WayIsland HQ"
    public static let defaultBundleId = "io.github.way-island.WayIsland"
    public static let legacyBundleId = "io.github.agent-island.AgentIsland"
    public static let urlScheme = "wayisland"
    public static let keychainService = "io.github.way-island.WayIsland.llm"
    public static let keychainAccount = "llm_api_key"
    public static let cacheFolderName = "WayIsland"
    public static let legacyCacheFolderName = "AgentIsland"
    public static let configDirName = "way-island"
    public static let legacyConfigDirName = "agent-island"

    public static var cacheDir: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/\(cacheFolderName)", isDirectory: true)
    }

    public static var legacyCacheDir: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/\(legacyCacheFolderName)", isDirectory: true)
    }

    public static var configFileURL: URL {
        let fm = FileManager.default
        let primary = fm.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/\(configDirName)/config.json")
        if fm.fileExists(atPath: primary.path) {
            return primary
        }
        let legacy = fm.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/\(legacyConfigDirName)/config.json")
        if fm.fileExists(atPath: legacy.path) {
            return legacy
        }
        return primary
    }

    public static var claudeQuotaCacheURL: URL {
        let fm = FileManager.default
        let primary = cacheDir.appendingPathComponent("claude_quota_cache.json")
        if fm.fileExists(atPath: primary.path) {
            return primary
        }
        let legacy = legacyCacheDir.appendingPathComponent("claude_quota_cache.json")
        if fm.fileExists(atPath: legacy.path) {
            return legacy
        }
        return primary
    }

    public static var needsInputSignalsURL: URL {
        cacheDir.appendingPathComponent("needs_input_signals.json")
    }

    public static var subsystem: String {
        Bundle.main.bundleIdentifier ?? defaultBundleId
    }
}

public enum HarnessActivationMode: String, Codable, CaseIterable, Sendable {
    case auto
    case enabled
    case disabled

    public var labelZh: String {
        switch self {
        case .auto: return "自动"
        case .enabled: return "开启"
        case .disabled: return "关闭"
        }
    }
}

public struct RemoteGPUConfig: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var name: String
    public var gpuName: String
    public var cpuName: String
    public var sshHost: String
    public var vramTotalGb: Double
    public var ramTotalGb: Double
    public var pollIntervalSec: Double

    public init(
        enabled: Bool = false,
        name: String = "Remote GPU",
        gpuName: String = "GPU Rig",
        cpuName: String = "CPU",
        sshHost: String = "",
        vramTotalGb: Double = 24.0,
        ramTotalGb: Double = 64.0,
        pollIntervalSec: Double = 15.0
    ) {
        self.enabled = enabled
        self.name = name
        self.gpuName = gpuName
        self.cpuName = cpuName
        self.sshHost = sshHost
        self.vramTotalGb = vramTotalGb
        self.ramTotalGb = ramTotalGb
        self.pollIntervalSec = pollIntervalSec
    }

    public var isConfigured: Bool {
        enabled && !sshHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

public struct PersistedAppConfig: Codable, Equatable, Sendable {
    public var buildingName: String
    public var language: AppLanguage
    public var harnessModes: [String: HarnessActivationMode]
    public var scanCodeBuddyCLI: Bool
    public var antigravityQuotaPollingEnabled: Bool
    public var aiSecretaryEnabled: Bool
    public var aiIncludeMessageSnippets: Bool
    public var aiIncludeLogTail: Bool
    public var aiProvider: AIProviderPreset
    public var aiBaseURL: String
    public var aiModelId: String
    public var privacyBlockedKeywords: [String]
    public var remoteGPU: RemoteGPUConfig?

    public init(
        buildingName: String = AppConstants.defaultBuildingName,
        language: AppLanguage = .auto,
        harnessModes: [String: HarnessActivationMode] = [
            HarnessKind.antigravity.rawValue: .auto,
            HarnessKind.codex.rawValue: .auto,
            HarnessKind.claudeCode.rawValue: .auto,
            HarnessKind.workbuddy.rawValue: .auto,
            HarnessKind.cursor.rawValue: .auto
        ],
        scanCodeBuddyCLI: Bool = true,
        antigravityQuotaPollingEnabled: Bool = false,
        aiSecretaryEnabled: Bool = false,
        aiIncludeMessageSnippets: Bool = false,
        aiIncludeLogTail: Bool = false,
        aiProvider: AIProviderPreset = .gemini,
        aiBaseURL: String = "",
        aiModelId: String = "gemini-3.5-flash-lite",
        privacyBlockedKeywords: [String] = ["private", "personal", "secret", "私人", "个人", "健康"],
        remoteGPU: RemoteGPUConfig? = nil
    ) {
        self.buildingName = buildingName
        self.language = language
        self.harnessModes = harnessModes
        self.scanCodeBuddyCLI = scanCodeBuddyCLI
        self.antigravityQuotaPollingEnabled = antigravityQuotaPollingEnabled
        self.aiSecretaryEnabled = aiSecretaryEnabled
        self.aiIncludeMessageSnippets = aiIncludeMessageSnippets
        self.aiIncludeLogTail = aiIncludeLogTail
        self.aiProvider = aiProvider
        self.aiBaseURL = aiBaseURL
        self.aiModelId = aiModelId
        self.privacyBlockedKeywords = privacyBlockedKeywords
        self.remoteGPU = remoteGPU
    }

    private enum CodingKeys: String, CodingKey {
        case buildingName, language, harnessModes, scanCodeBuddyCLI, antigravityQuotaPollingEnabled, aiSecretaryEnabled, aiIncludeMessageSnippets, aiIncludeLogTail, aiProvider, aiBaseURL, aiModelId, privacyBlockedKeywords, remoteGPU
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.buildingName = try c.decodeIfPresent(String.self, forKey: .buildingName) ?? AppConstants.defaultBuildingName
        self.language = try c.decodeIfPresent(AppLanguage.self, forKey: .language) ?? .auto
        self.harnessModes = try c.decodeIfPresent([String: HarnessActivationMode].self, forKey: .harnessModes) ?? [
            HarnessKind.antigravity.rawValue: .auto,
            HarnessKind.codex.rawValue: .auto,
            HarnessKind.claudeCode.rawValue: .auto,
            HarnessKind.workbuddy.rawValue: .auto,
            HarnessKind.cursor.rawValue: .auto
        ]
        self.scanCodeBuddyCLI = try c.decodeIfPresent(Bool.self, forKey: .scanCodeBuddyCLI) ?? true
        self.antigravityQuotaPollingEnabled = try c.decodeIfPresent(Bool.self, forKey: .antigravityQuotaPollingEnabled) ?? false
        self.aiSecretaryEnabled = try c.decodeIfPresent(Bool.self, forKey: .aiSecretaryEnabled) ?? false
        self.aiIncludeMessageSnippets = try c.decodeIfPresent(Bool.self, forKey: .aiIncludeMessageSnippets) ?? false
        self.aiIncludeLogTail = try c.decodeIfPresent(Bool.self, forKey: .aiIncludeLogTail) ?? false
        let provider = try c.decodeIfPresent(AIProviderPreset.self, forKey: .aiProvider) ?? .gemini
        self.aiProvider = provider
        self.aiBaseURL = try c.decodeIfPresent(String.self, forKey: .aiBaseURL) ?? ""
        let rawModel = try c.decodeIfPresent(String.self, forKey: .aiModelId) ?? ""
        self.aiModelId = PersistedAppConfig.normalizeModelId(rawModel, for: provider)
        self.privacyBlockedKeywords = try c.decodeIfPresent([String].self, forKey: .privacyBlockedKeywords) ?? ["private", "personal", "secret", "私人", "个人", "健康"]
        self.remoteGPU = try c.decodeIfPresent(RemoteGPUConfig.self, forKey: .remoteGPU)
    }

    public static func normalizeModelId(_ raw: String, for provider: AIProviderPreset) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return provider.defaultModelId
        }
        // Auto-migrate retired DeepSeek model alias for upgraded configs.
        if provider == .deepseek && trimmed.lowercased() == "deepseek-chat" {
            return "deepseek-flash"
        }
        return trimmed
    }
}

public final class AppConfig: @unchecked Sendable {
    public static let shared = AppConfig()
    public static let didChangeNotification = Notification.Name("agentisland.configDidChange")

    private static let defaultsKey = "agentisland.appConfig.v1"
    public static let legacyMigrationFlagKey = "wayisland.migratedFromLegacyDefaults.v1"
    private static let migratableLegacyKeys: [String] = [
        "agentisland.appConfig.v1",
        "agentisland.officeModeEnabled",
        "flashLite.enabled",
        "flashLite.privacyExcludePersonal",
    ]
    private let lock = NSLock()
    private var state: PersistedAppConfig

    public init() {
        self.state = Self.loadInitialState()
    }

    /// One-time, read-only migration from the pre-rebrand `io.github.agent-island.AgentIsland` UserDefaults domain.
    /// Copies only known WayIsland preference keys that are not already present in `targetDefaults`.
    @discardableResult
    public static func migrateLegacyUserDefaultsIfNeeded(
        targetDefaults: UserDefaults = .standard,
        legacyDomainName: String = AppConstants.legacyBundleId,
        allowInTests: Bool = false
    ) -> Int {
        if !allowInTests && NSClassFromString("XCTestCase") != nil {
            return 0
        }
        guard Bundle.main.bundleIdentifier != legacyDomainName else { return 0 }
        guard !targetDefaults.bool(forKey: legacyMigrationFlagKey) else { return 0 }
        guard let legacyDomain = targetDefaults.persistentDomain(forName: legacyDomainName), !legacyDomain.isEmpty else {
            targetDefaults.set(true, forKey: legacyMigrationFlagKey)
            return 0
        }
        var copied = 0
        for key in migratableLegacyKeys {
            guard targetDefaults.object(forKey: key) == nil, let value = legacyDomain[key] else { continue }
            targetDefaults.set(value, forKey: key)
            copied += 1
        }
        targetDefaults.set(true, forKey: legacyMigrationFlagKey)
        return copied
    }

    public var snapshot: PersistedAppConfig {
        lock.lock()
        defer { lock.unlock() }
        return state
    }

    public var buildingName: String {
        get {
            lock.lock()
            defer { lock.unlock() }
            let trimmed = state.buildingName.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? AppConstants.defaultBuildingName : trimmed
        }
        set {
            update { $0.buildingName = newValue.trimmingCharacters(in: .whitespacesAndNewlines) }
        }
    }

    public var language: AppLanguage {
        get { lock.lock(); defer { lock.unlock() }; return state.language }
        set { update { $0.language = newValue } }
    }

    public var scanCodeBuddyCLI: Bool {
        get { lock.lock(); defer { lock.unlock() }; return state.scanCodeBuddyCLI }
        set { update { $0.scanCodeBuddyCLI = newValue } }
    }

    public var antigravityQuotaPollingEnabled: Bool {
        get { lock.lock(); defer { lock.unlock() }; return state.antigravityQuotaPollingEnabled }
        set { update { $0.antigravityQuotaPollingEnabled = newValue } }
    }

    public var aiSecretaryEnabled: Bool {
        get { lock.lock(); defer { lock.unlock() }; return state.aiSecretaryEnabled }
        set { update { $0.aiSecretaryEnabled = newValue } }
    }

    public var aiIncludeMessageSnippets: Bool {
        get { lock.lock(); defer { lock.unlock() }; return state.aiIncludeMessageSnippets }
        set { update { $0.aiIncludeMessageSnippets = newValue } }
    }

    public var aiIncludeLogTail: Bool {
        get { lock.lock(); defer { lock.unlock() }; return state.aiIncludeLogTail }
        set { update { $0.aiIncludeLogTail = newValue } }
    }

    public var aiProvider: AIProviderPreset {
        get { lock.lock(); defer { lock.unlock() }; return state.aiProvider }
        set { update { $0.aiProvider = newValue } }
    }

    public var aiBaseURL: String {
        get {
            lock.lock()
            defer { lock.unlock() }
            return state.aiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        set { update { $0.aiBaseURL = newValue.trimmingCharacters(in: .whitespacesAndNewlines) } }
    }

    public var aiModelId: String {
        get {
            lock.lock()
            defer { lock.unlock() }
            return PersistedAppConfig.normalizeModelId(state.aiModelId, for: state.aiProvider)
        }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            update { $0.aiModelId = trimmed }
        }
    }

    public var privacyBlockedKeywords: [String] {
        get { lock.lock(); defer { lock.unlock() }; return state.privacyBlockedKeywords }
        set { update { $0.privacyBlockedKeywords = newValue } }
    }

    public var remoteGPU: RemoteGPUConfig? {
        get { lock.lock(); defer { lock.unlock() }; return state.remoteGPU }
        set { update { $0.remoteGPU = newValue } }
    }

    public func mode(for harness: HarnessKind) -> HarnessActivationMode {
        lock.lock()
        defer { lock.unlock() }
        return state.harnessModes[harness.rawValue] ?? .auto
    }

    public func setMode(_ mode: HarnessActivationMode, for harness: HarnessKind) {
        update { $0.harnessModes[harness.rawValue] = mode }
    }

    public func shouldActivate(_ harness: HarnessKind, isInstalled: Bool) -> Bool {
        switch mode(for: harness) {
        case .enabled: return true
        case .disabled: return false
        case .auto: return isInstalled
        }
    }

    public func update(_ mutate: (inout PersistedAppConfig) -> Void) {
        lock.lock()
        mutate(&state)
        let copy = state
        lock.unlock()
        Self.saveToDefaults(copy)
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
    }

    public func reloadFromDisk() {
        let loaded = Self.loadInitialState()
        lock.lock()
        state = loaded
        lock.unlock()
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
    }

    public static func mergeDiskPrivacyKeywords(into config: PersistedAppConfig, diskConfig: PersistedAppConfig?) -> PersistedAppConfig {
        guard let diskKeywords = diskConfig?.privacyBlockedKeywords, !diskKeywords.isEmpty else {
            return config
        }
        var merged = config
        var seen = Set<String>()
        var result: [String] = []
        for raw in config.privacyBlockedKeywords + diskKeywords {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let key = trimmed.lowercased()
            if seen.insert(key).inserted {
                result.append(trimmed)
            }
        }
        merged.privacyBlockedKeywords = result
        return merged
    }

    private static func loadInitialState() -> PersistedAppConfig {
        Self.migrateLegacyUserDefaultsIfNeeded()
        let cfgURL = AppConstants.configFileURL
        let diskDecoded: PersistedAppConfig? = {
            guard let data = try? Data(contentsOf: cfgURL) else { return nil }
            return try? JSONDecoder().decode(PersistedAppConfig.self, from: data)
        }()

        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: defaultsKey),
           let decoded = try? JSONDecoder().decode(PersistedAppConfig.self, from: data) {
            return Self.mergeDiskPrivacyKeywords(into: decoded, diskConfig: diskDecoded)
        }
        if let diskDecoded {
            return diskDecoded
        }
        return PersistedAppConfig()
    }

    private static func saveToDefaults(_ cfg: PersistedAppConfig) {
        if let data = try? JSONEncoder().encode(cfg) {
            UserDefaults.standard.set(data, forKey: defaultsKey)
        }
    }
}
