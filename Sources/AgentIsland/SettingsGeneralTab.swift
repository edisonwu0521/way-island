import AgentIslandCore
import SwiftUI

struct SettingsGeneralTab: View {
    @ObservedObject var store: StateStore
    @State private var buildingName: String = String(AppConfig.shared.buildingName.prefix(24))
    @State private var language: AppLanguage = AppConfig.shared.language
    @State private var savedHint = ""

    var body: some View {
        Form {
            Section(L10n.t("显示", "Display")) {
                HStack {
                    Text(L10n.t("办公室名称", "Office Name"))
                    Spacer()
                    TextField(AppConstants.defaultBuildingName, text: $buildingName)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 220)
                        .onChange(of: buildingName) { _, newVal in
                            if newVal.count > 24 {
                                buildingName = String(newVal.prefix(24))
                            }
                        }
                }
                Picker(L10n.t("界面语言", "Language"), selection: $language) {
                    ForEach(AppLanguage.allCases, id: \.self) { lang in
                        Text(lang.label).tag(lang)
                    }
                }
                .onChange(of: language) { _, newLang in
                    AppConfig.shared.language = newLang
                    flashSaved()
                }

                HStack {
                    Spacer()
                    Button(L10n.t("保存名称", "Save Name")) {
                        let cleaned = String(buildingName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(24))
                        AppConfig.shared.buildingName = cleaned.isEmpty ? AppConstants.defaultBuildingName : cleaned
                        buildingName = AppConfig.shared.buildingName
                        flashSaved()
                    }
                }
            }

            Section(L10n.t("行为与提醒", "Behavior & Alerts")) {
                Toggle(L10n.t("启用像素办公室模式", "Enable Pixel Office mode"), isOn: $store.officeModeEnabled)
                Toggle(L10n.t("任务完成或待回复提示音", "Play alert sounds"), isOn: $store.soundOnTaskComplete)
                Toggle(L10n.t("显示顶部浮动刘海胶囊", "Show floating notch pill"), isOn: $store.showFloatingPill)
            }

            Section(L10n.t("版本更新", "Updates")) {
                HStack {
                    Text(L10n.t("默认不后台联网；仅在点击时查询一次 GitHub Releases。", "Zero background polling; checks GitHub Releases only when clicked."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(L10n.t("检查更新…", "Check for Updates…")) {
                        NotificationCenter.default.post(name: .agentIslandCheckForUpdates, object: nil)
                    }
                }
            }

            if !savedHint.isEmpty {
                Text(savedHint)
                    .font(.caption)
                    .foregroundStyle(.green)
            }
        }
        .formStyle(.grouped)
        .padding(8)
    }

    private func flashSaved() {
        savedHint = L10n.t("已保存", "Saved")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
            savedHint = ""
        }
    }
}
