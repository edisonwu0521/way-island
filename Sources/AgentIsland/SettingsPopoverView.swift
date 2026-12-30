#if DEBUG || DEV_ASSET_TOOLS
import AgentIslandCore
import SwiftUI

struct SettingsPopoverView: View {
    @ObservedObject var store: StateStore
    @ObservedObject private var flashLite: FlashLiteSecretaryService
    @State private var buildingName: String = AppConfig.shared.buildingName

    init(store: StateStore) {
        self.store = store
        self.flashLite = store.flashLite
    }
    @State private var selectedLang: AppLanguage = AppConfig.shared.language
    @State private var scanCodeBuddy: Bool = AppConfig.shared.scanCodeBuddyCLI
    @State private var agyQuotaPolling: Bool = AppConfig.shared.antigravityQuotaPollingEnabled
    @State private var aiProvider: AIProviderPreset = AppConfig.shared.aiProvider
    @State private var aiModelId: String = AppConfig.shared.aiModelId
    @State private var aiBaseURL: String = AppConfig.shared.aiBaseURL
    @State private var isTestingAI: Bool = false
    @State private var aiTestGeneration: Int = 0
    @State private var aiTestStatus: String = ""
    @State private var aiTestFailed: Bool = false
    @State private var gpuEnabled: Bool = AppConfig.shared.remoteGPU?.enabled ?? false
    @State private var gpuName: String = AppConfig.shared.remoteGPU?.name ?? "Remote GPU"
    @State private var gpuModel: String = AppConfig.shared.remoteGPU?.gpuName ?? "GPU Rig"
    @State private var gpuSSHHost: String = AppConfig.shared.remoteGPU?.sshHost ?? ""
    @State private var gpuVRAMText: String = String(Int(AppConfig.shared.remoteGPU?.vramTotalGb ?? 24))
    @State private var apiKeyInput: String = ""
    @State private var showAIConfigFields: Bool = false
    @State private var savedHint: String = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 11) {
                HStack {
                    Text(L10n.t("WayIsland 设置", "WayIsland Settings"))
                        .font(.system(size: 13.5, weight: .bold))
                    Spacer()
                    if store.isDemoMode {
                        Text(L10n.t("演示模式", "Demo"))
                            .font(.system(size: 9.5, weight: .semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.orange.opacity(0.2))
                            .foregroundStyle(.orange)
                            .clipShape(Capsule())
                    }
                }

                // Language Picker
                HStack {
                    Text(L10n.t("界面语言", "Language"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Picker("", selection: $selectedLang) {
                        ForEach(AppLanguage.allCases) { lang in
                            Text(lang.label).tag(lang)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 150)
                    .labelsHidden()
                    .onChange(of: selectedLang) { _, v in
                        L10n.cliOverride = nil
                        AppConfig.shared.language = v
                        store.objectWillChange.send()
                        store.forceRefresh(refreshQuotas: false)
                    }
                }

                // Building Name
                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.t("办公楼名称", "Workspace Name"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        TextField(AppConstants.defaultBuildingName, text: $buildingName)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5))
                        Button(L10n.t("保存", "Save")) {
                            AppConfig.shared.buildingName = buildingName
                            store.buildingName = AppConfig.shared.buildingName
                            flashHint(L10n.t("已保存名称", "Saved"))
                        }
                        .controlSize(.small)
                    }
                }

                Divider()

                // Harness toggles
                VStack(alignment: .leading, spacing: 7) {
                    Text(L10n.t("AI 编程工具（自动识别，仅只读）", "AI Coding Tools (Auto-Detected, Read-Only)"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)

                    ForEach(store.harnessDetectionStatus, id: \.kind) { item in
                        HStack(spacing: 8) {
                            HarnessBadgePill(source: item.kind, compact: true)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.kind.displayName)
                                    .font(.system(size: 11.5, weight: .medium))
                                Text(item.installed ? L10n.t("本机已检测到", "Detected") : L10n.t("未检测到", "Not found"))
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(item.installed ? Color.green : Color.secondary)
                            }
                            Spacer()
                            Picker("", selection: Binding(
                                get: { AppConfig.shared.mode(for: item.kind) },
                                set: { newMode in
                                    AppConfig.shared.setMode(newMode, for: item.kind)
                                    store.refreshDetectionStatus()
                                    store.forceRefresh(refreshQuotas: false)
                                }
                            )) {
                                ForEach(HarnessActivationMode.allCases, id: \.self) { m in
                                    Text(m == .auto ? L10n.t("自动", "Auto") : (m == .enabled ? L10n.t("开启", "On") : L10n.t("关闭", "Off"))).tag(m)
                                }
                            }
                            .pickerStyle(.segmented)
                            .frame(width: 128)
                            .labelsHidden()
                        }
                    }

                    Toggle(L10n.t("同时读取终端中的 CodeBuddy 对话", "Also show terminal CodeBuddy sessions"), isOn: $scanCodeBuddy)
                        .font(.system(size: 11))
                        .onChange(of: scanCodeBuddy) { _, v in
                            AppConfig.shared.scanCodeBuddyCLI = v
                            store.refreshDetectionStatus()
                            store.forceRefresh(refreshQuotas: false)
                        }

                    if AppConfig.shared.mode(for: .antigravity) != .disabled {
                        VStack(alignment: .leading, spacing: 2) {
                            Toggle(L10n.t("Antigravity 自动查询剩余额度", "Antigravity auto-check quota"), isOn: $agyQuotaPolling)
                                .font(.system(size: 11))
                                .onChange(of: agyQuotaPolling) { _, v in
                                    AppConfig.shared.antigravityQuotaPollingEnabled = v
                                    if v {
                                        store.forceRefresh()
                                    }
                                }
                            Text(L10n.t("默认关闭。开启后每 5 分钟通过 Antigravity CLI 刷新剩余额度；关闭时仍可手动刷新。", "Off by default. When on, refreshes remaining quota via Antigravity CLI every 5 min. Manual refresh still works when off."))
                                .font(.system(size: 9))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }

                Divider()

                // Optional AI Secretary enhancement (off by default)
                VStack(alignment: .leading, spacing: 6) {
                    Toggle(
                        L10n.t("AI 秘书（关闭 = 本地规则简报）", "AI Secretary (off = local summaries)"),
                        isOn: Binding(
                            get: { flashLite.isEnabled },
                            set: { newValue in
                                if newValue {
                                    guard saveAIConfig(saveKeyIfPresent: true, silent: false) else {
                                        showAIConfigFields = true
                                        return
                                    }
                                }
                                flashLite.isEnabled = newValue
                            }
                        )
                    )
                        .font(.system(size: 11, weight: .semibold))
                    Text(L10n.t("开启后将把脱敏后的会话摘要发往所选接口（支持 Gemini / OpenAI / Claude / DeepSeek / OpenRouter / 本地 Ollama / 自定义兼容地址）。可通过 config.json 的 privacyBlockedKeywords 隔离敏感项目。", "When enabled, sends redacted summaries to your chosen provider (Gemini, OpenAI, Claude, DeepSeek, OpenRouter, local Ollama, or custom endpoint). Filter sensitive projects via privacyBlockedKeywords in config.json."))
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 6) {
                        Text(L10n.t("接口", "Provider"))
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 48, alignment: .leading)
                        Picker("", selection: $aiProvider) {
                            ForEach(AIProviderPreset.allCases) { preset in
                                Text(preset.displayName).tag(preset)
                            }
                        }
                        .labelsHidden()
                        .controlSize(.small)
                            .onChange(of: aiProvider) { _, newProvider in
                                aiTestGeneration += 1
                                isTestingAI = false
                                AppConfig.shared.update { cfg in
                                    cfg.aiProvider = newProvider
                                    cfg.aiModelId = newProvider.defaultModelId
                                    cfg.aiBaseURL = ""
                                }
                                aiModelId = newProvider.defaultModelId
                                aiBaseURL = ""
                                apiKeyInput = ""
                                aiTestStatus = ""
                                store.flashLite.refreshUsageSummary()
                            }
                    }

                    if !flashLite.isEnabled {
                        Button(showAIConfigFields
                               ? L10n.t("收起模型与密钥 ▾", "Hide endpoint & key ▾")
                               : L10n.t("配置模型与密钥 ▸", "Configure endpoint & key ▸")) {
                            showAIConfigFields.toggle()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                    }

                    if flashLite.isEnabled || showAIConfigFields {
                        HStack(spacing: 6) {
                            Text(L10n.t("模型", "Model"))
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.secondary)
                                .frame(width: 48, alignment: .leading)
                            TextField(aiProvider.defaultModelId, text: $aiModelId)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11))
                                .onSubmit { saveAIConfig(saveKeyIfPresent: true, silent: false) }
                        }

                        HStack(spacing: 6) {
                            Text("Base URL")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.secondary)
                                .frame(width: 48, alignment: .leading)
                            TextField(aiProvider.defaultBaseURL, text: $aiBaseURL)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 10.5))
                                .onSubmit { saveAIConfig(saveKeyIfPresent: true, silent: false) }
                        }

                        HStack(spacing: 6) {
                            SecureField(
                                AISecretaryProtocol.requiresApiKey(for: aiProvider, baseURL: effectiveAIBaseURL)
                                    ? L10n.t("API Key（仅存钥匙串）", "API Key (Keychain only)")
                                    : L10n.t("API Key（本地可留空）", "API Key (optional locally)"),
                                text: $apiKeyInput
                            )
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11))
                            .onSubmit { saveAIConfig(saveKeyIfPresent: true, silent: false) }
                            if store.flashLite.hasKeychainKey(for: aiProvider, baseURL: effectiveAIBaseURL) {
                                Button(L10n.t("清除 Key", "Clear Key")) {
                                    apiKeyInput = ""
                                    store.flashLite.clearCustomApiKey(for: aiProvider, baseURL: effectiveAIBaseURL)
                                    aiTestGeneration += 1
                                    isTestingAI = false
                                    aiTestStatus = ""
                                    flashHint(L10n.t("已从钥匙串清除该接口 Key", "Keychain key removed"))
                                }
                                .controlSize(.small)
                            }
                        }

                        HStack(spacing: 6) {
                            Button(L10n.t("保存配置", "Save Config")) {
                                saveAIConfig(saveKeyIfPresent: true)
                            }
                            .controlSize(.small)
                            Button(isTestingAI ? L10n.t("测试中…", "Testing…") : L10n.t("测试连接", "Test")) {
                                runAIConnectionTest()
                            }
                            .controlSize(.small)
                            .disabled(isTestingAI)
                            Spacer()
                        }

                        Text(aiStatusText)
                            .font(.system(size: 9.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)

                        if !aiTestStatus.isEmpty {
                            Text(aiTestStatus)
                                .font(.system(size: 9.5))
                                .foregroundStyle(aiTestFailed ? Color.red : Color.green)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }

                Divider()

                // Optional Remote GPU SSH Monitor (off by default)
                VStack(alignment: .leading, spacing: 6) {
                    Toggle(L10n.t("可选远程 GPU 监控（SSH）", "Optional Remote GPU Monitor (SSH)"), isOn: $gpuEnabled)
                        .font(.system(size: 11, weight: .semibold))
                        .onChange(of: gpuEnabled) { _, _ in
                            saveGPUConfig()
                        }
                    Text(L10n.t("支持 Linux NVIDIA (nvidia-smi) 与 Windows SSH 主机", "Supports Linux NVIDIA (nvidia-smi) & Windows SSH hosts."))
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)

                    if gpuEnabled {
                        VStack(spacing: 5) {
                            TextField(L10n.t("显示名称 (如 Workstation)", "Label (e.g. Workstation)"), text: $gpuName)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11))
                            HStack(spacing: 6) {
                                TextField(L10n.t("显卡名称 (如 RTX 4090)", "GPU (e.g. RTX 4090)"), text: $gpuModel)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 11))
                                TextField("GB", text: $gpuVRAMText)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 11))
                                    .frame(width: 58)
                            }
                            HStack(spacing: 6) {
                                TextField(L10n.t("SSH 别名（免密）", "SSH host alias"), text: $gpuSSHHost)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 11))
                                Button(L10n.t("应用", "Apply")) {
                                    saveGPUConfig()
                                    flashHint(L10n.t("已更新主机配置", "Updated"))
                                }
                                .controlSize(.small)
                            }
                        }
                    }
                }

                if !savedHint.isEmpty {
                    Text(savedHint)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.green)
                }
            }
            .padding(14)
        }
        .frame(width: 356, height: 500)
        .onDisappear {
            saveAIConfig(saveKeyIfPresent: false, silent: true)
        }
    }

    private var effectiveAIBaseURL: String {
        let trimmed = aiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? aiProvider.defaultBaseURL : trimmed
    }

    private var aiStatusText: String {
        let effectiveURL = effectiveAIBaseURL
        let validEndpoint = AISecretaryProtocol.resolveEndpointURL(
            provider: aiProvider,
            baseURL: effectiveURL,
            model: aiModelId
        ) != nil
        if !validEndpoint {
            return L10n.t("状态：Base URL 无效（仅限 HTTPS 或本机/局域网 HTTP）", "Status: Invalid URL (HTTPS or local HTTP only)")
        }
        switch store.flashLite.keySource(for: aiProvider, baseURL: effectiveURL) {
        case .keychain:
            return L10n.t("状态：已存钥匙串 Key（\(aiProvider.displayName)）", "Status: Keychain key ready (\(aiProvider.displayName))")
        case let .environment(envName):
            return L10n.t("状态：使用环境变量 \(envName)", "Status: Using env var \(envName)")
        case .none:
            if !AISecretaryProtocol.requiresApiKey(for: aiProvider, baseURL: effectiveURL) {
                return L10n.t("状态：本地接口就绪（免 Key）", "Status: Local endpoint ready (no key needed)")
            }
            return L10n.t("状态：未配置 Key（自动回退纯本地简报）", "Status: No key (local rules active)")
        }
    }

    @discardableResult
    private func saveAIConfig(saveKeyIfPresent: Bool, silent: Bool = false) -> Bool {
        let trimmedURL = aiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedURL.isEmpty,
           AISecretaryProtocol.resolveEndpointURL(provider: aiProvider, baseURL: trimmedURL, model: aiModelId) == nil {
            store.flashLite.refreshUsageSummary()
            if !silent {
                aiTestFailed = true
                aiTestStatus = L10n.t("地址无效：公网仅允许 HTTPS，HTTP 仅限本机或局域网", "Invalid URL: HTTPS required except localhost/LAN")
            }
            return false
        }

        let trimmedModel = aiModelId.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedModel = trimmedModel.isEmpty ? aiProvider.defaultModelId : trimmedModel
        AppConfig.shared.update { cfg in
            cfg.aiProvider = aiProvider
            cfg.aiModelId = resolvedModel
            cfg.aiBaseURL = trimmedURL
        }

        var savedKey = false
        let trimmedKey = apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if saveKeyIfPresent && !trimmedKey.isEmpty {
            store.flashLite.saveCustomApiKey(trimmedKey, for: aiProvider, baseURL: trimmedURL)
            apiKeyInput = ""
            savedKey = true
        }
        store.flashLite.refreshUsageSummary()
        if !silent {
            aiTestStatus = ""
            aiTestFailed = false
            flashHint(savedKey
                      ? L10n.t("配置与 Key 已保存", "Config & key saved")
                      : L10n.t("接口配置已保存", "Provider config saved"))
        }
        return true
    }

    private func runAIConnectionTest() {
        guard saveAIConfig(saveKeyIfPresent: true) else { return }
        aiTestGeneration += 1
        let gen = aiTestGeneration
        isTestingAI = true
        aiTestFailed = false
        aiTestStatus = L10n.t("正在测试连接…", "Testing connection…")
        Task {
            let result = await store.flashLite.testConnection()
            await MainActor.run {
                guard aiTestGeneration == gen else { return }
                isTestingAI = false
                switch result {
                case let .success(msg):
                    aiTestFailed = false
                    aiTestStatus = msg
                case let .failure(err):
                    aiTestFailed = true
                    aiTestStatus = err.localizedDescription
                }
            }
        }
    }

    private func saveGPUConfig() {
        let vram = Double(gpuVRAMText) ?? 24.0
        let cfg = RemoteGPUConfig(
            enabled: gpuEnabled,
            name: gpuName.trimmingCharacters(in: .whitespacesAndNewlines),
            gpuName: gpuModel.trimmingCharacters(in: .whitespacesAndNewlines),
            cpuName: "CPU",
            sshHost: gpuSSHHost.trimmingCharacters(in: .whitespacesAndNewlines),
            vramTotalGb: max(1.0, vram),
            ramTotalGb: 64.0,
            pollIntervalSec: 15.0
        )
        AppConfig.shared.remoteGPU = cfg.enabled ? cfg : nil
        store.forceRefresh(refreshQuotas: false)
    }

    private func flashHint(_ msg: String) {
        savedHint = msg
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            if savedHint == msg { savedHint = "" }
        }
    }
}
#endif
