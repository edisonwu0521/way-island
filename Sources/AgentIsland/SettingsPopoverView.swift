import AgentIslandCore
import SwiftUI

struct SettingsPopoverView: View {
    @ObservedObject var store: StateStore
    @State private var buildingName: String = AppConfig.shared.buildingName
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
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Agent Island 设置")
                        .font(.system(size: 13.5, weight: .bold))
                    Spacer()
                    if store.isDemoMode {
                        Text("演示模式")
                            .font(.system(size: 9.5, weight: .semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.orange.opacity(0.2))
                            .foregroundStyle(.orange)
                            .clipShape(Capsule())
                    }
                }

                // Building Name
                VStack(alignment: .leading, spacing: 4) {
                    Text("办公楼名称")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        TextField("Agent HQ", text: $buildingName)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5))
                        Button("保存") {
                            AppConfig.shared.buildingName = buildingName
                            store.buildingName = AppConfig.shared.buildingName
                            flashHint("已保存名称")
                        }
                        .controlSize(.small)
                    }
                }

                Divider()

                // Harness toggles
                VStack(alignment: .leading, spacing: 7) {
                    Text("已接入工具（单用或任意组合）")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)

                    ForEach(store.harnessDetectionStatus, id: \.kind) { item in
                        HStack(spacing: 8) {
                            HarnessBadgePill(source: item.kind, compact: true)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.kind.displayName)
                                    .font(.system(size: 11.5, weight: .medium))
                                Text(item.installed ? "本机已检测到" : "未检测到")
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
                                    Text(m.labelZh).tag(m)
                                }
                            }
                            .pickerStyle(.segmented)
                            .frame(width: 128)
                            .labelsHidden()
                        }
                    }

                    Toggle("WorkBuddy 同步扫描 CodeBuddy CLI", isOn: $scanCodeBuddy)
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
                    Toggle("启用可选 AI 秘书增强（默认仅跑本地规则）", isOn: $aiEnabled)
                        .font(.system(size: 11, weight: .semibold))
                        .onChange(of: aiEnabled) { _, v in
                            AppConfig.shared.aiSecretaryEnabled = v
                            store.flashLite.isEnabled = v
                        }

                    if aiEnabled {
                        HStack(spacing: 6) {
                            SecureField("可选 API Key（仅存本机钥匙串）", text: $apiKeyInput)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11))
                            Button("保存 Key") {
                                let trimmed = apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
                                if !trimmed.isEmpty {
                                    store.flashLite.saveCustomApiKey(trimmed)
                                    apiKeyInput = ""
                                    flashHint("Key 已写入钥匙串")
                                }
                            }
                            .controlSize(.small)
                        }
                        Text(store.flashLite.usageSummary.hasKey ? "状态：已检测到本地 Key" : "状态：未配置 Key（自动回退纯本地简报）")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.secondary)
                    }
                }

                Divider()

                // Optional Remote GPU SSH Monitor (off by default)
                VStack(alignment: .leading, spacing: 6) {
                    Toggle("启用可选远程 GPU 监控（SSH）", isOn: $gpuEnabled)
                        .font(.system(size: 11, weight: .semibold))
                        .onChange(of: gpuEnabled) { _, _ in
                            saveGPUConfig()
                        }

                    if gpuEnabled {
                        VStack(spacing: 5) {
                            TextField("显示名称 (如 Workstation)", text: $gpuName)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11))
                            HStack(spacing: 6) {
                                TextField("显卡名称 (如 RTX 4090)", text: $gpuModel)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 11))
                                TextField("显存 GB", text: $gpuVRAMText)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 11))
                                    .frame(width: 68)
                            }
                            HStack(spacing: 6) {
                                TextField("SSH 别名 (需免密)", text: $gpuSSHHost)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 11))
                                Button("应用") {
                                    saveGPUConfig()
                                    flashHint("已更新远程主机配置")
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
        .frame(width: 340, height: 420)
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
