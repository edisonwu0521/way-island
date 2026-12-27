import AgentIslandCore
import SwiftUI

/// Simple 3-card AI Secretary setup (`Off` / `Local Ollama` / `Cloud API`).
/// Uses DRAFT state until "Save & Connect" is clicked — never silently drops keys on close
/// and never overwrites active config when browsing dropdowns.
struct SettingsAISecretaryTab: View {
    enum ModeCard: String, CaseIterable {
        case off
        case ollama
        case cloud
    }

    @ObservedObject var store: StateStore
    @ObservedObject var flashLite: FlashLiteSecretaryService

    @State private var selectedCard: ModeCard = .off
    @State private var draftProvider: AIProviderPreset = AppConfig.shared.aiProvider
    @State private var draftKey: String = ""
    @State private var draftModel: String = AppConfig.shared.aiModelId
    @State private var draftBaseURL: String = AppConfig.shared.aiBaseURL
    @State private var showAdvanced = false
    @State private var statusMessage = ""
    @State private var isErrorStatus = false
    @State private var isConnecting = false
    @State private var includeSnippets: Bool = AppConfig.shared.aiIncludeMessageSnippets
    @State private var includeLogs: Bool = AppConfig.shared.aiIncludeLogTail
    @State private var blockedKeywords: [String] = AppConfig.shared.privacyBlockedKeywords
    @State private var newKeyword = ""
    @State private var showUnsavedWarning = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // 3-card mode picker
                HStack(spacing: 10) {
                    modeCard(.off, title: L10n.t("关闭", "Off"), sub: L10n.t("纯本地规则 · 零联网", "Local rules · $0"))
                    modeCard(.ollama, title: L10n.t("本机 Ollama", "Local Ollama"), sub: L10n.t("免 Key · 不出本机", "Keyless · private"))
                    modeCard(.cloud, title: L10n.t("云端接口", "Cloud API"), sub: L10n.t("填入 Key 自动识别", "Auto-detects Key"))
                }

