import AgentIslandCore
import SwiftUI

struct AgentHQPixelView: View {
    @ObservedObject var store: StateStore
    var isInStandaloneWindow: Bool = false
    @StateObject private var sceneController = PixelOfficeController()
    @State private var showLegendPopover = false

    private var isOwnContainerVisible: Bool {
        store.officeModeEnabled && (isInStandaloneWindow ? store.isOfficeWindowOpen : store.isExpanded)
    }

    var body: some View {
        let selectedProj = store.selectedProject
        let summary = store.snapshot?.summary

        VStack(alignment: .leading, spacing: 10) {
            // Unified Executive Header Bar
            HStack(spacing: 6) {
                if let proj = selectedProj {
                    Button {
                        store.selectProject(nil)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 10.5, weight: .semibold))
                            Text(L10n.t("全部房间", "All Rooms"))
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.white.opacity(0.12))
                        .foregroundStyle(.white)
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)

                    Text(store.buildingName)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.46))

                    Text("·")
                        .foregroundStyle(.white.opacity(0.35))

                    Text(proj.name)
                        .font(.system(size: 15.5, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    if !proj.workspacePath.isEmpty {
                        Text(WorkspaceNormalizer.shortenHome(proj.workspacePath))
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.42))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }

                    Spacer(minLength: 4)

                    HStack(spacing: 6) {
                        if proj.runningCount > 0 {
                            interactiveTagPill(.running, text: L10n.t("\(proj.runningCount) 运行中", "\(proj.runningCount) Running"), color: Color(red: 0.30, green: 0.90, blue: 0.62), bg: Color.green.opacity(0.16))
                        }
                        if proj.unreadCount > 0 {
                            interactiveTagPill(.unread, text: L10n.t("\(proj.unreadCount) 有未读", "\(proj.unreadCount) Unread"), color: Color(red: 0.28, green: 0.78, blue: 0.98), bg: Color(red: 0.28, green: 0.78, blue: 0.98).opacity(0.18))
                        }
                        let projNeedsInput = proj.conversations.filter { $0.isWaitingInput }.count
                        if projNeedsInput > 0 {
                            interactiveTagPill(.needsInput, text: L10n.t("✋ \(projNeedsInput) 待回复", "✋ \(projNeedsInput) Reply"), color: Color(red: 0.98, green: 0.42, blue: 0.38), bg: Color.red.opacity(0.18))
                        }
                        let projHighCtx = proj.conversations.filter {
                            guard let t = $0.telemetry, !t.compacted else { return false }
                            return t.alertLevel == "warn" || t.alertLevel == "danger"
                        }.count
                        if projHighCtx > 0 {
                            interactiveTagPill(.highContext, text: L10n.t("⚠ \(projHighCtx) 容量偏高", "⚠ \(projHighCtx) High"), color: Color(red: 0.98, green: 0.62, blue: 0.18), bg: Color.orange.opacity(0.18))
                        }
                        let projBg = proj.conversations.filter {
                            !$0.isRunning && !$0.isWaitingInput && ($0.workers.contains { $0.status == "waiting" } || ($0.telemetry?.activeBgCount ?? 0) > 0)
                        }.count
                        if projBg > 0 {
                            interactiveTagPill(.background, text: L10n.t("⚙ \(projBg) 后台", "⚙ \(projBg) BG"), color: .cyan, bg: Color.cyan.opacity(0.15))
                        }
                        let projCodex = proj.conversations.filter { $0.workers.contains(where: { $0.callingCodex }) || ($0.telemetry?.codexActive == true) }.count
                        if projCodex > 0 {
                            interactiveTagPill(.codex, text: "✦ \(projCodex) Codex", color: Color(red: 0.72, green: 0.62, blue: 1.0), bg: Color.purple.opacity(0.18))
                        }
                        if proj.conversations.count > 4 {
                            Button {
                                store.pinTarget(.projectOverflow(project: proj))
                            } label: {
                                HStack(spacing: 3.5) {
                                    Image(systemName: "list.bullet")
                                        .font(.system(size: 9.5, weight: .semibold))
                                    Text(L10n.t("全部 \(proj.conversations.count) 个对话", "All \(proj.conversations.count) sessions"))
                                        .font(.system(size: 10.5, weight: .semibold))
                                }
                                .padding(.horizontal, 8.5)
                                .padding(.vertical, 3.5)
                                .background(Color.cyan.opacity(0.16))
                                .foregroundStyle(Color(red: 0.56, green: 0.88, blue: 0.99))
                                .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                } else {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(summary.map { Formatters.alertColor($0.maxAlertLevel) } ?? .green)
                            .frame(width: 8, height: 8)
                            .shadow(color: (summary.map { Formatters.alertColor($0.maxAlertLevel) } ?? .green).opacity(0.65), radius: 5)

                        Text(store.buildingName)
                            .font(.system(size: 14.5, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)

                        Text(L10n.t("像素办公室", "Pixel Office"))
                            .font(.system(size: 9.5, weight: .semibold))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.cyan.opacity(0.15))
                            .foregroundStyle(Color(red: 0.54, green: 0.86, blue: 0.98))
                            .clipShape(Capsule())
                    }
                    .fixedSize(horizontal: true, vertical: false)

                    if let s = summary {
                        HStack(spacing: 4) {
                            metricBadge(L10n.t("\(s.totalProjects) 部门", "\(s.totalProjects) Depts"), color: .white.opacity(0.80), bg: .white.opacity(0.08))
                            interactiveTagPill(.running, text: L10n.t("\(s.totalRunning) 运行中", "\(s.totalRunning) Running"), color: Color(red: 0.30, green: 0.90, blue: 0.62), bg: Color.green.opacity(0.16))
                            if s.totalUnread > 0 {
                                interactiveTagPill(.unread, text: L10n.t("\(s.totalUnread) 有未读", "\(s.totalUnread) Unread"), color: Color(red: 0.28, green: 0.78, blue: 0.98), bg: Color(red: 0.28, green: 0.78, blue: 0.98).opacity(0.18))
                            }
                            if s.needsInputCount > 0 {
                                interactiveTagPill(.needsInput, text: L10n.t("✋ \(s.needsInputCount) 待回复", "✋ \(s.needsInputCount) Reply"), color: Color(red: 0.98, green: 0.42, blue: 0.38), bg: Color.red.opacity(0.18))
                            }
                            if s.contextDangerCount + s.contextWarnCount > 0 {
                                interactiveTagPill(.highContext, text: L10n.t("⚠ \(s.contextDangerCount + s.contextWarnCount) 容量偏高", "⚠ \(s.contextDangerCount + s.contextWarnCount) High"), color: Color(red: 0.98, green: 0.62, blue: 0.18), bg: Color.orange.opacity(0.18))
                            }
                            if s.totalActiveBgTasks > 0 {
                                interactiveTagPill(.background, text: L10n.t("⚙ \(s.totalActiveBgTasks) 后台", "⚙ \(s.totalActiveBgTasks) BG"), color: .cyan, bg: Color.cyan.opacity(0.15))
                            }
                            if let q = store.snapshot?.quota {
                                HeaderQuotaPill(quota: q)
                            }
                        }
                        .fixedSize(horizontal: true, vertical: false)
                    }

                    Spacer(minLength: 4)

                    HStack(spacing: 2) {
                        Button {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                store.harnessFilter = nil
                            }
                        } label: {
                            Text(L10n.t("全部", "All"))
                                .font(.system(size: 10, weight: .medium))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .padding(.horizontal, 6.5)
                                .padding(.vertical, 3)
                                .background(store.harnessFilter == nil ? Color.white.opacity(0.18) : Color.clear)
                                .foregroundStyle(store.harnessFilter == nil ? .white : .white.opacity(0.55))
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)

                        ForEach(store.activeHarnessKinds) { kind in
                            let selected = store.harnessFilter == kind
                            Button {
                                withAnimation(.easeInOut(duration: 0.15)) {
                                    store.harnessFilter = selected ? nil : kind
                                }
                            } label: {
                                Text(kind.shortCode)
                                    .font(.system(size: 9.5, weight: .bold, design: .rounded))
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                                    .padding(.horizontal, 5.5)
                                    .padding(.vertical, 3)
                                    .background(selected ? kind.accentColor.opacity(0.28) : Color.clear)
                                    .foregroundStyle(selected ? kind.accentColor : .white.opacity(0.52))
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .help(L10n.t("筛选 \(kind.displayName)", "Filter \(kind.displayName)"))
                        }
                    }
                    .padding(2)
                    .background(Color.white.opacity(0.06))
                    .clipShape(Capsule())
                    .fixedSize(horizontal: true, vertical: false)

                    HStack(spacing: 2) {
                        ForEach(ProjectFilterMode.allCases, id: \.self) { mode in
                            let label = (mode == .all) ? L10n.t("全部", "All") : L10n.t("活跃", "Active")
                            Button {
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    store.filterMode = mode
                                }
                            } label: {
                                Text(label)
                                    .font(.system(size: 10.5, weight: .medium))
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(store.filterMode == mode ? Color.white.opacity(0.18) : Color.clear)
                                    .foregroundStyle(store.filterMode == mode ? .white : .white.opacity(0.55))
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(2)
                    .background(Color.white.opacity(0.06))
                    .clipShape(Capsule())
                    .fixedSize(horizontal: true, vertical: false)
                }

                Button {
                    NotificationCenter.default.post(name: .agentIslandOpenSettings, object: nil)
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.72))
                        .frame(width: 24, height: 24)
                        .background(Color.white.opacity(0.08))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .help(L10n.t("设置 (⌘,)", "Settings (⌘,)"))

                Button {
                    showLegendPopover.toggle()
                } label: {
                    Image(systemName: "questionmark")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.70))
                        .frame(width: 24, height: 24)
                        .background(Color.white.opacity(0.08))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .help(L10n.t("图例与操作说明", "Legend & Controls"))
                .popover(isPresented: $showLegendPopover, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(L10n.t("状态图例与手势", "Status Legend & Gestures"))
                            .font(.system(size: 12, weight: .bold))
                        Text(L10n.t(
                            "⌨ 运行中 · 📘 小蓝牌+蓝光环：有未读 · 📕 小红牌+红光环：待回复\n⚙ 青色齿轮：后台等待 · 🔥 橙色火焰：容量偏高 · 💤 空闲\n来源角标：AGY / CDX / CC / CUR / WB · 全员空闲自动关灯",
                            "⌨ Running · 📘 Blue badge: Unread · 📕 Red badge: Reply\n⚙ Cyan gear: BG Waiting · 🔥 Orange flame: High Context · 💤 Idle\nBadges: AGY / CDX / CC / CUR / WB · Empty rooms dim automatically"
                        ))
                            .font(.system(size: 11))
                            .lineSpacing(3)
                        Divider()
                        Text(L10n.t(
                            "• 悬停顶部状态标签：高亮对应员工 · 单击锁定 · 再点/Esc 解除\n• 悬停员工 / 工位 / 茶水间主机：右侧即时看详情\n• 单击员工 / 工位 / 主机：固定右侧面板 · 右侧浮钮：跳转对话 / 秘书询问\n• 点击部门：进入部门 · 两指右滑：返回 / 收起",
                            "• Hover top status pills to highlight · click to lock · click again/Esc to clear\n• Hover workers, desks, or lounge rig to preview details\n• Click to pin inspector · use floating buttons to jump or check in\n• Click a room to zoom in · two-finger swipe right to go back"
                        ))
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineSpacing(2)
                    }
                    .padding(12)
                    .frame(width: 330)
                }

                Button {
                    store.forceRefresh()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.68))
                        .padding(6)
                        .background(Color.white.opacity(0.08))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .help(L10n.t("立即刷新", "Refresh now"))

                Button {
                    if isInStandaloneWindow {
                        NotificationCenter.default.post(name: .agentIslandCloseOfficeWindow, object: nil)
                    } else {
                        store.collapse()
                    }
                } label: {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.78))
                        .padding(6)
                        .background(Color.white.opacity(0.10))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .help(L10n.t("收起 (Esc)", "Collapse (Esc)"))
            }

            if let err = store.lastError {
                Text(L10n.t("数据引擎提示：\(err)", "Engine notice: \(err)"))
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.orange.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            // Split Workspace: Left 3/4 100% Pure Pixel Office + Right 1/4 Dynamic Secretary / Inspector
            HStack(spacing: 12) {
                ZStack(alignment: .top) {
                    PixelOfficeCanvasView(controller: sceneController, store: store, isActive: isOwnContainerVisible)

                    if let toast = store.toastMessage {
                        Text(toast)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Color(red: 0.12, green: 0.16, blue: 0.24).opacity(0.95))
                            .clipShape(Capsule())
                            .overlay(Capsule().stroke(Color.cyan.opacity(0.45), lineWidth: 1))
                            .shadow(color: .black.opacity(0.4), radius: 8, y: 3)
                            .padding(.top, 10)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }

                    #if DEBUG || DEV_ASSET_TOOLS
                    if store.showSettingsOverlay {
                        SettingsPopoverView(store: store)
                            .background(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .fill(Color(red: 0.09, green: 0.11, blue: 0.16).opacity(0.97))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .stroke(Color.white.opacity(0.18), lineWidth: 1)
                            )
                            .shadow(color: .black.opacity(0.55), radius: 20, y: 8)
                            .padding(.top, 18)
                            .padding(.trailing, 18)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                            .accessibilityIdentifier("demo_settings_overlay")
                    }
                    #endif
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(Color.white.opacity(0.12), lineWidth: 1)
                )

                Group {
                    if let target = store.inspectorTarget, (store.pinnedInspector || !store.isSecretaryChatOpen) {
                        SidebarInspectorView(
                            target: target,
                            isPinned: store.pinnedInspector,
                            flashLite: store.flashLite,
                            onUnpin: { store.unpinInspector() },
                            onInquireWorker: { worker, conv, projName in
                                sceneController.dispatchSecretaryCheckIn(workerId: worker.id)
                                if store.isDemoMode {
                                    let reply = L10n.t("auth-fix 单元测试已通过，要不要顺手提交改动？", "auth-fix unit tests passed — ready to commit?")
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.45) {
                                        sceneController.deliverSecretaryCheckInReply(workerId: worker.id, bubbleText: reply)
                                    }
                                }
                                store.flashLite.inquireWorker(worker: worker, conversation: conv, projectName: projName)
                            },
                            onJumpToConversation: { worker, conv, projName in
                                store.jumpToConversation(
                                    conversationTitle: conv.title,
                                    projectName: projName,
                                    swarmMemberRole: worker.isMain ? nil : worker.role,
                                    conversationId: conv.id
                                )
                            },
                            onRefreshDesktop: { store.forceRefresh(refreshQuotas: false) }
                        )
                    } else {
                        SecretarySidebarView(
                            snapshot: store.snapshot,
                            isActive: isOwnContainerVisible,
                            selectedProjectId: store.selectedProjectId,
                            onFocusProject: { pid in store.selectProject(pid) },
                            onOpenConversation: { cid in store.jumpToConversation(conversationTitle: "", projectName: "", conversationId: cid) },
                            onCopyCompactAndOpen: { cid in store.copyCompactAndOpen(conversationId: cid) },
                            onOpenApp: { store.openActiveWorkspace() },
                            flashLite: store.flashLite,
                            onQuickReply: { cid, draft in store.copyReplyDraftAndOpen(conversationId: cid, draft: draft) },
                            isChatOpen: $store.isSecretaryChatOpen,
                            chatInput: $store.secretaryChatDraft
                        )
                    }
                }
                .animation(.easeOut(duration: 0.14), value: store.inspectorTarget != nil)
                .onHover { hovering in
                    store.setHoveringSidebar(hovering)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear {
            store.activeSceneController = sceneController
            sceneController.setActive(isOwnContainerVisible)
        }
        .onChange(of: store.snapshot) { _, _ in
            sceneController.reconcile(
                projects: store.filteredProjects,
                allProjects: store.snapshot?.projects,
                desktop: store.snapshot?.desktop
            )
        }
        .onChange(of: store.filterMode) { _, _ in
            sceneController.reconcile(
                projects: store.filteredProjects,
                allProjects: store.snapshot?.projects,
                desktop: store.snapshot?.desktop
            )
        }
        .onChange(of: store.harnessFilter) { _, _ in
            sceneController.reconcile(
                projects: store.filteredProjects,
                allProjects: store.snapshot?.projects,
                desktop: store.snapshot?.desktop
            )
        }
        .onChange(of: store.selectedProjectId) { _, newId in
            sceneController.flyCamera(toProjectId: newId, animated: true)
        }
        .onChange(of: store.isExpanded) { _, _ in
            syncOwnSceneVisibility()
        }
        .onChange(of: store.isOfficeWindowOpen) { _, _ in
            syncOwnSceneVisibility()
        }
        .onChange(of: store.flashLite.theaterBubbles) { _, bubbles in
            sceneController.updateTheaterBubbles(bubbles)
        }
        .onChange(of: store.flashLite.latestCheckInReplyEvent) { _, evt in
            guard let evt else { return }
            sceneController.deliverSecretaryCheckInReply(workerId: evt.workerId, bubbleText: evt.bubbleText)
        }
    }

    private func syncOwnSceneVisibility() {
        let active = isOwnContainerVisible
        if active {
            store.activeSceneController = sceneController
        }
        sceneController.setActive(active)
        if active {
            sceneController.updateTheaterBubbles(store.flashLite.theaterBubbles)
        } else {
            if !store.isAnyOfficeVisible {
                store.flashLite.cancelActiveCheckIn()
            }
            sceneController.endSecretaryCheckIn(immediate: true)
        }
    }

    private func metricBadge(_ text: String, color: Color, bg: Color) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 6.5)
            .padding(.vertical, 3)
            .background(bg)
            .foregroundStyle(color)
            .clipShape(Capsule())
    }

    @ViewBuilder
    private func interactiveTagPill(_ tag: HeaderHighlightTag, text: String, color: Color, bg: Color) -> some View {
        let isLocked = store.lockedHeaderTag == tag
        let isHovered = store.hoveredHeaderTag == tag
        let isActive = store.activeHeaderTag == tag

        Button {
            store.toggleLockHeaderTag(tag)
        } label: {
            HStack(spacing: 3.5) {
                if isLocked {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 8, weight: .bold))
                }
                Text(text)
                    .font(.system(size: 10.5, weight: isActive ? .semibold : .medium, design: .monospaced))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.horizontal, 6.5)
            .padding(.vertical, 3)
            .background(isActive ? color.opacity(0.24) : bg)
            .foregroundStyle(isActive ? .white : color)
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .stroke(
                        isLocked ? color : (isHovered ? color.opacity(0.65) : .clear),
                        lineWidth: isLocked ? 1.4 : 1.0
                    )
            )
            .shadow(color: isLocked ? color.opacity(0.45) : .clear, radius: 5)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            store.setHoverHeaderTag(hovering ? tag : nil)
        }
        .help(isLocked ? L10n.t("点击解除锁定高亮", "Click to clear highlight lock") : L10n.t("悬停高亮对应员工 · 单击锁定", "Hover to highlight · click to lock"))
    }
}

