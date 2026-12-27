import AgentIslandCore
import Foundation
import SpriteKit

enum SeatFacing {
    case northOfDesk   // Sitting north of desk/table, facing South (front view)
    case southOfTable  // Sitting south of Swarm table, facing North (back view)
    case westOfTable   // Sitting west of Swarm table, facing East
    case eastOfTable   // Sitting east of Swarm table, facing West
}

struct SeatAnchor {
    let seatPos: CGPoint
    let facing: SeatFacing
    let deskZ: CGFloat
    let overlayPos: CGPoint
    /// Obstacle-free polyline from seat out to the central horizontal corridor.
    let exitWaypoints: [CGPoint]
}

struct WalkDestination {
    /// Obstacle-free polyline to the target.
    /// When `usesCorridorExit == true`, `seat.exitWaypoints` is prepended (cross-bay walk).
    /// When `usesCorridorExit == false`, `approachWaypoints` starts directly from the sender's seat (same-table perimeter walk).
    let approachWaypoints: [CGPoint]
    let isCoffeeTrip: Bool
    var usesCorridorExit: Bool = true
}

private enum WalkPhase: Equatable {
    case seated
    case movingTo([CGPoint], isCoffeeTrip: Bool)
    case pausingAtTarget(TimeInterval, isCoffeeTrip: Bool)
    case returningToSeat([CGPoint])
    case checkInWalkingToMeet(waypoints: [CGPoint], faceTarget: CGPoint, returnPath: [CGPoint])
    case checkInConversing(faceTarget: CGPoint, returnPath: [CGPoint])
    case checkInReturningToSeat(waypoints: [CGPoint])
}

enum TagHighlightMode: Equatable {
    case normal
    case highlighted(NSColor)
    case dimmed
}

final class PixelEmployeeNode: SKNode {
    private(set) var worker: WorkerItem
    let appearance: CharacterAppearance
    private let sprites: CharacterSpriteSet

    private var seat: SeatAnchor
    private var walkDestination: WalkDestination?

    private let shadowNode: SKSpriteNode
    private let statusRingNode: SKSpriteNode
    private let tagSpotlightNode: SKShapeNode
    private let hoverRingNode: SKSpriteNode
    private let selectionRingNode: SKShapeNode
    private let bodyNode: SKSpriteNode
    private let codexOrbNode: SKSpriteNode
    private let flameNode: SKSpriteNode
    private let badgeNode: SKSpriteNode
    private let hitAreaNode: SKSpriteNode
    private let theaterBubbleNode = SKNode()
    private let theaterBubbleBg = SKShapeNode()
    private let theaterBubbleLabel = SKLabelNode(fontNamed: "PingFangSC-Medium")
    private var currentTheaterText: String = ""

    private let replyBubbleNode = SKNode()
    private let replyBubbleBg = SKShapeNode()
    private let replyBubbleTail = SKShapeNode()
    private let replyBubbleLine1 = SKLabelNode(fontNamed: "PingFangSC-Semibold")
    private let replyBubbleLine2 = SKLabelNode(fontNamed: "PingFangSC-Semibold")
    let deskOverlayNode: SKSpriteNode

    var currentSeat: SeatAnchor { seat }

    private var displayedPose: String
    private var transitionBeat: TimeInterval = 0
    private var animTimer: TimeInterval = 0
    private var animFrame: Int = 0
    private var blinkTimer: TimeInterval
    private var isBlinking = false
    private var isHoveredOrPinned = false
    private var isSelected = false
    private var tagHighlightMode: TagHighlightMode = .normal
    private var tagZBoost: CGFloat = 0
    private var checkInZBoost: CGFloat = 0
    private var activeZBoost: CGFloat { max(tagZBoost, checkInZBoost) }
    private enum WalkDir { case front, back, left, right }
    private var walkPhase: WalkPhase = .seated
    private var walkCooldown: TimeInterval = 0
    private var lastWalkedPostEpoch: Int = 0
    private var lastWalkDir: WalkDir = .front
    private var isPointerHoverPaused = false
    private var activeOutboundWaypoints: [CGPoint] = []
    private var activeUsesCorridorExit = true
    private var activeSignAnimMode: String = ""

    var onWalkRouteChanged: ((String, [CGPoint]?) -> Void)?
    var onCheckInArrived: ((String) -> Void)?

    var isInCheckIn: Bool {
        switch walkPhase {
        case .checkInWalkingToMeet, .checkInConversing, .checkInReturningToSeat:
            return true
        default:
            return false
        }
    }

    var isWaitingOrConversingCheckIn: Bool {
        if case .checkInConversing = walkPhase { return true }
        return false
    }

    var isWalkingCurrently: Bool {
        switch walkPhase {
        case .seated, .checkInConversing:
            return false
        default:
            return true
        }
    }

