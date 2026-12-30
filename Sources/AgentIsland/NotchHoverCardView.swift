import AgentIslandCore
import SwiftUI

/// Tier-2 NotchNook-style quick card shown on hover or click below the Mac notch pill.
/// Surfaces the REAL Pixel Office toggle switch, top 3 attention items, all enabled tool
/// quota slots (never dropping the 5th tool), and optional Pro spend-cap summary.
struct NotchHoverCardView: View {
    @ObservedObject var store: StateStore
    let onOpenOfficeWindow: () -> Void
    let onOpenSettings: () -> Void
    let onJumpConversation: (ConversationItem, String) -> Void

    private var urgentItems: [(proj: ProjectItem, conv: ConversationItem)] {
        var list: [(ProjectItem, ConversationItem)] = []
        for p in store.snapshot?.projects ?? [] {
            for c in p.conversations where c.isWaitingInput || c.isUnread {
                list.append((p, c))
            }
        }
        list.sort { a, b in
            if a.1.isWaitingInput != b.1.isWaitingInput { return a.1.isWaitingInput }
            return a.1.updatedEpoch > b.1.updatedEpoch
        }
        return Array(list.prefix(3))
    }

    var body: some View {
        let slots = (store.snapshot?.quota?.slots ?? []).sorted {
            ($0.remainingPct != nil ? 0 : 1) < ($1.remainingPct != nil ? 0 : 1)
        }

        VStack(alignment: .leading, spacing: 10) {
            // Top bar: App title + REAL Pixel Office switch + Open Window + Gear
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(store.officeModeEnabled ? Color(red: 0.22, green: 0.80, blue: 0.50) : Color(red: 0.32, green: 0.86, blue: 0.72))
                        .frame(width: 7, height: 7)
                    Text(AppConstants.displayName)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.92))
                }
                Spacer(minLength: 4)
                Toggle(isOn: Binding(
                    get: { store.officeModeEnabled },
                    set: { enabled in
                        store.officeModeEnabled = enabled
                        if enabled {
                            onOpenOfficeWindow()
                        }
                    }
                )) {
                    Text(L10n.t("像素办公室", "Pixel Office"))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.84))
                }
                .toggleStyle(.switch)
                .controlSize(.mini)
                .fixedSize()

                Button {
                    onOpenSettings()
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.76))
                        .frame(width: 24, height: 24)
                        .background(Color.white.opacity(0.08))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .help(L10n.t("设置 (⌘,)", "Settings (⌘,)"))
            }

            Divider().background(Color.white.opacity(0.10))

            // Urgent attention items (only when Office Mode is ON and items exist)
            if store.officeModeEnabled {
                if urgentItems.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(Color(red: 0.22, green: 0.80, blue: 0.50))
                        Text(L10n.t("暂无待处理会话", "All clear — nothing waiting"))
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.68))
                        Spacer()
                        Button(L10n.t("打开办公室", "Open Office")) {
                            onOpenOfficeWindow()
                        }
                        .font(.system(size: 10.5, weight: .semibold))
                        .buttonStyle(.plain)
                        .foregroundStyle(Color(red: 0.42, green: 0.78, blue: 1.0))
                    }
                    .padding(.vertical, 2)
                } else {
                    VStack(spacing: 5) {
                        ForEach(urgentItems, id: \.conv.id) { item in
                            HStack(spacing: 7) {
                                Image(systemName: item.conv.isWaitingInput ? "hand.raised.fill" : "bell.fill")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(item.conv.isWaitingInput ? Color(red: 0.98, green: 0.45, blue: 0.38) : Color(red: 0.32, green: 0.78, blue: 0.98))
                                    .frame(width: 12)
                                Text(item.conv.source.shortCode)
                                    .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 1)
                                    .background(item.conv.source.accentColor.opacity(0.22))
                                    .foregroundStyle(item.conv.source.accentColor)
                                    .clipShape(RoundedRectangle(cornerRadius: 3))
                                Text(item.conv.title)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.90))
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                Button(L10n.t("跳回", "Open")) {
                                    onJumpConversation(item.conv, item.proj.name)
                                }
                                .font(.system(size: 10, weight: .semibold))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(Color.white.opacity(0.12))
                                .foregroundStyle(.white)
                                .clipShape(Capsule())
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(item.conv.isWaitingInput ? Color(red: 0.98, green: 0.40, blue: 0.35).opacity(0.12) : Color.white.opacity(0.05))
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                    }
                    HStack {
                        Spacer()
                        Button(L10n.t("打开像素办公室 ↗", "Open Pixel Office ↗")) {
                            onOpenOfficeWindow()
                        }
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.82))
                        .buttonStyle(.plain)
                    }
                }
            } else {
                HStack(spacing: 6) {
                    Image(systemName: "leaf.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color(red: 0.32, green: 0.86, blue: 0.72))
                    Text(L10n.t("纯额度模式 · 已暂停动画与会话扫描", "Quota-only mode · animation & session scans paused"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.white.opacity(0.68))
                }
            }

            // All enabled tool quota slots (supports 1..5 cleanly — never drops Cursor!)
            if !slots.isEmpty {
                let cols = [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)]
                LazyVGrid(columns: cols, spacing: 6) {
                    ForEach(slots) { slot in
                        HStack(spacing: 7) {
                            HoverRing(
                                letter: slot.harness.ringLetter,
                                pct: slot.remainingPct,
                                color: slot.harness.accentColor
                            )
                            VStack(alignment: .leading, spacing: 0) {
                                Text(slot.harness.displayName)
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.84))
                                    .lineLimit(1)
                                HStack(spacing: 4) {
                                    Text(slot.remainingPct.map { "\(Int(round($0)))%" } ?? "--")
                                        .font(.system(size: 11.5, weight: .bold, design: .rounded))
                                        .monospacedDigit()
                                        .foregroundStyle(slot.remainingPct != nil ? slot.harness.accentColor : .white.opacity(0.45))
                                    if let lbl = slot.resetLabel, !lbl.isEmpty {
                                        Text(lbl)
                                            .font(.system(size: 8.5))
                                            .foregroundStyle(slot.source == "stale" ? Color(red: 0.98, green: 0.74, blue: 0.28).opacity(0.88) : .white.opacity(0.56))
                                            .lineLimit(1)
                                    }
                                }
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 5)
                        .background(Color.white.opacity(0.06))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                }
            }

            // Optional Pro spend cap strip (only when Pro unlocked)
            if let cost = store.costOverview {
                HStack(spacing: 8) {
                    let levelColor: Color = {
                        switch maxAlert(cost.dailyAlertLevel, cost.weeklyAlertLevel) {
                        case .exceeded: return Color(red: 0.98, green: 0.36, blue: 0.36)
                        case .warn: return Color(red: 0.98, green: 0.76, blue: 0.28)
                        case .ok: return Color(red: 0.32, green: 0.86, blue: 0.72)
                        }
                    }()
                    Circle().fill(levelColor).frame(width: 6, height: 6)
                    Text(String(format: L10n.t("今日估算 $%.2f · 近 7 日 $%.2f", "Today ~$%.2f · 7d ~$%.2f"), cost.todayTotalUsd, cost.weekTotalUsd))
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.82))
                    Spacer()
                    if let dCap = cost.dailyCapUsd {
                        Text(String(format: L10n.t("上限 $%.0f", "Cap $%.0f"), dCap))
                            .font(.system(size: 9.5))
                            .foregroundStyle(levelColor)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Color.white.opacity(0.05))
                .clipShape(RoundedRectangle(cornerRadius: 7))
            }
        }
        .padding(12)
        .frame(width: 368)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(red: 0.04, green: 0.048, blue: 0.068).opacity(0.96))
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.ultraThinMaterial))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Color.white.opacity(0.16), lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.55), radius: 22, y: 10)
        )
        .preferredColorScheme(.dark)
    }

    private func maxAlert(_ a: SpendAlertLevel, _ b: SpendAlertLevel) -> SpendAlertLevel {
        if a == .exceeded || b == .exceeded { return .exceeded }
        if a == .warn || b == .warn { return .warn }
        return .ok
    }
}

private struct HoverRing: View {
    let letter: String
    let pct: Double?
    let color: Color

    var body: some View {
        ZStack {
            if let pct {
                Circle()
                    .stroke(Color.white.opacity(0.18), lineWidth: 2.2)
                    .frame(width: 22, height: 22)
                Circle()
                    .trim(from: 0, to: CGFloat(max(0, min(100, pct))) / 100.0)
                    .stroke(pct < 15 ? Color(red: 0.96, green: 0.36, blue: 0.36) : color, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: 22, height: 22)
            } else {
                Circle()
                    .stroke(Color.white.opacity(0.24), style: StrokeStyle(lineWidth: 2.0, dash: [2.5, 2.2]))
                    .frame(width: 22, height: 22)
            }
            Text(letter)
                .font(.system(size: 8.5, weight: .bold, design: .rounded))
                .foregroundStyle(pct != nil ? .white : .white.opacity(0.48))
        }
    }
}
