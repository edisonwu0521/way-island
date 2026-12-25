import AgentIslandCore
import SwiftUI

struct SegmentedContextBar: View {
    let telemetry: TelemetryInfo
    var height: CGFloat = 6
    var showLabelsOnHover: Bool = true

    @State private var isHoveringBar = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            GeometryReader { geo in
                let totalW = max(1, geo.size.width)
                let limit = max(1, telemetry.limitTokens)

                ZStack(alignment: .leading) {
                    // Track
                    RoundedRectangle(cornerRadius: height / 2)
                        .fill(Color.white.opacity(0.09))

                    // Segments
                    HStack(spacing: 1) {
                        ForEach(telemetry.segments) { seg in
                            let ratio = max(0.0, min(1.0, Double(seg.tokens) / Double(limit)))
                            let segW = max(ratio > 0 ? 2 : 0, totalW * ratio - 1)
                            RoundedRectangle(cornerRadius: 1.5)
                                .fill(seg.color)
                                .frame(width: segW, height: height)
                        }
                        Spacer(minLength: 0)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: height / 2))

                    // 160K & 200K threshold ticks when limit >= 250K
                    if limit >= 250_000 {
                        thresholdTick(tokens: 160_000, limit: limit, width: totalW, color: .yellow.opacity(0.6))
                        thresholdTick(tokens: 200_000, limit: limit, width: totalW, color: .red.opacity(0.7))
                    }
                }
            }
            .frame(height: height)
            .onHover { hovering in
                if showLabelsOnHover {
                    withAnimation(.easeInOut(duration: 0.14)) {
                        isHoveringBar = hovering
                    }
                }
            }

            if showLabelsOnHover && isHoveringBar && !telemetry.segments.isEmpty {
                HStack(spacing: 8) {
                    ForEach(telemetry.segments) { seg in
                        HStack(spacing: 3) {
                            Circle()
                                .fill(seg.color)
                                .frame(width: 5, height: 5)
                            Text("\(seg.name) \(Formatters.tokens(seg.tokens))")
                                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.75))
                        }
                    }
                    Spacer(minLength: 0)
                }
                .transition(.opacity)
            }
        }
    }

    @ViewBuilder
    private func thresholdTick(tokens: Int, limit: Int, width: CGFloat, color: Color) -> some View {
        let x = width * (Double(tokens) / Double(limit))
        Rectangle()
            .fill(color)
            .frame(width: 1, height: height + 2)
            .offset(x: max(0, min(width - 1, x)))
    }
}
