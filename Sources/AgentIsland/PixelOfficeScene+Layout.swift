import AgentIslandCore
import AppKit
import Combine
import SpriteKit
import SwiftUI


extension PixelOfficeSKScene {
    // MARK: - Native In-World Signage Builders

    func buildDepartmentSign(project: ProjectItem, width: CGFloat, isLightsOff: Bool = false) -> SKNode {
        let container = SKNode()
        container.name = "dept::\(project.id)"
        container.alpha = isLightsOff ? 0.54 : 1.0

        let h: CGFloat = 22
        let bg = SKShapeNode(rectOf: CGSize(width: width, height: h), cornerRadius: 4)
        bg.fillColor = NSColor(calibratedRed: 0.10, green: 0.13, blue: 0.18, alpha: 0.92)
        bg.strokeColor = NSColor(calibratedRed: 0.34, green: 0.42, blue: 0.56, alpha: 0.72)
        bg.lineWidth = 1.0
        bg.name = "dept::\(project.id)"
        container.addChild(bg)

        // Top subtle brass/slate architectural trim line
        let topTrim = SKSpriteNode(color: NSColor(calibratedRed: 0.78, green: 0.68, blue: 0.48, alpha: 0.45), size: CGSize(width: width - 12, height: 1))
        topTrim.position = CGPoint(x: 0, y: h / 2 - 1.5)
        container.addChild(topTrim)

        // Status LED
        let dotColor: NSColor
        if project.runningCount > 0 {
            dotColor = NSColor(calibratedRed: 0.22, green: 0.90, blue: 0.58, alpha: 1.0)
        } else if project.unreadCount > 0 {
            dotColor = NSColor(calibratedRed: 0.28, green: 0.78, blue: 0.98, alpha: 1.0)
        } else {
            dotColor = NSColor(calibratedWhite: 0.65, alpha: 0.45)
        }
        let dot = SKShapeNode(circleOfRadius: 3.3)
        dot.fillColor = dotColor
        dot.strokeColor = .clear
        dot.position = CGPoint(x: -width / 2 + 11, y: 1.0)
        dot.name = "dept::\(project.id)"
        container.addChild(dot)

        // Right-side compact live status counter (no $ costs, no zoom buttons)
        var statusParts: [String] = []
        if project.runningCount > 0 { statusParts.append(L10n.t("\(project.runningCount)跑", "\(project.runningCount)R")) }
        if project.unreadCount > 0 { statusParts.append(L10n.t("\(project.unreadCount)阅", "\(project.unreadCount)U")) }
        if project.swarmWorkerCount > 0 { statusParts.append(L10n.t("团队\(project.swarmWorkerCount)人", "T\(project.swarmWorkerCount)")) }
        let rightStr = statusParts.joined(separator: " ")

        let maxTitleChars = rightStr.isEmpty ? 20 : (rightStr.count > 8 ? 11 : 14)
        let titleLabel = SKLabelNode(fontNamed: "PingFangSC-Semibold")
        titleLabel.text = truncatedLabel(project.name, maxChars: maxTitleChars)
        titleLabel.fontSize = 10.5
        titleLabel.fontColor = .white
        titleLabel.horizontalAlignmentMode = .left
        titleLabel.verticalAlignmentMode = .center
        titleLabel.position = CGPoint(x: -width / 2 + 19, y: 1.0)
        titleLabel.name = "dept::\(project.id)"
        container.addChild(titleLabel)

        if !rightStr.isEmpty {
            let statusLabel = SKLabelNode(fontNamed: "Menlo-Bold")
            statusLabel.text = rightStr
            statusLabel.fontSize = 9.0
            if project.runningCount > 0 {
                statusLabel.fontColor = NSColor(calibratedRed: 0.36, green: 0.94, blue: 0.66, alpha: 1.0)
            } else if project.unreadCount > 0 {
                statusLabel.fontColor = NSColor(calibratedRed: 0.28, green: 0.78, blue: 0.98, alpha: 1.0)
            } else {
                statusLabel.fontColor = NSColor(calibratedRed: 0.56, green: 0.88, blue: 0.99, alpha: 1.0)
            }
            statusLabel.horizontalAlignmentMode = .right
            statusLabel.verticalAlignmentMode = .center
            statusLabel.position = CGPoint(x: width / 2 - 8, y: 1.0)
            statusLabel.name = "dept::\(project.id)"
            container.addChild(statusLabel)
        }

        // Inlaid bottom 2pt context gauge rim
        let barW = width - 10
        let barTrack = SKSpriteNode(color: NSColor(white: 1.0, alpha: 0.14), size: CGSize(width: barW, height: 2))
        barTrack.anchorPoint = CGPoint(x: 0, y: 0.5)
        barTrack.position = CGPoint(x: -barW / 2, y: -h / 2 + 2.5)
        container.addChild(barTrack)

        let pct = max(0.02, min(1.0, project.maxContextPct / 100.0))
        let fillCol = NSColor(Formatters.alertColor(project.maxAlertLevel))
        let barFill = SKSpriteNode(color: fillCol, size: CGSize(width: max(3, barW * pct), height: 2))
        barFill.anchorPoint = CGPoint(x: 0, y: 0.5)
        barFill.position = CGPoint(x: -barW / 2, y: -h / 2 + 2.5)
        container.addChild(barFill)

        return container
    }

