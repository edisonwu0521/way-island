import ActivityKit
import SwiftUI
import WidgetKit

@available(macOS 27.3, *)
@main
struct AgentIslandWidgetBundle: WidgetBundle {
    var body: some Widget {
        AgentIslandLiveActivity()
    }
}

@available(macOS 27.3, *)
struct AgentIslandLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: AgentIslandAttributes.self) { context in
            let s = context.state
            let en = s.isEnglish
            let officeOn = s.officeModeEnabled
            let isUrgentInput = officeOn && s.needsInputCount > 0
            let urgentTitle = s.needsInputTitle.isEmpty ? (en ? "Waiting for your reply" : "有对话等待你的回复") : s.needsInputTitle
            let urgentReason = s.needsInputReason.isEmpty ? (en ? "Needs confirmation" : "等待你确认或回复") : s.needsInputReason
            let minPct = minValidPct(slots: s.quotaSlots)

            HStack(spacing: 12) {
                Circle()
                    .fill(
                        !officeOn
                            ? quotaAccentColor(minPct)
                            : (isUrgentInput ? Color(red: 0.98, green: 0.42, blue: 0.38) : statusDotColor(running: s.totalRunning))
                    )
                    .frame(width: 9, height: 9)

                VStack(alignment: .leading, spacing: 3) {
                    if !officeOn {
                        HStack(spacing: 7) {
                            Text(en ? "Usage" : "剩余用量")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(.white)
                            ForEach(s.quotaSlots.prefix(4)) { slot in
                                CompactQuotaRingView(
                                    letter: slot.letter,
                                    pct: slot.remainingPct,
                                    normalColor: colorForSlot(slot.colorKey),
                                    diameter: s.quotaSlots.count >= 3 ? 13.5 : 15
                                )
                                Text(slot.remainingPct >= 0 ? "\(slot.remainingPct)%" : "--")
                                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(slot.remainingPct >= 0 ? colorForSlot(slot.colorKey) : .white.opacity(0.45))
                            }
                            if s.quotaSlots.count > 4 {
                                Text("+\(s.quotaSlots.count - 4)")
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .foregroundStyle(.white.opacity(0.68))
                            }
                        }
                    } else if isUrgentInput {
                        HStack(spacing: 6) {
                            Text(en ? "Reply · \(s.needsInputCount)" : "待回复 · \(s.needsInputCount)")
                                .font(.system(size: 10, weight: .bold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(Color.red.opacity(0.24))
                                .foregroundStyle(Color(red: 0.98, green: 0.45, blue: 0.38))
                                .clipShape(Capsule())
                            if !s.needsInputProject.isEmpty {
                                Text(s.needsInputProject)
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                            }
                        }
                        Text("「\(urgentTitle)」\(urgentReason)")
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.85))
                            .lineLimit(1)
                    } else {
                        HStack(spacing: 6) {
                            Text(context.attributes.workspaceName)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(.white)
                            tagCountPill(en ? "Run \(s.totalRunning)" : "运行 \(s.totalRunning)", color: Color(red: 0.30, green: 0.90, blue: 0.62))
                            tagCountPill(en ? "BG \(s.bgTaskCount)" : "后台 \(s.bgTaskCount)", color: s.bgTaskCount > 0 ? Color(red: 0.30, green: 0.86, blue: 0.98) : .white.opacity(0.55))
                            tagCountPill(en ? "Unread \(s.totalUnread)" : "未读 \(s.totalUnread)", color: s.totalUnread > 0 ? Color(red: 0.28, green: 0.78, blue: 0.98) : .white.opacity(0.55))
                            tagCountPill(en ? "High \(s.highContextCount)" : "偏高 \(s.highContextCount)", color: s.highContextCount > 0 ? Color(red: 0.98, green: 0.62, blue: 0.18) : .white.opacity(0.55))
                        }
                    }
                }

                Spacer()

                if !officeOn {
                    OfficeModeSwitchLink(isOn: false, isEnglish: en)
                } else if !isUrgentInput {
                    HStack(spacing: s.quotaSlots.count >= 3 ? 3.5 : 6) {
                        ForEach(s.quotaSlots.prefix(4)) { slot in
                            CompactQuotaRingView(
                                letter: slot.letter,
                                pct: slot.remainingPct,
                                normalColor: colorForSlot(slot.colorKey),
                                diameter: s.quotaSlots.count >= 3 ? 13 : 15
                            )
                        }
                        if s.quotaSlots.count > 4 {
                            Text("+\(s.quotaSlots.count - 4)")
                                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.68))
                        }
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .activityBackgroundTint(Color(red: 0.06, green: 0.07, blue: 0.11))
            .activitySystemActionForegroundColor(.white)
            .transaction { $0.animation = nil }
            .widgetURL(officeOn ? URL(string: "agentisland://open") : nil)
        } dynamicIsland: { context in
            let s = context.state
            let en = s.isEnglish
            let officeOn = s.officeModeEnabled
            let isUrgentInput = officeOn && s.needsInputCount > 0
            let urgentTitle = s.needsInputTitle.isEmpty ? (en ? "Waiting for your reply" : "有对话等待你的回复") : s.needsInputTitle
            let urgentReason = s.needsInputReason.isEmpty ? (en ? "Needs confirmation" : "等待你确认或回复") : s.needsInputReason
            let urgentAccent = Color(red: 0.98, green: 0.42, blue: 0.38)
            let runColor = statusDotColor(running: s.totalRunning)
            let minPct = minValidPct(slots: s.quotaSlots)
            let quotaColor = quotaAccentColor(minPct)
            let unreadColor = s.totalUnread > 0
                ? Color(red: 0.28, green: 0.78, blue: 0.98)
                : Color.white.opacity(0.42)
            let allSlots = s.quotaSlots
            let compactSlots = Array(allSlots.prefix(4))

            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(!officeOn ? quotaColor : (isUrgentInput ? urgentAccent : runColor))
                            .frame(width: 7, height: 7)
                        if !officeOn {
                            Text(en ? "Usage" : "剩余用量")
                                .font(.system(size: 12.5, weight: .bold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                        } else if isUrgentInput {
                            Text(en ? "Reply · \(s.needsInputCount)" : "待回复 · \(s.needsInputCount)")
                                .font(.system(size: 12.5, weight: .bold))
                                .foregroundStyle(urgentAccent)
                                .lineLimit(1)
                        } else {
                            Text(context.attributes.workspaceName)
                                .font(.system(size: 12.5, weight: .bold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                        }
                    }
                    .padding(.leading, 8)
                    .padding(.top, 4)
                }

                DynamicIslandExpandedRegion(.trailing) {
                    OfficeModeSwitchLink(isOn: officeOn, isEnglish: en)
                        .padding(.trailing, 8)
                        .padding(.top, 3)
                }

                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        if !officeOn {
                            quotaCardsGrid(slots: allSlots, isEnglish: en)
                                .fixedSize(horizontal: false, vertical: true)
                        } else if isUrgentInput {
                            VStack(alignment: .leading, spacing: 5) {
                                HStack(spacing: 6) {
                                    if !s.needsInputProject.isEmpty {
                                        Text(s.needsInputProject)
                                            .font(.system(size: 10.5, weight: .semibold))
                                            .foregroundStyle(urgentAccent.opacity(0.95))
                                            .lineLimit(1)
                                    }
                                    if !s.needsInputSourceName.isEmpty {
                                        Text(s.needsInputSourceName)
                                            .font(.system(size: 9, weight: .bold))
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(Color.white.opacity(0.12))
                                            .foregroundStyle(.white.opacity(0.86))
                                            .clipShape(Capsule())
                                    }
                                }
                                Text("「\(urgentTitle)」\(urgentReason)")
                                    .font(.system(size: 12, weight: .semibold))
                                    .lineSpacing(2)
                                    .foregroundStyle(.white.opacity(0.96))
                                    .lineLimit(2)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 9)
                            .background(
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .fill(Color(red: 0.22, green: 0.08, blue: 0.09).opacity(0.88))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                                            .stroke(urgentAccent.opacity(0.60), lineWidth: 1.0)
                                    )
                            )

                            Text(en ? "Tap to return to \(s.needsInputSourceName.isEmpty ? "Agent" : s.needsInputSourceName)" : "点击查看并切回 \(s.needsInputSourceName.isEmpty ? "Agent" : s.needsInputSourceName) 回复")
                                .font(.system(size: 10))
                                .foregroundStyle(.white.opacity(0.54))
                                .lineLimit(1)
                                .padding(.horizontal, 4)
                        } else {
                            HStack(alignment: .center, spacing: 8) {
                                HStack(spacing: 0) {
                                    metricColumn(label: en ? "Run" : "运行", count: s.totalRunning, activeColor: Color(red: 0.30, green: 0.90, blue: 0.62))
                                    metricDivider
                                    metricColumn(label: en ? "BG" : "后台", count: s.bgTaskCount, activeColor: Color(red: 0.30, green: 0.86, blue: 0.98))
                                    metricDivider
                                    metricColumn(label: en ? "Unread" : "未读", count: s.totalUnread, activeColor: Color(red: 0.28, green: 0.78, blue: 0.98))
                                    metricDivider
                                    metricColumn(label: en ? "High" : "偏高", count: s.highContextCount, activeColor: Color(red: 0.98, green: 0.62, blue: 0.18))
                                }
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 6)
                                .background(
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .fill(Color.white.opacity(0.07))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                                .stroke(Color.white.opacity(0.14), lineWidth: 0.8)
                                        )
                                )

                                if !allSlots.isEmpty {
                                    quotaBoxView(slots: allSlots)
                                }
                            }
                            .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.top, 6)
                    .padding(.bottom, 8)
                    .transaction { $0.animation = nil }
                }
            } compactLeading: {
                if compactSlots.isEmpty {
                    Circle()
                        .fill(statusDotColor(running: s.totalRunning))
                        .frame(width: 8, height: 8)
                        .padding(.horizontal, 3)
                } else {
                    HStack(spacing: compactSlots.count >= 3 ? 2.5 : 4.5) {
                        ForEach(compactSlots) { slot in
                            CompactQuotaRingView(
                                letter: slot.letter,
                                pct: slot.remainingPct,
                                normalColor: colorForSlot(slot.colorKey),
                                diameter: compactSlots.count >= 3 ? 12.5 : 15
                            )
                        }
                    }
                    .padding(.horizontal, 2)
                    .transaction { $0.animation = nil }
                }
            } compactTrailing: {
                HStack(spacing: 3.5) {
                    if officeOn {
                        Image(systemName: s.needsInputCount > 0 ? "hand.raised.fill" : "bell.fill")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(
                                s.needsInputCount > 0
                                    ? Color(red: 0.98, green: 0.45, blue: 0.38)
                                    : unreadColor
                            )
                        Text("\(s.needsInputCount > 0 ? s.needsInputCount : s.totalUnread)")
                            .font(.system(size: 11.5, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(
                                s.needsInputCount > 0
                                    ? Color(red: 0.98, green: 0.45, blue: 0.38)
                                    : (s.totalUnread > 0 ? Color(red: 0.28, green: 0.78, blue: 0.98) : .white.opacity(0.65))
                            )
                    } else {
                        Text(minPct >= 0 ? "\(minPct)%" : "--")
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(quotaColor)
                    }
                }
                .padding(.horizontal, 2)
                .transaction { $0.animation = nil }
            } minimal: {
                ZStack {
                    if officeOn {
                        let minimalStyle: (Color, String) = {
                            if s.needsInputCount > 0 {
                                return (Color(red: 0.98, green: 0.45, blue: 0.38), "!")
                            } else if s.totalUnread > 0 {
                                return (Color(red: 0.28, green: 0.78, blue: 0.98), "\(s.totalUnread)")
                            } else if s.totalRunning > 0 {
                                return (runColor, "\(s.totalRunning)")
                            } else {
                                return (Color.white.opacity(0.45), "0")
                            }
                        }()
                        Circle().fill(minimalStyle.0.opacity(0.22))
                        Text(minimalStyle.1)
                            .font(.system(size: 10.5, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(minimalStyle.0)
                    } else {
                        Circle().fill(quotaColor.opacity(0.22))
                        Text(minPct >= 0 ? "\(minPct)" : "--")
                            .font(.system(size: 9.5, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(quotaColor)
                    }
                }
                .transaction { $0.animation = nil }
            }
            .widgetURL(officeOn ? URL(string: "agentisland://open") : nil)
            .keylineTint(!officeOn ? quotaColor : (s.needsInputCount > 0 ? Color(red: 0.98, green: 0.45, blue: 0.38) : runColor))
        }
    }

    @ViewBuilder
    private func quotaCardsGrid(slots: [DynamicQuotaSlot], isEnglish: Bool) -> some View {
        if slots.isEmpty {
            Text(isEnglish ? "No harnesses enabled. Turn one on in Settings." : "未启用任何工具，请在设置中开启。")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.65))
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 10)
        } else if slots.count <= 2 {
            HStack(spacing: 8) {
                ForEach(slots) { slot in
                    quotaDetailCard(slot: slot, compact: false, isEnglish: isEnglish)
                }
            }
        } else {
            VStack(spacing: 6) {
                HStack(spacing: 8) {
                    ForEach(slots.prefix(2)) { slot in
                        quotaDetailCard(slot: slot, compact: true, isEnglish: isEnglish)
                    }
                }
                HStack(spacing: 8) {
                    ForEach(slots.dropFirst(2).prefix(2)) { slot in
                        quotaDetailCard(slot: slot, compact: true, isEnglish: isEnglish)
                    }
                    if slots.count == 3 {
                        Spacer().frame(maxWidth: .infinity)
                    } else if slots.count > 4 {
                        Text("+\(slots.count - 4)")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.72))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(Color.white.opacity(0.10)))
                    }
                }
            }
        }
    }

    private func colorForSlot(_ key: String) -> Color {
        switch key {
        case "emerald": return Color(red: 0.24, green: 0.90, blue: 0.60)
        case "amber":   return Color(red: 0.96, green: 0.62, blue: 0.34)
        case "violet":  return Color(red: 0.61, green: 0.55, blue: 1.0)
        case "cyan":    return Color(red: 0.16, green: 0.84, blue: 0.94)
        default:        return Color(red: 0.32, green: 0.72, blue: 1.0)
        }
    }

    private func minValidPct(slots: [DynamicQuotaSlot]) -> Int {
        slots.map(\.remainingPct).filter { $0 >= 0 }.min() ?? -1
    }

    private func quotaAccentColor(_ pct: Int) -> Color {
        if pct < 0 { return Color.white.opacity(0.45) }
        if pct < 15 { return Color(red: 0.96, green: 0.36, blue: 0.36) }
        if pct < 40 { return Color(red: 0.98, green: 0.76, blue: 0.28) }
        return Color(red: 0.32, green: 0.86, blue: 0.72)
    }

    private func statusDotColor(running: Int) -> Color {
        running > 0 ? Color(red: 0.24, green: 0.90, blue: 0.60) : Color.white.opacity(0.42)
    }

    private func quotaDetailCard(slot: DynamicQuotaSlot, compact: Bool, isEnglish: Bool) -> some View {
        let normalColor = colorForSlot(slot.colorKey)
        let pct = slot.remainingPct
        let ringColor: Color = {
            if pct < 0 { return Color.white.opacity(0.32) }
            if pct < 15 { return Color(red: 0.96, green: 0.36, blue: 0.36) }
            if pct < 40 { return Color(red: 0.98, green: 0.76, blue: 0.28) }
            return normalColor
        }()

        return HStack(spacing: compact ? 8 : 10) {
            ZStack {
                if pct < 0 {
                    Circle()
                        .stroke(Color.white.opacity(0.24), style: StrokeStyle(lineWidth: 2.6, dash: [3.0, 2.5]))
                        .frame(width: compact ? 22 : 28, height: compact ? 22 : 28)
                } else {
                    Circle()
                        .stroke(Color.white.opacity(0.16), lineWidth: compact ? 2.6 : 3.2)
                        .frame(width: compact ? 22 : 28, height: compact ? 22 : 28)
                    Circle()
                        .trim(from: 0, to: CGFloat(max(0, min(100, pct))) / 100.0)
                        .stroke(ringColor, style: StrokeStyle(lineWidth: compact ? 2.6 : 3.2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .frame(width: compact ? 22 : 28, height: compact ? 22 : 28)
                }
                Text(slot.letter)
                    .font(.system(size: compact ? 8.5 : 10, weight: .bold, design: .rounded))
                    .foregroundStyle(pct < 0 ? Color.white.opacity(0.55) : Color.white.opacity(0.95))
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(slot.displayName)
                    .font(.system(size: compact ? 9.5 : 10.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.76))
                    .lineLimit(1)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(pct >= 0 ? "\(pct)%" : "--")
                        .font(.system(size: compact ? 13 : 16, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(pct < 0 ? .white.opacity(0.50) : ringColor)
                        .lineLimit(1)
                    if compact && !slot.resetText.isEmpty {
                        Text(slot.resetText)
                            .font(.system(size: 8.5))
                            .foregroundStyle(.white.opacity(0.46))
                            .lineLimit(1)
                    }
                }
                if !compact {
                    Text(slot.resetText.isEmpty ? (pct >= 0 ? (isEnglish ? "Remaining" : "剩余额度") : (isEnglish ? "No local quota" : "未接入额度")) : slot.resetText)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.white.opacity(0.52))
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, compact ? 9 : 11)
        .padding(.vertical, compact ? 6 : 8)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color.white.opacity(0.07))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .stroke(Color.white.opacity(0.14), lineWidth: 0.8)
                )
        )
    }

    private var metricDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.10))
            .frame(width: 0.7, height: 24)
    }

    private func metricColumn(label: String, count: Int, activeColor: Color) -> some View {
        VStack(spacing: 2.5) {
            Text(label)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(count > 0 ? activeColor.opacity(0.92) : .white.opacity(0.54))
                .lineLimit(1)
            Text("\(count)")
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(count > 0 ? activeColor : .white.opacity(0.35))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func quotaBoxView(slots: [DynamicQuotaSlot]) -> some View {
        Group {
            if slots.count <= 2 {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(slots) { slot in
                        miniQuotaRow(slot: slot)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        ForEach(slots.prefix(2)) { slot in
                            miniQuotaRow(slot: slot)
                        }
                    }
                    HStack(spacing: 6) {
                        ForEach(slots.dropFirst(2).prefix(2)) { slot in
                            miniQuotaRow(slot: slot)
                        }
                        if slots.count > 4 {
                            Text("+\(slots.count - 4)")
                                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.70))
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .frame(maxHeight: .infinity, alignment: .center)
        .fixedSize(horizontal: true, vertical: false)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color.white.opacity(0.06))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .stroke(Color.white.opacity(0.14), lineWidth: 0.8)
                )
        )
    }

    private func miniQuotaRow(slot: DynamicQuotaSlot) -> some View {
        let col = colorForSlot(slot.colorKey)
        return HStack(spacing: 3.5) {
            CompactQuotaRingView(letter: slot.letter, pct: slot.remainingPct, normalColor: col, diameter: 14)
            Text(slot.remainingPct >= 0 ? "\(slot.remainingPct)%" : "--")
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(slot.remainingPct >= 0 ? col : .white.opacity(0.45))
        }
    }

    private func tagCountPill(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold, design: .monospaced))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 6.5)
            .padding(.vertical, 2.5)
            .background(color.opacity(0.16))
            .foregroundStyle(color)
            .clipShape(Capsule())
    }
}

