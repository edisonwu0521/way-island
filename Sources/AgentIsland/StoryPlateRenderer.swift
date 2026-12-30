#if DEBUG || DEV_ASSET_TOOLS
import AgentIslandCore
import AppKit
import ImageIO
import SpriteKit
import SwiftUI
import UniformTypeIdentifiers

/// Renders crisp true 2x Retina editorial studio dioramas (`1120px+`)
/// directly from the real `PixelArtAtlas.shared` sprites and `DemoFixtureProvider`
/// fixtures so website story cards & settings plates look sharp and intentional
/// instead of raw stretched crops.
@MainActor
enum StoryPlateRenderer {
    static func renderAll(toDirectory dir: URL) -> Bool {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let suffix = L10n.isEnglish ? "en" : "zh"
        let snapshot = DemoFixtureProvider.buildSnapshot(officeModeEnabled: true, isEnglish: L10n.isEnglish)

        let jobs: [(String, AnyView, CGSize)] = [
            ("closeup-collab-\(suffix).png", AnyView(CollabDioramaPlate(snapshot: snapshot)), CGSize(width: 560, height: 640)),
            ("closeup-sleep-\(suffix).png", AnyView(SleepDioramaPlate(snapshot: snapshot)), CGSize(width: 560, height: 460)),
            ("closeup-alert-\(suffix).png", AnyView(AlertDioramaPlate(snapshot: snapshot)), CGSize(width: 560, height: 460)),
            ("plate-settings-\(suffix).png", AnyView(SettingsStudioPlate()), CGSize(width: 560, height: 350)),
        ]

        var allOK = true
        for (filename, content, ptSize) in jobs {
            let ok = renderPNG(
                content: content
                    .frame(width: ptSize.width, height: ptSize.height)
                    .environment(\.colorScheme, .dark),
                to: dir.appendingPathComponent(filename)
            )
            print("StoryPlateRenderer: \(filename) ok=\(ok)")
            allOK = allOK && ok
        }
        return allOK
    }

    private static func renderPNG<V: View>(content: V, to url: URL) -> Bool {
        let renderer = ImageRenderer(content: content)
        renderer.scale = 2.0
        guard let cg = renderer.cgImage else { return false }
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            return false
        }
        CGImageDestinationAddImage(dest, cg, nil)
        return CGImageDestinationFinalize(dest)
    }
}

// MARK: - Shared Retina Pixel Helpers

@ViewBuilder
private func pixelSprite(_ texture: SKTexture, scale: CGFloat) -> some View {
    let cg = texture.cgImage()
    let ns = NSImage(cgImage: cg, size: texture.size())
    Image(nsImage: ns)
        .interpolation(.none)
        .resizable()
        .frame(width: texture.size().width * scale, height: texture.size().height * scale)
}

private struct StudioBackdrop: View {
    let glowColor: Color
    let glowCenter: UnitPoint

    var body: some View {
        ZStack {
            Color(red: 10/255, green: 13/255, blue: 19/255)
            // Subtle architectural dot grid
            Canvas { ctx, size in
                let step: CGFloat = 20
                let dotColor = Color.white.opacity(0.032)
                for y in stride(from: step / 2, to: size.height, by: step) {
                    for x in stride(from: step / 2, to: size.width, by: step) {
                        ctx.fill(Path(ellipseIn: CGRect(x: x - 0.8, y: y - 0.8, width: 1.6, height: 1.6)), with: .color(dotColor))
                    }
                }
            }
            // Ambient studio key glow behind floating diorama
            RadialGradient(
                colors: [glowColor.opacity(0.28), glowColor.opacity(0.08), .clear],
                center: glowCenter,
                startRadius: 24,
                endRadius: 310
            )
        }
    }
}

private struct RoomRugFloor: View {
    let fillHex: UInt32
    let weaveHex: UInt32
    let borderHex: UInt32

    private func color(_ hex: UInt32) -> Color {
        Color(
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0
        )
    }