    func buildLoungeSign(title: String, width: CGFloat) -> SKNode {
        let container = SKNode()
        let h: CGFloat = 22
        let bg = SKShapeNode(rectOf: CGSize(width: width, height: h), cornerRadius: 4)
        bg.fillColor = NSColor(calibratedRed: 0.16, green: 0.14, blue: 0.12, alpha: 0.90)
        bg.strokeColor = NSColor(calibratedRed: 0.74, green: 0.62, blue: 0.44, alpha: 0.65)
        bg.lineWidth = 1.0
        container.addChild(bg)

        let label = SKLabelNode(fontNamed: "PingFangSC-Semibold")
        label.text = title
        label.fontSize = 10.5
        label.fontColor = NSColor(calibratedRed: 0.96, green: 0.89, blue: 0.76, alpha: 1.0)
        label.horizontalAlignmentMode = .center
        label.verticalAlignmentMode = .center
        label.position = CGPoint(x: 0, y: 0)
        container.addChild(label)
        return container
    }

    func buildDeskNameplate(projectId: String, conv: ConversationItem, width: CGFloat, isSwarm: Bool, compactHeight: CGFloat = 21) -> (container: SKNode, bg: SKShapeNode, defaultStroke: NSColor) {
        let container = SKNode()
        let hitName = "conv::\(projectId)::\(conv.id)"
        container.name = hitName
        let h: CGFloat = compactHeight
        let bg = SKShapeNode(rectOf: CGSize(width: width, height: h), cornerRadius: 4)
        let defaultStroke = NSColor(
            calibratedRed: isSwarm ? 0.34 : 0.32,
            green: isSwarm ? 0.68 : 0.40,
            blue: isSwarm ? 0.86 : 0.54,
            alpha: isSwarm ? 0.78 : 0.65
        )
        bg.fillColor = NSColor(calibratedRed: 0.09, green: 0.12, blue: 0.17, alpha: 0.92)
        bg.strokeColor = defaultStroke
        bg.lineWidth = 0.9
        bg.name = hitName
        container.addChild(bg)

        // Status LED
        let dotColor: NSColor
        if conv.isUnread {
            dotColor = NSColor(calibratedRed: 0.28, green: 0.78, blue: 0.98, alpha: 1.0)
        } else if conv.isRunning {
            dotColor = NSColor(calibratedRed: 0.22, green: 0.90, blue: 0.58, alpha: 1.0)
        } else {
            dotColor = NSColor(calibratedWhite: 0.65, alpha: 0.45)
        }
        let dot = SKShapeNode(circleOfRadius: 2.4)
        dot.fillColor = dotColor
        dot.strokeColor = .clear
        dot.position = CGPoint(x: -width / 2 + 7, y: 2.5)
        container.addChild(dot)

        // Source badge pill (AGY / CDX / CC / WB)
        let badgeW: CGFloat = conv.source.shortCode.count >= 3 ? 21 : 17
        let srcBg = SKShapeNode(rectOf: CGSize(width: badgeW, height: 10), cornerRadius: 3)
        srcBg.fillColor = conv.source.nsAccentColor.withAlphaComponent(0.24)
        srcBg.strokeColor = conv.source.nsAccentColor.withAlphaComponent(0.55)
        srcBg.lineWidth = 0.5
        srcBg.position = CGPoint(x: -width / 2 + 12 + badgeW / 2, y: 2.5)
        container.addChild(srcBg)

        let srcLbl = SKLabelNode(fontNamed: "Menlo-Bold")
        srcLbl.text = conv.source.shortCode
        srcLbl.fontSize = 5.6
        srcLbl.fontColor = conv.source.nsAccentColor
        srcLbl.horizontalAlignmentMode = .center
        srcLbl.verticalAlignmentMode = .center
        srcLbl.position = srcBg.position
        container.addChild(srcLbl)

        // Conversation title (no $ cost), sized conservatively so wide CJK titles never collide with right-aligned token count
        let tokText = conv.telemetry.map { Formatters.tokens($0.usedTokens) } ?? ""
        let isCompactWidth = width < 135
        let maxChars = isSwarm
            ? (tokText.isEmpty ? (isCompactWidth ? 10 : 14) : (isCompactWidth ? 7 : 11))
            : (tokText.isEmpty ? 10 : 7)
        let titleLabel = SKLabelNode(fontNamed: "PingFangSC-Semibold")
        titleLabel.text = truncatedLabel(conv.title, maxChars: maxChars)
        titleLabel.fontSize = 8.0
        titleLabel.fontColor = .white
        titleLabel.horizontalAlignmentMode = .left
        titleLabel.verticalAlignmentMode = .center
        titleLabel.position = CGPoint(x: -width / 2 + 14.5 + badgeW, y: 2.5)
        container.addChild(titleLabel)

        if let tel = conv.telemetry {
            let tokLabel = SKLabelNode(fontNamed: "Menlo-Bold")
            tokLabel.text = Formatters.tokens(tel.usedTokens)
            tokLabel.fontSize = 7.2
            tokLabel.fontColor = (tel.alertLevel == "ok")
                ? NSColor(white: 0.85, alpha: 0.82)
                : NSColor(Formatters.alertColor(tel.alertLevel))
            tokLabel.horizontalAlignmentMode = .right
            tokLabel.verticalAlignmentMode = .center
            tokLabel.position = CGPoint(x: width / 2 - 5, y: 2.5)
            container.addChild(tokLabel)

            // Inlaid segmented context bar along bottom rim
            let barW = width - 8
            let limit = max(1, tel.limitTokens)
            let barY = -h / 2 + 4.0

            let track = SKSpriteNode(color: NSColor(white: 1.0, alpha: 0.14), size: CGSize(width: barW, height: 3.0))
            track.anchorPoint = CGPoint(x: 0, y: 0.5)
            track.position = CGPoint(x: -barW / 2, y: barY)
            container.addChild(track)

            var curX = -barW / 2
            for seg in tel.segments {
                let ratio = max(0.0, min(1.0, Double(seg.tokens) / Double(limit)))
                let segW = CGFloat(ratio) * barW
                if segW >= 0.8 {
                    let segNode = SKSpriteNode(color: NSColor(seg.color), size: CGSize(width: segW, height: 3.0))
                    segNode.anchorPoint = CGPoint(x: 0, y: 0.5)
                    segNode.position = CGPoint(x: curX, y: barY)
                    container.addChild(segNode)
                    curX += segW
                }
            }
        }

        return (container, bg, defaultStroke)
    }

