import AgentIslandCore
import SwiftUI

struct SidebarInspectorView: View {
    let target: InspectorTarget
    let isPinned: Bool
    @ObservedObject var flashLite: FlashLiteSecretaryService
    let onUnpin: () -> Void
    let onInquireWorker: (WorkerItem, ConversationItem, String) -> Void
    let onJumpToConversation: (WorkerItem, ConversationItem, String) -> Void
    let onRefreshDesktop: () -> Void

    private var floatingInquireTarget: (WorkerItem, ConversationItem, String)? {
        switch target {
        case .worker(let w, let conv, let projectName):
            return (w, conv, projectName)
        case .conversation(let conv, _, let projectName):
            return (conv.workers.first(where: { $0.isMain }) ?? conv.workers.first).map { ($0, conv, projectName) }
        case .projectOverflow, .desktop:
            return nil
        }
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            VStack(alignment: .leading, spacing: 10) {
                headerBar

                switch target {
                case .worker(let w, let conv, let projectName):
                    workerBody(w, conv: conv, projectName: projectName)
                case .conversation(let conv, _, let projectName):
                    conversationBody(conv, projectName: projectName)
                case .projectOverflow(let proj):
                    overflowBody(proj)
                case .desktop(let desk):
                    desktopBody(desk)
                }
            }

            if let inq = floatingInquireTarget {
                floatingActionButtons(target: inq)
                    .padding(.trailing, 2)
                    .padding(.bottom, 2)
            }
        }
        .padding(12)
        .frame(width: 286)
        .frame(maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(red: 0.06, green: 0.075, blue: 0.115).opacity(0.92))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(Color.white.opacity(0.14), lineWidth: 1)
                )
        )
    }

    private var headerBar: some View {
        let modeIcon: String
        let modeColor: Color
        switch target {
        case .worker(let w, _, _):
            modeIcon = w.isMain ? "crown.fill" : "person.fill"
            modeColor = Color(red: 0.42, green: 0.88, blue: 0.99)
        case .conversation(let conv, _, _):
            modeIcon = conv.isSwarm ? "person.3.fill" : "desktopcomputer"
            modeColor = conv.isSwarm ? Color(red: 0.50, green: 0.86, blue: 0.99) : Color(red: 0.44, green: 0.90, blue: 0.66)
        case .projectOverflow:
            modeIcon = "list.bullet.rectangle.portrait.fill"
            modeColor = Color(red: 0.56, green: 0.88, blue: 0.99)
        case .desktop:
            modeIcon = "pc"
            modeColor = Color(red: 0.34, green: 0.92, blue: 0.68)
        }

        return HStack(spacing: 6) {
            ZStack {
                Circle()
                    .fill(modeColor.opacity(0.18))
                    .frame(width: 22, height: 22)
                Image(systemName: modeIcon)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(modeColor)
            }

            if isPinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(Color(red: 0.98, green: 0.76, blue: 0.28))
                    .frame(width: 20, height: 20)
                    .background(Color.orange.opacity(0.18))
                    .clipShape(Circle())
                    .help(L10n.t("已固定", "Pinned"))
            }

            if case .projectOverflow(let proj) = target {
                Text("\(proj.conversations.count)")
                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(modeColor)
            }

            Spacer(minLength: 4)

            if isPinned {
                Button(action: onUnpin) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(.white.opacity(0.76))
                        .frame(width: 22, height: 22)
                        .background(Color.white.opacity(0.10))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .help(L10n.t("关闭详情", "Close"))
            }
        }
    }

    // MARK: - Worker Detail Mode

    @ViewBuilder
    private func workerBody(_ w: WorkerItem, conv: ConversationItem, projectName: String) -> some View {
        let tel = w.telemetry ?? conv.telemetry
        let statusCol = Formatters.statusColor(w.status)

        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                ZStack(alignment: .bottomTrailing) {
                    Image(nsImage: PixelArtAtlas.shared.portraitImage(for: w))
                        .resizable()
                        .interpolation(.none)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 60, height: 60)
                        .background(
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .fill(Color(red: 0.10, green: 0.13, blue: 0.20))
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .stroke(statusCol.opacity(0.50), lineWidth: 1)
                        )

                    Circle()
                        .fill(statusCol)
                        .frame(width: 10, height: 10)
                        .overlay(Circle().stroke(Color(red: 0.06, green: 0.075, blue: 0.115), lineWidth: 2))
                        .offset(x: 2, y: 2)
                }

                // 3-Level Identity Hierarchy: 部门 -> 小组 -> 角色
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 4) {
                        Image(systemName: "building.2.fill")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(Color(red: 0.54, green: 0.86, blue: 0.98))
                        Text(projectName)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(Color(red: 0.54, green: 0.86, blue: 0.98))
                            .lineLimit(1)
                    }

                    HStack(spacing: 4) {
                        Image(systemName: conv.isSwarm ? "person.2.fill" : "bubble.left.fill")
                            .font(.system(size: 8.5))
                            .foregroundStyle(.white.opacity(0.48))
                        Text(conv.title)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.78))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }

                    HStack(spacing: 5) {
                        Image(systemName: w.isMain ? "crown.fill" : "person.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(w.isMain ? Color(red: 0.98, green: 0.80, blue: 0.34) : .white.opacity(0.88))
                        Text(w.isMain ? L10n.t("主对话", "Main") : w.role)
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        HarnessBadgePill(source: w.source, compact: true)
                    }
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 5) {
                iconPill(icon: "circle.fill", text: Formatters.poseLabel(w.actionPose), bg: statusCol.opacity(0.18), fg: statusCol, iconSize: 6)
                iconPill(icon: "cpu", text: w.model, bg: Color.cyan.opacity(0.16), fg: Color(red: 0.50, green: 0.88, blue: 0.99), iconSize: 8.5)
                if w.callingCodex {
                    iconPill(icon: "sparkles", text: "Codex", bg: Color(red: 0.66, green: 0.33, blue: 0.97).opacity(0.24), fg: Color(red: 0.45, green: 0.98, blue: 0.78), iconSize: 8.5)
                } else if conv.isSwarm, let wsLabel = Formatters.workspaceLabel(w.workspaceMode) {
                    pill(wsLabel, bg: Color.indigo.opacity(0.20), fg: Color(red: 0.72, green: 0.74, blue: 0.99))
                }
            }
        }

        if let tel {
            telemetrySection(tel, stepCount: w.stepCount)
        }

        let isAskingThisWorker = (flashLite.activeCheckInWorkerId == w.id)
        let checkInReport = flashLite.workerCheckIns[w.id]

        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 8) {
                if isAskingThisWorker || checkInReport != nil {
                    CheckInRevealBlock(isAsking: isAskingThisWorker, report: checkInReport)
                        .transition(
                            .asymmetric(
                                insertion: .opacity
                                    .combined(with: .move(edge: .top))
                                    .combined(with: .scale(scale: 0.95, anchor: .top)),
                                removal: .opacity
                            )
                        )
                }

                if w.callingCodex {
                    detailBlock(title: L10n.t("✦ Codex 外部协同运行中", "✦ Codex Collaboration Active"), tint: Color(red: 0.45, green: 0.98, blue: 0.78)) {
                        Text(w.codexTask.isEmpty ? L10n.t("正在调用外部 Codex CLI 协同执行任务", "Running external Codex CLI task") : w.codexTask)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.92))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                if !w.assignedTask.isEmpty && w.assignedTask != conv.title {
                    detailBlock(title: L10n.t("当前分工", "Current Task"), tint: Color.cyan) {
                        Text(w.assignedTask)
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.88))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                let rawPost = (w.latestPost.isEmpty || w.latestPost == conv.title)
                    ? ((tel?.lastActivity?.isEmpty == false ? tel?.lastActivity : nil)
                        ?? (conv.preview.isEmpty || conv.preview == conv.title ? nil : conv.preview)
                        ?? L10n.t("当前工位待命中", "Standing by"))
                    : w.latestPost

                detailBlock(
                    title: L10n.t("最新进展", "Latest Update"),
                    trailing: w.latestPostEpoch > 0 ? Formatters.relativeTime(from: w.latestPostEpoch) : nil,
                    tint: statusCol
                ) {
                    Text(rawPost)
                        .font(.system(size: 11))
                        .lineSpacing(2)
                        .foregroundStyle(.white.opacity(0.84))
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let tel, !tel.backgroundTasks.isEmpty {
                    backgroundTasksSection(tel.backgroundTasks)
                }
            }
            .padding(.top, 1)
            .padding(.bottom, 48)
            .animation(.spring(response: 0.44, dampingFraction: 0.82), value: "\(w.id)|\(isAskingThisWorker)|\(checkInReport?.updatedEpoch ?? 0)")
        }
        .frame(maxHeight: .infinity)
    }

    // MARK: - Conversation / Desk Detail Mode

    @ViewBuilder
    private func conversationBody(_ conv: ConversationItem, projectName: String) -> some View {
        let dotColor: Color = conv.isUnread
            ? Color(red: 0.28, green: 0.78, blue: 0.98)
            : (conv.isRunning ? Color(red: 0.24, green: 0.90, blue: 0.58) : .white.opacity(0.40))

        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Circle().fill(dotColor).frame(width: 8, height: 8)
                Text(projectName)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color(red: 0.54, green: 0.86, blue: 0.98))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if conv.updatedEpoch > 0 {
                    Text(Formatters.relativeTime(from: conv.updatedEpoch))
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.45))
                }
            }

            Text(conv.title)
                .font(.system(size: 13.5, weight: .bold))
                .foregroundStyle(.white)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

            if conv.isSwarm && !conv.goalTitle.isEmpty {
                Text(L10n.t("团队目标：\(conv.goalTitle)", "Goal: \(conv.goalTitle)"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.66))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white.opacity(0.055))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.white.opacity(0.09), lineWidth: 0.8)
                )
        )

        if let tel = conv.telemetry {
            telemetrySection(tel, stepCount: conv.stepCount)
        }

        let primaryWorker = conv.workers.first(where: { $0.isMain }) ?? conv.workers.first
        let isAskingConvWorker = primaryWorker.map { flashLite.activeCheckInWorkerId == $0.id } ?? false
        let convCheckInReport = primaryWorker.flatMap { flashLite.workerCheckIns[$0.id] }

        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 8) {
                if isAskingConvWorker || convCheckInReport != nil {
                    CheckInRevealBlock(isAsking: isAskingConvWorker, report: convCheckInReport)
                        .transition(
                            .asymmetric(
                                insertion: .opacity
                                    .combined(with: .move(edge: .top))
                                    .combined(with: .scale(scale: 0.95, anchor: .top)),
                                removal: .opacity
                            )
                        )
                }

                if !conv.workers.isEmpty {
                    detailBlock(title: L10n.t("在座成员 · \(conv.workers.count)人", "Members · \(conv.workers.count)"), tint: Color(red: 0.50, green: 0.86, blue: 0.99)) {
                        VStack(spacing: 6) {
                            ForEach(conv.workers.prefix(8)) { member in
                                HStack(spacing: 7) {
                                    Image(nsImage: PixelArtAtlas.shared.portraitImage(for: member))
                                        .resizable()
                                        .interpolation(.none)
                                        .frame(width: 26, height: 26)
                                        .background(Color(red: 0.10, green: 0.13, blue: 0.20))
                                        .clipShape(RoundedRectangle(cornerRadius: 6))

                                    VStack(alignment: .leading, spacing: 1) {
                                        HStack(spacing: 4) {
                                            Text(member.name)
                                                .font(.system(size: 10.5, weight: .semibold))
                                                .foregroundStyle(.white.opacity(0.92))
                                                .lineLimit(1)
                                            HarnessBadgePill(source: member.source, compact: true)
                                        }
                                        Text("\(member.model) · \(Formatters.poseLabel(member.actionPose))")
                                            .font(.system(size: 9))
                                            .foregroundStyle(Formatters.statusColor(member.status))
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 0)
                                }
                            }
                        }
                    }
                }

                let snippet = (conv.preview.isEmpty || conv.preview == conv.title)
                    ? (conv.telemetry?.lastActivity ?? "")
                    : conv.preview
                if !snippet.isEmpty {
                    detailBlock(title: L10n.t("最近动态摘要", "Recent Activity"), tint: .white.opacity(0.68)) {
                        Text(snippet)
                            .font(.system(size: 10.5))
                            .lineSpacing(2)
                            .foregroundStyle(.white.opacity(0.78))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                if let tel = conv.telemetry, !tel.backgroundTasks.isEmpty {
                    backgroundTasksSection(tel.backgroundTasks)
                }
            }
            .padding(.top, 1)
            .padding(.bottom, 48)
            .animation(.spring(response: 0.44, dampingFraction: 0.82), value: "\(conv.id)|\(isAskingConvWorker)|\(convCheckInReport?.updatedEpoch ?? 0)")
        }
        .frame(maxHeight: .infinity)
    }

    // MARK: - Optional Remote GPU Monitor Mode

    @ViewBuilder
    private func desktopBody(_ d: DesktopStatus) -> some View {
        let isBusy = d.gpuUtilPct >= 15.0 || d.vramUsedGb >= 3.0
        let statusCol: Color = !d.online
            ? Color.white.opacity(0.45)
            : (d.gpuUtilPct >= 60 ? Color(red: 0.99, green: 0.45, blue: 0.38)
               : (isBusy ? Color(red: 0.98, green: 0.74, blue: 0.28)
                  : Color(red: 0.30, green: 0.90, blue: 0.62)))

        HStack(spacing: 10) {
            Image(nsImage: PixelArtAtlas.shared.desktopPortraitImage(online: d.online, busy: isBusy))
                .resizable()
                .interpolation(.none)
                .aspectRatio(contentMode: .fit)
                .frame(width: 68, height: 54)
                .padding(4)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(red: 0.10, green: 0.13, blue: 0.20))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(statusCol.opacity(0.42), lineWidth: 1)
                        )
                )

            VStack(alignment: .leading, spacing: 4) {
                Text(d.gpuName)
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)

                pill(d.workloadLabel, bg: statusCol.opacity(0.18), fg: statusCol)

                Text("\(d.cpuName) · \(Int(d.ramTotalGb)) GB RAM")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }

        VStack(spacing: 9) {
            hwMeterRow(
                title: L10n.t("显卡算力占用", "GPU Utilization"),
                value: d.online ? String(format: "%.1f%%", d.gpuUtilPct) : L10n.t("离线", "Offline"),
                pct: d.online ? d.gpuUtilPct / 100.0 : 0,
                color: statusCol
            )
            hwMeterRow(
                title: L10n.t("独立显存 (VRAM)", "VRAM"),
                value: d.online ? String(format: "%.1f / %.0f GB", d.vramUsedGb, d.vramTotalGb) : String(format: "— / %.0f GB", d.vramTotalGb),
                pct: d.online && d.vramTotalGb > 0 ? d.vramUsedGb / d.vramTotalGb : 0,
                color: Color(red: 0.36, green: 0.84, blue: 0.99)
            )
            hwMeterRow(
                title: L10n.t("处理器 (CPU)", "CPU"),
                value: d.online ? String(format: "%.1f%%", d.cpuUtilPct) : L10n.t("离线", "Offline"),
                pct: d.online ? d.cpuUtilPct / 100.0 : 0,
                color: Color(red: 0.72, green: 0.74, blue: 0.99)
            )
            hwMeterRow(
                title: L10n.t("系统内存 (RAM)", "RAM"),
                value: d.online ? String(format: "%.1f / %.1f GB", d.ramUsedGb, d.ramTotalGb) : String(format: "— / %.0f GB", d.ramTotalGb),
                pct: d.online && d.ramTotalGb > 0 ? d.ramUsedGb / d.ramTotalGb : 0,
                color: Color(red: 0.30, green: 0.90, blue: 0.62)
            )
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white.opacity(0.05))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.white.opacity(0.09), lineWidth: 0.8)
                )
        )

        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 8) {
                detailBlock(
                    title: L10n.t("运行环境与负载", "Runtime & Load"),
                    trailing: d.updatedEpoch > 0 ? Formatters.relativeTime(from: d.updatedEpoch) : nil,
                    tint: .cyan
                ) {
                    if !d.online {
                        Text(L10n.t("目前无法连上「\(d.name)」，主机可能处于关机或休眠状态。", "Cannot reach \"\(d.name)\". Host may be offline or sleeping."))
                            .font(.system(size: 10.5))
                            .foregroundStyle(.white.opacity(0.70))
                            .fixedSize(horizontal: false, vertical: true)
                    } else if d.activeProcesses.isEmpty {
                        Text(L10n.t("当前无高负载训练或推理进程，显卡空闲待命中（通过 SSH 定时只读采集）。", "No heavy compute processes detected. Read-only SSH polling."))
                            .font(.system(size: 10.5))
                            .foregroundStyle(.white.opacity(0.75))
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(d.activeProcesses, id: \.self) { procName in
                                HStack(spacing: 6) {
                                    Circle().fill(Color.green).frame(width: 5.5, height: 5.5)
                                    Text(procName)
                                        .font(.system(size: 10.5, weight: .medium))
                                        .foregroundStyle(.white.opacity(0.88))
                                }
                            }
                        }
                    }
                }
            }
        }
        .frame(maxHeight: .infinity)

        Button(action: onRefreshDesktop) {
            HStack(spacing: 5) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 10.5))
                Text(L10n.t("立即探测台式机状态", "Probe Remote GPU Now"))
                    .font(.system(size: 11, weight: .semibold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7.5)
            .background(Color.white.opacity(0.11))
            .foregroundStyle(.white.opacity(0.92))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Color.white.opacity(0.14), lineWidth: 0.8)
            )
        }
        .buttonStyle(.plain)
    }

    private func hwMeterRow(title: String, value: String, pct: Double, color: Color) -> some View {
        let clamped = max(0.0, min(1.0, pct))
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.68))
                Spacer()
                Text(value)
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(color)
            }
            GeometryReader { geo in
                let w = max(1, geo.size.width)
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.10))
                    Capsule()
                        .fill(color)
                        .frame(width: clamped > 0 ? max(4, w * clamped) : 0)
                }
            }
            .frame(height: 5)
        }
    }

    // MARK: - Project Overflow Conversations Drawer (>4 conversations)

    @ViewBuilder
    private func overflowBody(_ proj: ProjectItem) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(proj.name)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.white)
            Text(L10n.t("包含工位区前 4 席与其余历史/长尾对话", "Includes top 4 desks plus overflow sessions"))
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.50))
        }

        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 7) {
                ForEach(Array(proj.conversations.enumerated()), id: \.element.id) { idx, conv in
                    let dotCol: Color = conv.isWaitingInput
                        ? Color(red: 0.98, green: 0.42, blue: 0.38)
                        : (conv.isRunning
                            ? Color(red: 0.24, green: 0.90, blue: 0.58)
                            : (conv.isUnread ? Color(red: 0.28, green: 0.78, blue: 0.98) : .white.opacity(0.35)))

                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 5) {
                            Circle().fill(dotCol).frame(width: 6.5, height: 6.5)
                            Text(conv.title)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            if idx >= 4 {
                                Text(L10n.t("未在桌面", "Off-desk"))
                                    .font(.system(size: 8.5, weight: .medium))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1.5)
                                    .background(Color.white.opacity(0.08))
                                    .foregroundStyle(.white.opacity(0.58))
                                    .clipShape(Capsule())
                            }
                        }

                        if let tel = conv.telemetry {
                            SegmentedContextBar(telemetry: tel, height: 4, showLabelsOnHover: false)
                        }

                        HStack(spacing: 6) {
                            if let tel = conv.telemetry {
                                Text("\(Formatters.tokens(tel.usedTokens))/\(Formatters.tokens(tel.limitTokens))")
                                    .font(.system(size: 9.5, design: .monospaced))
                                    .foregroundStyle(tel.alertLevel == "ok" ? .white.opacity(0.64) : Formatters.alertColor(tel.alertLevel))
                            }
                            Text(Formatters.relativeTime(from: conv.updatedEpoch))
                                .font(.system(size: 9, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.42))
                            Spacer()
                        }
                    }
                    .padding(8.5)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(Color.white.opacity(0.05))
                            .overlay(
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .stroke(Color.white.opacity(0.08), lineWidth: 0.8)
                            )
                    )
                }
            }
            .padding(.vertical, 1)
        }
        .frame(maxHeight: .infinity)
    }

    // MARK: - Shared Telemetry & Detail Blocks (Humanized, Zero $ Cost)

    private func telemetrySection(_ tel: TelemetryInfo, stepCount: Int) -> some View {
        let nonZeroSegs = tel.segments.filter { $0.tokens > 0 }
        let alertCol = tel.alertLevel == "ok"
            ? Color(red: 0.30, green: 0.90, blue: 0.62)
            : Formatters.alertColor(tel.alertLevel)
        let cachePct = tel.cacheLastHitPct ?? tel.cacheSessionHitPct

        return VStack(alignment: .leading, spacing: 7) {
            SegmentedContextBar(telemetry: tel, height: 8, showLabelsOnHover: false)

            if !nonZeroSegs.isEmpty {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 3) {
                    ForEach(nonZeroSegs) { seg in
                        HStack(spacing: 4) {
                            Circle()
                                .fill(seg.color)
                                .frame(width: 5.5, height: 5.5)
                            Text("\(seg.name) \(Formatters.tokens(seg.tokens))")
                                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.76))
                                .lineLimit(1)
                        }
                    }
                }
            }

            VStack(spacing: 5) {
                HStack(spacing: 6) {
                    kpiTile(L10n.t("对话容量", "Context"), value: "\(Formatters.tokens(tel.usedTokens)) / \(Formatters.tokens(tel.limitTokens))", color: alertCol)
                    kpiTile(L10n.t("缓存命中", "Cache Hit"), value: cachePct.map { String(format: "%.0f%%", $0) } ?? "—", color: Color(red: 0.56, green: 0.86, blue: 0.99))
                }
                HStack(spacing: 6) {
                    kpiTile(L10n.t("思考占比", "Thinking"), value: tel.thinkingPct.map { String(format: "%.0f%%", $0) } ?? "—", color: Color(red: 0.72, green: 0.74, blue: 0.99))
                    kpiTile(L10n.t("执行步数", "Steps"), value: tel.activeBgCount > 0 ? L10n.t("\(stepCount) 步 · \(tel.activeBgCount) 后台", "\(stepCount) · \(tel.activeBgCount) BG") : L10n.t("\(stepCount) 步", "\(stepCount)"), color: .white.opacity(0.86))
                }
            }
        }
        .padding(9)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white.opacity(0.045))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.white.opacity(0.08), lineWidth: 0.8)
                )
        )
    }

    private func backgroundTasksSection(_ tasks: [BackgroundTaskItem]) -> some View {
        detailBlock(title: L10n.t("后台任务 (\(tasks.count))", "Background Tasks (\(tasks.count))"), tint: .cyan) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(tasks.prefix(3)) { task in
                    let kindInfo = Formatters.bgKindBadge(task.kind)
                    let statusInfo = Formatters.bgStatusBadge(task.status)

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 5) {
                            Text(kindInfo.label)
                                .font(.system(size: 8.5, weight: .bold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(kindInfo.color.opacity(0.20))
                                .foregroundStyle(kindInfo.color)
                                .clipShape(Capsule())

                            Text(task.title)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.white.opacity(0.90))
                                .lineLimit(1)

                            Spacer(minLength: 2)

                            Text(statusInfo.label)
                                .font(.system(size: 8.5, weight: .semibold))
                                .foregroundStyle(statusInfo.color)
                        }

                        if !task.logTail.isEmpty {
                            Text(task.logTail)
                                .font(.system(size: 9, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.56))
                                .lineLimit(2)
                        }
                    }
                    .padding(6.5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.black.opacity(0.30))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
            }
        }
    }

    private func floatingActionButtons(target: (WorkerItem, ConversationItem, String)) -> some View {
        HStack(spacing: 7) {
            floatingJumpButton(target: target)
            floatingCheckInButton(target: target)
        }
    }

    private func floatingJumpButton(target: (WorkerItem, ConversationItem, String)) -> some View {
        Button {
            onJumpToConversation(target.0, target.1, target.2)
        } label: {
            HStack(spacing: 4.5) {
                Image(systemName: "arrow.up.forward.app.fill")
                    .font(.system(size: 10.5))
                Text(L10n.t("跳转对话", "Jump"))
                    .font(.system(size: 11.5, weight: .semibold))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8.5)
            .background(
                ZStack {
                    Capsule()
                        .fill(Color(red: 0.08, green: 0.10, blue: 0.16).opacity(0.95))
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color(red: 0.24, green: 0.78, blue: 0.98).opacity(0.28),
                                    Color(red: 0.28, green: 0.52, blue: 0.98).opacity(0.24)
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                }
            )
            .foregroundStyle(Color(red: 0.62, green: 0.92, blue: 1.0))
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .stroke(Color(red: 0.36, green: 0.84, blue: 0.99).opacity(0.55), lineWidth: 1.0)
            )
            .shadow(color: .black.opacity(0.50), radius: 10, y: 4)
        }
        .buttonStyle(.plain)
        .help(L10n.t("切换到对应工具并恢复该对话", "Jump to this session"))
    }

    private func floatingCheckInButton(target: (WorkerItem, ConversationItem, String)) -> some View {
        let isAskingThisWorker = (flashLite.activeCheckInWorkerId == target.0.id)

        return Button {
            onInquireWorker(target.0, target.1, target.2)
        } label: {
            HStack(spacing: 5) {
                if isAskingThisWorker {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.76)
                } else {
                    Image(systemName: "bubble.left.and.bubble.right.fill")
                        .font(.system(size: 10.5))
                }
                Text(isAskingThisWorker ? L10n.t("询问中…", "Asking…") : L10n.t("秘书询问", "Check In"))
                    .font(.system(size: 11.5, weight: .semibold))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8.5)
            .background(
                ZStack {
                    Capsule()
                        .fill(Color(red: 0.08, green: 0.10, blue: 0.16).opacity(0.95))
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color(red: 0.98, green: 0.74, blue: 0.28).opacity(0.30),
                                    Color(red: 0.56, green: 0.42, blue: 0.98).opacity(0.28)
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                }
            )
            .foregroundStyle(Color(red: 0.99, green: 0.88, blue: 0.56))
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .stroke(Color(red: 0.99, green: 0.80, blue: 0.36).opacity(0.55), lineWidth: 1.0)
            )
            .shadow(color: .black.opacity(0.50), radius: 10, y: 4)
        }
        .buttonStyle(.plain)
        .disabled(isAskingThisWorker)
        .help(L10n.t("派 AI 秘书走过去问 TA 当前在忙什么", "Send AI Secretary to ask for a live status check"))
    }

    private func detailBlock<Content: View>(
        title: String,
        trailing: String? = nil,
        tint: Color,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(title)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(tint)
                Spacer()
                if let trailing {
                    Text(trailing)
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.45))
                }
            }
            content()
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color.white.opacity(0.05))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .stroke(Color.white.opacity(0.08), lineWidth: 0.8)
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
        .padding(.horizontal, 7.5)
        .padding(.vertical, 5)
        .background(Color.white.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func pill(_ text: String, bg: Color, fg: Color) -> some View {
        Text(text)
            .font(.system(size: 9.5, weight: .medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(bg)
            .foregroundStyle(fg)
            .clipShape(Capsule())
    }

    private func iconPill(icon: String, text: String, bg: Color, fg: Color, iconSize: CGFloat) -> some View {
        HStack(spacing: 3.5) {
            Image(systemName: icon)
                .font(.system(size: iconSize, weight: .bold))
            Text(text)
                .font(.system(size: 9.5, weight: .medium))
                .lineLimit(1)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2.5)
        .background(bg)
        .foregroundStyle(fg)
        .clipShape(Capsule())
    }
}

private struct CheckInRevealBlock: View {
    let isAsking: Bool
    let report: WorkerCheckInReport?

    var body: some View {
        let warmGold = Color(red: 0.99, green: 0.80, blue: 0.36)
        let skyTint = Color(red: 0.46, green: 0.88, blue: 1.0)
        let accent = isAsking ? skyTint : warmGold

        VStack(alignment: .leading, spacing: 5.5) {
            HStack(spacing: 5) {
                if isAsking {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.72)
                    Text(L10n.t("✦ 秘书正在前往询问…", "✦ Secretary walking over…"))
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(accent)
                } else {
                    Text(L10n.t("✦ 秘书刚问回来", "✦ Just checked in"))
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(accent)
                }
                Spacer()
                if !isAsking, let report {
                    Text(Formatters.relativeTime(from: report.updatedEpoch))
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.45))
                }
            }

            if isAsking {
                Text(L10n.t("双方正在碰头，马上带回实时分工与进展…", "Checking in now, fetching live task & progress…"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.78))
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            } else if let report {
                VStack(alignment: .leading, spacing: 4) {
                    Text("“\(report.bubbleReply)”")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.96))
                        .fixedSize(horizontal: false, vertical: true)
                    if !report.roleSummary.isEmpty {
                        Text(L10n.t("分工：\(report.roleSummary)", "Role: \(report.roleSummary)"))
                            .font(.system(size: 10.5))
                            .foregroundStyle(.white.opacity(0.84))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !report.progressDetail.isEmpty {
                        Text(L10n.t("进展：\(report.progressDetail)", "Progress: \(report.progressDetail)"))
                            .font(.system(size: 10.5))
                            .lineSpacing(1.5)
                            .foregroundStyle(.white.opacity(0.80))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .id(report.updatedEpoch)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(accent.opacity(isAsking ? 0.08 : 0.07))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .stroke(accent.opacity(0.28), lineWidth: 0.85)
                )
        )
        .clipped()
        .animation(.spring(response: 0.42, dampingFraction: 0.82), value: isAsking)
        .animation(.spring(response: 0.42, dampingFraction: 0.82), value: report?.updatedEpoch ?? 0)
    }
}