    var body: some View {
        ZStack {
            color(fillHex)
            Canvas { ctx, size in
                let step: CGFloat = 12
                let wc = color(weaveHex)
                for y in stride(from: 6, to: size.height, by: step) {
                    for x in stride(from: 6, to: size.width, by: step) {
                        ctx.fill(Path(CGRect(x: x, y: y, width: 2, height: 2)), with: .color(wc))
                    }
                }
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(color(borderHex), lineWidth: 2)
        )
    }
}

private struct DeptSignHeader: View {
    let title: String
    let ledColor: Color
    let rightText: String
    let rightColor: Color
    let progress: CGFloat
    let progressColor: Color
    var pillBadge: String? = nil

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                Circle()
                    .fill(ledColor)
                    .frame(width: 8, height: 8)
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if let pillBadge {
                    Text(pillBadge)
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(Color(red: 0.72, green: 0.96, blue: 0.88))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color(red: 0.08, green: 0.14, blue: 0.22)))
                        .overlay(Capsule().stroke(Color(red: 0.28, green: 0.88, blue: 0.65).opacity(0.65), lineWidth: 1))
                }
                Spacer(minLength: 4)
                Text(rightText)
                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(rightColor)
            }
            .padding(.horizontal, 12)
            .frame(height: 30)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Rectangle().fill(Color.white.opacity(0.14))
                    Rectangle().fill(progressColor).frame(width: max(8, geo.size.width * progress))
                }
            }
            .frame(height: 3)
            .padding(.horizontal, 8)
            .padding(.bottom, 4)
        }
        .background(
            RoundedRectangle(cornerRadius: 7)
                .fill(Color(red: 24/255, green: 32/255, blue: 46/255).opacity(0.95))
        )
        .overlay(
            VStack {
                Rectangle()
                    .fill(Color(red: 199/255, green: 173/255, blue: 122/255).opacity(0.45))
                    .frame(height: 1)
                    .padding(.horizontal, 10)
                    .padding(.top, 1.5)
                Spacer()
            }
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7)
                .stroke(Color(red: 87/255, green: 107/255, blue: 143/255).opacity(0.75), lineWidth: 1)
        )
    }
}

private struct ToolBadgePill: View {
    let code: String
    let accent: Color

    var body: some View {
        Text(code)
            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(RoundedRectangle(cornerRadius: 4.5).fill(Color(red: 16/255, green: 21/255, blue: 32/255).opacity(0.94)))
            .overlay(RoundedRectangle(cornerRadius: 4.5).stroke(accent, lineWidth: 1.2))
    }
}

private struct StudioFooterPill: View {
    let code: String
    let label: String
    let accent: Color

    var body: some View {
        HStack(spacing: 6) {
            Text(code)
                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                .foregroundStyle(accent)
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(RoundedRectangle(cornerRadius: 4).fill(accent.opacity(0.18)))
            Text(label)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.82))
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4.5)
        .background(Capsule().fill(Color.white.opacity(0.06)))
        .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 1))
    }
}

private func findWorker(snapshot: IslandSnapshot, projectName: String, source: HarnessKind, main: Bool) -> WorkerItem? {
    guard let proj = snapshot.projects.first(where: { $0.name == projectName }) else { return nil }
    let matches = proj.conversations.flatMap { $0.workers }.filter { $0.source == source }
    if let exact = matches.first(where: { $0.isMainConversation == main }) { return exact }
    return matches.first
}

// MARK: - Plate 1: web-platform Collab Diorama (1120 x 1280 px)

private struct CollabDioramaPlate: View {
    let snapshot: IslandSnapshot
    private var isEN: Bool { L10n.isEnglish }
    private let atlas = PixelArtAtlas.shared