    init(worker: WorkerItem, seat: SeatAnchor, walkDestination: WalkDestination?) {
        self.worker = worker
        let (app, spriteSet) = PixelArtAtlas.shared.sprites(for: worker)
        self.appearance = app
        self.sprites = spriteSet
        self.seat = seat
        self.walkDestination = walkDestination
        self.displayedPose = worker.actionPose
        self.blinkTimer = Double.random(in: 1.8...4.6)

        let atlas = PixelArtAtlas.shared

        self.shadowNode = SKSpriteNode(texture: atlas.walkShadow)
        self.shadowNode.size = CGSize(width: 32, height: 13)
        self.shadowNode.position = CGPoint(x: 0, y: 1)
        self.shadowNode.alpha = 0.48
        self.shadowNode.zPosition = -3
        self.shadowNode.isHidden = false

        self.statusRingNode = SKSpriteNode(texture: atlas.activeRingWorking)
        self.statusRingNode.size = CGSize(width: 46, height: 20)
        self.statusRingNode.position = CGPoint(x: 0, y: 2)
        self.statusRingNode.zPosition = -2
        self.statusRingNode.isHidden = true

        self.hoverRingNode = SKSpriteNode(texture: atlas.hoverFootRing)
        self.hoverRingNode.size = CGSize(width: 48, height: 22)
        self.hoverRingNode.position = CGPoint(x: 0, y: 2)
        self.hoverRingNode.zPosition = -1
        self.hoverRingNode.isHidden = true

        self.selectionRingNode = SKShapeNode(ellipseOf: CGSize(width: 58, height: 25))
        self.selectionRingNode.position = CGPoint(x: 0, y: 2)
        self.selectionRingNode.zPosition = -0.8
        self.selectionRingNode.strokeColor = NSColor(calibratedRed: 0.42, green: 0.90, blue: 1.0, alpha: 0.95)
        self.selectionRingNode.fillColor = NSColor(calibratedRed: 0.34, green: 0.84, blue: 0.98, alpha: 0.28)
        self.selectionRingNode.lineWidth = 2.4
        self.selectionRingNode.glowWidth = 4.5
        self.selectionRingNode.isHidden = true

        self.tagSpotlightNode = SKShapeNode(ellipseOf: CGSize(width: 54, height: 24))
        self.tagSpotlightNode.position = CGPoint(x: 0, y: 3)
        self.tagSpotlightNode.zPosition = -1.5
        self.tagSpotlightNode.lineWidth = 2.4
        self.tagSpotlightNode.glowWidth = 4.0
        self.tagSpotlightNode.isHidden = true

        self.bodyNode = SKSpriteNode(texture: spriteSet.seatedOpen)
        self.bodyNode.size = CGSize(width: 38, height: 52)
        self.bodyNode.anchorPoint = CGPoint(x: 0.5, y: 0.0)
        self.bodyNode.name = "worker::\(worker.id)"
        self.bodyNode.zPosition = 0

        self.hitAreaNode = SKSpriteNode(color: .clear, size: CGSize(width: 44, height: 56))
        self.hitAreaNode.anchorPoint = CGPoint(x: 0.5, y: 0.0)
        self.hitAreaNode.position = CGPoint(x: 0, y: -2)
        self.hitAreaNode.name = "worker::\(worker.id)"
        self.hitAreaNode.zPosition = 5

        self.badgeNode = SKSpriteNode(texture: nil, size: CGSize(width: 20, height: 20))
        self.badgeNode.position = CGPoint(x: 0, y: 56)
        self.badgeNode.zPosition = 1800
        self.badgeNode.isHidden = true

        self.codexOrbNode = SKSpriteNode(texture: atlas.codexOrbFrames[0], size: CGSize(width: 20, height: 20))
        self.codexOrbNode.position = CGPoint(x: -17, y: 40)
        self.codexOrbNode.zPosition = 6
        self.codexOrbNode.isHidden = true

        self.flameNode = SKSpriteNode(texture: atlas.badgeFlameWarn[0], size: CGSize(width: 18, height: 20))
        self.flameNode.position = CGPoint(x: 16, y: 48)
        self.flameNode.zPosition = 1810
        self.flameNode.isHidden = true

        self.deskOverlayNode = SKSpriteNode(texture: nil, size: CGSize(width: 38, height: 28))
        self.deskOverlayNode.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        self.deskOverlayNode.position = seat.overlayPos
        self.deskOverlayNode.zPosition = seat.deskZ + 4
        self.deskOverlayNode.isHidden = true

        self.theaterBubbleNode.position = CGPoint(x: 0, y: 76)
        self.theaterBubbleNode.zPosition = 1900
        self.theaterBubbleNode.isHidden = true
        self.theaterBubbleBg.fillColor = NSColor(calibratedRed: 0.06, green: 0.09, blue: 0.16, alpha: 0.90)
        self.theaterBubbleBg.strokeColor = NSColor(calibratedRed: 0.42, green: 0.86, blue: 0.99, alpha: 0.52)
        self.theaterBubbleBg.lineWidth = 0.9
        self.theaterBubbleLabel.fontSize = 8.5
        self.theaterBubbleLabel.fontColor = NSColor.white.withAlphaComponent(0.96)
        self.theaterBubbleLabel.horizontalAlignmentMode = .center
        self.theaterBubbleLabel.verticalAlignmentMode = .center
        self.theaterBubbleLabel.position = CGPoint(x: 0, y: 0)
        self.theaterBubbleNode.addChild(self.theaterBubbleBg)
        self.theaterBubbleNode.addChild(self.theaterBubbleLabel)

        self.replyBubbleNode.position = CGPoint(x: 0, y: 82)
        self.replyBubbleNode.zPosition = 4200
        self.replyBubbleNode.isHidden = true
        self.replyBubbleBg.fillColor = NSColor(calibratedRed: 0.05, green: 0.08, blue: 0.15, alpha: 0.96)
        self.replyBubbleBg.strokeColor = NSColor(calibratedRed: 0.99, green: 0.80, blue: 0.36, alpha: 0.94)
        self.replyBubbleBg.lineWidth = 1.4
        self.replyBubbleTail.fillColor = NSColor(calibratedRed: 0.05, green: 0.08, blue: 0.15, alpha: 0.96)
        self.replyBubbleTail.strokeColor = NSColor(calibratedRed: 0.99, green: 0.80, blue: 0.36, alpha: 0.94)
        self.replyBubbleTail.lineWidth = 1.2
        for lbl in [self.replyBubbleLine1, self.replyBubbleLine2] {
            lbl.fontSize = 11.5
            lbl.fontColor = NSColor.white.withAlphaComponent(0.98)
            lbl.horizontalAlignmentMode = .center
            lbl.verticalAlignmentMode = .center
        }
        self.replyBubbleNode.addChild(self.replyBubbleBg)
        self.replyBubbleNode.addChild(self.replyBubbleTail)
        self.replyBubbleNode.addChild(self.replyBubbleLine1)
        self.replyBubbleNode.addChild(self.replyBubbleLine2)

        super.init()

        self.name = "workerRoot::\(worker.id)"
        self.position = seat.seatPos
        self.zPosition = seatZPosition()

        addChild(shadowNode)
        addChild(statusRingNode)
        addChild(tagSpotlightNode)
        addChild(hoverRingNode)
        addChild(selectionRingNode)
        addChild(bodyNode)
        addChild(codexOrbNode)
        addChild(flameNode)
        addChild(hitAreaNode)
        addChild(badgeNode)
        addChild(theaterBubbleNode)
        addChild(replyBubbleNode)

        let srcDot = SKShapeNode(rectOf: CGSize(width: 18, height: 8.5), cornerRadius: 2.5)
        srcDot.fillColor = NSColor(calibratedRed: 0.05, green: 0.08, blue: 0.14, alpha: 0.88)
        srcDot.strokeColor = worker.source.nsAccentColor.withAlphaComponent(0.75)
        srcDot.lineWidth = 0.6
        srcDot.position = CGPoint(x: 0, y: -4.5)
        srcDot.zPosition = 7
        let srcLbl = SKLabelNode(fontNamed: "Menlo-Bold")
        srcLbl.text = worker.source.shortCode
        srcLbl.fontSize = 5.4
        srcLbl.fontColor = worker.source.nsAccentColor
        srcLbl.horizontalAlignmentMode = .center
        srcLbl.verticalAlignmentMode = .center
        srcLbl.position = CGPoint(x: 0, y: 0)
        srcDot.addChild(srcLbl)
        addChild(srcDot)

        applyCurrentVisuals()
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func cleanup() {
        deskOverlayNode.removeFromParent()
        removeFromParent()
    }

    func update(worker: WorkerItem, seat: SeatAnchor, walkDestination: WalkDestination?) {
        let oldPose = self.displayedPose
        self.worker = worker
        self.seat = seat
        self.walkDestination = walkDestination

        deskOverlayNode.position = seat.overlayPos
        deskOverlayNode.zPosition = seat.deskZ + 4 + activeZBoost

        if case .seated = walkPhase {
            self.position = seat.seatPos
            self.zPosition = seatZPosition()
        }

        if worker.actionPose != oldPose {
            let wasSleep = (oldPose == "sleeping")
            let nowSleep = (worker.actionPose == "sleeping")
            if wasSleep != nowSleep {
                transitionBeat = 0.22
            }
            displayedPose = worker.actionPose
        }
        applyCurrentVisuals()
    }

    func setHighlighted(_ highlighted: Bool) {
        guard isHoveredOrPinned != highlighted else { return }
        isHoveredOrPinned = highlighted
        hoverRingNode.isHidden = !highlighted
        if highlighted {
            hoverRingNode.removeAllActions()
            let pulse = SKAction.sequence([
                SKAction.scale(to: 1.08, duration: 0.45),
                SKAction.scale(to: 0.96, duration: 0.45),
            ])
            hoverRingNode.run(SKAction.repeatForever(pulse))
        } else {
            hoverRingNode.removeAllActions()
            hoverRingNode.setScale(1.0)
        }
    }

    func setSelected(_ selected: Bool) {
        guard isSelected != selected else { return }
        isSelected = selected
        selectionRingNode.removeAllActions()
        bodyNode.removeAction(forKey: "selectScale")
        deskOverlayNode.removeAction(forKey: "selectScale")

        if selected {
            selectionRingNode.alpha = 0.0
            selectionRingNode.setScale(0.88)
            selectionRingNode.isHidden = false
            let pop = SKAction.group([
                SKAction.fadeAlpha(to: 1.0, duration: 0.15),
                SKAction.scale(to: 1.04, duration: 0.15)
            ])
            let breathe = SKAction.repeatForever(SKAction.sequence([
                SKAction.group([
                    SKAction.scale(to: 1.08, duration: 0.55),
                    SKAction.fadeAlpha(to: 1.0, duration: 0.55)
                ]),
                SKAction.group([
                    SKAction.scale(to: 0.96, duration: 0.55),
                    SKAction.fadeAlpha(to: 0.78, duration: 0.55)
                ])
            ]))
            selectionRingNode.run(SKAction.sequence([pop, breathe]), withKey: "selectRing")

            let bounce = SKAction.sequence([
                SKAction.scale(to: 1.20, duration: 0.09),
                SKAction.scale(to: 1.14, duration: 0.11)
            ])
            bodyNode.run(bounce, withKey: "selectScale")

            if case .seated = walkPhase {
                deskOverlayNode.run(SKAction.scale(to: 1.14, duration: 0.14), withKey: "selectScale")
            }
        } else {
            selectionRingNode.isHidden = true
            selectionRingNode.setScale(1.0)
            selectionRingNode.alpha = 1.0

            let targetScale: CGFloat
            if case .highlighted = tagHighlightMode {
                targetScale = 1.06
            } else {
                targetScale = 1.0
            }
            bodyNode.run(SKAction.scale(to: targetScale, duration: 0.14), withKey: "selectScale")
            deskOverlayNode.run(SKAction.scale(to: 1.0, duration: 0.14), withKey: "selectScale")
        }
    }

    func setTagHighlightMode(_ mode: TagHighlightMode) {
        guard tagHighlightMode != mode else { return }
        tagHighlightMode = mode
        tagSpotlightNode.removeAction(forKey: "tagPulse")

        switch mode {
        case .normal:
            tagZBoost = 0
            self.alpha = 1.0
            deskOverlayNode.alpha = 1.0
            theaterBubbleNode.isHidden = currentTheaterText.isEmpty || !replyBubbleNode.isHidden
            tagSpotlightNode.isHidden = true
            tagSpotlightNode.setScale(1.0)
            bodyNode.setScale(isSelected ? 1.14 : 1.0)
            if isSelected, case .seated = walkPhase {
                deskOverlayNode.setScale(1.14)
            } else {
                deskOverlayNode.setScale(1.0)
            }
        case .highlighted(let color):
            tagZBoost = 900
            self.alpha = 1.0
            deskOverlayNode.alpha = 1.0
            theaterBubbleNode.isHidden = currentTheaterText.isEmpty || !replyBubbleNode.isHidden
            tagSpotlightNode.strokeColor = color
            tagSpotlightNode.fillColor = color.withAlphaComponent(0.24)
            tagSpotlightNode.isHidden = false
            bodyNode.setScale(isSelected ? 1.14 : 1.06)
            if isSelected, case .seated = walkPhase {
                deskOverlayNode.setScale(1.14)
            }
            let pulse = SKAction.sequence([
                SKAction.scale(to: 1.08, duration: 0.42),
                SKAction.scale(to: 0.98, duration: 0.42),
            ])
            tagSpotlightNode.run(SKAction.repeatForever(pulse), withKey: "tagPulse")
        case .dimmed:
            tagZBoost = 0
            self.alpha = 0.55
            deskOverlayNode.alpha = 0.55
            theaterBubbleNode.isHidden = true
            tagSpotlightNode.isHidden = true
            tagSpotlightNode.setScale(1.0)
            bodyNode.setScale(isSelected ? 1.14 : 1.0)
            if !isSelected {
                deskOverlayNode.setScale(1.0)
            }
        }
        deskOverlayNode.zPosition = seat.deskZ + 4 + activeZBoost
        if case .seated = walkPhase {
            zPosition = seatZPosition()
        } else {
            zPosition = max(60, 820 - position.y) + activeZBoost
        }
    }

    func setTheaterBubble(_ text: String?) {
        let trimmed = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != currentTheaterText else { return }
        currentTheaterText = trimmed

        theaterBubbleNode.removeAllActions()
        if trimmed.isEmpty {
            theaterBubbleNode.isHidden = true
            return
        }

        theaterBubbleLabel.text = trimmed
        let w = max(36, theaterBubbleLabel.frame.width + 12)
        let h: CGFloat = 17
        theaterBubbleBg.path = CGPath(roundedRect: CGRect(x: -w / 2, y: -h / 2, width: w, height: h), cornerWidth: 5, cornerHeight: 5, transform: nil)

        if tagHighlightMode == .dimmed || !replyBubbleNode.isHidden {
            theaterBubbleNode.isHidden = true
        } else {
            theaterBubbleNode.alpha = 0.0
            theaterBubbleNode.isHidden = false
            theaterBubbleNode.run(SKAction.fadeAlpha(to: 1.0, duration: 0.22))
        }
    }

    func setReplyBubble(
        _ text: String?,
        isPending: Bool = false,
        duration: TimeInterval = 0,
        xOffset: CGFloat = 0,
        yBase: CGFloat = 82
    ) {
        replyBubbleNode.removeAllActions()
        let trimmed = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            replyBubbleNode.isHidden = true
            replyBubbleNode.setScale(1.0)
            replyBubbleNode.alpha = 1.0
            theaterBubbleNode.isHidden = (currentTheaterText.isEmpty || tagHighlightMode == .dimmed)
            return
        }

        // Prevent ambient theater bubble overlapping the interactive reply bubble
        theaterBubbleNode.isHidden = true

        let (l1, l2) = Self.splitReplyLines(trimmed, allowTwoLines: !isPending)
        replyBubbleLine1.text = l1
        replyBubbleLine2.text = l2 ?? ""
        replyBubbleLine2.isHidden = (l2 == nil)

        let maxW: CGFloat
        let h: CGFloat
        if l2 != nil {
            maxW = max(replyBubbleLine1.frame.width, replyBubbleLine2.frame.width)
            h = 40
            replyBubbleLine1.position = CGPoint(x: 0, y: 8.5)
            replyBubbleLine2.position = CGPoint(x: 0, y: -8.5)
        } else {
            maxW = replyBubbleLine1.frame.width
            h = 26
            replyBubbleLine1.position = CGPoint(x: 0, y: 0)
        }

        let w = max(64, maxW + 20)
        let borderCol = isPending
            ? NSColor(calibratedRed: 0.42, green: 0.88, blue: 0.99, alpha: 0.88)
            : NSColor(calibratedRed: 0.99, green: 0.80, blue: 0.36, alpha: 0.94)
        replyBubbleBg.strokeColor = borderCol
        replyBubbleTail.strokeColor = borderCol
        replyBubbleBg.path = CGPath(roundedRect: CGRect(x: -w / 2, y: -h / 2, width: w, height: h), cornerWidth: 8, cornerHeight: 8, transform: nil)

        let tailX = max(-w / 2 + 10, min(w / 2 - 10, -xOffset))
        let tail = CGMutablePath()
        tail.move(to: CGPoint(x: tailX - 5.5, y: -h / 2 + 0.5))
        tail.addLine(to: CGPoint(x: tailX + 5.5, y: -h / 2 + 0.5))
        tail.addLine(to: CGPoint(x: tailX, y: -h / 2 - 6.0))
        tail.closeSubpath()
        replyBubbleTail.path = tail

        replyBubbleNode.position = CGPoint(x: xOffset, y: l2 != nil ? (yBase + 8) : yBase)
        replyBubbleNode.alpha = 0.0
        replyBubbleNode.setScale(0.84)
        replyBubbleNode.isHidden = false

        let popIn = SKAction.group([
            SKAction.fadeAlpha(to: 1.0, duration: 0.14),
            SKAction.sequence([
                SKAction.scale(to: 1.04, duration: 0.12),
                SKAction.scale(to: 1.0, duration: 0.07)
            ])
        ])

        if !isPending && duration > 0 {
            let autoHide = SKAction.sequence([
                popIn,
                SKAction.wait(forDuration: duration),
                SKAction.fadeAlpha(to: 0.0, duration: 0.35),
                SKAction.run { [weak self] in
                    guard let self else { return }
                    self.replyBubbleNode.isHidden = true
                    self.replyBubbleNode.alpha = 1.0
                    self.replyBubbleNode.setScale(1.0)
                    self.theaterBubbleNode.isHidden = (self.currentTheaterText.isEmpty || self.tagHighlightMode == .dimmed)
                }
            ])
            replyBubbleNode.run(autoHide, withKey: "replyAutoHide")
        } else {
            replyBubbleNode.run(popIn, withKey: "replyPopIn")
        }
    }