    func buildLoungeBay(in rect: CGRect, desktop: DesktopStatus?) {
        let atlas = PixelArtAtlas.shared
        let rug = SKSpriteNode(
            texture: atlas.rugTexture(index: 6, artWidth: Int(rect.width / 2), artHeight: Int(rect.height / 2)),
            size: rect.size
        )
        rug.position = CGPoint(x: rect.midX, y: rect.midY)
        rug.zPosition = 4
        propsLayer.addChild(rug)
        addBayDividers(for: rect)

        let titleStr: String
        if let d = desktop {
            if d.online {
                titleStr = d.gpuUtilPct >= 15
                    ? L10n.t("☕ 茶水间 · \(d.gpuName) \(Int(round(d.gpuUtilPct)))%", "☕ Lounge · \(d.gpuName) \(Int(round(d.gpuUtilPct)))%")
                    : L10n.t("☕ 茶水间 · \(d.name)在线", "☕ Lounge · \(d.name) Online")
            } else {
                titleStr = L10n.t("☕ 茶水间 · \(d.name)离线", "☕ Lounge · \(d.name) Offline")
            }
        } else {
            titleStr = L10n.t("☕ 咖啡茶水间 · Lounge", "☕ Coffee Lounge")
        }
        let loungeSign = buildLoungeSign(title: titleStr, width: rect.width - 10)
        loungeSign.position = CGPoint(x: rect.midX, y: rect.maxY - 14)
        if desktop != nil {
            loungeSign.name = "desktop::remote-gpu"
        }
        signageLayer.addChild(loungeSign)

        let bar = SKSpriteNode(texture: atlas.espressoBar[0], size: CGSize(width: 86, height: 46))
        bar.position = CGPoint(x: rect.midX - 46, y: rect.maxY - 62)
        bar.zPosition = zForY(bar.position.y)
        propsLayer.addChild(bar)
        animatedEspresso = bar

        for sx in [-66.0, -38.0] {
            let stool = SKSpriteNode(texture: atlas.barStool, size: CGSize(width: 18, height: 22))
            stool.position = CGPoint(x: rect.midX + sx, y: rect.maxY - 92)
            stool.zPosition = zForY(stool.position.y)
            propsLayer.addChild(stool)
        }

        let cooler = SKSpriteNode(texture: atlas.waterCooler, size: CGSize(width: 22, height: 40))
        cooler.position = CGPoint(x: rect.maxX - 24, y: rect.maxY - 60)
        cooler.zPosition = zForY(cooler.position.y)
        propsLayer.addChild(cooler)

        let sofa = SKSpriteNode(texture: atlas.loungeSofa, size: CGSize(width: 68, height: 36))
        sofa.position = CGPoint(x: rect.midX - 58, y: rect.minY + 58)
        sofa.zPosition = zForY(sofa.position.y)
        propsLayer.addChild(sofa)

        let coffeeTbl = SKSpriteNode(texture: atlas.coffeeTable, size: CGSize(width: 38, height: 22))
        coffeeTbl.position = CGPoint(x: rect.midX - 58, y: rect.minY + 92)
        coffeeTbl.zPosition = zForY(coffeeTbl.position.y)
        propsLayer.addChild(coffeeTbl)

        let plant = SKSpriteNode(texture: atlas.pottedPlant, size: CGSize(width: 22, height: 30))
        plant.position = CGPoint(x: rect.minX + 14, y: rect.minY + 24)
        plant.zPosition = zForY(plant.position.y)
        propsLayer.addChild(plant)

        // Optional Remote GPU Rig Corner (only shown when configured in settings)
        if let desktop {
            let isOnline = desktop.online
            let gpuPct = desktop.gpuUtilPct
            let vramUsed = desktop.vramUsedGb
            let hasActiveProcs = desktop.activeProcesses.contains(where: { $0 != "WSL2 Container" })
            let isGpuRunning = isOnline && (gpuPct >= 8.0 || vramUsed >= 2.0 || hasActiveProcs)
            let isHighLoad = isOnline && gpuPct >= 60.0
            let rigFrame = !isOnline ? 0 : (isHighLoad ? 4 : (isGpuRunning ? 2 : 1))
            let rigPos = CGPoint(x: rect.midX + 58, y: rect.minY + 98)
            let rig = SKSpriteNode(texture: atlas.desktopRigFrames[rigFrame], size: CGSize(width: 72, height: 56))
            rig.position = rigPos
            rig.zPosition = zForY(rig.position.y)
            rig.name = "desktop::remote-gpu"
            propsLayer.addChild(rig)
            animatedDesktopRig = (node: rig, pos: rigPos, online: isOnline, running: isGpuRunning, highLoad: isHighLoad)

            let gpuGauge = buildDesktopMiniGauge(desktop: desktop, width: 100)
            gpuGauge.position = CGPoint(x: rect.midX + 58, y: rect.minY + 48)
            gpuGauge.zPosition = 45
            propsLayer.addChild(gpuGauge)
            refreshDesktopTheaterBubble()
        } else {
            animatedDesktopRig = nil
            desktopGaugeBorder = nil
            let extraPlant = SKSpriteNode(texture: atlas.pottedPlant, size: CGSize(width: 24, height: 32))
            extraPlant.position = CGPoint(x: rect.midX + 58, y: rect.minY + 62)
            extraPlant.zPosition = zForY(extraPlant.position.y)
            propsLayer.addChild(extraPlant)
        }
    }