    var body: some View {
        let agyMain = findWorker(snapshot: snapshot, projectName: "web-platform", source: .antigravity, main: true)
        let agySide = findWorker(snapshot: snapshot, projectName: "web-platform", source: .antigravity, main: false)
        let cdxWorker = findWorker(snapshot: snapshot, projectName: "web-platform", source: .codex, main: true)

        let agyMainSprites = agyMain.map { atlas.sprites(for: $0).1 }
        let agySideSprites = agySide.map { atlas.sprites(for: $0).1 }
        let cdxSprites = cdxWorker.map { atlas.sprites(for: $0).1 }

        ZStack {
            StudioBackdrop(glowColor: Color(red: 0.90, green: 0.65, blue: 0.68), glowCenter: .center)

            VStack(spacing: 22) {
                // Floating self-contained web-platform room
                ZStack(alignment: .top) {
                    RoomRugFloor(fillHex: 0xE8DCDC, weaveHex: 0xE1D3D3, borderHex: 0xB89C9C)

                    VStack(spacing: 0) {
                        DeptSignHeader(
                            title: "web-platform",
                            ledColor: Color(red: 0.22, green: 0.90, blue: 0.58),
                            rightText: isEN ? "1R 1U T1" : "1跑 1阅 团队1人",
                            rightColor: Color(red: 0.36, green: 0.94, blue: 0.66),
                            progress: 0.44,
                            progressColor: Color(red: 0.22, green: 0.90, blue: 0.58),
                            pillBadge: "→ CDX"
                        )
                        .padding(.horizontal, 12)
                        .padding(.top, 12)

                        Spacer()
                    }

                    // Potted plant top-left
                    pixelSprite(atlas.pottedPlant, scale: 2.2)
                        .position(x: 42, y: 88)

                    // Top conference cluster (2 AGY workers + Codex handoff orb + [X] badge)
                    ZStack {
                        // Left chair + seated AGY
                        pixelSprite(atlas.activeRingWorking, scale: 2.2)
                            .position(x: 92, y: 170)
                        pixelSprite(atlas.chairSideRight, scale: 2.4)
                            .position(x: 80, y: 154)
                        if let s = agySideSprites {
                            pixelSprite(s.seatedSideRight[0], scale: 2.5)
                                .position(x: 92, y: 146)
                        }

                        // Rear AGY worker coding (raised so sweater + face sit cleanly above table)
                        if let s = agyMainSprites {
                            pixelSprite(s.seatedCoding[0], scale: 2.5)
                                .position(x: 215, y: 84)
                        }
                        // Floating Codex orb + [X] badge above AGY main
                        pixelSprite(atlas.codexOrbFrames[0], scale: 2.1)
                            .position(x: 174, y: 74)
                        pixelSprite(atlas.badgeCodex[0], scale: 2.3)
                            .position(x: 230, y: 40)

                        // Swarm conference table
                        pixelSprite(atlas.swarmTableFrames[0], scale: 2.5)
                            .position(x: 215, y: 162)

                        // Crisp front-layer badges
                        ToolBadgePill(code: "AGY", accent: Color(red: 0.32, green: 0.72, blue: 1.0))
                            .position(x: 92, y: 196)
                        ToolBadgePill(code: "AGY", accent: Color(red: 0.32, green: 0.72, blue: 1.0))
                            .position(x: 215, y: 198)
                    }
                    .frame(width: 410, height: 240)
                    .position(x: 222, y: 210)

                    // Subtle connecting handoff line between AGY and CDX
                    Path { p in
                        p.move(to: CGPoint(x: 222, y: 318))
                        p.addLine(to: CGPoint(x: 222, y: 372))
                    }
                    .stroke(Color(red: 0.24, green: 0.90, blue: 0.60).opacity(0.42), style: StrokeStyle(lineWidth: 2, dash: [5, 5]))

                    // Bottom solo desk (Codex holding blue checkmark sign!)
                    ZStack {
                        if let s = cdxSprites {
                            pixelSprite(s.seatedSignCalm, scale: 2.5)
                                .position(x: 205, y: 82)
                        }
                        pixelSprite(atlas.badgeBlueSign, scale: 2.3)
                            .position(x: 233, y: 40)
                        pixelSprite(atlas.soloDeskFrames[0], scale: 2.6)
                            .position(x: 205, y: 122)
                        ToolBadgePill(code: "CDX", accent: Color(red: 0.24, green: 0.90, blue: 0.60))
                            .position(x: 205, y: 160)
                    }
                    .frame(width: 410, height: 185)
                    .position(x: 222, y: 428)
                }
                .frame(width: 444, height: 520)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .shadow(color: .black.opacity(0.55), radius: 28, y: 14)

                // Minimal bottom studio caption strip
                HStack(spacing: 10) {
                    StudioFooterPill(code: "AGY", label: "Antigravity", accent: Color(red: 0.32, green: 0.72, blue: 1.0))
                    StudioFooterPill(code: "CDX", label: "Codex", accent: Color(red: 0.24, green: 0.90, blue: 0.60))
                    Spacer()
                    Text("~/projects/web-platform")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.48))
                }
                .frame(width: 444)
            }
        }
    }
}

// MARK: - Plate 2: docs-archive Lights-Off Diorama (1120 x 920 px)

private struct SleepDioramaPlate: View {
    let snapshot: IslandSnapshot
    private var isEN: Bool { L10n.isEnglish }
    private let atlas = PixelArtAtlas.shared