    func setPointerHoverPaused(_ paused: Bool) {
        guard isPointerHoverPaused != paused else { return }
        isPointerHoverPaused = paused
        if paused && isWalkingCurrently {
            applyPausedStandingTexture()
            applyCurrentVisuals()
        }
    }

    private func applyPausedStandingTexture() {
        switch lastWalkDir {
        case .front: bodyNode.texture = sprites.walkFront[0]
        case .back:  bodyNode.texture = sprites.walkBack[0]
        case .left:  bodyNode.texture = sprites.walkLeft[0]
        case .right: bodyNode.texture = sprites.walkRight[0]
        }
    }

    func startCheckInMeeting(outboundWaypoints: [CGPoint], faceTarget: CGPoint, returnToSeatPath: [CGPoint]) {
        onWalkRouteChanged?(worker.id, nil)
        checkInZBoost = 820
        deskOverlayNode.isHidden = true
        deskOverlayNode.setScale(1.0)
        badgeNode.isHidden = true
        clearSignBreathIfNeeded()
        shadowNode.alpha = 0.85
        shadowNode.isHidden = false

        let existingReturnSeed: [CGPoint]
        switch walkPhase {
        case .checkInReturningToSeat(let rem):
            existingReturnSeed = rem.isEmpty ? [seat.seatPos] : rem
        case .checkInWalkingToMeet(_, _, let ret), .checkInConversing(_, let ret):
            existingReturnSeed = ret.isEmpty ? [seat.seatPos] : ret
        default:
            existingReturnSeed = [seat.seatPos]
        }

        let cleanOutbound = deduplicated(outboundWaypoints)
        if cleanOutbound.isEmpty {
            let fallbackReturn = existingReturnSeed.count > 1 ? existingReturnSeed : (returnToSeatPath.isEmpty ? [seat.seatPos] : deduplicated(returnToSeatPath))
            walkPhase = .checkInConversing(faceTarget: faceTarget, returnPath: fallbackReturn)
            applyFacingStandingTexture(toward: faceTarget)
            zPosition = max(60, 820 - position.y) + activeZBoost
            onCheckInArrived?(worker.id)
        } else {
            walkPhase = .checkInWalkingToMeet(waypoints: cleanOutbound, faceTarget: faceTarget, returnPath: existingReturnSeed)
        }
    }