private struct HeaderQuotaPill: View {
    let quota: QuotaSummary

    var body: some View {
        let slots = quota.slots.sorted { ($0.remainingPct != nil ? 0 : 1) < ($1.remainingPct != nil ? 0 : 1) }
        let tip = slots.map { slot -> String in
            let pct = slot.remainingPct.map { L10n.t(String(format: "剩余 %.1f%%", $0), String(format: "%.1f%% left", $0)) } ?? (slot.resetLabel ?? L10n.t("暂无本地额度", "No local quota"))
            return "\(slot.harness.displayName): \(pct)"
        }.joined(separator: "\n")

        HStack(spacing: 5) {
            ForEach(slots) { slot in
                HeaderRingBadge(
                    letter: slot.harness.ringLetter,
                    pct: slot.remainingPct,
                    normalColor: slot.harness.accentColor
                )
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Color.white.opacity(0.07))
        .clipShape(Capsule())
        .help(tip.isEmpty ? L10n.t("暂无额度数据", "No quota data") : tip)
    }
}

private struct HeaderRingBadge: View {
    let letter: String
    let pct: Double?
    let normalColor: Color

    var body: some View {
        let ringColor: Color = {
            guard let pct else { return Color.white.opacity(0.32) }
            if pct < 15 { return Color(red: 0.96, green: 0.36, blue: 0.36) }
            if pct < 40 { return Color(red: 0.98, green: 0.76, blue: 0.28) }
            return normalColor
        }()

        ZStack {
            if let pct {
                Circle()
                    .stroke(Color.white.opacity(0.16), lineWidth: 2.0)
                    .frame(width: 13, height: 13)
                Circle()
                    .trim(from: 0, to: CGFloat(max(0, min(100, pct))) / 100.0)
                    .stroke(ringColor, style: StrokeStyle(lineWidth: 2.0, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: 13, height: 13)
            } else {
                Circle()
                    .stroke(Color.white.opacity(0.26), style: StrokeStyle(lineWidth: 1.8, dash: [2.2, 2.0]))
                    .frame(width: 13, height: 13)
            }
            Text(letter)
                .font(.system(size: 6, weight: .bold, design: .rounded))
                .foregroundStyle(pct != nil ? .white : .white.opacity(0.55))
        }
    }
}