    var body: some View {
        let sleeper = findWorker(snapshot: snapshot, projectName: "docs-archive", source: .codex, main: true)
        let sprites = sleeper.map { atlas.sprites(for: $0).1 }

        ZStack {
            StudioBackdrop(glowColor: Color(red: 0.35, green: 0.48, blue: 0.72), glowCenter: .center)

            VStack(spacing: 18) {
                ZStack(alignment: .top) {
                    RoomRugFloor(fillHex: 0x465263, weaveHex: 0x3E4959, borderHex: 0x323C4A)

                    DeptSignHeader(
                        title: "docs-archive",
                        ledColor: Color(white: 0.65, opacity: 0.55),
                        rightText: isEN ? "Idle" : "空闲熄灯",
                        rightColor: Color.white.opacity(0.62),
                        progress: 0.14,
                        progressColor: Color(red: 0.30, green: 0.85, blue: 0.60)
                    )
                    .padding(.horizontal, 14)
                    .padding(.top, 12)

                    pixelSprite(atlas.pottedPlant, scale: 2.3)
                        .opacity(0.56)
                        .position(x: 48, y: 92)

                    // Sleeping desk center stage
                    ZStack {
                        if let s = sprites {
                            pixelSprite(s.seatedSleepingBody, scale: 2.8)
                                .position(x: 205, y: 92)
                        }
                        pixelSprite(atlas.soloDeskFrames[0], scale: 2.8)
                            .brightness(-0.18)
                            .position(x: 205, y: 128)
                        if let s = sprites {
                            pixelSprite(s.deskSleepingHead[0], scale: 2.8)
                                .position(x: 205, y: 108)
                        }
                        pixelSprite(atlas.badgeZzz[0], scale: 2.5)
                            .position(x: 234, y: 60)
                        ToolBadgePill(code: "CDX", accent: Color(red: 0.24, green: 0.90, blue: 0.60).opacity(0.85))
                            .position(x: 205, y: 170)
                    }
                    .frame(width: 410, height: 220)
                    .position(x: 236, y: 202)
                }
                .frame(width: 472, height: 342)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .shadow(color: .black.opacity(0.62), radius: 26, y: 14)

                HStack(spacing: 8) {
                    Circle().fill(Color(red: 0.56, green: 0.64, blue: 0.78)).frame(width: 7, height: 7)
                    Text(isEN ? "0 running · Lights dim automatically" : "0 运行 · 全员空闲自动熄灯")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.68))
                    Spacer()
                    Text("~/projects/docs-archive")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.45))
                }
                .frame(width: 472)
            }
        }
    }
}

// MARK: - Plate 3: ml-pipeline Red-Light Approval Diorama (1120 x 920 px)

private struct AlertDioramaPlate: View {
    let snapshot: IslandSnapshot
    private var isEN: Bool { L10n.isEnglish }
    private let atlas = PixelArtAtlas.shared