    func dismissCheckInMeeting(immediate: Bool) {
        setReplyBubble(nil)
        if immediate {
            finishReturnToSeat()
            applyCurrentVisuals()
            return
        }
        switch walkPhase {
        case .checkInWalkingToMeet(_, _, let ret),
             .checkInConversing(_, let ret):
            let back = deduplicated(ret.isEmpty ? [seat.seatPos] : (ret.last == seat.seatPos ? ret : ret + [seat.seatPos]))
            walkPhase = .checkInReturningToSeat(waypoints: back)
            shadowNode.alpha = 0.85
            shadowNode.isHidden = false
        case .checkInReturningToSeat:
            break
        default:
            break
        }
    }

    private func applyFacingStandingTexture(toward target: CGPoint) {
        let dx = target.x - position.x
        let dy = target.y - position.y
        if abs(dx) >= abs(dy) {
            bodyNode.texture = dx >= 0 ? sprites.walkRight[0] : sprites.walkLeft[0]
        } else {
            bodyNode.texture = dy >= 0 ? sprites.walkBack[0] : sprites.walkFront[0]
        }
    }

    private static func splitReplyLines(_ text: String, allowTwoLines: Bool) -> (String, String?) {
        guard allowTwoLines, text.count > 12 else {
            return (text, nil)
        }
        let chars = Array(text)
        let mid = chars.count / 2
        let punc: Set<Character> = ["，", "。", "、", "！", "？", " "]
        var splitIdx = mid
        for offset in 0...3 {
            let right = mid + offset
            if right > 4 && right < chars.count - 3 && punc.contains(chars[right]) {
                splitIdx = right + (chars[right] == " " ? 0 : 1)
                break
            }
            let left = mid - offset
            if left > 4 && left < chars.count - 3 && punc.contains(chars[left]) {
                splitIdx = left + (chars[left] == " " ? 0 : 1)
                break
            }
        }
        let part1 = String(chars[..<splitIdx]).trimmingCharacters(in: .whitespaces)
        let part2 = String(chars[splitIdx...]).trimmingCharacters(in: .whitespaces)
        if part1.isEmpty || part2.isEmpty {
            return (text, nil)
        }
        return (part1, part2)
    }

