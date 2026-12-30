import AgentIslandCore
import SwiftUI

struct SecretarySidebarView: View {
    let snapshot: IslandSnapshot?
    let isActive: Bool
    let selectedProjectId: String?
    let onFocusProject: (String) -> Void
    let onOpenConversation: (String) -> Void
    let onCopyCompactAndOpen: (String) -> Void
    let onOpenApp: () -> Void
    var flashLite: FlashLiteSecretaryService? = nil
    var onQuickReply: ((String, String) -> Void)? = nil

    @Binding var isChatOpen: Bool
    @Binding var chatInput: String

    init(
        snapshot: IslandSnapshot?,
        isActive: Bool,
        selectedProjectId: String?,
        onFocusProject: @escaping (String) -> Void,
        onOpenConversation: @escaping (String) -> Void,
        onCopyCompactAndOpen: @escaping (String) -> Void,
        onOpenApp: @escaping () -> Void,
        flashLite: FlashLiteSecretaryService? = nil,
        onQuickReply: ((String, String) -> Void)? = nil,
        isChatOpen: Binding<Bool> = .constant(false),
        chatInput: Binding<String> = .constant("")
    ) {
        self.snapshot = snapshot
        self.isActive = isActive
        self.selectedProjectId = selectedProjectId
        self.onFocusProject = onFocusProject
        self.onOpenConversation = onOpenConversation
        self.onCopyCompactAndOpen = onCopyCompactAndOpen
        self.onOpenApp = onOpenApp
        self.flashLite = flashLite
        self.onQuickReply = onQuickReply
        self._isChatOpen = isChatOpen
        self._chatInput = chatInput
    }

    var body: some View {
        let items = SecretaryBriefingEngine.buildBriefings(
            from: snapshot,
            insights: flashLite?.decisionInsights,
            alerts: flashLite.map { Array($0.anomalyAlerts.values) } ?? []
        )
        let topItem = items[0]
        let queueItems = Array(items.dropFirst())
        let accent = topItem.priority.accentColor
        let s = snapshot?.summary
        let aiActive = flashLite?.isReadyAndActive ?? false

        VStack(alignment: .leading, spacing: 10) {
            // Top Executive Secretary Hero + Primary Speech Bubble
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 10) {
                    // Crisp 2x integer pixel portrait on glowing watch-tower pedestal
                    ZStack(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .fill(Color(red: 0.08, green: 0.11, blue: 0.19))
                            .overlay(
                                RoundedRectangle(cornerRadius: 13, style: .continuous)
                                    .stroke(accent.opacity(0.45), lineWidth: 1)
                            )
                            .frame(width: 72, height: 78)
                            .shadow(color: accent.opacity(0.22), radius: 10, y: 2)

                        if isActive {
                            TimelineView(.periodic(from: .now, by: 0.9)) { context in
                                let frame = Int(context.date.timeIntervalSince1970 / 0.9) & 1
                                Image(nsImage: PixelArtAtlas.shared.secretaryPortrait(mood: topItem.priority.mood, frame: frame))
                                    .resizable()
                                    .interpolation(.none)
                                    .frame(width: 64, height: 72)
                                    .padding(.bottom, 2)
                            }
                        } else {
                            Image(nsImage: PixelArtAtlas.shared.secretaryPortrait(mood: topItem.priority.mood, frame: 0))
                                .resizable()
                                .interpolation(.none)
                                .frame(width: 64, height: 72)
                                .padding(.bottom, 2)
                        }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 5) {
                                Text(CommandLine.arguments.contains("--demo") ? AppConstants.defaultBuildingName : AppConfig.shared.buildingName)
                                    .font(.system(size: 13.5, weight: .bold))
                                    .foregroundStyle(.white)
                                Text(L10n.t("AI 秘书", "AI Secretary"))
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.cyan.opacity(0.18))
                                    .foregroundStyle(Color(red: 0.56, green: 0.88, blue: 0.99))
                                    .clipShape(Capsule())
                            }

                            HStack(spacing: 5) {
                                Circle()
                                    .fill(accent)
                                    .frame(width: 6.5, height: 6.5)
                                    .shadow(color: accent.opacity(0.7), radius: 4)
                                Text(topItem.priority.moodTitle)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(accent)
                            }

                            HStack(spacing: 5) {
                                Text(aiActive ? L10n.t("AI 秘书在线", "AI Secretary On") : L10n.t("本地规则简报 · 零消耗", "Local Summaries · $0"))
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(aiActive ? Color.cyan.opacity(0.82) : .white.opacity(0.50))
                                    .lineLimit(1)
                            }
                        }

