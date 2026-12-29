#if DEBUG || DEV_ASSET_TOOLS
import AgentIslandCore
import AVFoundation
import AppKit
import CoreGraphics
import CoreVideo
import ImageIO
import SpriteKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
enum DemoAutoRecorder {
    private static var timer: Timer?
    private static var isFinished = false

    static func start(outputURL: URL, store: StateStore, hudController: HUDPanelController) {
        isFinished = false
        let outDir = outputURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let isMP4 = (outputURL.pathExtension.lowercased() == "mp4")
        let noIntro = CommandLine.arguments.contains("--no-intro")
        let suffix = L10n.isEnglish ? "-en" : "-zh"
        let overviewPNG = outDir.appendingPathComponent("preview-overview\(suffix).png")
        let inspectorPNG = outDir.appendingPathComponent("preview-inspector\(suffix).png")
        let settingsPNG = outDir.appendingPathComponent("preview-settings\(suffix).png")

        let fps = isMP4 ? 16 : 8
        let frameDelay = 1.0 / Double(fps)
        let introFrames = (isMP4 && !noIntro) ? (fps * 2) : 0 // optional 2.0s hero intro on MP4
        let bodyFrames = fps * 14 // 14.0s Pixel HQ storyboard
        let totalFrames = introFrames + bodyFrames
        let targetWidth = isMP4 ? 1920 : 960
        let retinaPNGWidth = 2240
        let overviewFrameIdx = Int(1.5 * Double(fps))
        let inspectorFrameIdx = Int(5.0 * Double(fps))
        let settingsFrameIdx = Int(13.0 * Double(fps))

        var gifFrames: [CGImage] = []
        if !isMP4 { gifFrames.reserveCapacity(bodyFrames) }

        var mp4Writer: MP4StreamWriter?
        let heroCG: CGImage? = isMP4 ? loadHeroShowcaseCG(outDir: outDir) : nil

        var frameIndex = 0
        var lastMilestone = -1

        // Wait briefly for initial SpriteKit layout & SwiftUI render settle
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            store.activeSceneController?.reconcile(projects: store.filteredProjects, desktop: store.snapshot?.desktop)
            store.activeSceneController?.setActive(true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                var isCapturingFrame = false
                let t = Timer.scheduledTimer(withTimeInterval: frameDelay, repeats: true) { timer in
                    Task { @MainActor in
                        guard !isFinished else {
                            timer.invalidate()
                            return
                        }
                        guard !isCapturingFrame else { return }
                        isCapturingFrame = true
                        defer { isCapturingFrame = false }

                        var frameImg: CGImage?
                        if frameIndex < introFrames {
                            if let basePanel = Self.capturePanel(hudController: hudController, store: store, targetWidth: targetWidth) {
                                frameImg = Self.renderHeroIntroFrame(
                                    hero: heroCG,
                                    width: basePanel.width,
                                    height: basePanel.height,
                                    progress: Double(frameIndex) / Double(max(1, introFrames - 1))
                                )
                            }
                        } else {
                            let bodyIdx = frameIndex - introFrames
                            let sec = Double(bodyIdx) / Double(fps)
                            Self.applyStoryboard(seconds: sec, lastMilestone: &lastMilestone, store: store)

                            if let img = Self.capturePanel(hudController: hudController, store: store, targetWidth: targetWidth) {
                                frameImg = img
                            }
                            // Always export the 3 static showcase PNGs at crisp 2x Retina (2240px)
                            if bodyIdx == overviewFrameIdx {
                                if let hi = Self.capturePanel(hudController: hudController, store: store, targetWidth: retinaPNGWidth) {
                                    Self.savePNG(hi, to: overviewPNG)
                                }
                            } else if bodyIdx == inspectorFrameIdx {
                                if let hi = Self.capturePanel(hudController: hudController, store: store, targetWidth: retinaPNGWidth) {
                                    Self.savePNG(hi, to: inspectorPNG)
                                }
                            } else if bodyIdx == settingsFrameIdx {
                                if let hi = Self.capturePanel(hudController: hudController, store: store, targetWidth: retinaPNGWidth) {
                                    Self.savePNG(hi, to: settingsPNG)
                                }
                            }
                        }

                        if let frameImg {
                            if isMP4 {
                                if mp4Writer == nil {
                                    mp4Writer = MP4StreamWriter(
                                        outputURL: outputURL,
                                        width: frameImg.width & ~1,
                                        height: frameImg.height & ~1,
                                        fps: fps
                                    )
                                }
                                mp4Writer?.append(frameImg, frameIndex: frameIndex)
                            } else {
                                gifFrames.append(frameImg)
                            }
                        }

                        frameIndex += 1
                        if frameIndex >= totalFrames {
                            isFinished = true
                            timer.invalidate()
                            Self.timer = nil
                            if isMP4, let mp4Writer {
                                mp4Writer.finish { ok in
                                    Task { @MainActor in
                                        print("DemoAutoRecorder: mode=mp4 frames=\(frameIndex) ok=\(ok) out=\(outputURL.path)")
                                        Self.printSize(of: outputURL)
                                        NSApp.terminate(nil)
                                    }
                                }
                            } else {
                                let ok = Self.writeAnimatedGIF(frames: gifFrames, frameDelay: frameDelay, to: outputURL)
                                print("DemoAutoRecorder: mode=gif frames=\(gifFrames.count) ok=\(ok) out=\(outputURL.path)")
                                Self.printSize(of: outputURL)
                                NSApp.terminate(nil)
                            }
                        }
                    }
                }
                RunLoop.main.add(t, forMode: .common)
                Self.timer = t
            }
        }
    }

    private static func printSize(of url: URL) {
        if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
           let size = attrs[.size] as? Int64 {
            print(String(format: "DemoAutoRecorder: size=%.2f MB", Double(size) / 1_048_576.0))
        }
    }

    private static func loadHeroShowcaseCG(outDir: URL) -> CGImage? {
        let candidates = [
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("docs/assets/island-showcase.png"),
            outDir.appendingPathComponent("island-showcase.png"),
            outDir.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("docs/assets/island-showcase.png")
        ]
        for url in candidates where FileManager.default.fileExists(atPath: url.path) {
            if let src = CGImageSourceCreateWithURL(url as CFURL, nil),
               let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) {
                return cg
            }
        }
        return nil
    }

    private static func renderHeroIntroFrame(hero: CGImage?, width: Int, height: Int, progress: Double) -> CGImage? {
        let w = width & ~1
        let h = height & ~1
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.setFillColor(NSColor(calibratedRed: 0.055, green: 0.068, blue: 0.105, alpha: 1.0).cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        if let hero {
            let maxW = CGFloat(w) * 0.94
            let maxH = CGFloat(h) * 0.94
            let aspect = CGFloat(hero.width) / max(1, CGFloat(hero.height))
            var drawW = maxW
            var drawH = drawW / aspect
            if drawH > maxH {
                drawH = maxH
                drawW = drawH * aspect
            }
            // Subtle fade-in at start & crisp hold
            let alpha = min(1.0, progress * 3.5)
            ctx.setAlpha(alpha)
            let rect = CGRect(x: (CGFloat(w) - drawW) / 2, y: (CGFloat(h) - drawH) / 2, width: drawW, height: drawH)
            ctx.interpolationQuality = .high
            ctx.draw(hero, in: rect)
        }
        return ctx.makeImage()
    }

    private static func applyStoryboard(seconds: Double, lastMilestone: inout Int, store: StateStore) {
        let projects = store.snapshot?.projects ?? []
        let milestone: Int
        if seconds < 2.75 { milestone = 0 }
        else if seconds < 5.75 { milestone = 1 }
        else if seconds < 8.75 { milestone = 2 }
        else if seconds < 11.5 { milestone = 3 }
        else { milestone = 4 }

        guard milestone != lastMilestone else { return }
        lastMilestone = milestone

        switch milestone {
        case 0:
            store.showSettingsOverlay = false
            store.unpinInspector()
            store.selectProject(nil)
        case 1:
            if let ml = projects.first(where: { $0.name == "ml-pipeline" }),
               let cc = ml.conversations.first,
               let worker = cc.workers.first {
                store.pinTarget(.worker(worker: worker, conversation: cc, projectName: ml.name))
                store.activeSceneController?.dispatchSecretaryCheckIn(workerId: worker.id)
            }
        case 2:
            store.activeSceneController?.endSecretaryCheckIn(immediate: true)
            store.unpinInspector()
            if let web = projects.first(where: { $0.name == "web-platform" }) {
                store.selectProject(web.id)
            }
        case 3:
            store.selectProject(nil)
            if let ops = projects.first(where: { $0.name == "ops-automation" }),
               let wb = ops.conversations.first,
               let worker = wb.workers.first {
                store.pinTarget(.worker(worker: worker, conversation: wb, projectName: ops.name))
            }
        default:
            store.unpinInspector()
            store.showSettingsOverlay = true
        }
    }

    private static func capturePanel(hudController: HUDPanelController, store: StateStore, targetWidth: Int) -> CGImage? {
        guard let panel = hudController.panelWindow,
              let contentView = panel.contentView else {
            return nil
        }
        contentView.layoutSubtreeIfNeeded()
        let bounds = contentView.bounds
        guard bounds.width > 10, bounds.height > 10 else { return nil }

        let scale = CGFloat(targetWidth) / bounds.width
        let outW = targetWidth & ~1
        let outH = max(2, Int(round(bounds.height * scale)) & ~1)

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: outW,
            height: outH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        ctx.setFillColor(NSColor(calibratedRed: 0.055, green: 0.068, blue: 0.105, alpha: 1.0).cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: outW, height: outH))

        if let rep = contentView.bitmapImageRepForCachingDisplay(in: bounds) {
            contentView.cacheDisplay(in: bounds, to: rep)
            if let uiCG = rep.cgImage {
                ctx.draw(uiCG, in: CGRect(x: 0, y: 0, width: outW, height: outH))
            }
        }

        if let skView = findSKView(in: contentView),
           let scene = skView.scene,
           let tex = skView.texture(from: scene) {
            let skCG = tex.cgImage()
            let skFrame = skView.convert(skView.bounds, to: contentView)
            let cgY = contentView.isFlipped ? (bounds.height - skFrame.maxY) : skFrame.origin.y
            let destRect = CGRect(
                x: skFrame.origin.x * scale,
                y: cgY * scale,
                width: skFrame.size.width * scale,
                height: skFrame.size.height * scale
            )
            ctx.saveGState()
            ctx.addPath(CGPath(roundedRect: destRect, cornerWidth: 18 * scale, cornerHeight: 18 * scale, transform: nil))
            ctx.clip()
            ctx.interpolationQuality = .high
            ctx.draw(skCG, in: destRect)
            ctx.restoreGState()

            if store.showSettingsOverlay {
                let ovSize = NSSize(width: 356, height: 500)
                let host = NSHostingView(rootView:
                    SettingsPopoverView(store: store)
                        .frame(width: ovSize.width, height: ovSize.height)
                        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(red: 0.08, green: 0.09, blue: 0.12).opacity(0.98)))
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.white.opacity(0.18), lineWidth: 1))
                        .environment(\.colorScheme, .dark)
                )
                host.frame = NSRect(origin: .zero, size: ovSize)
                host.layoutSubtreeIfNeeded()
                let backingScale: CGFloat = 2.0
                if let ovRep = NSBitmapImageRep(
                    bitmapDataPlanes: nil,
                    pixelsWide: Int(ovSize.width * backingScale),
                    pixelsHigh: Int(ovSize.height * backingScale),
                    bitsPerSample: 8,
                    samplesPerPixel: 4,
                    hasAlpha: true,
                    isPlanar: false,
                    colorSpaceName: .deviceRGB,
                    bytesPerRow: 0,
                    bitsPerPixel: 0
                ) {
                    ovRep.size = ovSize
                    host.cacheDisplay(in: host.bounds, to: ovRep)
                    if let ovCG = ovRep.cgImage {
                        let pad: CGFloat = 18 * scale
                        let maxDrawH = destRect.height - pad * 2
                        let drawScale = min(scale, maxDrawH / ovSize.height)
                        let drawW = ovSize.width * drawScale
                        let drawH = ovSize.height * drawScale
                        let ovRect = CGRect(x: destRect.maxX - drawW - pad, y: destRect.maxY - drawH - pad, width: drawW, height: drawH)
                        ctx.saveGState()
                        ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 18, color: NSColor.black.withAlphaComponent(0.55).cgColor)
                        ctx.addPath(CGPath(roundedRect: ovRect, cornerWidth: 16 * drawScale, cornerHeight: 16 * drawScale, transform: nil))
                        ctx.clip()
                        ctx.interpolationQuality = .high
                        ctx.draw(ovCG, in: ovRect)
                        ctx.restoreGState()
                    }
                }
            }
        }
        return ctx.makeImage()
    }

    private static func findSKView(in view: NSView) -> InteractiveSKView? {
        if let sk = view as? InteractiveSKView { return sk }
        for sub in view.subviews {
            if let hit = findSKView(in: sub) { return hit }
        }
        return nil
    }

    private static func savePNG(_ image: CGImage, to url: URL) {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)
    }

    private static func writeAnimatedGIF(frames: [CGImage], frameDelay: Double, to url: URL) -> Bool {
        guard !frames.isEmpty,
              let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, frames.count, nil) else { return false }
        let fileProps: [String: Any] = [kCGImagePropertyGIFDictionary as String: [kCGImagePropertyGIFLoopCount as String: 0]]
        CGImageDestinationSetProperties(dest, fileProps as CFDictionary)
        let frameProps: [String: Any] = [
            kCGImagePropertyGIFDictionary as String: [
                kCGImagePropertyGIFDelayTime as String: frameDelay,
                kCGImagePropertyGIFUnclampedDelayTime as String: frameDelay
            ]
        ]
        for frame in frames { CGImageDestinationAddImage(dest, frame, frameProps as CFDictionary) }
        return CGImageDestinationFinalize(dest)
    }
}