                if selectedCard == .ollama {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(L10n.t("连接本机 http://127.0.0.1:11434（仅允许本机回环 HTTP）", "Connects to local http://127.0.0.1:11434 (loopback HTTP only)"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextField(L10n.t("模型名（如 qwen2.5:7b）", "Model (e.g. qwen2.5:7b)"), text: $draftModel)
                            .textFieldStyle(.roundedBorder)
                    }
                    .padding(10)
                    .background(Color.white.opacity(0.05))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                }

                if selectedCard == .cloud {
                    VStack(alignment: .leading, spacing: 9) {
                        SecureField(L10n.t("粘贴 API Key（自动识别 Gemini / Claude / OpenRouter）", "Paste API Key (auto-detects Gemini / Claude / OpenRouter)"), text: $draftKey)
                            .textFieldStyle(.roundedBorder)
                            .onChange(of: draftKey) { _, newKey in
                                autoDetectProvider(from: newKey)
                            }

                        HStack {
                            Text(L10n.t("当前识别接口：", "Provider:"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Picker("", selection: $draftProvider) {
                                ForEach(AIProviderPreset.allCases.filter { $0 != .ollama }) { p in
                                    Text(p.displayName).tag(p)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 180)
                        }

                        DisclosureGroup(L10n.t("高级设置（模型与自定义 HTTPS 地址）", "Advanced (model & custom HTTPS endpoint)"), isExpanded: $showAdvanced) {
                            VStack(alignment: .leading, spacing: 8) {
                                TextField(L10n.t("模型 ID", "Model ID"), text: $draftModel)
                                    .textFieldStyle(.roundedBorder)
                                TextField(L10n.t("自定义地址（留空使用官方 HTTPS）", "Custom HTTPS URL (optional)"), text: $draftBaseURL)
                                    .textFieldStyle(.roundedBorder)
                            }
                            .padding(.top, 6)
                        }
                        .font(.caption)
                    }
                    .padding(10)
                    .background(Color.white.opacity(0.05))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                }

                // Save & Connect row
                HStack(spacing: 10) {
                    Button {
                        applyAndSave()
                    } label: {
                        Text(isConnecting ? L10n.t("连接中…", "Connecting…") : L10n.t("保存并应用", "Save & Apply"))
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isConnecting)

                    if showUnsavedWarning {
                        Text(L10n.t("有未保存的密钥输入，请点「保存并应用」", "Unsaved key draft — click Save & Apply"))
                            .font(.caption)
                            .foregroundStyle(.orange)
                    } else if !statusMessage.isEmpty {
                        Text(statusMessage)
                            .font(.caption)
                            .foregroundStyle(isErrorStatus ? .red : .green)
                            .lineLimit(2)
                    }
                }

                Divider()

                // Explicit Privacy Controls (both OFF by default!)
                VStack(alignment: .leading, spacing: 8) {
                    Text(L10n.t("隐私与发送范围控制", "Outbound Privacy Controls"))
                        .font(.subheadline.weight(.semibold))
                    Toggle(L10n.t("允许发送脱敏对话摘要片段（≤280 字，默认关闭）", "Include redacted message snippets (≤280 chars, off by default)"), isOn: $includeSnippets)
                        .font(.caption)
                        .onChange(of: includeSnippets) { _, val in
                            AppConfig.shared.aiIncludeMessageSnippets = val
                        }
                    Toggle(L10n.t("允许发送脱敏后台日志尾与进程名（默认关闭）", "Include redacted log tails & process names (off by default)"), isOn: $includeLogs)
                        .font(.caption)
                        .onChange(of: includeLogs) { _, val in
                            AppConfig.shared.aiIncludeLogTail = val
                        }

                    Text(flashLite.previewPayloadSample())
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.black.opacity(0.25))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }

                // Visual blocked keywords editor
                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.t("排除敏感项目关键词", "Excluded Project Keywords"))
                        .font(.caption.weight(.semibold))
                    HStack {
                        TextField(L10n.t("输入关键词回车添加", "Add keyword"), text: $newKeyword)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit(addKeyword)
                        Button(L10n.t("添加", "Add"), action: addKeyword)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 90), spacing: 6)], spacing: 6) {
                        ForEach(blockedKeywords, id: \.self) { kw in
                            HStack(spacing: 4) {
                                Text(kw).font(.caption2).lineLimit(1)
                                Button {
                                    blockedKeywords.removeAll { $0 == kw }
                                    AppConfig.shared.privacyBlockedKeywords = blockedKeywords
                                } label: {
                                    Image(systemName: "xmark.circle.fill").font(.caption2)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.white.opacity(0.10))
                            .clipShape(Capsule())
                        }
                    }
                }
            }
            .padding(16)
        }
        .onAppear {
            if !flashLite.isEnabled {
                selectedCard = .off
            } else if AppConfig.shared.aiProvider == .ollama {
                selectedCard = .ollama
            } else {
                selectedCard = .cloud
            }
            draftProvider = AppConfig.shared.aiProvider == .ollama ? .gemini : AppConfig.shared.aiProvider
            draftModel = AppConfig.shared.aiModelId
            draftBaseURL = AppConfig.shared.aiBaseURL
        }
        .onDisappear {
            if !draftKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                showUnsavedWarning = true
            }
        }
    }

    private func modeCard(_ card: ModeCard, title: String, sub: String) -> some View {
        let active = (selectedCard == card)
        return Button {
            selectedCard = card
            if card == .ollama {
                draftModel = AIProviderPreset.ollama.defaultModelId
                draftBaseURL = AIProviderPreset.ollama.defaultBaseURL
            }
            statusMessage = ""
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 12.5, weight: .semibold))
                Text(sub).font(.system(size: 10)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(active ? Color.accentColor.opacity(0.22) : Color.white.opacity(0.05))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(active ? Color.accentColor : Color.white.opacity(0.10), lineWidth: active ? 1.5 : 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
    }

    private func autoDetectProvider(from key: String) {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if k.hasPrefix("AIza") {
            draftProvider = .gemini
        } else if k.hasPrefix("sk-ant-") {
            draftProvider = .anthropic
        } else if k.hasPrefix("sk-or-") {
            draftProvider = .openrouter
        }
    }

    private func addKeyword() {
        let trimmed = newKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !blockedKeywords.contains(trimmed) else { return }
        blockedKeywords.append(trimmed)
        AppConfig.shared.privacyBlockedKeywords = blockedKeywords
        newKeyword = ""
    }

    private func applyAndSave() {
        isErrorStatus = false
        showUnsavedWarning = false
        if selectedCard == .off {
            flashLite.isEnabled = false
            statusMessage = L10n.t("已关闭 AI 秘书，仅使用纯本地规则。", "AI Secretary disabled — local rules only.")
            return
        }

        let targetProvider: AIProviderPreset = (selectedCard == .ollama) ? .ollama : draftProvider
        let trimmedURL = draftBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedURL.isEmpty, let parsed = URL(string: trimmedURL), !AISecretaryProtocol.isAllowedEndpointURL(parsed) {
            isErrorStatus = true
            statusMessage = L10n.t("仅允许 HTTPS，或本机 localhost/127.0.0.1 HTTP。", "Only HTTPS or loopback HTTP is allowed.")
            return
        }

        let trimmedKey = draftKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if selectedCard == .cloud && !trimmedKey.isEmpty {
            let ok = flashLite.saveCustomApiKeyChecked(trimmedKey, for: targetProvider, baseURL: trimmedURL)
            if !ok {
                isErrorStatus = true
                statusMessage = L10n.t("写入 macOS 钥匙串失败，未保存。", "Failed to save key to macOS Keychain.")
                return
            }
            draftKey = ""
        }

        AppConfig.shared.update { cfg in
            cfg.aiProvider = targetProvider
            cfg.aiModelId = PersistedAppConfig.normalizeModelId(draftModel, for: targetProvider)
            cfg.aiBaseURL = trimmedURL
            cfg.aiSecretaryEnabled = true
        }
        flashLite.isEnabled = true
        flashLite.refreshUsageSummary()

        if selectedCard == .cloud && !flashLite.usageSummary.hasKey {
            isErrorStatus = true
            statusMessage = L10n.t("请先填入有效 API Key 再启用。", "Please enter a valid API Key first.")
            flashLite.isEnabled = false
            return
        }
        statusMessage = L10n.t("已保存并应用（\(targetProvider.displayName)）。", "Saved and active (\(targetProvider.displayName)).")
    }
}
