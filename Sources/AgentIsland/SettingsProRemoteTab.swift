import AgentIslandCore
import SwiftUI

struct SettingsProRemoteTab: View {
    @ObservedObject var store: StateStore
    @State private var licenseInput = ""
    @State private var licenseStatusText = ""
    @State private var capErrorText = ""
    @State private var isBusy = false
    @State private var dailyCapText = ""
    @State private var weeklyCapText = ""

    @State private var gpuEnabled = AppConfig.shared.remoteGPU?.enabled ?? false
    @State private var gpuName = AppConfig.shared.remoteGPU?.name ?? "Remote GPU"
    @State private var gpuHost = AppConfig.shared.remoteGPU?.sshHost ?? ""
    @State private var gpuSaved = ""

    var body: some View {
        Form {
            if store.proAddon.isProBundled {
                Section(L10n.t("Pro 1.x 本地进阶功能（费用上限预警）", "Pro 1.x Local Add-on (Spend Caps)")) {
                    licenseSection
                }
            }

            Section(L10n.t("远程 GPU 监控（SSH · 默认关闭）", "Remote GPU Monitor (SSH · Off by Default)")) {
                Toggle(L10n.t("启用 SSH 远程显卡监控", "Enable SSH GPU monitor"), isOn: $gpuEnabled)
                if gpuEnabled {
                    TextField(L10n.t("显示名称", "Display Name"), text: $gpuName)
                    TextField(L10n.t("SSH 主机别名（如 gpu-box）", "SSH Host Alias (e.g. gpu-box)"), text: $gpuHost)
                }
                HStack {
                    if !gpuSaved.isEmpty {
                        Text(gpuSaved).font(.caption).foregroundStyle(.green)
                    }
                    Spacer()
                    Button(L10n.t("保存远程配置", "Save Remote Config")) {
                        var updated = AppConfig.shared.remoteGPU ?? RemoteGPUConfig()
                        updated.enabled = gpuEnabled
                        updated.name = gpuName.trimmingCharacters(in: .whitespacesAndNewlines)
                        updated.sshHost = gpuHost.trimmingCharacters(in: .whitespacesAndNewlines)
                        AppConfig.shared.remoteGPU = updated
                        gpuSaved = L10n.t("已保存", "Saved")
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { gpuSaved = "" }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .padding(8)
        .onAppear {
            dailyCapText = store.proAddon.dailyCapUsd.map { String(format: "%.2f", $0) } ?? ""
            weeklyCapText = store.proAddon.weeklyCapUsd.map { String(format: "%.2f", $0) } ?? ""
        }
    }

    @ViewBuilder
    private var licenseSection: some View {
        switch store.proAddon.licenseState {
        case .active(let masked, _, _):
            HStack {
                Label(L10n.t("已激活（\(masked)）", "Active (\(masked))"), systemImage: "checkmark.seal.fill")
                    .foregroundStyle(.green)
                Spacer()
                Button(L10n.t("解绑本机", "Deactivate")) {
                    isBusy = true
                    licenseStatusText = ""
                    Task {
                        switch await store.proAddon.deactivateLicense() {
                        case .success:
                            store.refreshCostOverview()
                        case .failure(let err):
                            licenseStatusText = err.localizedDescription
                        }
                        isBusy = false
                    }
                }
                .disabled(isBusy)
            }
            if !licenseStatusText.isEmpty {
                Text(licenseStatusText).font(.caption).foregroundStyle(.red)
            }
            HStack(spacing: 12) {
                TextField(L10n.t("每日上限 ($)", "Daily cap ($)"), text: $dailyCapText)
                    .frame(width: 110)
                TextField(L10n.t("每周上限 ($)", "Weekly cap ($)"), text: $weeklyCapText)
                    .frame(width: 110)
                Button(L10n.t("应用上限", "Apply Caps")) {
                    let daily = Self.parseOptionalPositiveUsd(dailyCapText)
                    let weekly = Self.parseOptionalPositiveUsd(weeklyCapText)
                    guard daily.valid && weekly.valid else {
                        capErrorText = L10n.t(
                            "请输入大于 0 的数字（小数点用 .），或留空取消上限",
                            "Enter a positive number using '.', or leave blank to clear."
                        )
                        return
                    }
                    capErrorText = ""
                    store.proAddon.dailyCapUsd = daily.value
                    store.proAddon.weeklyCapUsd = weekly.value
                    store.refreshCostOverview()
                }
            }
            if !capErrorText.isEmpty {
                Text(capErrorText).font(.caption).foregroundStyle(.red)
            }
            if let cost = store.costOverview {
                VStack(alignment: .leading, spacing: 4) {
                    Text(String(format: L10n.t("今日估算：$%.2f · 近 7 日估算：$%.2f", "Today est: $%.2f · 7-day est: $%.2f"), cost.todayTotalUsd, cost.weekTotalUsd))
                        .font(.caption.weight(.semibold))
                    ForEach(cost.perHarness) { item in
                        HStack {
                            Text(item.harness.displayName).font(.caption2)
                            Spacer()
                            Text(String(format: "$%.2f / $%.2f", item.todayUsd, item.weekUsd))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.top, 4)
            }
        default:
            HStack {
                SecureField(L10n.t("输入授权码激活", "Enter license key"), text: $licenseInput)
                Button(isBusy ? L10n.t("激活中…", "Activating…") : L10n.t("激活", "Activate")) {
                    isBusy = true
                    licenseStatusText = ""
                    Task {
                        switch await store.proAddon.activateLicense(key: licenseInput) {
                        case .success:
                            licenseInput = ""
                            store.refreshCostOverview()
                        case .failure(let err):
                            licenseStatusText = err.localizedDescription
                        }
                        isBusy = false
                    }
                }
                .disabled(isBusy || licenseInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if !licenseStatusText.isEmpty {
                Text(licenseStatusText).font(.caption).foregroundStyle(.red)
            }
        }
    }

    private static func parseOptionalPositiveUsd(_ raw: String) -> (valid: Bool, value: Double?) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return (true, nil) }
        guard let v = Double(trimmed), v.isFinite, v > 0 else { return (false, nil) }
        return (true, v)
    }
}