                        Spacer(minLength: 0)

                        if let flashLite, flashLite.isReadyAndActive {
                            Button {
                                flashLite.triggerManualTourBriefing(snapshot: snapshot)
                            } label: {
                                Group {
                                    if flashLite.isTourLoading {
                                        ProgressView()
                                            .scaleEffect(0.55)
                                            .frame(width: 14, height: 14)
                                    } else {
                                        Image(systemName: "sparkles")
                                            .font(.system(size: 11, weight: .semibold))
                                    }
                                }
                                .foregroundStyle(Color(red: 0.56, green: 0.88, blue: 0.99))
                                .padding(6)
                                .background(Color.cyan.opacity(0.14))
                                .clipShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .help(L10n.t("一键生成办公室简报", "Generate office briefing"))
                        }
                    }

                    if let welcome = flashLite?.welcomeBriefing {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 5) {
                                Image(systemName: "sparkles.rectangle.stack")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(Color(red: 0.56, green: 0.88, blue: 0.99))
                                Text(welcome.awayMinutes > 0 ? L10n.t("离席 \(welcome.awayMinutes)m 接风简报", "Catch-up (\(welcome.awayMinutes)m away)") : L10n.t("办公室简报", "Office Briefing"))
                                    .font(.system(size: 9.5, weight: .bold))
                                    .foregroundStyle(Color(red: 0.56, green: 0.88, blue: 0.99))
                                Spacer()
                                Button {
                                    flashLite?.dismissWelcomeBriefing()
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 8.5, weight: .bold))
                                        .foregroundStyle(.white.opacity(0.5))
                                }
                                .buttonStyle(.plain)
                            }
                            Text(welcome.headline)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.white)
                            ForEach(welcome.bullets, id: \.self) { b in
                                Text("· \(b)")
                                    .font(.system(size: 9.8))
                                    .foregroundStyle(.white.opacity(0.76))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(8)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color.cyan.opacity(0.09))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .stroke(Color.cyan.opacity(0.28), lineWidth: 0.8)
                                )
                        )
                    }

                    // Primary Highlighted Briefing Bubble
                    VStack(alignment: .leading, spacing: 6) {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 5) {
                                HStack(spacing: 3) {
                                    if topItem.isNeedsInput {
                                        Image(systemName: "hand.raised.fill")
                                            .font(.system(size: 8.5, weight: .bold))
                                    }
                                    Text(topItem.tag)
                                        .font(.system(size: 9.5, weight: .bold))
                                }
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(accent.opacity(topItem.isNeedsInput ? 0.28 : 0.22))
                                .foregroundStyle(accent)
                                .clipShape(Capsule())

                                if !topItem.projectName.isEmpty {
                                    Text(topItem.projectName)
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(.white.opacity(0.75))
                                        .lineLimit(1)
                                }

                                Spacer(minLength: 2)

                                if topItem.timestampEpoch > 0 {
                                    Text(Formatters.relativeTime(from: topItem.timestampEpoch))
                                        .font(.system(size: 9.5, design: .monospaced))
                                        .foregroundStyle(.white.opacity(0.45))
                                }
                            }

                            Text(topItem.headline)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.white)
                                .fixedSize(horizontal: false, vertical: true)

                            if !topItem.detail.isEmpty {
                                Text(topItem.detail)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.white.opacity(0.64))
                                    .lineLimit(2)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if let pid = topItem.targetProjectId {
                                onFocusProject(pid)
                            }
                        }

                        if let pid = topItem.targetProjectId, selectedProjectId == pid || topItem.targetConversationId != nil || topItem.dismissKey != nil || !topItem.actionLabel.isEmpty || topItem.needsCompact {
                            HStack(spacing: 6) {
                                if selectedProjectId == pid {
                                    Text(L10n.t("当前部门", "Current"))
                                        .font(.system(size: 10, weight: .semibold))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3.5)
                                        .background(accent.opacity(0.18))
                                        .foregroundStyle(accent)
                                        .clipShape(Capsule())
                                }

                                if let cid = topItem.targetConversationId, !topItem.actionLabel.isEmpty {
                                    Button {
                                        onOpenConversation(cid)
                                    } label: {
                                        Text(topItem.actionLabel)
                                            .font(.system(size: 10, weight: .semibold))
                                            .padding(.horizontal, 8.5)
                                            .padding(.vertical, 4.5)
                                            .background(accent.opacity(0.22))
                                            .foregroundStyle(accent)
                                            .clipShape(Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }

                                if let cid = topItem.targetConversationId, topItem.needsCompact {
                                    Button {
                                        onCopyCompactAndOpen(cid)
                                    } label: {
                                        Text(L10n.t("复制 /compact", "Copy /compact"))
                                            .font(.system(size: 9.5, weight: .semibold))
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 4.5)
                                            .background(Color.orange.opacity(0.20))
                                            .foregroundStyle(Color(red: 1.0, green: 0.78, blue: 0.42))
                                            .clipShape(Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }

                                if let dismissKey = topItem.dismissKey, let flashLite {
                                    Button {
                                        flashLite.dismissAnomalyAlert(id: dismissKey)
                                    } label: {
                                        Text(L10n.t("忽略", "Dismiss"))
                                            .font(.system(size: 10, weight: .medium))
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 4.5)
                                            .background(Color.white.opacity(0.08))
                                            .foregroundStyle(.white.opacity(0.68))
                                            .clipShape(Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }

                                if let cid = topItem.targetConversationId {
                                    ForEach(topItem.quickReplies, id: \.self) { draft in
                                        Button {
                                            onQuickReply?(cid, draft)
                                        } label: {
                                            Text(draft)
                                                .font(.system(size: 9.5, weight: .semibold))
                                                .lineLimit(1)
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 4.5)
                                                .background(Color.cyan.opacity(0.18))
                                                .foregroundStyle(Color(red: 0.62, green: 0.92, blue: 1.0))
                                                .clipShape(Capsule())
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }

                                Spacer(minLength: 0)
                            }
                            .padding(.top, 2)
                        } else if let dismissKey = topItem.dismissKey, let flashLite {
                            HStack(spacing: 6) {
                                Button {
                                    flashLite.dismissAnomalyAlert(id: dismissKey)
                                } label: {
                                    Text(L10n.t("忽略", "Dismiss"))
                                        .font(.system(size: 10, weight: .medium))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4.5)
                                        .background(Color.white.opacity(0.08))
                                        .foregroundStyle(.white.opacity(0.68))
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                                Spacer(minLength: 0)
                            }
                            .padding(.top, 2)
                        }
                    }
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(accent.opacity(0.08))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(accent.opacity(0.32), lineWidth: 1)
                            )
                    )
            }

            // Middle Scrollable Priority Queue
            HStack {
                Text(L10n.t("关注队列", "Attention Queue"))
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white.opacity(0.85))
                Spacer()
                Text(L10n.t("\(items.count) 条动态", "\(items.count) items"))
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.45))
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 7) {
                    if queueItems.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(L10n.t("暂无其他待办事项", "No other items"))
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.72))
                            Text(L10n.t("当前一切安静。有新回复、待回复或容量偏高时会自动显示在这里。", "All quiet. Unread replies, pending replies, and high-context alerts appear here."))
                                .font(.system(size: 10))
                                .foregroundStyle(.white.opacity(0.48))
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.white.opacity(0.04))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    } else {
                        ForEach(queueItems) { item in
                            BriefingQueueCard(
                                item: item,
                                isSelectedProject: item.targetProjectId != nil && item.targetProjectId == selectedProjectId,
                                onFocusProject: onFocusProject,
                                onOpenConversation: onOpenConversation,
                                onCopyCompactAndOpen: onCopyCompactAndOpen,
                                onQuickReply: onQuickReply,
                                onDismissAlert: item.dismissKey.map { key in { flashLite?.dismissAnomalyAlert(id: key) } }
                            )
                        }
                    }
                }
                .padding(.vertical, 1)
            }
            .frame(maxHeight: .infinity)

            // Bottom Compact Floor KPI Strip + Launch Button
            if let s {
                VStack(spacing: 6) {
                    HStack(spacing: 6) {
                        kpiTile(L10n.t("运行 / 在线", "Run / Active"), value: L10n.t("\(s.totalRunning) 线 · \(s.totalOnlineWorkers) 人", "\(s.totalRunning) · \(s.totalOnlineWorkers)"), color: Color(red: 0.30, green: 0.90, blue: 0.62))
                        kpiTile(L10n.t("待阅 / 告警", "Unread / Warn"), value: L10n.t("\(s.totalUnread) 阅 · \(s.contextDangerCount + s.contextWarnCount) 警", "\(s.totalUnread) · \(s.contextDangerCount + s.contextWarnCount)"), color: (s.totalUnread + s.contextDangerCount) > 0 ? Color(red: 0.98, green: 0.72, blue: 0.28) : .white.opacity(0.65))
                    }
                    HStack(spacing: 6) {
                        kpiTile(L10n.t("缓存命中", "Cache Hit"), value: s.avgCacheHitPct.map { String(format: "%.0f%%", $0) } ?? "—", color: Color(red: 0.56, green: 0.86, blue: 0.99))
                        kpiTile(L10n.t("后台 / 部门", "BG / Depts"), value: L10n.t("\(s.totalActiveBgTasks) 后台 · \(s.totalProjects) 部门", "\(s.totalActiveBgTasks) · \(s.totalProjects)"), color: Color(red: 0.54, green: 0.90, blue: 0.72))
                    }
                }
            }

            if let flashLite {
                secretaryChatDrawer(flashLite: flashLite)
            }

            Button(action: onOpenApp) {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.up.forward.app.fill")
                        .font(.system(size: 10.5))
                    Text(L10n.t("返回当前工作窗口", "Return to Workspace"))
                        .font(.system(size: 11, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .background(Color.white.opacity(0.10))
                .foregroundStyle(.white.opacity(0.92))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(Color.white.opacity(0.12), lineWidth: 0.8)
                )
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .frame(width: 286)
        .frame(maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(red: 0.06, green: 0.075, blue: 0.115).opacity(0.92))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(Color.white.opacity(0.12), lineWidth: 1)
                )
        )
    }

    private func kpiTile(_ title: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 9))
                .foregroundStyle(.white.opacity(0.48))
            Text(value)
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(color)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color.white.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    @ViewBuilder
    private func secretaryChatDrawer(flashLite: FlashLiteSecretaryService) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if isChatOpen {
                if !flashLite.chatTurns.isEmpty {
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(flashLite.chatTurns) { turn in
                                HStack {
                                    if turn.isUser { Spacer(minLength: 24) }
                                    Text(turn.text)
                                        .font(.system(size: 10))
                                        .foregroundStyle(turn.isUser ? Color.white : Color(red: 0.85, green: 0.96, blue: 1.0))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 5)
                                        .background(turn.isUser ? Color.white.opacity(0.14) : Color.cyan.opacity(0.14))
                                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                        .fixedSize(horizontal: false, vertical: true)
                                    if !turn.isUser { Spacer(minLength: 12) }
                                }
                            }
                            if flashLite.isChatLoading {
                                HStack(spacing: 5) {
                                    ProgressView().scaleEffect(0.5)
                                    Text(L10n.t("AI 秘书正在汇总各房间动态…", "Checking workspace status…"))
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(.white.opacity(0.6))
                                }
                            }
                        }
                    }
                    .frame(maxHeight: 105)
                } else if flashLite.isChatLoading {
                    HStack(spacing: 5) {
                        ProgressView().scaleEffect(0.5)
                        Text(L10n.t("秘书思考中…", "Thinking…"))
                            .font(.system(size: 9.5))
                            .foregroundStyle(.white.opacity(0.6))
                    }
                }

                HStack(spacing: 5) {
                    TextField(L10n.t("问 AI 秘书各房间状态 / 显卡 / 哪条待回复…", "Ask about status, quota, or blocked tasks…"), text: $chatInput)
                        .textFieldStyle(.plain)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.white)
                        .onSubmit {
                            submitSecretaryQuestion(flashLite: flashLite)
                        }

                    if !chatInput.isEmpty {
                        Button {
                            submitSecretaryQuestion(flashLite: flashLite)
                        } label: {
                            Image(systemName: "arrow.up.circle.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(Color(red: 0.56, green: 0.88, blue: 0.99))
                        }
                        .buttonStyle(.plain)
                    }

                    if !flashLite.chatTurns.isEmpty {
                        Button {
                            flashLite.clearChat()
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 9.5))
                                .foregroundStyle(.white.opacity(0.45))
                        }
                        .buttonStyle(.plain)
                        .help(L10n.t("清空对话", "Clear chat"))
                    }

                    Button {
                        withAnimation(.easeOut(duration: 0.16)) {
                            isChatOpen = false
                        }
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(.white.opacity(0.55))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(Color.white.opacity(0.07))
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .stroke(Color.cyan.opacity(0.28), lineWidth: 0.8)
                )
            } else {
                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        isChatOpen = true
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 9.5))
                            .foregroundStyle(Color(red: 0.56, green: 0.88, blue: 0.99))
                        Text(L10n.t("问 AI 秘书当前动态…", "Ask AI Secretary…"))
                            .font(.system(size: 10))
                            .foregroundStyle(.white.opacity(0.58))
                        Spacer()
                        Image(systemName: "chevron.up")
                            .font(.system(size: 8.5))
                            .foregroundStyle(.white.opacity(0.38))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5.5)
                    .background(Color.white.opacity(0.05))
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .stroke(Color.white.opacity(0.10), lineWidth: 0.7)
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func submitSecretaryQuestion(flashLite: FlashLiteSecretaryService) {
        let q = chatInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        chatInput = ""
        flashLite.askSecretary(question: q, snapshot: snapshot)
    }
}