    var body: some View {
        let ccMain = findWorker(snapshot: snapshot, projectName: "ml-pipeline", source: .claudeCode, main: true)
        let ccSide = findWorker(snapshot: snapshot, projectName: "ml-pipeline", source: .claudeCode, main: false)
        let mainSprites = ccMain.map { atlas.sprites(for: $0).1 }
        let sideSprites = ccSide.map { atlas.sprites(for: $0).1 }

        ZStack {
            StudioBackdrop(glowColor: Color(red: 1.0, green: 0.28, blue: 0.30), glowCenter: .center)

            VStack(spacing: 18) {
                ZStack(alignment: .top) {
                    RoomRugFloor(fillHex: 0xEFE5E5, weaveHex: 0xE7DADA, borderHex: 0xFF5A5F)

                    VStack(spacing: 9) {
                        DeptSignHeader(
                            title: "ml-pipeline",
                            ledColor: Color(red: 1.0, green: 0.28, blue: 0.34),
                            rightText: isEN ? "T1" : "团队1人",
                            rightColor: Color(red: 0.56, green: 0.88, blue: 0.99),
                            progress: 0.81,
                            progressColor: Color(red: 0.96, green: 0.62, blue: 0.34)
                        )
                        // Red waiting timer pill cleanly below room header
                        Text(isEN ? "CC · Reply · 14s" : "CC · 待回复 · 9s")
                            .font(isEN
                                  ? .system(size: 11, weight: .bold, design: .monospaced)
                                  : .system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(Color(red: 0.82, green: 0.16, blue: 0.16)))
                            .overlay(Capsule().stroke(Color.white.opacity(0.36), lineWidth: 1))
                            .shadow(color: Color(red: 1.0, green: 0.22, blue: 0.22).opacity(0.5), radius: 10, y: 2)
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 12)

                    pixelSprite(atlas.pottedPlant, scale: 2.3)
                        .position(x: 48, y: 108)

                    // Conference table + 2 CC workers + urgent badges
                    ZStack {
                        pixelSprite(atlas.activeRingAlert, scale: 2.3)
                            .position(x: 96, y: 162)
                        pixelSprite(atlas.chairSideRight, scale: 2.5)
                            .position(x: 82, y: 146)
                        if let s = sideSprites {
                            pixelSprite(s.seatedSideRight[0], scale: 2.6)
                                .position(x: 96, y: 138)
                        }
                        pixelSprite(atlas.badgeBgWait, scale: 2.2)
                            .position(x: 96, y: 94)

                        if let s = mainSprites {
                            pixelSprite(s.seatedHandRaising[0], scale: 2.6)
                                .position(x: 224, y: 88)
                        }
                        pixelSprite(atlas.badgeFlameWarn[0], scale: 2.2)
                            .position(x: 252, y: 66)
                        pixelSprite(atlas.badgeRedSign, scale: 2.3)
                            .position(x: 262, y: 36)

                        pixelSprite(atlas.swarmTableFrames[0], scale: 2.6)
                            .position(x: 224, y: 162)
                        pixelSprite(atlas.paperStackHigh, scale: 2.3)
                            .position(x: 318, y: 148)

                        // Crisp front-layer badges
                        ToolBadgePill(code: "CC", accent: Color(red: 0.96, green: 0.62, blue: 0.34))
                            .position(x: 96, y: 194)
                        ToolBadgePill(code: "CC", accent: Color(red: 0.96, green: 0.62, blue: 0.34))
                            .position(x: 224, y: 198)
                    }
                    .frame(width: 420, height: 230)
                    .position(x: 236, y: 218)
                }
                .frame(width: 472, height: 342)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .stroke(Color(red: 1.0, green: 0.34, blue: 0.32).opacity(0.9), lineWidth: 2.5)
                )
                .shadow(color: Color(red: 1.0, green: 0.25, blue: 0.25).opacity(0.45), radius: 28, y: 4)
                .overlay(alignment: .topTrailing) {
                    // Crisp paper plane arcing out past the top-right corner
                    Image(systemName: "paperplane.fill")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(Color(red: 1.0, green: 0.34, blue: 0.34))
                        .rotationEffect(.degrees(-12))
                        .padding(8)
                        .background(Circle().fill(Color(red: 14/255, green: 16/255, blue: 22/255).opacity(0.92)))
                        .overlay(Circle().stroke(Color(red: 1.0, green: 0.45, blue: 0.45).opacity(0.65), lineWidth: 1.2))
                        .offset(x: 12, y: -12)
                }

                HStack(spacing: 8) {
                    Circle().fill(Color(red: 1.0, green: 0.34, blue: 0.34)).frame(width: 7, height: 7)
                    Text(isEN ? "Reply needed · auth-fix unit tests passed — ready to commit?" : "待回复 · auth-fix 单元测试已通过，要不要顺手提交改动？")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.84))
                    Spacer()
                }
                .frame(width: 472)
            }
        }
    }
}

// MARK: - Plate 4: Clean 4-Tab Settings Studio Window (1120 x 700 px)

private struct SettingsStudioPlate: View {
    private var isEN: Bool { L10n.isEnglish }

    private struct ToolRow: Identifiable {
        let id: String
        let code: String
        let name: String
        let statusEN: String
        let statusZH: String
        let detected: Bool
        let accent: Color
    }

    private let tools: [ToolRow] = [
        ToolRow(id: "agy", code: "AGY", name: "Antigravity", statusEN: "Detected locally", statusZH: "本机已检测到", detected: true, accent: Color(red: 0.32, green: 0.72, blue: 1.0)),
        ToolRow(id: "cdx", code: "CDX", name: "Codex", statusEN: "Detected locally", statusZH: "本机已检测到", detected: true, accent: Color(red: 0.24, green: 0.90, blue: 0.60)),
        ToolRow(id: "cc", code: "CC", name: "Claude Code", statusEN: "Detected locally", statusZH: "本机已检测到", detected: true, accent: Color(red: 0.96, green: 0.62, blue: 0.34)),
        ToolRow(id: "cur", code: "CUR", name: "Cursor", statusEN: "Detected locally", statusZH: "本机已检测到", detected: true, accent: Color(red: 0.14, green: 0.83, blue: 0.93)),
        ToolRow(id: "wb", code: "WB", name: "WorkBuddy", statusEN: "Not found yet", statusZH: "暂未检测到", detected: false, accent: Color(red: 0.66, green: 0.33, blue: 0.97)),
    ]