    private func deduplicated(_ points: [CGPoint]) -> [CGPoint] {
        var out: [CGPoint] = []
        for p in points {
            if let last = out.last, hypot(last.x - p.x, last.y - p.y) < 1.5 {
                continue
            }
            out.append(p)
        }
        return out
    }

    func tick(dt: TimeInterval, corridorY: CGFloat) {
        let clampedDt = min(dt, 0.2)

        if transitionBeat > 0 {
            transitionBeat = max(0, transitionBeat - clampedDt)
        }

        blinkTimer -= clampedDt
        if blinkTimer <= 0 {
            if isBlinking {
                isBlinking = false
                blinkTimer = Double.random(in: 2.4...5.2)
            } else {
                isBlinking = true
                blinkTimer = 0.14
            }
        }

        let animStepInterval: TimeInterval
        switch walkPhase {
        case .checkInWalkingToMeet, .checkInReturningToSeat:
            animStepInterval = 0.13
        default:
            animStepInterval = 0.36
        }
        animTimer += clampedDt
        if animTimer >= animStepInterval {
            animTimer = 0
            animFrame = (animFrame + 1) & 3
        }

        if walkCooldown > 0 {
            walkCooldown = max(0, walkCooldown - clampedDt)
        }

        if isPointerHoverPaused && isWalkingCurrently {
            applyPausedStandingTexture()
            applyCurrentVisuals()
            return
        }

        switch walkPhase {
        case .checkInWalkingToMeet(var points, let faceTarget, var retPath):
            if let next = points.first {
                if stepToward(next, speed: 155, dt: clampedDt) {
                    retPath.insert(next, at: 0)
                    points.removeFirst()
                    if points.isEmpty {
                        walkPhase = .checkInConversing(faceTarget: faceTarget, returnPath: deduplicated(retPath))
                        applyFacingStandingTexture(toward: faceTarget)
                        zPosition = max(60, 820 - position.y) + activeZBoost
                        onCheckInArrived?(worker.id)
                    } else {
                        walkPhase = .checkInWalkingToMeet(waypoints: points, faceTarget: faceTarget, returnPath: retPath)
                    }
                } else {
                    walkPhase = .checkInWalkingToMeet(waypoints: points, faceTarget: faceTarget, returnPath: retPath)
                }
            } else {
                walkPhase = .checkInConversing(faceTarget: faceTarget, returnPath: deduplicated(retPath))
                applyFacingStandingTexture(toward: faceTarget)
                zPosition = max(60, 820 - position.y) + activeZBoost
                onCheckInArrived?(worker.id)
            }
            applyCurrentVisuals()
            return

        case .checkInConversing(let faceTarget, _):
            zPosition = max(60, 820 - position.y) + activeZBoost
            applyFacingStandingTexture(toward: faceTarget)
            applyCurrentVisuals()
            return

        case .checkInReturningToSeat(var points):
            if let next = points.first {
                if stepToward(next, speed: 140, dt: clampedDt) {
                    points.removeFirst()
                    if points.isEmpty {
                        finishReturnToSeat()
                    } else {
                        walkPhase = .checkInReturningToSeat(waypoints: points)
                    }
                } else {
                    walkPhase = .checkInReturningToSeat(waypoints: points)
                }
            } else {
                finishReturnToSeat()
            }
            applyCurrentVisuals()
            return

        default:
            break
        }

        let activeDest: WalkDestination? = (displayedPose == "walking") ? walkDestination : nil

        if let dest = activeDest, !dest.approachWaypoints.isEmpty {
            switch walkPhase {
            case .seated:
                let shouldWalk = dest.isCoffeeTrip
                    ? (walkCooldown <= 0)
                    : (walkCooldown <= 0 && worker.latestPostEpoch > lastWalkedPostEpoch)
                if shouldWalk {
                    if !dest.isCoffeeTrip {
                        lastWalkedPostEpoch = worker.latestPostEpoch
                    }
                    let outbound: [CGPoint]
                    if dest.usesCorridorExit {
                        outbound = deduplicated(seat.exitWaypoints + dest.approachWaypoints)
                    } else {
                        outbound = deduplicated(dest.approachWaypoints)
                    }
                    activeOutboundWaypoints = outbound
                    activeUsesCorridorExit = dest.usesCorridorExit
                    walkPhase = .movingTo(outbound, isCoffeeTrip: dest.isCoffeeTrip)
                    shadowNode.alpha = 1.0
                    shadowNode.isHidden = false
                    deskOverlayNode.isHidden = true
                    onWalkRouteChanged?(worker.id, deduplicated([seat.seatPos] + outbound))
                }
            case .movingTo(var points, let isCoffee):
                guard let next = points.first else {
                    walkPhase = .pausingAtTarget(1.8, isCoffeeTrip: isCoffee)
                    break
                }
                if stepToward(next, speed: 86, dt: clampedDt) {
                    points.removeFirst()
                    if points.isEmpty {
                        walkPhase = .pausingAtTarget(1.8, isCoffeeTrip: isCoffee)
                    } else {
                        walkPhase = .movingTo(points, isCoffeeTrip: isCoffee)
                    }
                }
            case .pausingAtTarget(let remaining, let isCoffee):
                let nextRem = remaining - clampedDt
                if nextRem <= 0 {
                    let backRoute: [CGPoint]
                    if activeUsesCorridorExit {
                        backRoute = deduplicated(
                            Array(dest.approachWaypoints.dropLast().reversed()) +
                            Array(seat.exitWaypoints.reversed()) +
                            [seat.seatPos]
                        )
                    } else {
                        backRoute = deduplicated(
                            Array(activeOutboundWaypoints.dropLast().reversed()) +
                            [seat.seatPos]
                        )
                    }
                    walkPhase = .returningToSeat(backRoute)
                    onWalkRouteChanged?(worker.id, deduplicated([position] + backRoute))
                } else {
                    walkPhase = .pausingAtTarget(nextRem, isCoffeeTrip: isCoffee)
                }
            case .returningToSeat(var points):
                guard let next = points.first else {
                    finishReturnToSeat()
                    break
                }
                if stepToward(next, speed: 86, dt: clampedDt) {
                    points.removeFirst()
                    if points.isEmpty {
                        finishReturnToSeat()
                    } else {
                        walkPhase = .returningToSeat(points)
                    }
                }
            case .checkInWalkingToMeet, .checkInConversing, .checkInReturningToSeat:
                break
            }
        } else if case .seated = walkPhase {
            // Normal seated state
        } else {
            // Pose switched away from walking -> follow clear aisle home
            var returnPoints: [CGPoint]
            switch walkPhase {
            case .returningToSeat(let pts):
                returnPoints = pts
            default:
                if !activeUsesCorridorExit {
                    switch walkPhase {
                    case .movingTo(let remaining, _):
                        let passedCount = max(0, activeOutboundWaypoints.count - remaining.count)
                        returnPoints = deduplicated(
                            Array(activeOutboundWaypoints.prefix(passedCount).reversed()) +
                            [seat.seatPos]
                        )
                    default:
                        returnPoints = deduplicated(
                            Array(activeOutboundWaypoints.dropLast().reversed()) +
                            [seat.seatPos]
                        )
                    }
                } else {
                    let corridorHome = seat.exitWaypoints.last ?? CGPoint(x: seat.seatPos.x, y: corridorY)
                    returnPoints = deduplicated(
                        [CGPoint(x: position.x, y: corridorY), corridorHome] +
                        Array(seat.exitWaypoints.reversed()) +
                        [seat.seatPos]
                    )
                }
                onWalkRouteChanged?(worker.id, deduplicated([position] + returnPoints))
            }
            if let next = returnPoints.first {
                if stepToward(next, speed: 108, dt: clampedDt) {
                    returnPoints.removeFirst()
                    if returnPoints.isEmpty {
                        finishReturnToSeat()
                    } else {
                        walkPhase = .returningToSeat(returnPoints)
                    }
                } else {
                    walkPhase = .returningToSeat(returnPoints)
                }
            } else {
                finishReturnToSeat()
            }
        }

        applyCurrentVisuals()
    }