private struct BriefingQueueCard: View {
    let item: SecretaryBriefingItem
    let isSelectedProject: Bool
    let onFocusProject: (String) -> Void
    let onOpenConversation: (String) -> Void
    let onCopyCompactAndOpen: (String) -> Void
    var onQuickReply: ((String, String) -> Void)? = nil
    var onDismissAlert: (() -> Void)? = nil

    @State private var isHovered = false

    var body: some View {
        let accent = item.priority.accentColor

        HStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 2)
                .fill(accent)
                .frame(width: 3)
                .padding(.vertical, 6)

            VStack(alignment: .leading, spacing: 4) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        HStack(spacing: 3) {
                            if item.isNeedsInput {
                                Image(systemName: "hand.raised.fill")
                                    .font(.system(size: 8, weight: .bold))
                            }
                            Text(item.tag)
                                .font(.system(size: 9, weight: .bold))
                        }
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(accent.opacity(item.isNeedsInput ? 0.25 : 0.18))
                        .foregroundStyle(accent)
                        .clipShape(Capsule())

                        Text(item.projectName)
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.74))
                            .lineLimit(1)

                        Spacer(minLength: 2)

                        if item.timestampEpoch > 0 {
                            Text(Formatters.relativeTime(from: item.timestampEpoch))
                                .font(.system(size: 9, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.42))
                        }
                    }

                    Text(item.headline)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.92))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture {
                    if let pid = item.targetProjectId {
                        onFocusProject(pid)
                    }
                }

                if isSelectedProject || item.targetConversationId != nil || onDismissAlert != nil || !item.actionLabel.isEmpty || item.needsCompact {
                    HStack(spacing: 6) {
                        if isSelectedProject {
                            Text(L10n.t("当前部门", "Current"))
                                .font(.system(size: 9, weight: .semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(accent.opacity(0.16))
                                .foregroundStyle(accent)
                                .clipShape(Capsule())
                        }

                        if let cid = item.targetConversationId, !item.actionLabel.isEmpty {
                            Button {
                                onOpenConversation(cid)
                            } label: {
                                Text(item.actionLabel)
                                    .font(.system(size: 9, weight: .semibold))
                                    .padding(.horizontal, 6.5)
                                    .padding(.vertical, 2.5)
                                    .background(accent.opacity(0.22))
                                    .foregroundStyle(accent)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }

                        if let cid = item.targetConversationId, item.needsCompact {
                            Button {
                                onCopyCompactAndOpen(cid)
                            } label: {
                                Text(L10n.t("复制 /compact", "Copy /compact"))
                                    .font(.system(size: 9, weight: .semibold))
                                    .padding(.horizontal, 6.5)
                                    .padding(.vertical, 2.5)
                                    .background(Color.orange.opacity(0.20))
                                    .foregroundStyle(Color(red: 1.0, green: 0.78, blue: 0.42))
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }

                        if let onDismissAlert {
                            Button {
                                onDismissAlert()
                            } label: {
                                Text(L10n.t("忽略", "Dismiss"))
                                    .font(.system(size: 9))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2.5)
                                    .background(Color.white.opacity(0.08))
                                    .foregroundStyle(.white.opacity(0.66))
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }

                        if let cid = item.targetConversationId {
                            ForEach(item.quickReplies.prefix(1), id: \.self) { draft in
                                Button {
                                    onQuickReply?(cid, draft)
                                } label: {
                                    Text(draft)
                                        .font(.system(size: 9, weight: .semibold))
                                        .lineLimit(1)
                                        .padding(.horizontal, 6.5)
                                        .padding(.vertical, 2.5)
                                        .background(Color.cyan.opacity(0.18))
                                        .foregroundStyle(Color(red: 0.62, green: 0.92, blue: 1.0))
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.top, 1)
                }
            }
            .padding(.leading, 8)
            .padding(.trailing, 8)
            .padding(.vertical, 7)
        }
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                isHovered = hovering
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color.white.opacity(isHovered ? 0.095 : 0.055))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .stroke(Color.white.opacity(isSelectedProject ? 0.22 : 0.08), lineWidth: 0.8)
                )
        )
    }
}