private final class MP4StreamWriter {
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let width: Int
    private let height: Int
    private let fps: Int32
    private var started = false

    init?(outputURL: URL, width: Int, height: Int, fps: Int) {
        try? FileManager.default.removeItem(at: outputURL)
        guard let writer = try? AVAssetWriter(outputURL: outputURL, fileType: .mp4) else { return nil }
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 3_500_000,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
            ]
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        input.expectsMediaDataInRealTime = false
        let attrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32ARGB),
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: attrs)
        guard writer.canAdd(input) else { return nil }
        writer.add(input)
        self.writer = writer
        self.input = input
        self.adaptor = adaptor
        self.width = width
        self.height = height
        self.fps = Int32(fps)
    }

    func append(_ image: CGImage, frameIndex: Int) {
        if !started {
            guard writer.startWriting() else { return }
            writer.startSession(atSourceTime: .zero)
            started = true
        }
        var waited = 0
        while !input.isReadyForMoreMediaData && waited < 40 {
            usleep(5_000)
            waited += 1
        }
        guard input.isReadyForMoreMediaData, let pool = adaptor.pixelBufferPool else { return }
        var pb: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb) == kCVReturnSuccess, let buffer = pb else { return }
        CVPixelBufferLockBaseAddress(buffer, [])
        if let base = CVPixelBufferGetBaseAddress(buffer),
           let ctx = CGContext(
               data: base, width: width, height: height, bitsPerComponent: 8,
               bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
               space: CGColorSpaceCreateDeviceRGB(),
               bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue
           ) {
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        let pts = CMTime(value: Int64(frameIndex), timescale: fps)
        adaptor.append(buffer, withPresentationTime: pts)
    }

    func finish(completion: @escaping @Sendable (Bool) -> Void) {
        guard started else {
            completion(false)
            return
        }
        input.markAsFinished()
        writer.finishWriting {
            completion(self.writer.status == .completed)
        }
    }
}
#endif
