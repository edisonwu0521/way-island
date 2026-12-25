import AgentIslandCore
import SwiftUI

struct SettingsPopoverView: View {
    @ObservedObject var store: StateStore
    @State private var buildingName: String = AppConfig.shared.buildingName
    @State private var selectedLang: AppLanguage = AppConfig.shared.language
    @State private var scanCodeBuddy: Bool = AppConfig.shared.scanCodeBuddyCLI
    @State private var aiEnabled: Bool = AppConfig.shared.aiSecretaryEnabled
    @State private var gpuEnabled: Bool = AppConfig.shared.remoteGPU?.enabled ?? false
    @State private var gpuName: String = AppConfig.shared.remoteGPU?.name ?? "Remote GPU"
    @State private var gpuModel: String = AppConfig.shared.remoteGPU?.gpuName ?? "GPU Rig"
    @State private var gpuSSHHost: String = AppConfig.shared.remoteGPU?.sshHost ?? ""
    @State private var gpuVRAMText: String = String(Int(AppConfig.shared.remoteGPU?.vramTotalGb ?? 24))
    @State private var apiKeyInput: String = ""
    @State private var savedHint: String = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 11) {
                HStack {
                    Text(L10n.t("Agent Island 设置", "Agent Island Settings"))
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
                        store.forceRefresh()
                    }
                }

                // Building Name
                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.t("办公楼名称", "Workspace Name"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        TextField("Agent HQ", text: $buildingName)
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
                    Text(L10n.t("已接入工具（单用或任意组合）", "Connected Harnesses (Pick Any)"))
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
                                    store.forceRefresh()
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

                    Toggle(L10n.t("WorkBuddy 同步扫描 CodeBuddy CLI", "Scan CodeBuddy CLI with WorkBuddy"), isOn: $scanCodeBuddy)
                        .font(.system(size: 11))
                        .onChange(of: scanCodeBuddy) { _, v in
                            AppConfig.shared.scanCodeBuddyCLI = v
                            store.refreshDetectionStatus()
                            store.forceRefresh()
                        }
                }

                Divider()

                // Optional AI Secretary enhancement (off by default)
                VStack(alignment: .leading, spacing: 6) {
                    Toggle(L10n.t("可选 AI 秘书增强（默认纯本地）", "Optional AI Secretary (Local by default)"), isOn: $aiEnabled)
                        .font(.system(size: 11, weight: .semibold))
                        .onChange(of: aiEnabled) { _, v in
                            AppConfig.shared.aiSecretaryEnabled = v
                            store.flashLite.isEnabled = v
                        }
                    Text(L10n.t("开启后将把脱敏后的会话摘要发往 Google Gemini API（隐私项目默认隔离）", "When enabled, sends redacted session summaries to Google Gemini API (private projects excluded)."))
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if aiEnabled {
                        HStack(spacing: 6) {
                            SecureField(L10n.t("API Key（仅存钥匙串）", "API Key (Keychain only)"), text: $apiKeyInput)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11))
                            Button(L10n.t("保存", "Save")) {
                                let trimmed = apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
                                if !trimmed.isEmpty {
                                    store.flashLite.saveCustomApiKey(trimmed)
                                    apiKeyInput = ""
                                    flashHint(L10n.t("Key 已写入钥匙串", "Saved to Keychain"))
                                }
                            }
                            .controlSize(.small)
                        }
                        Text(store.flashLite.usageSummary.hasKey
                             ? L10n.t("状态：已检测到本地 Key", "Status: Local key detected")
                             : L10n.t("状态：未配置 Key（自动回退纯本地简报）", "Status: No key (local rules active)"))
                            .font(.system(size: 9.5))
                            .foregroundStyle(.secondary)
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
        .frame(width: 340, height: 430)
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
        store.forceRefresh()
    }

    private func flashHint(_ msg: String) {
        savedHint = msg
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            if savedHint == msg { savedHint = "" }
        }
    }
}