@available(macOS 27.3, *)
private struct CompactQuotaRingView: View {
    let letter: String
    let pct: Int
    let normalColor: Color
    var diameter: CGFloat = 15

    var body: some View {
        let ringColor: Color = {
            if pct < 0 { return Color.white.opacity(0.32) }
            if pct < 15 { return Color(red: 0.96, green: 0.36, blue: 0.36) }
            if pct < 40 { return Color(red: 0.98, green: 0.76, blue: 0.28) }
            return normalColor
        }()

        ZStack {
            if pct < 0 {
                Circle()
                    .stroke(Color.white.opacity(0.26), style: StrokeStyle(lineWidth: 1.9, dash: [2.2, 2.0]))
                    .frame(width: diameter, height: diameter)
            } else {
                Circle()
                    .stroke(Color.white.opacity(0.18), lineWidth: 2.1)
                    .frame(width: diameter, height: diameter)
                Circle()
                    .trim(from: 0, to: CGFloat(max(0, min(100, pct))) / 100.0)
                    .stroke(ringColor, style: StrokeStyle(lineWidth: 2.1, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: diameter, height: diameter)
            }
            Text(letter)
                .font(.system(size: diameter * 0.43, weight: .bold, design: .rounded))
                .foregroundStyle(pct < 0 ? Color.white.opacity(0.55) : Color.white.opacity(0.92))
        }
    }
}

@available(macOS 27.3, *)
private struct OfficeModeSwitchLink: View {
    let isOn: Bool
    var isEnglish: Bool = false

    var body: some View {
        Link(destination: URL(string: "agentisland://toggle-office")!) {
            HStack(spacing: 5) {
                Text(isEnglish ? "Office" : "看台")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(isOn ? Color.white.opacity(0.86) : Color.white.opacity(0.55))
                ZStack(alignment: isOn ? .trailing : .leading) {
                    Capsule()
                        .fill(isOn ? Color(red: 0.22, green: 0.80, blue: 0.50) : Color.white.opacity(0.22))
                        .frame(width: 26, height: 15)
                    Circle()
                        .fill(Color.white)
                        .frame(width: 11, height: 11)
                        .padding(2)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 2.5)
            .background(Capsule().fill(Color.white.opacity(0.08)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}