    private func finishReturnToSeat() {
        walkPhase = .seated
        checkInZBoost = 0
        activeOutboundWaypoints = []
        activeUsesCorridorExit = true
        shadowNode.alpha = 0.48
        shadowNode.isHidden = false
        walkCooldown = 3.0
        position = seat.seatPos
        zPosition = seatZPosition()
        deskOverlayNode.setScale(isSelected ? 1.14 : 1.0)
        onWalkRouteChanged?(worker.id, nil)
    }

    private func seatZPosition() -> CGFloat {
        let base: CGFloat
        switch seat.facing {
        case .northOfDesk:
            base = seat.deskZ - 1
        case .southOfTable:
            base = seat.deskZ + 6
        case .westOfTable, .eastOfTable:
            base = seat.deskZ + 2
        }
        return base + activeZBoost
    }

    private func stepToward(_ target: CGPoint, speed: CGFloat, dt: TimeInterval) -> Bool {
        let dx = target.x - position.x
        let dy = target.y - position.y
        let dist = hypot(dx, dy)
        let step = speed * CGFloat(dt)
        if dist <= step || dist < 1.0 {
            position = target
            zPosition = max(60, 820 - position.y) + activeZBoost
            return true
        }
        let vx = dx / dist
        let vy = dy / dist
        position = CGPoint(x: position.x + vx * step, y: position.y + vy * step)
        zPosition = max(60, 820 - position.y) + activeZBoost

        let walkStep = animFrame
        if abs(vx) >= abs(vy) {
            lastWalkDir = vx >= 0 ? .right : .left
            bodyNode.texture = vx >= 0 ? sprites.walkRight[walkStep] : sprites.walkLeft[walkStep]
        } else {
            lastWalkDir = vy >= 0 ? .back : .front
            bodyNode.texture = vy >= 0 ? sprites.walkBack[walkStep] : sprites.walkFront[walkStep]
        }
        return false
    }

