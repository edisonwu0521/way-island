import AgentIslandCore
import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// Renders a crisp showcase PNG of all 4 Level-1 Dynamic Island states
/// (Collapsed Notch, Office Mode, Pure Quota Mode, Urgent Needs-Reply)
/// using the exact visual tokens of `AgentIslandLiveActivity`.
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
    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.05, green: 0.06, blue: 0.10),
                    Color(red: 0.08, green: 0.10, blue: 0.16),
                    Color(red: 0.05, green: 0.07, blue: 0.11)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            VStack(spacing: 22) {
                VStack(spacing: 4) {
                    Text("Native macOS Dynamic Island — All 4 States")
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    Text("Adapts automatically to 1–4 enabled harnesses · Flip Office OFF to drop to 0% idle CPU")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.white.opacity(0.62))
                }

                // Row 1: Collapsed notch + Urgent Reply
                HStack(spacing: 26) {
                    showcaseCard(label: "1. Collapsed Notch · 4 Dynamic Quota Rings") {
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
                                    Text("notch")
                                        .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                                        .foregroundStyle(.white.opacity(0.18))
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
                        .shadow(color: .black.opacity(0.65), radius: 16, y: 8)
                    }

                    showcaseCard(label: "4. Urgent Needs-Reply Alert") {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                HStack(spacing: 6) {
                                    Circle().fill(Color(red: 0.98, green: 0.42, blue: 0.38)).frame(width: 8, height: 8)
                                    Text("Reply · 1")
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
                                Text("\"Speed up ETL pipeline\" — Confirm batch size 64?")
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
                            Text("Tap to return to Claude Code")
                                .font(.system(size: 9.5))
                                .foregroundStyle(.white.opacity(0.5))
                        }
                        .padding(14)
                        .frame(width: 455)
                        .background(RoundedRectangle(cornerRadius: 24).fill(Color.black))
                        .overlay(RoundedRectangle(cornerRadius: 24).stroke(Color.white.opacity(0.16), lineWidth: 1))
                        .shadow(color: .black.opacity(0.65), radius: 18, y: 8)
                    }
                }

                // Row 2: Expanded Office Mode + Pure Quota Mode
                HStack(spacing: 26) {
                    showcaseCard(label: "2. Level-1 Expanded · Office Mode") {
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
                                    metricCol("Run", 3, .init(red: 0.30, green: 0.90, blue: 0.62))
                                    divider
                                    metricCol("BG", 3, .init(red: 0.30, green: 0.86, blue: 0.98))
                                    divider
                                    metricCol("Unread", 2, .init(red: 0.28, green: 0.78, blue: 0.98))
                                    divider
                                    metricCol("High", 1, .init(red: 0.98, green: 0.62, blue: 0.18))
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
                        .shadow(color: .black.opacity(0.65), radius: 18, y: 8)
                    }

                    showcaseCard(label: "3. Pure Quota Mode · Office OFF (0% Idle CPU)") {
                        VStack(spacing: 10) {
                            HStack {
                                HStack(spacing: 6) {
                                    Circle().fill(Color(red: 0.32, green: 0.86, blue: 0.72)).frame(width: 8, height: 8)
                                    Text("Usage")
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundStyle(.white)
                                }
                                Spacer()
                                officeToggle(isOn: false)
                            }
                            VStack(spacing: 7) {
                                HStack(spacing: 8) {
                                    quotaCard("Antigravity", "A", 76, "3d left", .init(red: 0.32, green: 0.72, blue: 1.0))
                                    quotaCard("Codex", "C", 62, "2d left", .init(red: 0.24, green: 0.90, blue: 0.60))
                                }
                                HStack(spacing: 8) {
                                    quotaCard("Claude Code", "L", 84, "7d · 4d", .init(red: 0.96, green: 0.62, blue: 0.34))
                                    quotaCard("WorkBuddy", "W", -1, "no local", .init(red: 0.61, green: 0.55, blue: 1.0))
                                }
                            }
                        }
                        .padding(14)
                        .frame(width: 455)
                        .background(RoundedRectangle(cornerRadius: 24).fill(Color.black))
                        .overlay(RoundedRectangle(cornerRadius: 24).stroke(Color.white.opacity(0.16), lineWidth: 1))
                        .shadow(color: .black.opacity(0.65), radius: 18, y: 8)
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
            Text("Office")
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