    var body: some View {
        ZStack {
            StudioBackdrop(glowColor: Color(red: 0.32, green: 0.68, blue: 1.0), glowCenter: .top)

            VStack(spacing: 0) {
                // Window titlebar + 4-tab switcher
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Circle().fill(Color(white: 0.28)).frame(width: 9, height: 9)
                        Circle().fill(Color(white: 0.28)).frame(width: 9, height: 9)
                        Circle().fill(Color(white: 0.28)).frame(width: 9, height: 9)
                    }
                    Spacer()
                    let tabs: [(String, Bool)] = [
                        (isEN ? "General" : "常规", false),
                        (isEN ? "Tools" : "工具", true),
                        (isEN ? "AI Secretary" : "AI 秘书", false),
                        (isEN ? "Pro & Remote" : "Pro 与远程", false),
                    ]
                    HStack(spacing: 4) {
                        ForEach(tabs, id: \.0) { title, active in
                            Text(title)
                                .font(.system(size: 11, weight: active ? .semibold : .medium))
                                .foregroundStyle(active ? .white : .white.opacity(0.54))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(RoundedRectangle(cornerRadius: 6).fill(active ? Color.white.opacity(0.14) : .clear))
                        }
                    }
                    Spacer()
                    Text(isEN ? "Demo" : "演示")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(Color(red: 0.98, green: 0.72, blue: 0.36))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(Capsule().fill(Color(red: 0.98, green: 0.62, blue: 0.20).opacity(0.16)))
                }
                .padding(.horizontal, 14)
                .frame(height: 32)
                .background(Color(white: 1.0, opacity: 0.04))

                Divider().overlay(Color.white.opacity(0.08))

                // 5-tool rows
                VStack(spacing: 5) {
                    ForEach(tools) { tool in
                        HStack(spacing: 10) {
                            Text(tool.code)
                                .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(tool.accent)
                                .frame(width: 30, height: 20)
                                .background(RoundedRectangle(cornerRadius: 5).fill(tool.accent.opacity(0.16)))

                            VStack(alignment: .leading, spacing: 0.5) {
                                Text(tool.name)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.94))
                                Text(isEN ? tool.statusEN : tool.statusZH)
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(tool.detected ? Color(red: 0.30, green: 0.88, blue: 0.60) : .white.opacity(0.42))
                            }

                            Spacer()

                            HStack(spacing: 2) {
                                seg(isEN ? "Auto" : "自动", active: true)
                                seg(isEN ? "On" : "开启", active: false)
                                seg(isEN ? "Off" : "关闭", active: false)
                            }
                            .padding(2)
                            .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.06)))
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.035)))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.06), lineWidth: 1))
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 9)
                .padding(.bottom, 8)

                Divider().overlay(Color.white.opacity(0.07))

                // Default-OFF privacy footer
                HStack(spacing: 8) {
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color(red: 0.32, green: 0.86, blue: 0.72))
                    Text(isEN
                         ? "Read-only local scans · AI Secretary off by default"
                         : "纯只读本地扫描 · AI 秘书默认关闭，零后台上传")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white.opacity(0.68))
                    Spacer()
                }
                .padding(.horizontal, 14)
                .frame(height: 28)
            }
            .frame(width: 484)
            .background(RoundedRectangle(cornerRadius: 14).fill(Color(red: 18/255, green: 21/255, blue: 28/255)))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.14), lineWidth: 1))
            .shadow(color: .black.opacity(0.6), radius: 24, y: 12)
            .padding(.vertical, 18)
        }
    }

    private func seg(_ title: String, active: Bool) -> some View {
        Text(title)
            .font(.system(size: 10, weight: active ? .semibold : .medium))
            .foregroundStyle(active ? .white : .white.opacity(0.55))
            .padding(.horizontal, 9)
            .padding(.vertical, 3.5)
            .background(RoundedRectangle(cornerRadius: 5).fill(active ? Color.white.opacity(0.18) : .clear))
    }
}
#endif
