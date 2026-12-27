import AgentIslandCore
import AppKit
import SpriteKit

/// Persistent signature scene layer ("Red-Light Approval Theater"):
/// - Pulsing warm-red halo around the room/desk awaiting human approval
/// - Subtle outer vignette dimming non-urgent space
/// - Live waiting-timer bubble (`"CC · ml-pipeline · 42s"`)
/// - Red pixel paper plane arcing toward the top-center Mac notch
/// - Crisp green checkmark burst when approval resolves
final class RedLightApprovalTheater {
    let layer = SKNode()

    private var activeConvId: String?
    private var activeRoomRect: CGRect?
    private var startedAt: Date = Date()
    private var timerAccumulator: TimeInterval = 0
    private var planeCooldown: TimeInterval = 0

    private let dimNode = SKSpriteNode(color: NSColor(calibratedRed: 0.02, green: 0.03, blue: 0.05, alpha: 0.24), size: .zero)
    private let haloNode = SKShapeNode()
    private let badgeNode = SKNode()
    private let badgeLabel = SKLabelNode(fontNamed: "SFMono-Bold")

    init() {
        layer.zPosition = 920
        dimNode.isUserInteractionEnabled = false
        dimNode.isHidden = true
        layer.addChild(dimNode)

        haloNode.fillColor = NSColor(calibratedRed: 1.0, green: 0.28, blue: 0.25, alpha: 0.08)
        haloNode.strokeColor = NSColor(calibratedRed: 1.0, green: 0.34, blue: 0.30, alpha: 0.85)
        haloNode.lineWidth = 2.5
        haloNode.glowWidth = 4.0
        haloNode.isHidden = true
        layer.addChild(haloNode)

        let pill = SKShapeNode(rectOf: CGSize(width: 176, height: 22), cornerRadius: 11)
        pill.fillColor = NSColor(calibratedRed: 0.82, green: 0.16, blue: 0.16, alpha: 0.94)
        pill.strokeColor = NSColor.white.withAlphaComponent(0.35)
        pill.lineWidth = 1.0
        badgeNode.addChild(pill)

        badgeLabel.fontSize = 10.0
        badgeLabel.fontColor = .white
        badgeLabel.verticalAlignmentMode = .center
        badgeLabel.horizontalAlignmentMode = .center
        badgeNode.addChild(badgeLabel)
        badgeNode.isHidden = true
        layer.addChild(badgeNode)
    }

    func updateHighlight(
        convId: String?,
        projectName: String?,
        source: HarnessKind?,
        roomRect: CGRect?,
        worldSize: CGSize,
        startedAt: Date?
    ) {
        guard let convId, let roomRect, let projectName, let source else {
            activeConvId = nil
            activeRoomRect = nil
            dimNode.isHidden = true
            haloNode.removeAllActions()
            haloNode.isHidden = true
            badgeNode.isHidden = true
            return
        }

        let isNew = (activeConvId != convId)
        activeConvId = convId
        activeRoomRect = roomRect
        self.startedAt = startedAt ?? Date()

        // Dim outer world gently (positioned centered)
        dimNode.size = worldSize
        dimNode.position = CGPoint(x: worldSize.width / 2, y: worldSize.height / 2)
        dimNode.isHidden = false

        // Frame the active room with pulsing red lamp border
        let rectPath = CGPath(roundedRect: roomRect.insetBy(dx: 2, dy: 2), cornerWidth: 10, cornerHeight: 10, transform: nil)
        haloNode.path = rectPath
        haloNode.isHidden = false
        if haloNode.action(forKey: "pulse") == nil {
            let pulse = SKAction.sequence([
                SKAction.fadeAlpha(to: 0.45, duration: 0.7),
                SKAction.fadeAlpha(to: 1.0, duration: 0.7)
            ])
            haloNode.run(SKAction.repeatForever(pulse), withKey: "pulse")
        }

        badgeNode.position = CGPoint(x: roomRect.midX, y: roomRect.maxY - 14)
        badgeNode.isHidden = false
        refreshTimerLabel(source: source, projectName: projectName)

        if isNew {
            planeCooldown = 14.0
            launchRedPaperPlane(from: CGPoint(x: roomRect.midX, y: roomRect.midY), worldSize: worldSize)
        }
    }

    func step(dt: TimeInterval, source: HarnessKind?, projectName: String?, worldSize: CGSize) {
        guard activeConvId != nil, let roomRect = activeRoomRect, let source, let projectName else { return }
        timerAccumulator += dt
        planeCooldown -= dt
        if timerAccumulator >= 1.0 {
            timerAccumulator = 0
            refreshTimerLabel(source: source, projectName: projectName)
        }
        if planeCooldown <= 0 {
            planeCooldown = 22.0
            launchRedPaperPlane(from: CGPoint(x: roomRect.midX, y: roomRect.midY), worldSize: worldSize)
        }
    }

    func celebrateApprovalResolved(at center: CGPoint) {
        let node = SKLabelNode(fontNamed: "SFProRounded-Bold")
        node.text = "✓"
        node.fontSize = 24
        node.fontColor = NSColor(calibratedRed: 0.22, green: 0.90, blue: 0.56, alpha: 1.0)
        node.position = CGPoint(x: center.x, y: center.y + 18)
        node.zPosition = 980
        node.setScale(0.5)
        layer.addChild(node)

        let seq = SKAction.sequence([
            SKAction.group([
                SKAction.scale(to: 1.35, duration: 0.22),
                SKAction.moveBy(x: 0, y: 26, duration: 0.65)
            ]),
            SKAction.fadeOut(withDuration: 0.35),
            SKAction.removeFromParent()
        ])
        node.run(seq)
    }

    private func refreshTimerLabel(source: HarnessKind, projectName: String) {
        let elapsed = max(0, Int(Date().timeIntervalSince(startedAt)))
        let shortName = projectName.count > 12 ? String(projectName.prefix(11)) + "…" : projectName
        if L10n.isEnglish {
            badgeLabel.text = "\(source.shortCode) · \(shortName) · \(elapsed)s"
        } else {
            badgeLabel.text = "\(source.shortCode) · 等你拍板 · \(elapsed)s"
        }
    }

    private func launchRedPaperPlane(from start: CGPoint, worldSize: CGSize) {
        let plane = SKShapeNode()
        let p = CGMutablePath()
        p.move(to: CGPoint(x: 11, y: 0))
        p.addLine(to: CGPoint(x: -9, y: 7))
        p.addLine(to: CGPoint(x: -4, y: 0))
        p.addLine(to: CGPoint(x: -9, y: -7))
        p.closeSubpath()
        plane.path = p
        plane.fillColor = NSColor(calibratedRed: 1.0, green: 0.36, blue: 0.32, alpha: 1.0)
        plane.strokeColor = NSColor.white.withAlphaComponent(0.9)
        plane.lineWidth = 1.0
        plane.position = start
        plane.zPosition = 975
        layer.addChild(plane)

        let target = CGPoint(x: worldSize.width / 2, y: worldSize.height - 6)
        let ctrl = CGPoint(x: (start.x + target.x) * 0.5 + 36, y: max(start.y, target.y) + 32)
        let arc = CGMutablePath()
        arc.move(to: start)
        arc.addQuadCurve(to: target, control: ctrl)

        let fly = SKAction.follow(arc, asOffset: false, orientToPath: true, duration: 1.1)
        fly.timingMode = .easeInEaseOut
        let seq = SKAction.sequence([
            fly,
            SKAction.fadeOut(withDuration: 0.2),
            SKAction.removeFromParent()
        ])
        plane.run(seq)
    }
}