    func updateTheaterBubbles(_ bubbles: [String: String]) {
        latestTheaterBubbles = bubbles
        for (wid, node) in employees {
            node.setTheaterBubble(bubbles[wid])
        }
        refreshDesktopTheaterBubble()
    }

    func refreshDesktopTheaterBubble() {
        desktopTheaterBubbleNode?.removeFromParent()
        desktopTheaterBubbleNode = nil
        guard let deskRig = animatedDesktopRig,
              let text = latestTheaterBubbles["desktop"]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else {
            return
        }
        let container = SKNode()
        container.position = CGPoint(x: deskRig.pos.x, y: deskRig.pos.y + 42)
        container.zPosition = 1850
        let label = SKLabelNode(fontNamed: "PingFangSC-Medium")
        label.text = text
        label.fontSize = 8.5
        label.fontColor = NSColor.white.withAlphaComponent(0.95)
        label.horizontalAlignmentMode = .center
        label.verticalAlignmentMode = .center
        let w = max(44, label.frame.width + 12)
        let h: CGFloat = 17
        let bg = SKShapeNode(rectOf: CGSize(width: w, height: h), cornerRadius: 5)
        bg.fillColor = NSColor(calibratedRed: 0.06, green: 0.09, blue: 0.16, alpha: 0.90)
        bg.strokeColor = NSColor(calibratedRed: 0.30, green: 0.90, blue: 0.68, alpha: 0.55)
        bg.lineWidth = 0.9
        container.addChild(bg)
        container.addChild(label)
        propsLayer.addChild(container)
        desktopTheaterBubbleNode = container
    }