    private func updateStatusHalo() {
        let atlas = PixelArtAtlas.shared
        if worker.callingCodex {
            statusRingNode.texture = atlas.activeRingCodex
            statusRingNode.isHidden = false
            return
        }
        if displayedPose == "needs_reply" || displayedPose == "hand_raising" {
            statusRingNode.texture = atlas.activeRingAlert
            statusRingNode.isHidden = false
            return
        }
        if displayedPose == "unread_sign" {
            statusRingNode.texture = atlas.activeRingUnread
            statusRingNode.isHidden = false
            return
        }
        if displayedPose == "waiting_bg" || displayedPose == "coffee" || worker.status == "waiting" {
            statusRingNode.texture = atlas.activeRingWaiting
            statusRingNode.isHidden = false
            return
        }
        if worker.status == "working" {
            statusRingNode.texture = atlas.activeRingWorking
            statusRingNode.isHidden = false
        } else {
            statusRingNode.isHidden = true
        }
    }

    private func applyCurrentVisuals() {
        let atlas = PixelArtAtlas.shared
        // Strictly only actively working / needs-reply / Codex-calling / walking employees jitter!
        let isActivelyWorking = (worker.status == "working") || (worker.status == "needs_reply") || worker.isWaitingInput || worker.callingCodex || (isWalkingCurrently && !isPointerHoverPaused)
        let activeBob = isActivelyWorking ? (animFrame & 1) : 0
        updateStatusHalo()

        if worker.callingCodex {
            codexOrbNode.texture = atlas.codexOrbFrames[activeBob]
            codexOrbNode.position = CGPoint(x: -17, y: 40 + (activeBob == 0 ? 0 : 2.5))
            codexOrbNode.isHidden = false
        } else {
            codexOrbNode.isHidden = true
        }

        let isHighContext: Bool = {
            guard let t = worker.telemetry, !t.compacted else { return false }
            return t.alertLevel == "warn" || t.alertLevel == "danger"
        }()
        if isHighContext && !isInCheckIn {
            flameNode.texture = atlas.badgeFlameWarn[animFrame & 1]
            let fy: CGFloat = (displayedPose == "sleeping" && !isWalkingCurrently) ? 36 : 48
            flameNode.position = CGPoint(x: 16, y: fy + (activeBob == 0 ? 0 : 1.5))
            flameNode.isHidden = false
        } else {
            flameNode.isHidden = true
        }

        switch walkPhase {
        case .movingTo:
            deskOverlayNode.isHidden = true
            clearSignBreathIfNeeded()
            badgeNode.isHidden = true
            return
        case .returningToSeat:
            deskOverlayNode.isHidden = true
            clearSignBreathIfNeeded()
            badgeNode.isHidden = true
            return
        case .pausingAtTarget:
            bodyNode.texture = sprites.seatedOpen
            deskOverlayNode.isHidden = true
            clearSignBreathIfNeeded()
            badgeNode.isHidden = true
            return
        case .checkInWalkingToMeet, .checkInReturningToSeat:
            deskOverlayNode.isHidden = true
            clearSignBreathIfNeeded()
            badgeNode.isHidden = true
            return
        case .checkInConversing(let faceTarget, _):
            deskOverlayNode.isHidden = true
            clearSignBreathIfNeeded()
            badgeNode.isHidden = true
            applyFacingStandingTexture(toward: faceTarget)
            return
        case .seated:
            zPosition = seatZPosition()
        }

        if transitionBeat > 0 {
            if seat.facing == .northOfDesk {
                bodyNode.texture = sprites.seatedOpen
            }
            deskOverlayNode.isHidden = true
            badgeNode.isHidden = true
            clearSignBreathIfNeeded()
            return
        }

        let effectivePose = (worker.callingCodex && displayedPose == "sleeping") ? "coding" : displayedPose

        if seat.facing != .northOfDesk {
            deskOverlayNode.isHidden = true
            switch seat.facing {
            case .southOfTable:
                bodyNode.texture = sprites.seatedBack
            case .westOfTable:
                bodyNode.texture = sprites.seatedSideRight[activeBob]
            case .eastOfTable:
                bodyNode.texture = sprites.seatedSideLeft[activeBob]
            case .northOfDesk:
                break
            }
            applyFloatingBadge(pose: effectivePose, isNorthSleeping: false, activeBob: activeBob)
            return
        }

        switch effectivePose {
        case "sleeping":
            bodyNode.texture = sprites.seatedSleepingBody
            deskOverlayNode.texture = sprites.deskSleepingHead[0] // Calm resting pose, ZERO jitter
            deskOverlayNode.isHidden = false
        case "coding", "typing", "researching", "thinking":
            bodyNode.texture = isBlinking ? sprites.seatedBlink : sprites.seatedCoding[activeBob]
            deskOverlayNode.texture = sprites.deskHandsTyping[activeBob]
            deskOverlayNode.isHidden = false
        case "needs_reply", "hand_raising":
            bodyNode.texture = sprites.seatedSignActive[activeBob] // Needs reply IS working -> jitters!
            deskOverlayNode.isHidden = true
        case "unread_sign":
            bodyNode.texture = sprites.seatedSignCalm // Unread -> calm, ZERO jitter!
            deskOverlayNode.isHidden = true
        case "waiting_bg", "coffee":
            bodyNode.texture = isBlinking ? sprites.seatedBlink : sprites.seatedOpen // Calm waiting/background, ZERO jitter
            deskOverlayNode.isHidden = true
        case "walking":
            bodyNode.texture = isBlinking ? sprites.seatedBlink : sprites.seatedOpen
            deskOverlayNode.isHidden = true
        default:
            bodyNode.texture = isBlinking ? sprites.seatedBlink : sprites.seatedOpen
            deskOverlayNode.isHidden = true
        }

        applyFloatingBadge(pose: effectivePose, isNorthSleeping: effectivePose == "sleeping", activeBob: activeBob)
    }

