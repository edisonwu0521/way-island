import AgentIslandCore
import SwiftUI

struct SettingsToolsTab: View {
    @ObservedObject var store: StateStore
    @State private var agyQuotaPolling: Bool = AppConfig.shared.antigravityQuotaPollingEnabled
    @State private var scanCodeBuddy: Bool = AppConfig.shared.scanCodeBuddyCLI

    var body: some View {
        Form {
            Section(L10n.t("AI 编程工具（自动识别，仅只读）", "AI Coding Tools (Auto-Detected, Read-Only)")) {
                ForEach(HarnessKind.allCases, id: \.rawValue) { kind in
                    let status = store.harnessDetectionStatus.first { $0.kind == kind }
                    let installed = status?.installed ?? false
                    HStack(spacing: 10) {
                        Circle()
                            .fill(kind.accentColor)
                            .frame(width: 8, height: 8)
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 6) {
                                Text(kind.displayName).fontWeight(.medium)
                                Text(installed ? L10n.t("已检测到", "Detected") : L10n.t("未检测到", "Not found"))
                                    .font(.caption2)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(installed ? Color.green.opacity(0.18) : Color.secondary.opacity(0.16))
                                    .foregroundStyle(installed ? Color.green : Color.secondary)
                                    .clipShape(Capsule())
                            }
                            Text(localPathHint(for: kind))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Picker("", selection: Binding(
                            get: { AppConfig.shared.mode(for: kind) },
                            set: { mode in
                                AppConfig.shared.setMode(mode, for: kind)
                                store.refreshDetectionStatus()
                                store.forceRefresh(refreshQuotas: false)
                            }
                        )) {
                            Text(L10n.t("自动", "Auto")).tag(HarnessActivationMode.auto)
                            Text(L10n.t("开启", "On")).tag(HarnessActivationMode.enabled)
                            Text(L10n.t("关闭", "Off")).tag(HarnessActivationMode.disabled)
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .frame(width: 150)
                    }
                    .padding(.vertical, 2)
                }
            }

            Section(L10n.t("额外提醒与额度", "Additional Checks")) {
                Toggle(L10n.t("每 5 分钟查看 Antigravity 剩余额度（默认关闭）", "Check Antigravity remaining quota every 5 min (off by default)"), isOn: $agyQuotaPolling)
                    .onChange(of: agyQuotaPolling) { _, val in
                        AppConfig.shared.antigravityQuotaPollingEnabled = val
                        if val { store.forceRefresh(refreshQuotas: true) }
                    }
                Toggle(L10n.t("同时读取终端中的 CodeBuddy 对话", "Also show terminal CodeBuddy sessions"), isOn: $scanCodeBuddy)
                    .onChange(of: scanCodeBuddy) { _, val in
                        AppConfig.shared.scanCodeBuddyCLI = val
                        store.forceRefresh(refreshQuotas: false)
                    }
            }
        }
        .formStyle(.grouped)
        .padding(8)
    }

    private func localPathHint(for kind: HarnessKind) -> String {
        switch kind {
        case .claudeCode: return "~/.claude"
        case .cursor: return "Cursor Workspace SQLite (indexed PK reads)"
        case .codex: return "~/.codex"
        case .antigravity: return "~/.gemini/antigravity"
        case .workbuddy: return "~/.workbuddy · ~/.codebuddy"
        }
    }
}