    func buildDesktopMiniGauge(desktop: DesktopStatus?, width: CGFloat) -> SKNode {
        let container = SKNode()
        container.name = "desktop::remote-gpu"
        let h: CGFloat = 24
        let isOnline = desktop?.online ?? false
        let gpuPct = desktop?.gpuUtilPct ?? 0.0
        let vramUsed = desktop?.vramUsedGb ?? 0.0
        let vramTot = desktop?.vramTotalGb ?? 24.0

        let bg = SKShapeNode(rectOf: CGSize(width: width, height: h), cornerRadius: 4)
        bg.fillColor = NSColor(calibratedRed: 0.09, green: 0.12, blue: 0.17, alpha: 0.92)
        bg.strokeColor = isOnline
            ? (gpuPct >= 60 ? NSColor(calibratedRed: 0.98, green: 0.44, blue: 0.36, alpha: 0.85) : NSColor(calibratedRed: 0.25, green: 0.86, blue: 0.65, alpha: 0.72))
            : NSColor(calibratedWhite: 0.55, alpha: 0.40)
        bg.lineWidth = 0.9
        bg.name = "desktop::remote-gpu"
        desktopGaugeBorder = bg
        container.addChild(bg)

        let dot = SKShapeNode(circleOfRadius: 2.5)
        dot.fillColor = isOnline
            ? (gpuPct >= 60 ? NSColor(calibratedRed: 0.98, green: 0.45, blue: 0.36, alpha: 1.0) : NSColor(calibratedRed: 0.24, green: 0.90, blue: 0.58, alpha: 1.0))
            : NSColor(calibratedWhite: 0.65, alpha: 0.45)
        dot.strokeColor = .clear
        dot.position = CGPoint(x: -width / 2 + 8, y: 4.5)
        dot.name = "desktop::remote-gpu"
        container.addChild(dot)

        let title = SKLabelNode(fontNamed: "Menlo-Bold")
        title.text = String((desktop?.gpuName ?? "GPU").prefix(10))
        title.fontSize = 8.0
        title.fontColor = .white
        title.horizontalAlignmentMode = .left
        title.verticalAlignmentMode = .center
        title.position = CGPoint(x: -width / 2 + 14, y: 4.5)
        title.name = "desktop::remote-gpu"
        container.addChild(title)

        let rightLbl = SKLabelNode(fontNamed: "Menlo-Bold")
        rightLbl.text = isOnline ? String(format: "GPU %.0f%%", gpuPct) : L10n.t("离线", "Offline")
        rightLbl.fontSize = 7.8
        rightLbl.fontColor = isOnline
            ? (gpuPct >= 60 ? NSColor(calibratedRed: 0.99, green: 0.55, blue: 0.40, alpha: 1.0) : NSColor(calibratedRed: 0.38, green: 0.94, blue: 0.68, alpha: 1.0))
            : NSColor(calibratedWhite: 0.70, alpha: 0.75)
        rightLbl.horizontalAlignmentMode = .right
        rightLbl.verticalAlignmentMode = .center
        rightLbl.position = CGPoint(x: width / 2 - 6, y: 4.5)
        rightLbl.name = "desktop::remote-gpu"
        container.addChild(rightLbl)

        let subLbl = SKLabelNode(fontNamed: "PingFangSC-Regular")
        subLbl.text = isOnline ? String(format: L10n.t("显存 %.1f/%.0fG", "VRAM %.1f/%.0fG"), vramUsed, vramTot) : (desktop?.name ?? L10n.t("远程主机", "Remote GPU"))
        subLbl.fontSize = 7.2
        subLbl.fontColor = NSColor(calibratedWhite: 0.85, alpha: 0.72)
        subLbl.horizontalAlignmentMode = .left
        subLbl.verticalAlignmentMode = .center
        subLbl.position = CGPoint(x: -width / 2 + 7, y: -4.2)
        subLbl.name = "desktop::remote-gpu"
        container.addChild(subLbl)

        let barW = width - 10
        let track = SKSpriteNode(color: NSColor(white: 1.0, alpha: 0.14), size: CGSize(width: barW, height: 2.5))
        track.anchorPoint = CGPoint(x: 0, y: 0.5)
        track.position = CGPoint(x: -barW / 2, y: -h / 2 + 2.5)
        container.addChild(track)

        let pct = isOnline ? max(0.03, min(1.0, gpuPct / 100.0)) : 0.0
        if pct > 0 {
            let fillCol = gpuPct >= 60
                ? NSColor(calibratedRed: 0.98, green: 0.42, blue: 0.36, alpha: 1.0)
                : (gpuPct >= 15 ? NSColor(calibratedRed: 0.98, green: 0.74, blue: 0.28, alpha: 1.0) : NSColor(calibratedRed: 0.25, green: 0.88, blue: 0.62, alpha: 1.0))
            let barFill = SKSpriteNode(color: fillCol, size: CGSize(width: max(3, barW * pct), height: 2.5))
            barFill.anchorPoint = CGPoint(x: 0, y: 0.5)
            barFill.position = CGPoint(x: -barW / 2, y: -h / 2 + 2.5)
            container.addChild(barFill)
        }

        return container
    }