    private func clearSignBreathIfNeeded() {
        if !activeSignAnimMode.isEmpty {
            badgeNode.removeAction(forKey: "signBreath")
            badgeNode.alpha = 1.0
            badgeNode.setScale(1.0)
            activeSignAnimMode = ""
        }
    }

    private func applySignBreathIfNeeded(_ mode: String) {
        guard activeSignAnimMode != mode else { return }
        badgeNode.removeAction(forKey: "signBreath")
        activeSignAnimMode = mode
        if mode == "blue" {
            // Subtle calm breathing on blue completion sign
            let act = SKAction.sequence([
                SKAction.group([
                    SKAction.fadeAlpha(to: 0.78, duration: 1.25),
                    SKAction.scale(to: 0.96, duration: 1.25),
                ]),
                SKAction.group([
                    SKAction.fadeAlpha(to: 1.0, duration: 1.25),
                    SKAction.scale(to: 1.04, duration: 1.25),
                ]),
            ])
            badgeNode.run(SKAction.repeatForever(act), withKey: "signBreath")
        } else if mode == "red" {
            // Prominent urgent breathing on crimson reply-needed sign
            let act = SKAction.sequence([
                SKAction.group([
                    SKAction.fadeAlpha(to: 0.68, duration: 0.42),
                    SKAction.scale(to: 0.92, duration: 0.42),
                ]),
                SKAction.group([
                    SKAction.fadeAlpha(to: 1.0, duration: 0.42),
                    SKAction.scale(to: 1.18, duration: 0.42),
                ]),
            ])
            badgeNode.run(SKAction.repeatForever(act), withKey: "signBreath")
        }
    }

    private func applyFloatingBadge(pose: String, isNorthSleeping: Bool, activeBob: Int) {
        let atlas = PixelArtAtlas.shared
        let floatOffset: CGFloat = activeBob == 0 ? 0 : 2

        if worker.callingCodex {
            clearSignBreathIfNeeded()
            badgeNode.size = CGSize(width: 28, height: 18)
            badgeNode.texture = atlas.badgeCodex[activeBob]
            badgeNode.position = CGPoint(x: 4, y: 58 + floatOffset)
            badgeNode.isHidden = false
            return
        }

        if pose == "needs_reply" || pose == "hand_raising" {
            badgeNode.size = CGSize(width: 24, height: 24)
            badgeNode.texture = atlas.badgeRedSign
            badgeNode.position = CGPoint(x: 13, y: 57)
            badgeNode.isHidden = false
            applySignBreathIfNeeded("red")
            return
        }

        if pose == "unread_sign" {
            badgeNode.size = CGSize(width: 22, height: 22)
            badgeNode.texture = atlas.badgeBlueSign
            badgeNode.position = CGPoint(x: 13, y: 56)
            badgeNode.isHidden = false
            applySignBreathIfNeeded("blue")
            return
        }

        clearSignBreathIfNeeded()
        badgeNode.size = CGSize(width: 20, height: 20)

        switch pose {
        case "sleeping":
            badgeNode.texture = atlas.badgeZzz[0]
            badgeNode.position = CGPoint(x: 9, y: (isNorthSleeping ? 33 : 54))
            badgeNode.isHidden = false
        case "waiting_bg", "coffee":
            badgeNode.texture = atlas.badgeBgWait
            badgeNode.position = CGPoint(x: 12, y: 54)
            badgeNode.isHidden = false
        case "walking":
            badgeNode.isHidden = true
        default:
            badgeNode.isHidden = true
        }
    }
}
