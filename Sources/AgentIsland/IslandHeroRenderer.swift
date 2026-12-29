#if DEBUG || DEV_ASSET_TOOLS
import AgentIslandCore
import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// Renders a crisp showcase PNG of all 4 Level-1 Notch Pill / Live Activity states
/// (Collapsed Notch, Office Mode, Pure Quota Mode, Urgent Needs-Reply)
/// using the exact visual tokens of `AgentIslandLiveActivity` and Way Studio `#07080A`.
@MainActor
enum IslandHeroRenderer {
    static func render(to outputURL: URL) -> Bool {
        let view = IslandShowcaseView()
            .frame(width: 1200, height: 500)
            .environment(\.colorScheme, .dark)

        let renderer = ImageRenderer(content: view)
        renderer.scale = 2.0
        guard let cgImage = renderer.cgImage else { return false }

        try? FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let dest = CGImageDestinationCreateWithURL(outputURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            return false
        }
        CGImageDestinationAddImage(dest, cgImage, nil)
        return CGImageDestinationFinalize(dest)
    }
}

private struct IslandShowcaseView: View {
    private var isEN: Bool { L10n.isEnglish }

    var body: some View {
        ZStack {
            Color(red: 7.0 / 255.0, green: 8.0 / 255.0, blue: 10.0 / 255.0)

            VStack(spacing: 22) {
                VStack(spacing: 5) {
                    Text(isEN ? "macOS Notch Pill & Live Activity — All 4 States" : "macOS 刘海胶囊与实时活动 — 四种状态")
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    Text(isEN
                         ? "Adapts automatically to 1–4 enabled harnesses · Flip Office OFF to drop to ~0% idle CPU"
                         : "自动适配 1–4 个已启用工具 · 关闭「看台」即可降至 ~0% 静默 CPU")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.white.opacity(0.62))
                }

                // Row 1: Collapsed notch + Urgent Reply
                HStack(spacing: 26) {
                    showcaseCard(label: isEN ? "1. Collapsed Notch · 4 Dynamic Quota Rings" : "1. 收起态刘海 · 4 枚动态额度环") {
                        HStack(spacing: 0) {
                            HStack(spacing: 4) {
                                ring("A", pct: 76, color: .init(red: 0.32, green: 0.72, blue: 1.0), size: 15)
                                ring("C", pct: 62, color: .init(red: 0.24, green: 0.90, blue: 0.60), size: 15)
                                ring("L", pct: 84, color: .init(red: 0.96, green: 0.62, blue: 0.34), size: 15)
                                ring("W", pct: -1, color: .init(red: 0.61, green: 0.55, blue: 1.0), size: 15)
                            }
                            .padding(.leading, 14)

                            RoundedRectangle(cornerRadius: 6)
                                .fill(Color.black)
                                .frame(width: 112, height: 22)
                                .overlay(
                                    Text(isEN ? "notch" : "刘海区")
                                        .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                                        .foregroundStyle(.white.opacity(0.20))
                                )
                                .padding(.horizontal, 12)

                            HStack(spacing: 4) {
                                Image(systemName: "hand.raised.fill")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(Color(red: 0.98, green: 0.45, blue: 0.38))
                                Text("2")
                                    .font(.system(size: 12.5, weight: .bold, design: .rounded))
                                    .foregroundStyle(Color(red: 0.98, green: 0.45, blue: 0.38))
                            }
                            .padding(.trailing, 14)
                        }
                        .frame(height: 40)
                        .background(Capsule().fill(Color.black))
                        .overlay(Capsule().stroke(Color.white.opacity(0.16), lineWidth: 1))
                    }

                    showcaseCard(label: isEN ? "4. Urgent Needs-Reply Alert" : "4. 待回复紧急提醒") {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                HStack(spacing: 6) {
                                    Circle().fill(Color(red: 0.98, green: 0.42, blue: 0.38)).frame(width: 8, height: 8)
                                    Text(isEN ? "Reply · 1" : "待回复 · 1")
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundStyle(Color(red: 0.98, green: 0.42, blue: 0.38))
                                }
                                Spacer()
                                officeToggle(isOn: true)
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text("ml-pipeline")
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .foregroundStyle(Color(red: 0.98, green: 0.45, blue: 0.38))
                                    Text("Claude Code")
                                        .font(.system(size: 9, weight: .bold))
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1.5)
                                        .background(Color.white.opacity(0.12))
                                        .foregroundStyle(.white.opacity(0.88))
                                        .clipShape(Capsule())
                                }
                                Text(isEN ? "\"Speed up ETL pipeline\" — Confirm batch size 64?" : "「ETL 流水线提速」— 确认将批大小改为 64？")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.95))
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 11)
                                    .fill(Color(red: 0.22, green: 0.08, blue: 0.09))
                                    .overlay(RoundedRectangle(cornerRadius: 11).stroke(Color(red: 0.98, green: 0.42, blue: 0.38).opacity(0.6), lineWidth: 1))
                            )
                            Text(isEN ? "Tap to return to Claude Code" : "点击返回 Claude Code")
                                .font(.system(size: 9.5))
                                .foregroundStyle(.white.opacity(0.5))
                        }
                        .padding(14)
                        .frame(width: 455)
                        .background(RoundedRectangle(cornerRadius: 24).fill(Color.black))
                        .overlay(RoundedRectangle(cornerRadius: 24).stroke(Color.white.opacity(0.16), lineWidth: 1))
                    }
                }

                // Row 2: Expanded Office Mode + Pure Quota Mode
                HStack(spacing: 26) {
                    showcaseCard(label: isEN ? "2. Level-1 Expanded · Office Mode" : "2. 一级展开态 · 看台模式") {
                        VStack(spacing: 10) {
                            HStack {
                                HStack(spacing: 6) {
                                    Circle().fill(Color(red: 0.24, green: 0.90, blue: 0.60)).frame(width: 8, height: 8)
                                    Text("Agent HQ")
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundStyle(.white)
                                }
                                Spacer()
                                officeToggle(isOn: true)
                            }
                            HStack(spacing: 10) {
                                HStack(spacing: 0) {
                                    metricCol(isEN ? "Run" : "运行", 3, .init(red: 0.30, green: 0.90, blue: 0.62))
                                    divider
                                    metricCol(isEN ? "BG" : "后台", 3, .init(red: 0.30, green: 0.86, blue: 0.98))
                                    divider
                                    metricCol(isEN ? "Unread" : "未读", 2, .init(red: 0.28, green: 0.78, blue: 0.98))
                                    divider
                                    metricCol(isEN ? "High" : "偏高", 1, .init(red: 0.98, green: 0.62, blue: 0.18))
                                }
                                .padding(.vertical, 9)
                                .frame(maxWidth: .infinity)
                                .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.07)))
                                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.14), lineWidth: 0.8))

                                VStack(spacing: 5) {
                                    HStack(spacing: 8) {
                                        miniQuota("A", 76, .init(red: 0.32, green: 0.72, blue: 1.0))
                                        miniQuota("C", 62, .init(red: 0.24, green: 0.90, blue: 0.60))
                                    }
                                    HStack(spacing: 8) {
                                        miniQuota("L", 84, .init(red: 0.96, green: 0.62, blue: 0.34))
                                        miniQuota("W", -1, .init(red: 0.61, green: 0.55, blue: 1.0))
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 10)
                                .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.06)))
                                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.14), lineWidth: 0.8))
                            }
                        }
                        .padding(14)
                        .frame(width: 490)
                        .background(RoundedRectangle(cornerRadius: 24).fill(Color.black))
                        .overlay(RoundedRectangle(cornerRadius: 24).stroke(Color.white.opacity(0.16), lineWidth: 1))
                    }

                    showcaseCard(label: isEN ? "3. Pure Quota Mode · Office OFF (~0% Idle CPU)" : "3. 纯额度模式 · 看台关闭（~0% 静默 CPU）") {
                        VStack(spacing: 10) {
                            HStack {
                                HStack(spacing: 6) {
                                    Circle().fill(Color(red: 0.32, green: 0.86, blue: 0.72)).frame(width: 8, height: 8)
                                    Text(isEN ? "Usage" : "额度")
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundStyle(.white)
                                }
                                Spacer()
                                officeToggle(isOn: false)
                            }
                            VStack(spacing: 7) {
                                HStack(spacing: 8) {
                                    quotaCard("Antigravity", "A", 76, isEN ? "3d left" : "余 3 天", .init(red: 0.32, green: 0.72, blue: 1.0))
                                    quotaCard("Codex", "C", 62, isEN ? "2d left" : "余 2 天", .init(red: 0.24, green: 0.90, blue: 0.60))
                                }
                                HStack(spacing: 8) {
                                    quotaCard("Claude Code", "L", 84, isEN ? "7d · 4d" : "7日 · 余 4 天", .init(red: 0.96, green: 0.62, blue: 0.34))
                                    quotaCard("WorkBuddy", "W", -1, isEN ? "no local" : "暂无本地额度", .init(red: 0.61, green: 0.55, blue: 1.0))
                                }
                            }
                        }
                        .padding(14)
                        .frame(width: 455)
                        .background(RoundedRectangle(cornerRadius: 24).fill(Color.black))
                        .overlay(RoundedRectangle(cornerRadius: 24).stroke(Color.white.opacity(0.16), lineWidth: 1))
                    }
                }
            }
            .padding(28)
        }
    }

    private func showcaseCard<Content: View>(label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.55))
            content()
        }
    }

    private func officeToggle(isOn: Bool) -> some View {
        HStack(spacing: 5) {
            Text(isEN ? "Office" : "看台")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(isOn ? .white.opacity(0.88) : .white.opacity(0.55))
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule()
                    .fill(isOn ? Color(red: 0.22, green: 0.80, blue: 0.50) : Color.white.opacity(0.22))
                    .frame(width: 28, height: 16)
                Circle()
                    .fill(Color.white)
                    .frame(width: 12, height: 12)
                    .padding(2)
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Capsule().fill(Color.white.opacity(0.08)))
    }

    private func ring(_ letter: String, pct: Int, color: Color, size: CGFloat) -> some View {
        ZStack {
            if pct < 0 {
                Circle()
                    .stroke(Color.white.opacity(0.26), style: StrokeStyle(lineWidth: 2, dash: [2.2, 2.0]))
                    .frame(width: size, height: size)
            } else {
                Circle()
                    .stroke(Color.white.opacity(0.18), lineWidth: 2.2)
                    .frame(width: size, height: size)
                Circle()
                    .trim(from: 0, to: CGFloat(pct) / 100.0)
                    .stroke(color, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: size, height: size)
            }
            Text(letter)
                .font(.system(size: size * 0.44, weight: .bold, design: .rounded))
                .foregroundStyle(pct < 0 ? .white.opacity(0.5) : .white)
        }
    }

    private func miniQuota(_ letter: String, _ pct: Int, _ color: Color) -> some View {
        HStack(spacing: 4) {
            ring(letter, pct: pct, color: color, size: 15)
            Text(pct >= 0 ? "\(pct)%" : "--")
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(pct >= 0 ? color : .white.opacity(0.45))
                .frame(width: 28, alignment: .leading)
        }
    }

    private func quotaCard(_ name: String, _ letter: String, _ pct: Int, _ reset: String, _ color: Color) -> some View {
        HStack(spacing: 9) {
            ring(letter, pct: pct, color: color, size: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.76))
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(pct >= 0 ? "\(pct)%" : "--")
                        .font(.system(size: 13.5, weight: .bold, design: .rounded))
                        .foregroundStyle(pct >= 0 ? color : .white.opacity(0.48))
                    Text(reset)
                        .font(.system(size: 8.5))
                        .foregroundStyle(.white.opacity(0.45))
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 11).fill(Color.white.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: 11).stroke(Color.white.opacity(0.14), lineWidth: 0.8))
    }

    private var divider: some View {
        Rectangle().fill(Color.white.opacity(0.10)).frame(width: 0.7, height: 26)
    }

    private func metricCol(_ label: String, _ count: Int, _ color: Color) -> some View {
        VStack(spacing: 2) {
            Text(label)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(color.opacity(0.92))
            Text("\(count)")
                .font(.system(size: 18, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(color)
        }
        .frame(maxWidth: .infinity)
    }
}
#endif