    func addBayDividers(for rect: CGRect) {
        let atlas = PixelArtAtlas.shared
        // Side glass dividers along vertical edges (left & right)
        for dy in stride(from: rect.minY + 34, to: rect.maxY - 26, by: 62) {
            let vL = SKSpriteNode(texture: atlas.partitionV, size: CGSize(width: 10, height: 56))
            vL.position = CGPoint(x: rect.minX - 4, y: dy)
            vL.zPosition = zForY(dy)
            propsLayer.addChild(vL)

            let vR = SKSpriteNode(texture: atlas.partitionV, size: CGSize(width: 10, height: 56))
            vR.position = CGPoint(x: rect.maxX + 4, y: dy)
            vR.zPosition = zForY(dy)
            propsLayer.addChild(vR)
        }

        // Low front glass divider beside corridor, leaving wide 120pt center doorway
        let facingCorridorBottom = rect.minY > corridorY
        let wallY = facingCorridorBottom ? rect.minY + 2 : rect.maxY - 2
        let leftSeg = SKSpriteNode(texture: atlas.partitionH, size: CGSize(width: 56, height: 18))
        leftSeg.position = CGPoint(x: rect.minX + 32, y: wallY)
        leftSeg.zPosition = zForY(wallY)
        propsLayer.addChild(leftSeg)

        let rightSeg = SKSpriteNode(texture: atlas.partitionH, size: CGSize(width: 56, height: 18))
        rightSeg.position = CGPoint(x: rect.maxX - 32, y: wallY)
        rightSeg.zPosition = zForY(wallY)
        propsLayer.addChild(rightSeg)
    }

    func computeConvPlacements(for convs: [ConversationItem], in rect: CGRect) -> [(ConversationItem, CGPoint, Bool)] {
        guard !convs.isEmpty else { return [] }
        let hasSwarm = convs.contains(where: { $0.isSwarm })

        if hasSwarm {
            var result: [(ConversationItem, CGPoint, Bool)] = []
            if let firstSwarmIdx = convs.firstIndex(where: { $0.isSwarm }) {
                let swarmConv = convs[firstSwarmIdx]
                let others = convs.enumerated().filter { $0.offset != firstSwarmIdx }.map { $0.element }
                let swarmY = others.isEmpty ? rect.midY - 2 : (rect.maxY - 88)
                result.append((swarmConv, CGPoint(x: rect.midX, y: swarmY), true))

                let soloY = rect.minY + 46
                for (i, sc) in others.prefix(2).enumerated() {
                    let sx = others.count == 1 ? rect.midX : (i == 0 ? rect.midX - 58 : rect.midX + 58)
                    result.append((sc, CGPoint(x: sx, y: soloY), false))
                }
            }
            return result
        }

        // Solo desks grid (1..4 desks with crisp 34pt central vertical aisle + nameplate breathing room)
        switch convs.count {
        case 1:
            return [(convs[0], CGPoint(x: rect.midX, y: rect.midY - 6), false)]
        case 2:
            return [
                (convs[0], CGPoint(x: rect.midX - 58, y: rect.midY - 6), false),
                (convs[1], CGPoint(x: rect.midX + 58, y: rect.midY - 6), false),
            ]
        case 3:
            return [
                (convs[0], CGPoint(x: rect.midX - 58, y: rect.maxY - 64), false),
                (convs[1], CGPoint(x: rect.midX + 58, y: rect.maxY - 64), false),
                (convs[2], CGPoint(x: rect.midX, y: rect.minY + 56), false),
            ]
        default:
            return [
                (convs[0], CGPoint(x: rect.midX - 58, y: rect.maxY - 64), false),
                (convs[1], CGPoint(x: rect.midX + 58, y: rect.maxY - 64), false),
                (convs[2], CGPoint(x: rect.midX - 58, y: rect.minY + 56), false),
                (convs[3], CGPoint(x: rect.midX + 58, y: rect.minY + 56), false),
            ]
        }
    }

