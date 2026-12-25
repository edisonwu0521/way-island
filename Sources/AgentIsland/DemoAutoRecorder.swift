import AgentIslandCore
import AppKit
import CoreGraphics
import ImageIO
import SpriteKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
enum DemoAutoRecorder {
    private static var timer: Timer?
    private static var isFinished = false

    static func start(outputGIFURL: URL, store: StateStore, hudController: HUDPanelController) {
        isFinished = false
        let outDir = outputGIFURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let suffix = L10n.isEnglish ? "-en" : "-zh"
        let overviewPNG = outDir.appendingPathComponent("preview-overview\(suffix).png")
        let inspectorPNG = outDir.appendingPathComponent("preview-inspector\(suffix).png")
        let settingsPNG = outDir.appendingPathComponent("preview-settings\(suffix).png")

        let fps = 8.0
        let frameDelay = 1.0 / fps
        let totalFrames = 112 // 14.0 seconds total
        let targetWidth = 960

        var frames: [CGImage] = []
        frames.reserveCapacity(totalFrames)

        var frameIndex = 0
        // Wait briefly for initial SpriteKit layout & SwiftUI render settle
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            store.activeSceneController?.reconcile(projects: store.filteredProjects, desktop: store.snapshot?.desktop)
            store.activeSceneController?.setActive(true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                let t = Timer.scheduledTimer(withTimeInterval: frameDelay, repeats: true) { timer in
                    Task { @MainActor in
                        guard !isFinished else {
                            timer.invalidate()
                            return
                        }
                        Self.applyStoryboard(frame: frameIndex, store: store)

                        if let img = Self.capturePanel(hudController: hudController, store: store, targetWidth: targetWidth) {
                            frames.append(img)
                            if frameIndex == 12 {
                                Self.savePNG(img, to: overviewPNG)
                            } else if frameIndex == 40 {
                                Self.savePNG(img, to: inspectorPNG)
                            } else if frameIndex == 104 {
                                Self.savePNG(img, to: settingsPNG)
                            }
                        }

                        frameIndex += 1
                        if frameIndex >= totalFrames {
                            isFinished = true
                            timer.invalidate()
                            Self.timer = nil
                            let ok = Self.writeAnimatedGIF(frames: frames, frameDelay: frameDelay, to: outputGIFURL)
                            print("DemoAutoRecorder: frames=\(frames.count) ok=\(ok) gif=\(outputGIFURL.path)")
                            if let attrs = try? FileManager.default.attributesOfItem(atPath: outputGIFURL.path),
                               let size = attrs[.size] as? Int64 {
                                print(String(format: "DemoAutoRecorder: gif_size=%.2f MB", Double(size) / 1_048_576.0))
                            }
                            NSApp.terminate(nil)
                        }
                    }
                }
                RunLoop.main.add(t, forMode: .common)
                Self.timer = t
            }
        }
    }

    private static func applyStoryboard(frame: Int, store: StateStore) {
        let projects = store.snapshot?.projects ?? []
        switch frame {
        case 0:
            // Full Agent HQ overview (4 rooms including lights-off room)
            store.showSettingsOverlay = false
            store.unpinInspector()
            store.selectProject(nil)
        case 22:
            // Pin Claude Code needs-reply worker + dispatch secretary check-in
            if let ml = projects.first(where: { $0.name == "ml-pipeline" }),
               let cc = ml.conversations.first,
               let worker = cc.workers.first {
                store.pinTarget(.worker(worker: worker, conversation: cc, projectName: ml.name))
                store.activeSceneController?.dispatchSecretaryCheckIn(workerId: worker.id)
            }
        case 46:
            // Zoom into web-platform shared AGY + CDX collaboration room
            store.activeSceneController?.endSecretaryCheckIn(immediate: true)
            store.unpinInspector()
            if let web = projects.first(where: { $0.name == "web-platform" }) {
                store.selectProject(web.id)
            }
        case 70:
            // Back to overview & inspect WorkBuddy 5-segment context bar + schedule
            store.selectProject(nil)
            if let ops = projects.first(where: { $0.name == "ops-automation" }),
               let wb = ops.conversations.first,
               let worker = wb.workers.first {
                store.pinTarget(.worker(worker: worker, conversation: wb, projectName: ops.name))
            }
        case 92:
            // Open settings overlay showing pluggable 4-harness toggles
            store.unpinInspector()
            store.showSettingsOverlay = true
        default:
            break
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
        let outW = targetWidth
        let outH = max(1, Int(round(bounds.height * scale)))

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

        // Background fill (matches dark HUD canvas)
        ctx.setFillColor(NSColor(calibratedRed: 0.055, green: 0.068, blue: 0.105, alpha: 1.0).cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: outW, height: outH))

        // 1. Render AppKit/SwiftUI view hierarchy
        if let rep = contentView.bitmapImageRepForCachingDisplay(in: bounds) {
            contentView.cacheDisplay(in: bounds, to: rep)
            if let uiCG = rep.cgImage {
                ctx.draw(uiCG, in: CGRect(x: 0, y: 0, width: outW, height: outH))
            }
        }

        // 2. Composite live Metal SpriteKit SKView texture into its exact coordinates (converting flipped NSHostingView Y -> CGContext bottom-left Y)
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
            let path = CGPath(roundedRect: destRect, cornerWidth: 18 * scale, cornerHeight: 18 * scale, transform: nil)
            ctx.addPath(path)
            ctx.clip()
            ctx.interpolationQuality = .high
            ctx.draw(skCG, in: destRect)
            ctx.restoreGState()

            // 3. When settings overlay is active, render it crisply above the composited SKView
            if store.showSettingsOverlay {
                let ovSize = NSSize(width: 340, height: 420)
                let host = NSHostingView(rootView:
                    SettingsPopoverView(store: store)
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(Color(red: 0.09, green: 0.11, blue: 0.16).opacity(0.98))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(Color.white.opacity(0.20), lineWidth: 1)
                        )
                        .environment(\.colorScheme, .dark)
                )
                host.frame = NSRect(origin: .zero, size: ovSize)
                host.layoutSubtreeIfNeeded()
                if let ovRep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: ovRep)
                    if let ovCG = ovRep.cgImage {
                        let pad: CGFloat = 18 * scale
                        let drawW = ovSize.width * scale
                        let drawH = ovSize.height * scale
                        let ovRect = CGRect(
                            x: destRect.maxX - drawW - pad,
                            y: destRect.maxY - drawH - pad,
                            width: drawW,
                            height: drawH
                        )
                        ctx.saveGState()
                        ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 18, color: NSColor.black.withAlphaComponent(0.55).cgColor)
                        let ovPath = CGPath(roundedRect: ovRect, cornerWidth: 16 * scale, cornerHeight: 16 * scale, transform: nil)
                        ctx.addPath(ovPath)
                        ctx.clip()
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
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            return
        }
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)
    }

    private static func writeAnimatedGIF(frames: [CGImage], frameDelay: Double, to url: URL) -> Bool {
        guard !frames.isEmpty,
              let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, frames.count, nil) else {
            return false
        }
        let fileProps: [String: Any] = [
            kCGImagePropertyGIFDictionary as String: [
                kCGImagePropertyGIFLoopCount as String: 0
            ]
        ]
        CGImageDestinationSetProperties(dest, fileProps as CFDictionary)
        let frameProps: [String: Any] = [
            kCGImagePropertyGIFDictionary as String: [
                kCGImagePropertyGIFDelayTime as String: frameDelay,
                kCGImagePropertyGIFUnclampedDelayTime as String: frameDelay
            ]
        ]
        for frame in frames {
            CGImageDestinationAddImage(dest, frame, frameProps as CFDictionary)
        }
        return CGImageDestinationFinalize(dest)
    }
}