    func soloExitWaypoints(seatPos: CGPoint, centerPt: CGPoint, in rect: CGRect, doorY: CGFloat) -> [CGPoint] {
        let centerAisleX = rect.midX
        if abs(centerPt.x - centerAisleX) < 12 {
            // Centered desk: walk around left edge of desk to doorway, never through desk
            let sideX = centerPt.x - 56
            return [
                CGPoint(x: seatPos.x, y: centerPt.y + 18),
                CGPoint(x: sideX, y: centerPt.y + 18),
                CGPoint(x: sideX, y: doorY),
                CGPoint(x: centerAisleX, y: doorY),
                CGPoint(x: centerAisleX, y: corridorY),
            ]
        }
        // Left/right desk: step behind chair cleanly into the 48pt center vertical aisle
        return [
            CGPoint(x: seatPos.x, y: centerPt.y + 24),
            CGPoint(x: centerAisleX, y: centerPt.y + 24),
            CGPoint(x: centerAisleX, y: doorY),
            CGPoint(x: centerAisleX, y: corridorY),
        ]
    }

    func swarmSeats(
        around center: CGPoint,
        tableSize: CGSize,
        in rect: CGRect,
        doorY: CGFloat,
        crossY: CGFloat,
        deskZ: CGFloat,
        workers: [WorkerItem]
    ) -> [SeatAnchor] {
        let leftLaneX = rect.minX + 14
        let rightLaneX = rect.maxX - 14
        let centerAisleX = rect.midX
        let halfW = tableSize.width * 0.5
        let halfH = tableSize.height * 0.5

        func northExit(seatX: CGFloat) -> [CGPoint] {
            let laneX = seatX <= center.x ? leftLaneX : rightLaneX
            return [
                CGPoint(x: seatX, y: center.y + halfH + 6),
                CGPoint(x: laneX, y: center.y + halfH + 6),
                CGPoint(x: laneX, y: crossY),
                CGPoint(x: centerAisleX, y: crossY),
                CGPoint(x: centerAisleX, y: doorY),
                CGPoint(x: centerAisleX, y: corridorY),
            ]
        }

        func southExit(seatX: CGFloat) -> [CGPoint] {
            return [
                CGPoint(x: seatX, y: crossY),
                CGPoint(x: centerAisleX, y: crossY),
                CGPoint(x: centerAisleX, y: doorY),
                CGPoint(x: centerAisleX, y: corridorY),
            ]
        }

        func sideExit(isWest: Bool, seatY: CGFloat) -> [CGPoint] {
            let laneX = isWest ? leftLaneX : rightLaneX
            return [
                CGPoint(x: laneX, y: seatY),
                CGPoint(x: laneX, y: crossY),
                CGPoint(x: centerAisleX, y: crossY),
                CGPoint(x: centerAisleX, y: doorY),
                CGPoint(x: centerAisleX, y: corridorY),
            ]
        }

        // Seat 0 ALWAYS belongs to 主对话 at exact Top-Center of the table
        var result: [SeatAnchor] = [
            SeatAnchor(
                seatPos: CGPoint(x: center.x, y: center.y + halfH - 12),
                facing: .northOfDesk,
                deskZ: deskZ,
                overlayPos: CGPoint(x: center.x, y: center.y + halfH - 22),
                exitWaypoints: northExit(seatX: center.x)
            )
        ]

        // Remaining Swarm teammates fill West, East, and South edges cleanly (never North!)
        let teammateCount = max(0, workers.count - 1)
        guard teammateCount > 0 else { return result }

        let westCount: Int = teammateCount >= 8 ? 3 : (teammateCount >= 5 ? 2 : (teammateCount >= 1 ? 1 : 0))
        let eastCount: Int = teammateCount >= 8 ? 3 : (teammateCount >= 5 ? 2 : (teammateCount >= 2 ? 1 : 0))
        let southCount = max(0, teammateCount - westCount - eastCount)

        let westX = center.x - halfW - 6
        let eastX = center.x + halfW + 6
        let southY = center.y - halfH - 12

        func sideYs(count: Int) -> [CGFloat] {
            switch count {
            case 1: return [center.y - 10]
            case 2: return [center.y + 8, center.y - 26]
            default: return [center.y + 18, center.y - 6, center.y - 30]
            }
        }

        for sy in sideYs(count: westCount).prefix(westCount) {
            result.append(SeatAnchor(
                seatPos: CGPoint(x: westX, y: sy),
                facing: .westOfTable,
                deskZ: deskZ,
                overlayPos: .zero,
                exitWaypoints: sideExit(isWest: true, seatY: sy)
            ))
        }
        for sy in sideYs(count: eastCount).prefix(eastCount) {
            result.append(SeatAnchor(
                seatPos: CGPoint(x: eastX, y: sy),
                facing: .eastOfTable,
                deskZ: deskZ,
                overlayPos: .zero,
                exitWaypoints: sideExit(isWest: false, seatY: sy)
            ))
        }
        if southCount > 0 {
            let span = max(44, tableSize.width - 42)
            for idx in 0..<southCount {
                let t = southCount == 1 ? 0.5 : Double(idx) / Double(southCount - 1)
                let sx = (center.x - span * 0.5) + span * CGFloat(t)
                result.append(SeatAnchor(
                    seatPos: CGPoint(x: sx, y: southY),
                    facing: .southOfTable,
                    deskZ: deskZ,
                    overlayPos: .zero,
                    exitWaypoints: southExit(seatX: sx)
                ))
            }
        }
        return result
    }

    func addChair(for seat: SeatAnchor) {
        let atlas = PixelArtAtlas.shared
        switch seat.facing {
        case .northOfDesk:
            let chair = SKSpriteNode(texture: atlas.chairBackNorth, size: CGSize(width: 32, height: 24))
            chair.anchorPoint = CGPoint(x: 0.5, y: 0.0)
            chair.position = CGPoint(x: seat.seatPos.x, y: seat.seatPos.y + 4)
            chair.zPosition = seat.deskZ - 3
            propsLayer.addChild(chair)
        case .southOfTable:
            let chair = SKSpriteNode(texture: atlas.chairFrontSouth, size: CGSize(width: 32, height: 20))
            chair.anchorPoint = CGPoint(x: 0.5, y: 0.0)
            chair.position = CGPoint(x: seat.seatPos.x, y: seat.seatPos.y - 6)
            chair.zPosition = seat.deskZ + 8 // drawn in front of lower back!
            propsLayer.addChild(chair)
        case .westOfTable:
            let chair = SKSpriteNode(texture: atlas.chairSideRight, size: CGSize(width: 24, height: 32))
            chair.anchorPoint = CGPoint(x: 0.5, y: 0.0)
            chair.position = CGPoint(x: seat.seatPos.x - 6, y: seat.seatPos.y - 2)
            chair.zPosition = seat.deskZ + 1
            propsLayer.addChild(chair)
        case .eastOfTable:
            let chair = SKSpriteNode(texture: atlas.chairSideLeft, size: CGSize(width: 24, height: 32))
            chair.anchorPoint = CGPoint(x: 0.5, y: 0.0)
            chair.position = CGPoint(x: seat.seatPos.x + 6, y: seat.seatPos.y - 2)
            chair.zPosition = seat.deskZ + 1
            propsLayer.addChild(chair)
        }
    }


    func buildSameTablePerimeterRoute(
        from sender: SeatAnchor,
        to target: WorkerRouteTarget
    ) -> [CGPoint] {
        guard let center = target.tableCenter, let tSize = target.tableSize else { return [] }
        let leftX = target.bayRect.minX + 16
        let rightX = target.bayRect.maxX - 16
        let topY = min(target.bayRect.maxY - 34, center.y + tSize.height * 0.5 + 10)
        let bottomY = target.crossY ?? (center.y - tSize.height * 0.5 - 32)

        let tl = CGPoint(x: leftX, y: topY)
        let tr = CGPoint(x: rightX, y: topY)
        let br = CGPoint(x: rightX, y: bottomY)
        let bl = CGPoint(x: leftX, y: bottomY)

        func project(_ pos: CGPoint, _ facing: SeatFacing) -> (edge: Int, point: CGPoint) {
            switch facing {
            case .northOfDesk:
                return (0, CGPoint(x: max(leftX, min(rightX, pos.x)), y: topY))
            case .eastOfTable:
                return (1, CGPoint(x: rightX, y: max(bottomY, min(topY, pos.y))))
            case .southOfTable:
                return (2, CGPoint(x: max(leftX, min(rightX, pos.x)), y: bottomY))
            case .westOfTable:
                return (3, CGPoint(x: leftX, y: max(bottomY, min(topY, pos.y))))
            }
        }

        let (eA, pA) = project(sender.seatPos, sender.facing)
        let (eB, rawPB) = project(target.seatPos, target.facing)

        if eA == eB {
            let dx = pA.x - rawPB.x
            let dy = pA.y - rawPB.y
            let d = hypot(dx, dy)
            let pB: CGPoint
            if d > 22 {
                pB = CGPoint(x: rawPB.x + (dx / d) * 22, y: rawPB.y + (dy / d) * 22)
            } else {
                pB = rawPB
            }
            return deduplicatedRoute([pA, pB])
        }

        let cwCornerAfter = [tr, br, bl, tl]
        let ccwCornerBefore = [tl, tr, br, bl]

        var cw: [CGPoint] = [pA]
        var cur = eA
        while cur != eB {
            cw.append(cwCornerAfter[cur])
            cur = (cur + 1) % 4
        }
        cw.append(rawPB)

        var ccw: [CGPoint] = [pA]
        cur = eA
        while cur != eB {
            ccw.append(ccwCornerBefore[cur])
            cur = (cur + 3) % 4
        }
        ccw.append(rawPB)

        let chosen = polylineLength(cw) <= polylineLength(ccw) ? cw : ccw
        return deduplicatedRoute(chosen)
    }

}
