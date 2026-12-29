import AgentIslandCore
import AppKit
import Combine
import SpriteKit
import SwiftUI


struct BaySlot {
    let project: ProjectItem
    let rect: CGRect
    let rugIndex: Int
}

struct ConvAnchorInfo {
    let projectId: String
    let conv: ConversationItem
}

@inline(__always)
func zForY(_ y: CGFloat) -> CGFloat {
    max(60, 820 - y)
}

func truncatedLabel(_ text: String, maxChars: Int) -> String {
    if text.count <= maxChars { return text }
    return String(text.prefix(max(1, maxChars - 1))) + "…"
}

// MARK: - SpriteKit Scene


final class PixelOfficeSKScene: SKScene {
    let worldLayer = SKNode()
    let staticLayer = SKNode()
    let propsLayer = SKNode()
    let routeLayer = SKNode()
    let floorPlateLayer = SKNode()
    let employeeLayer = SKNode()
    let deskOverlayLayer = SKNode()
    let lightsOffLayer = SKNode()
    let signageLayer = SKNode()
    let tagDimOverlayNode = SKSpriteNode(color: .black, size: CGSize(width: 1024, height: 736))
    let tagGlowLayer = SKNode()
    let officeCamera = SKCameraNode()
    let eventDirector = OfficeEventDirector()
    let approvalTheater = RedLightApprovalTheater()
    private var theaterSource: HarnessKind?
    private var theaterProjectName: String?

    var currentWorldSize = CGSize(width: 1024, height: 736)
    let corridorY: CGFloat = 368

    // Animated prop references
    var animatedEspresso: SKSpriteNode?
    var animatedSoloDesks: [(node: SKSpriteNode, running: Bool)] = []
    var animatedSwarmTables: [(node: SKSpriteNode, artW: Int, artH: Int, running: Bool)] = []
    var animatedDesktopRig: (node: SKSpriteNode, pos: CGPoint, online: Bool, running: Bool, highLoad: Bool)?
    var desktopGaugeBorder: SKShapeNode?
    var desktopTheaterBubbleNode: SKNode?
    var latestTheaterBubbles: [String: String] = [:]
    var activeSwarmHubPoints: [CGPoint] = []
    var cachedLoungeDest: WalkDestination?
    var latestDesktop: DesktopStatus?
    var ambientTintNode: SKSpriteNode?

    // Faint dashed routes for active cross-conversation walkers
    var activeRouteNodes: [String: SKNode] = [:]

    // Roaming In-World Secretary (corridor + non-project rooms in patrol; fast mutual-meeting check-in on demand)
    enum SecretaryErrandState {
        case patrolling
        case walkingToMeet(
            workerId: String,
            question: String,
            secMeetPos: CGPoint,
            empMeetPos: CGPoint,
            secExitToCorridor: [CGPoint],
            secArrived: Bool,
            empArrived: Bool,
            questionShown: Bool,
            pendingReply: String?
        )
        case conversing(
            workerId: String,
            question: String,
            secMeetPos: CGPoint,
            empMeetPos: CGPoint,
            secExitToCorridor: [CGPoint],
            hasReply: Bool
        )
        case returningToCorridor
    }

    var secretaryNode: SKSpriteNode?
    var secretaryShadow: SKSpriteNode?
    var secretaryTagNode: SKNode?
    let secretaryBubbleNode = SKNode()
    let secretaryBubbleBg = SKShapeNode()
    let secretaryBubbleTail = SKShapeNode()
    let secretaryBubbleLabel = SKLabelNode(fontNamed: "PingFangSC-Semibold")
    var secretaryErrand: SecretaryErrandState = .patrolling
    var secretaryAllowedStops: [CGPoint] = []
    var secretaryWaypoints: [CGPoint] = []
    var secretaryPauseTimer: TimeInterval = 2.6
    var secretaryAnimTimer: TimeInterval = 0
    var secretaryAnimFrame: Int = 0

    // Persistent living employees keyed by worker.id
    var employees: [String: PixelEmployeeNode] = [:]

    // Metadata for camera framing & in-world signage
    var bayRectsByProjectId: [String: CGRect] = [:]
    var projectNameById: [String: String] = [:]
    var bayHoverFrames: [String: SKShapeNode] = [:]
    var deskPlatesByProject: [String: [SKNode]] = [:]
    var convAnchors: [ConvAnchorInfo] = []
    var selectedProjectId: String? = nil
    var hoveredBayProjectId: String? = nil
    var lastHighlightedWorkerId: String? = nil
    var lastSelectedWorkerId: String? = nil
    var pointerHoveredWorkerId: String? = nil
    struct ConvVisualRecord {
        let projectId: String
        let convId: String
        let workerIds: Set<String>
        let deskNode: SKSpriteNode
        let deskBaseZ: CGFloat
        let deskSize: CGSize
        let plateNode: SKNode
        let plateBgNode: SKShapeNode
        let plateBaseZ: CGFloat
        let plateDefaultStroke: NSColor
    }

    struct WorkerRouteTarget {
        let bayRect: CGRect
        let convId: String
        let seatPos: CGPoint
        let facing: SeatFacing
        let visitorY: CGFloat
        let tableCenter: CGPoint?
        let tableSize: CGSize?
        let crossY: CGFloat?
    }

    var activeTagMatchIds: Set<String>? = nil
    var activeTagColor: NSColor? = nil
    var convVisualRecords: [ConvVisualRecord] = []
    var lastReconciledProjects: [ProjectItem] = []
    var lastReconciledAllProjects: [ProjectItem] = []
    var lastReconciledDesktop: DesktopStatus? = nil
    var lastReconciledIsEnglish: Bool = L10n.isEnglish
    var hasReconciledOnce = false

    var lastUpdateTime: TimeInterval = 0
    var ambientTimer: TimeInterval = 0
    var ambientFrame: Int = 0
    var screenTimer: TimeInterval = 0
    var screenFrame: Int = 0
    var gpuTimer: TimeInterval = 0
    var gpuFrame: Int = 0
    var gpuSparkTimer: TimeInterval = 0
    var rippleTimer: TimeInterval = 1.4
    var timeLightTimer: TimeInterval = 0

    override func didMove(to view: SKView) {
        ensureSceneBuilt()
    }

    func ensureSceneBuilt() {
        backgroundColor = NSColor(calibratedRed: 0.08, green: 0.10, blue: 0.14, alpha: 1.0)
        scaleMode = .resizeFill

        if worldLayer.parent == nil {
            addChild(worldLayer)
            worldLayer.addChild(staticLayer)
            worldLayer.addChild(propsLayer)
            worldLayer.addChild(routeLayer)
            worldLayer.addChild(floorPlateLayer)
            worldLayer.addChild(employeeLayer)
            worldLayer.addChild(deskOverlayLayer)
            worldLayer.addChild(lightsOffLayer)
            worldLayer.addChild(signageLayer)
            worldLayer.addChild(tagDimOverlayNode)
            worldLayer.addChild(tagGlowLayer)
            worldLayer.addChild(approvalTheater.layer)

            staticLayer.zPosition = 0
            propsLayer.zPosition = 0
            routeLayer.zPosition = 26
            floorPlateLayer.zPosition = 0
            employeeLayer.zPosition = 0
            deskOverlayLayer.zPosition = 0
            lightsOffLayer.zPosition = 790
            lightsOffLayer.isUserInteractionEnabled = false
            signageLayer.zPosition = 920
            tagDimOverlayNode.zPosition = 940
            tagDimOverlayNode.alpha = 0
            tagDimOverlayNode.isUserInteractionEnabled = false
            tagGlowLayer.zPosition = 950
            tagGlowLayer.isUserInteractionEnabled = false

            camera = officeCamera
            addChild(officeCamera)
            rebuildStaticShell(worldSize: currentWorldSize)
            flyCamera(toProjectId: selectedProjectId, animated: false)
        }
    }

    override func didChangeSize(_ oldSize: CGSize) {
        super.didChangeSize(oldSize)
        if abs(oldSize.width - size.width) > 1 || abs(oldSize.height - size.height) > 1 {
            flyCamera(toProjectId: selectedProjectId, animated: false)
        }
    }

    // MARK: - Static Office Shell

    func rebuildStaticShell(worldSize: CGSize) {
        staticLayer.removeAllChildren()
        animatedEspresso = nil

        let atlas = PixelArtAtlas.shared
        let artW = Int(worldSize.width / 2)
        let artH = Int(worldSize.height / 2)
        let corY0 = Int((worldSize.height - 388) / 2) // PixelCanvas top-down Y matching corridorY = 368
        let corY1 = Int((worldSize.height - 348) / 2)

        // Single-draw-call hardwood + slate corridor floor
        let floorTex = atlas.floorTexture(artWidth: artW, artHeight: artH, corridorY0: corY0, corridorY1: corY1)
        let floorSprite = SKSpriteNode(texture: floorTex, size: worldSize)
        floorSprite.position = CGPoint(x: worldSize.width / 2, y: worldSize.height / 2)
        floorSprite.zPosition = 1
        staticLayer.addChild(floorSprite)

        // Slim 12pt architectural top wall cap so bays expand symmetrically
        let wallCap = SKSpriteNode(
            color: NSColor(calibratedRed: 0.14, green: 0.17, blue: 0.23, alpha: 1.0),
            size: CGSize(width: worldSize.width, height: 12)
        )
        wallCap.position = CGPoint(x: worldSize.width / 2, y: worldSize.height - 6)
        wallCap.zPosition = 12
        staticLayer.addChild(wallCap)

        let wallTrim = SKSpriteNode(
            color: NSColor(calibratedRed: 0.74, green: 0.58, blue: 0.42, alpha: 0.90),
            size: CGSize(width: worldSize.width, height: 2)
        )
        wallTrim.position = CGPoint(x: worldSize.width / 2, y: worldSize.height - 12)
        wallTrim.zPosition = 13
        staticLayer.addChild(wallTrim)

        let tint = SKSpriteNode(color: .clear, size: worldSize)
        tint.position = CGPoint(x: worldSize.width / 2, y: worldSize.height / 2)
        tint.zPosition = 960
        tint.isUserInteractionEnabled = false
        staticLayer.addChild(tint)
        ambientTintNode = tint
        updateTimeOfDayTint()

        tagDimOverlayNode.size = worldSize
        tagDimOverlayNode.position = CGPoint(x: worldSize.width / 2, y: worldSize.height / 2)
    }

    func updateTimeOfDayTint() {
        guard let tint = ambientTintNode else { return }
        // Keep demo / showcase capture bright and crisp regardless of local clock hour
        if CommandLine.arguments.contains("--demo") {
            tint.alpha = 0.0
            return
        }
        let hour = Calendar.current.component(.hour, from: Date())
        if hour >= 17 && hour < 20 {
            tint.color = NSColor(calibratedRed: 1.0, green: 0.66, blue: 0.30, alpha: 1.0)
            tint.alpha = 0.055
        } else if hour >= 20 || hour < 7 {
            tint.color = NSColor(calibratedRed: 0.10, green: 0.15, blue: 0.32, alpha: 1.0)
            tint.alpha = 0.095
        } else {
            tint.alpha = 0.0
        }
    }

    // MARK: - Reconcile Snapshot Data In-Place

    func reconcile(projects: [ProjectItem], allProjects: [ProjectItem]? = nil, desktop: DesktopStatus? = nil) {
        let theaterSourceProjects = allProjects ?? projects
        let curEn = L10n.isEnglish
        if hasReconciledOnce && lastReconciledIsEnglish == curEn && lastReconciledProjects == projects && lastReconciledAllProjects == theaterSourceProjects && lastReconciledDesktop == desktop {
            return
        }
        hasReconciledOnce = true
        lastReconciledIsEnglish = curEn
        lastReconciledProjects = projects
        lastReconciledAllProjects = theaterSourceProjects
        lastReconciledDesktop = desktop
        latestDesktop = desktop
        if let secLbl = secretaryTagNode?.children.first(where: { $0 is SKLabelNode }) as? SKLabelNode {
            secLbl.text = L10n.t("秘书", "SEC")
        }
        let cols = max(4, (projects.count + 2) / 2) // Reserve +1 bay for Lounge when <=7 projects
        let bayW: CGFloat = 240
        let gapX: CGFloat = 10
        let marginX: CGFloat = 17
        let rawW = max(1024, marginX * 2 + CGFloat(cols) * bayW + CGFloat(cols - 1) * gapX)
        let snappedW = ceil(rawW / 64.0) * 64.0
        let newWorldSize = CGSize(width: snappedW, height: 736)

        if abs(newWorldSize.width - currentWorldSize.width) > 1 {
            currentWorldSize = newWorldSize
            rebuildStaticShell(worldSize: newWorldSize)
            flyCamera(toProjectId: selectedProjectId, animated: false)
        }

        // Clear and rebuild architectural bay zones, glass dividers, signage & static desk sprites
        propsLayer.removeAllChildren()
        floorPlateLayer.removeAllChildren()
        lightsOffLayer.removeAllChildren()
        signageLayer.removeAllChildren()
        tagGlowLayer.removeAllChildren()
        animatedSoloDesks.removeAll()
        animatedSwarmTables.removeAll()
        animatedDesktopRig = nil
        desktopGaugeBorder = nil
        desktopTheaterBubbleNode = nil
        activeSwarmHubPoints.removeAll()
        bayRectsByProjectId.removeAll()
        projectNameById.removeAll()
        bayHoverFrames.removeAll()
        deskPlatesByProject.removeAll()
        convAnchors.removeAll()
        convVisualRecords.removeAll()

        let atlas = PixelArtAtlas.shared
        let topBayRectY: CGFloat = 394
        let topBayH: CGFloat = 320
        let botBayRectY: CGFloat = 18
        let botBayH: CGFloat = 324

        var slots: [BaySlot] = []
        var loungeRect: CGRect? = nil
        var spareRoomRects: [CGRect] = []

        for idx in 0..<(cols * 2) {
            let row = idx / cols // 0 = top row, 1 = bottom row
            let col = idx % cols
            let x = marginX + CGFloat(col) * (bayW + gapX)
            let y = (row == 0) ? topBayRectY : botBayRectY
            let h = (row == 0) ? topBayH : botBayH
            let rect = CGRect(x: x, y: y, width: bayW, height: h)

            if idx < projects.count {
                slots.append(BaySlot(project: projects[idx], rect: rect, rugIndex: idx))
            } else if loungeRect == nil {
                loungeRect = rect
            } else {
                spareRoomRects.append(rect)
            }
        }

        // Build allowed patrol stops for In-World Secretary: ONLY central corridor + non-project rooms!
        var allowedStops: [CGPoint] = [
            CGPoint(x: 150, y: corridorY),
            CGPoint(x: currentWorldSize.width * 0.36, y: corridorY),
            CGPoint(x: currentWorldSize.width * 0.64, y: corridorY),
            CGPoint(x: currentWorldSize.width - 140, y: corridorY),
        ]
        if let lr = loungeRect {
            let isTopRow = lr.minY > corridorY
            let barSpotY = isTopRow ? (lr.maxY - 118) : (lr.maxY - 122)
            let sofaSpotY = lr.minY + 122
            allowedStops.append(CGPoint(x: lr.midX - 18, y: barSpotY))
            allowedStops.append(CGPoint(x: lr.midX + 12, y: sofaSpotY))
        }
        for sr in spareRoomRects {
            allowedStops.append(CGPoint(x: sr.midX, y: sr.midY))
        }
        secretaryAllowedStops = allowedStops
        ensureSecretarySpawned(defaultPos: CGPoint(x: currentWorldSize.width - 140, y: corridorY))

        // Default lounge destination if all 8 bays are occupied by projects
        var loungeDest = WalkDestination(
            approachWaypoints: [
                CGPoint(x: currentWorldSize.width - 64, y: corridorY),
                CGPoint(x: currentWorldSize.width - 64, y: corridorY - 46),
            ],
            isCoffeeTrip: true
        )

        if let lr = loungeRect {
            buildLoungeBay(in: lr, desktop: desktop)
            let isTopRow = lr.minY > corridorY
            let doorY = isTopRow ? (lr.minY + 10) : (lr.maxY - 10)
            let barFrontY = isTopRow ? (lr.maxY - 122) : (lr.maxY - 118)
            loungeDest = WalkDestination(
                approachWaypoints: [
                    CGPoint(x: lr.midX - 18, y: corridorY),
                    CGPoint(x: lr.midX - 18, y: doorY),
                    CGPoint(x: lr.midX - 18, y: barFrontY),
                ],
                isCoffeeTrip: true
            )
        }
        cachedLoungeDest = loungeDest

        // First pass: map all seat positions & worker records so @mention walking targets resolve cleanly
        struct PendingWorker {
            let worker: WorkerItem
            let convId: String
            let seat: SeatAnchor
        }
        var pendingWorkers: [PendingWorker] = []
        var routeTargetByWorkerKey: [String: WorkerRouteTarget] = [:] // key: "\(convId)::\(name)"

        for slot in slots {
            bayRectsByProjectId[slot.project.id] = slot.rect
            projectNameById[slot.project.id] = slot.project.name

            // Department calm studio zone
            let rug = SKSpriteNode(
                texture: atlas.rugTexture(index: slot.rugIndex, artWidth: Int(slot.rect.width / 2), artHeight: Int(slot.rect.height / 2)),
                size: CGSize(width: slot.rect.width, height: slot.rect.height)
            )
            rug.position = CGPoint(x: slot.rect.midX, y: slot.rect.midY)
            rug.zPosition = 4
            propsLayer.addChild(rug)

            // Side glass dividers separating neighboring bays cleanly without blocking corridor
            addBayDividers(for: slot.rect)

            // Subtle bay perimeter hover frame (lights up smoothly when hovering bay in overview)
            let hoverFrame = SKShapeNode(rect: slot.rect.insetBy(dx: 1, dy: 1), cornerRadius: 4)
            hoverFrame.fillColor = NSColor(calibratedRed: 0.25, green: 0.78, blue: 0.96, alpha: 0.06)
            hoverFrame.strokeColor = NSColor(calibratedRed: 0.22, green: 0.76, blue: 0.96, alpha: 0.85)
            hoverFrame.lineWidth = 2.0
            hoverFrame.zPosition = 12
            hoverFrame.alpha = (selectedProjectId == nil && hoveredBayProjectId == slot.project.id) ? 1.0 : 0.0
            propsLayer.addChild(hoverFrame)
            bayHoverFrames[slot.project.id] = hoverFrame

            // Department invisible click hitbox
            let deptHit = SKSpriteNode(color: .clear, size: slot.rect.size)
            deptHit.position = CGPoint(x: slot.rect.midX, y: slot.rect.midY)
            deptHit.zPosition = 6
            deptHit.name = "dept::\(slot.project.id)"
            propsLayer.addChild(deptHit)

            // Turn bay lights off softly when every conversation & worker in this project is sleeping
            let isLightsOff = slot.project.conversations.isEmpty || slot.project.conversations.allSatisfy { conv in
                !conv.isRunning && !conv.isUnread && !conv.isWaitingInput &&
                conv.workers.allSatisfy { $0.actionPose == "sleeping" && !$0.callingCodex }
            }
            if isLightsOff {
                let darkBay = SKShapeNode(rect: slot.rect, cornerRadius: 3)
                darkBay.fillColor = NSColor(calibratedRed: 0.015, green: 0.025, blue: 0.06, alpha: 0.56)
                darkBay.strokeColor = .clear
                darkBay.isUserInteractionEnabled = false
                lightsOffLayer.addChild(darkBay)
            } else {
                // Crisp warm studio overhead light on active rooms so lit vs sleeping rooms read unmistakably
                let litBay = SKShapeNode(rect: slot.rect, cornerRadius: 3)
                litBay.fillColor = NSColor(calibratedRed: 1.0, green: 0.99, blue: 0.95, alpha: 0.18)
                litBay.strokeColor = .clear
                litBay.zPosition = 5
                litBay.isUserInteractionEnabled = false
                propsLayer.addChild(litBay)
            }

            // Native In-World Architectural Department Lintel Sign (reserves top 28pt strip)
            let deptSign = buildDepartmentSign(project: slot.project, width: slot.rect.width - 10, isLightsOff: isLightsOff)
            deptSign.position = CGPoint(x: slot.rect.midX, y: slot.rect.maxY - 14)
            signageLayer.addChild(deptSign)

            // Corner plant accent placed cleanly below the lintel strip
            let cornerPlant = SKSpriteNode(texture: atlas.pottedPlant, size: CGSize(width: 24, height: 32))
            cornerPlant.position = CGPoint(x: slot.rect.minX + 16, y: slot.rect.maxY - 46)
            cornerPlant.zPosition = zForY(cornerPlant.position.y)
            propsLayer.addChild(cornerPlant)

            // Place up to 4 conversations inside unobstructed work zone below lintel
            let workRect = CGRect(
                x: slot.rect.minX,
                y: slot.rect.minY,
                width: slot.rect.width,
                height: slot.rect.height - 28
            )
            let visibleConvs = Array(slot.project.conversations.prefix(4))
            let placements = computeConvPlacements(for: visibleConvs, in: workRect)
            var projectPlates: [SKNode] = []

            for (conv, centerPt, isSwarm) in placements {
                let deskZ = zForY(centerPt.y)
                let isTopRow = slot.rect.minY > corridorY
                let doorY = isTopRow ? (slot.rect.minY + 10) : (slot.rect.maxY - 10)
                let hasBottomSolos = visibleConvs.contains(where: { $0.isSwarm }) && visibleConvs.count > 1

                if isSwarm {
                    let workerCount = conv.workers.count
                    let tableSize: CGSize = {
                        if workerCount <= 4 {
                            return CGSize(width: 126, height: 72)
                        } else if workerCount <= 7 {
                            return CGSize(width: 144, height: 84)
                        } else {
                            return CGSize(width: 156, height: hasBottomSolos ? 84 : 96)
                        }
                    }()
                    let artW = Int(tableSize.width / 2)
                    let artH = Int(tableSize.height / 2)
                    let table = SKSpriteNode(
                        texture: atlas.swarmTableTexture(artWidth: artW, artHeight: artH, hubFrame: conv.isRunning ? 1 : 0),
                        size: tableSize
                    )
                    table.position = centerPt
                    table.zPosition = deskZ + 2
                    table.name = "conv::\(slot.project.id)::\(conv.id)"
                    propsLayer.addChild(table)
                    animatedSwarmTables.append((table, artW, artH, conv.isRunning))
                    if conv.isRunning || conv.workers.contains(where: { $0.hasRecentBubble }) {
                        activeSwarmHubPoints.append(CGPoint(x: centerPt.x, y: centerPt.y + 4))
                    }

                    // Paper stack on conference corner if elevated context
                    if let tokens = conv.telemetry?.usedTokens, tokens >= 120_000 {
                        let stack = SKSpriteNode(
                            texture: tokens >= 160_000 ? atlas.paperStackHigh : atlas.paperStackNormal,
                            size: tokens >= 160_000 ? CGSize(width: 20, height: 28) : CGSize(width: 20, height: 20)
                        )
                        stack.position = CGPoint(x: centerPt.x + tableSize.width * 0.40, y: centerPt.y + tableSize.height * 0.24)
                        stack.zPosition = deskZ + 5
                        propsLayer.addChild(stack)
                    }

                    convAnchors.append(ConvAnchorInfo(projectId: slot.project.id, conv: conv))

                    let (plate, plateBg, plateStroke) = buildDeskNameplate(projectId: slot.project.id, conv: conv, width: hasBottomSolos ? 122 : 154, isSwarm: true, compactHeight: hasBottomSolos ? 19 : 21)
                    let plateBaseZ: CGFloat
                    if hasBottomSolos {
                        // Inlaid on conference table frosted glass so it never overlaps south workers, paper stacks, or bottom solo badges
                        plateBaseZ = deskZ + 5
                        plate.position = CGPoint(x: centerPt.x - 4, y: centerPt.y - 2)
                        plate.zPosition = plateBaseZ
                        let showPlate = (selectedProjectId == slot.project.id)
                        plate.alpha = showPlate ? 1.0 : 0.0
                        plate.isHidden = !showPlate
                        propsLayer.addChild(plate)
                    } else {
                        plateBaseZ = 45
                        plate.position = CGPoint(x: centerPt.x, y: max(workRect.minY + 13, centerPt.y - tableSize.height * 0.5 - 32))
                        plate.zPosition = plateBaseZ
                        let showPlate = (selectedProjectId == slot.project.id)
                        plate.alpha = showPlate ? 1.0 : 0.0
                        plate.isHidden = !showPlate
                        floorPlateLayer.addChild(plate)
                    }
                    projectPlates.append(plate)
                    convVisualRecords.append(ConvVisualRecord(
                        projectId: slot.project.id,
                        convId: conv.id,
                        workerIds: Set(conv.workers.map(\.id)),
                        deskNode: table,
                        deskBaseZ: deskZ + 2,
                        deskSize: tableSize,
                        plateNode: plate,
                        plateBgNode: plateBg,
                        plateBaseZ: plateBaseZ,
                        plateDefaultStroke: plateStroke
                    ))

                    let crossY = hasBottomSolos ? (centerPt.y - tableSize.height * 0.5 - 36) : (slot.rect.minY + 32)
                    let seats = swarmSeats(
                        around: centerPt,
                        tableSize: tableSize,
                        in: slot.rect,
                        doorY: doorY,
                        crossY: crossY,
                        deskZ: deskZ,
                        workers: conv.workers
                    )
                    for (idx, w) in conv.workers.enumerated() {
                        guard idx < seats.count else { break }
                        let s = seats[idx]
                        addChair(for: s)
                        pendingWorkers.append(PendingWorker(worker: w, convId: conv.id, seat: s))
                        let visitorY = isTopRow ? (slot.rect.minY + 26) : (slot.rect.maxY - 26)
                        let routeTarget = WorkerRouteTarget(
                            bayRect: slot.rect,
                            convId: conv.id,
                            seatPos: s.seatPos,
                            facing: s.facing,
                            visitorY: visitorY,
                            tableCenter: centerPt,
                            tableSize: tableSize,
                            crossY: crossY
                        )
                        routeTargetByWorkerKey["\(conv.id)::\(w.name)"] = routeTarget
                        routeTargetByWorkerKey["\(conv.id)::\(w.id)"] = routeTarget
                        if w.isMainConversation == true {
                            routeTargetByWorkerKey["\(conv.id)::coordinator"] = routeTarget
                        }
                    }
                } else {
                    let desk = SKSpriteNode(texture: atlas.soloDeskFrames[conv.isRunning ? 1 : 0], size: CGSize(width: 82, height: 46))
                    desk.position = centerPt
                    desk.zPosition = deskZ + 2
                    desk.name = "conv::\(slot.project.id)::\(conv.id)"
                    propsLayer.addChild(desk)
                    animatedSoloDesks.append((desk, conv.isRunning))

                    if let tokens = conv.telemetry?.usedTokens, tokens >= 120_000 {
                        let stack = SKSpriteNode(
                            texture: tokens >= 160_000 ? atlas.paperStackHigh : atlas.paperStackNormal,
                            size: tokens >= 160_000 ? CGSize(width: 18, height: 26) : CGSize(width: 18, height: 18)
                        )
                        stack.position = CGPoint(x: centerPt.x - 32, y: centerPt.y - 4)
                        stack.zPosition = deskZ + 5
                        propsLayer.addChild(stack)
                    }

                    convAnchors.append(ConvAnchorInfo(projectId: slot.project.id, conv: conv))

                    let (plate, plateBg, plateStroke) = buildDeskNameplate(projectId: slot.project.id, conv: conv, width: 106, isSwarm: false)
                    plate.position = CGPoint(x: centerPt.x, y: max(workRect.minY + 13, centerPt.y - 34))
                    plate.zPosition = 45
                    let showPlate = (selectedProjectId == slot.project.id)
                    plate.alpha = showPlate ? 1.0 : 0.0
                    plate.isHidden = !showPlate
                    floorPlateLayer.addChild(plate)
                    projectPlates.append(plate)
                    convVisualRecords.append(ConvVisualRecord(
                        projectId: slot.project.id,
                        convId: conv.id,
                        workerIds: Set(conv.workers.map(\.id)),
                        deskNode: desk,
                        deskBaseZ: deskZ + 2,
                        deskSize: CGSize(width: 82, height: 46),
                        plateNode: plate,
                        plateBgNode: plateBg,
                        plateBaseZ: 45,
                        plateDefaultStroke: plateStroke
                    ))

                    if let w = conv.workers.first {
                        let seatPos = CGPoint(x: centerPt.x - 4, y: centerPt.y + 4)
                        let exitWaypoints = soloExitWaypoints(seatPos: seatPos, centerPt: centerPt, in: slot.rect, doorY: doorY)
                        let s = SeatAnchor(
                            seatPos: seatPos,
                            facing: .northOfDesk,
                            deskZ: deskZ,
                            overlayPos: CGPoint(x: centerPt.x - 4, y: centerPt.y + 10),
                            exitWaypoints: exitWaypoints
                        )
                        addChair(for: s)
                        pendingWorkers.append(PendingWorker(worker: w, convId: conv.id, seat: s))
                        let visitorY = isTopRow ? (slot.rect.minY + 26) : (slot.rect.maxY - 26)
                        let soloTarget = WorkerRouteTarget(
                            bayRect: slot.rect,
                            convId: conv.id,
                            seatPos: s.seatPos,
                            facing: s.facing,
                            visitorY: visitorY,
                            tableCenter: nil,
                            tableSize: nil,
                            crossY: nil
                        )
                        routeTargetByWorkerKey["\(conv.id)::\(w.name)"] = soloTarget
                        routeTargetByWorkerKey["\(conv.id)::\(w.id)"] = soloTarget
                    }
                }
            }
            deskPlatesByProject[slot.project.id] = projectPlates
        }

        // Reconcile persistent PixelEmployeeNode instances
        var seenIds = Set<String>()
        for item in pendingWorkers {
            let w = item.worker
            seenIds.insert(w.id)

            var walkDest: WalkDestination = loungeDest
            if !w.mentionTarget.isEmpty,
               let target = routeTargetByWorkerKey["\(item.convId)::\(w.mentionTarget)"] {
                if target.convId == item.convId, target.tableCenter != nil {
                    let perimeterPts = buildSameTablePerimeterRoute(from: item.seat, to: target)
                    if !perimeterPts.isEmpty {
                        walkDest = WalkDestination(
                            approachWaypoints: perimeterPts,
                            isCoffeeTrip: false,
                            usesCorridorExit: false
                        )
                    }
                } else {
                    let isTopRow = target.bayRect.minY > corridorY
                    let targetDoorY = isTopRow ? (target.bayRect.minY + 10) : (target.bayRect.maxY - 10)
                    walkDest = WalkDestination(
                        approachWaypoints: [
                            CGPoint(x: target.bayRect.midX, y: corridorY),
                            CGPoint(x: target.bayRect.midX, y: targetDoorY),
                            CGPoint(x: target.bayRect.midX, y: target.visitorY),
                        ],
                        isCoffeeTrip: false,
                        usesCorridorExit: true
                    )
                }
            }

            if let existing = employees[w.id] {
                existing.onWalkRouteChanged = { [weak self] wid, pts in
                    self?.updateWalkRouteOverlay(workerId: wid, points: pts)
                }
                existing.onCheckInArrived = { [weak self] wid in
                    self?.handleEmployeeArrivedForCheckIn(workerId: wid)
                }
                existing.update(worker: w, seat: item.seat, walkDestination: walkDest)
                existing.setSelected(w.id == lastSelectedWorkerId)
                existing.setPointerHoverPaused(w.id == pointerHoveredWorkerId)
                existing.setTheaterBubble(latestTheaterBubbles[w.id])
            } else {
                let node = PixelEmployeeNode(worker: w, seat: item.seat, walkDestination: walkDest)
                node.onWalkRouteChanged = { [weak self] wid, pts in
                    self?.updateWalkRouteOverlay(workerId: wid, points: pts)
                }
                node.onCheckInArrived = { [weak self] wid in
                    self?.handleEmployeeArrivedForCheckIn(workerId: wid)
                }
                node.setSelected(w.id == lastSelectedWorkerId)
                node.setPointerHoverPaused(w.id == pointerHoveredWorkerId)
                node.setTheaterBubble(latestTheaterBubbles[w.id])
                employeeLayer.addChild(node)
                deskOverlayLayer.addChild(node.deskOverlayNode)
                employees[w.id] = node
            }
        }

        for (wid, node) in employees where !seenIds.contains(wid) {
            updateWalkRouteOverlay(workerId: wid, points: nil)
            node.cleanup()
            employees.removeValue(forKey: wid)
        }

        if selectedProjectId != nil && bayRectsByProjectId[selectedProjectId!] == nil {
            selectedProjectId = nil
            flyCamera(toProjectId: nil, animated: true)
        }

        // Feed discrete diff events using unfiltered projects so tool filter switches never fake approval resolution.
        let theaterEvents = eventDirector.ingest(projects: theaterSourceProjects)
        for ev in theaterEvents {
            switch ev {
            case .approvalResolved(_, let pid):
                if let rect = bayRectsByProjectId[pid] {
                    approvalTheater.celebrateApprovalResolved(at: CGPoint(x: rect.midX, y: rect.midY))
                }
            case .collabHandoff(let wid, let label):
                employees[wid]?.setTheaterBubble(label)
            case .approvalStarted, .roomLightsChanged:
                break
            }
        }
        let visibleConvIds = Set(convAnchors.map(\.conv.id))
        if let longestId = eventDirector.longestWaitingConvId(among: visibleConvIds),
           let anchor = convAnchors.first(where: { $0.conv.id == longestId }),
           let rect = bayRectsByProjectId[anchor.projectId] {
            let pName = projectNameById[anchor.projectId] ?? anchor.projectId
            theaterSource = anchor.conv.source
            theaterProjectName = pName
            approvalTheater.updateHighlight(
                convId: longestId,
                projectName: pName,
                source: anchor.conv.source,
                roomRect: rect,
                worldSize: currentWorldSize,
                startedAt: eventDirector.waitingSince(for: longestId)
            )
        } else {
            theaterSource = nil
            theaterProjectName = nil
            approvalTheater.updateHighlight(convId: nil, projectName: nil, source: nil, roomRect: nil, worldSize: currentWorldSize, startedAt: nil)
        }

        applyCurrentTagHighlight()
    }


    // MARK: - Single Continuous Camera Flight

    func flyCamera(toProjectId projectId: String?, animated: Bool) {
        selectedProjectId = projectId
        if projectId != nil {
            setHoveredDepartment(nil)
        }

        for (pid, plates) in deskPlatesByProject {
            let show = (pid == projectId)
            let targetAlpha: CGFloat = show ? 1.0 : 0.0
            for plate in plates {
                plate.removeAllActions()
                if animated {
                    if show {
                        plate.isHidden = false
                        plate.run(SKAction.fadeAlpha(to: 1.0, duration: 0.22))
                    } else {
                        plate.run(SKAction.sequence([
                            SKAction.fadeAlpha(to: 0.0, duration: 0.22),
                            SKAction.hide()
                        ]))
                    }
                } else {
                    plate.alpha = targetAlpha
                    plate.isHidden = !show
                }
            }
        }

        let viewSize = view?.bounds.size ?? currentWorldSize
        let safeW = max(100, viewSize.width)
        let safeH = max(100, viewSize.height)

        let targetPos: CGPoint
        let targetScale: CGFloat

        if let pid = projectId, let bay = bayRectsByProjectId[pid] {
            // Frame bay + desk nameplates cleanly, snapping scale to crisp pixel-friendly steps.
            let scaleX = (bay.width + 88) / safeW
            let scaleY = (bay.height + 92) / safeH
            let rawScale = max(0.45, min(0.75, max(scaleX, scaleY)))
            let steps: [CGFloat] = [0.5, 0.75, 1.0, 1.25]
            targetScale = steps.min(by: { abs($0 - rawScale) < abs($1 - rawScale) }) ?? rawScale
            let halfVisW = safeW * targetScale * 0.5
            let halfVisH = safeH * targetScale * 0.5
            let rawX = bay.midX
            let rawY = bay.midY - 8
            let clampedX = min(max(halfVisW, rawX), max(halfVisW, currentWorldSize.width - halfVisW))
            let clampedY = min(max(halfVisH, rawY), max(halfVisH, currentWorldSize.height - halfVisH))
            targetPos = CGPoint(x: clampedX, y: clampedY)
        } else {
            targetPos = CGPoint(x: currentWorldSize.width / 2, y: currentWorldSize.height / 2)
            let scaleX = currentWorldSize.width / safeW
            let scaleY = currentWorldSize.height / safeH
            let needed = max(scaleX, scaleY)
            // Keep pixel art sharp using integer-friendly zoom steps when close to 1.0x.
            if abs(needed - 1.0) <= 0.12 {
                targetScale = 1.0
            } else {
                targetScale = needed
            }
        }

        officeCamera.removeAllActions()
        if animated {
            let move = SKAction.move(to: targetPos, duration: 0.48)
            move.timingMode = .easeInEaseOut
            let zoom = SKAction.scale(to: targetScale, duration: 0.48)
            zoom.timingMode = .easeInEaseOut
            officeCamera.run(SKAction.group([move, zoom]))
        } else {
            officeCamera.position = targetPos
            officeCamera.setScale(targetScale)
        }

        if activeTagMatchIds != nil {
            applyCurrentTagHighlight()
        }
    }

    func setHoveredDepartment(_ projectId: String?) {
        let effective = (selectedProjectId == nil) ? projectId : nil
        guard hoveredBayProjectId != effective else { return }
        if let prev = hoveredBayProjectId, let prevFrame = bayHoverFrames[prev] {
            prevFrame.removeAllActions()
            prevFrame.run(SKAction.fadeAlpha(to: 0.0, duration: 0.14))
        }
        hoveredBayProjectId = effective
        if let pid = effective, let frame = bayHoverFrames[pid] {
            frame.removeAllActions()
            frame.run(SKAction.fadeAlpha(to: 1.0, duration: 0.12))
        }
    }

    func setHighlightedWorker(_ workerId: String?) {
        if let prev = lastHighlightedWorkerId, prev != workerId {
            employees[prev]?.setHighlighted(false)
        }
        if let wid = workerId {
            employees[wid]?.setHighlighted(true)
        }
        lastHighlightedWorkerId = workerId
    }

    func setSelectedWorker(_ workerId: String?) {
        if let prev = lastSelectedWorkerId, prev != workerId {
            employees[prev]?.setSelected(false)
        }
        if let wid = workerId {
            employees[wid]?.setSelected(true)
        }
        lastSelectedWorkerId = workerId
    }

    func setPointerHoveredWorker(_ workerId: String?) {
        if let prev = pointerHoveredWorkerId, prev != workerId {
            employees[prev]?.setPointerHoverPaused(false)
        }
        if let wid = workerId {
            employees[wid]?.setPointerHoverPaused(true)
        }
        pointerHoveredWorkerId = workerId
    }


    func setTagHighlight(matchingWorkerIds: Set<String>?, color: NSColor?) {
        guard activeTagMatchIds != matchingWorkerIds || activeTagColor != color else { return }
        activeTagMatchIds = matchingWorkerIds
        activeTagColor = color
        applyCurrentTagHighlight()
    }

    func applyCurrentTagHighlight() {
        tagGlowLayer.removeAllChildren()
        tagDimOverlayNode.removeAllActions()

        guard let matched = activeTagMatchIds else {
            tagDimOverlayNode.run(SKAction.fadeAlpha(to: 0.0, duration: 0.14))
            for node in employees.values {
                node.setTagHighlightMode(.normal)
            }
            for rec in convVisualRecords {
                rec.deskNode.zPosition = rec.deskBaseZ
                rec.plateNode.zPosition = rec.plateBaseZ
                let showPlate = (selectedProjectId == rec.projectId)
                rec.plateNode.alpha = showPlate ? 1.0 : 0.0
                rec.plateNode.isHidden = !showPlate
                rec.plateBgNode.strokeColor = rec.plateDefaultStroke
                rec.plateBgNode.lineWidth = 0.9
                rec.plateBgNode.glowWidth = 0.0
            }
            return
        }

        let tint = activeTagColor ?? NSColor.systemYellow
        tagDimOverlayNode.run(SKAction.fadeAlpha(to: 0.44, duration: 0.14))
        for (wid, node) in employees {
            if matched.contains(wid) {
                node.setTagHighlightMode(.highlighted(tint))
            } else {
                node.setTagHighlightMode(.dimmed)
            }
        }

        for rec in convVisualRecords {
            if !rec.workerIds.isDisjoint(with: matched) {
                rec.deskNode.zPosition = rec.deskBaseZ + 900
                let glow = SKShapeNode(rectOf: CGSize(width: rec.deskSize.width + 10, height: rec.deskSize.height + 10), cornerRadius: 8)
                glow.position = rec.deskNode.position
                glow.strokeColor = tint
                glow.fillColor = tint.withAlphaComponent(0.14)
                glow.lineWidth = 2.0
                glow.glowWidth = 4.5
                glow.zPosition = 5
                glow.isUserInteractionEnabled = false
                tagGlowLayer.addChild(glow)

                rec.plateNode.zPosition = 1750
                rec.plateNode.isHidden = false
                rec.plateNode.alpha = 1.0
                rec.plateBgNode.strokeColor = tint
                rec.plateBgNode.lineWidth = 1.6
                rec.plateBgNode.glowWidth = 3.2
            } else {
                rec.deskNode.zPosition = rec.deskBaseZ
                rec.plateNode.zPosition = rec.plateBaseZ
                let showPlate = (selectedProjectId == rec.projectId)
                rec.plateNode.alpha = showPlate ? 1.0 : 0.0
                rec.plateNode.isHidden = !showPlate
                rec.plateBgNode.strokeColor = rec.plateDefaultStroke
                rec.plateBgNode.lineWidth = 0.9
                rec.plateBgNode.glowWidth = 0.0
            }
        }
    }

    func workerItem(forId id: String) -> (WorkerItem, ConversationItem, String)? {
        for anchor in convAnchors {
            if let w = anchor.conv.workers.first(where: { $0.id == id }) {
                return (w, anchor.conv, projectNameById[anchor.projectId] ?? "")
            }
        }
        return nil
    }

    func conversationItem(projectId: String, convId: String) -> (ConversationItem, String)? {
        if let anchor = convAnchors.first(where: { $0.projectId == projectId && $0.conv.id == convId }) {
            return (anchor.conv, projectNameById[projectId] ?? "")
        }
        return nil
    }

    // MARK: - Frame Loop (Throttled, Zero Idle SwiftUI Overhead)

    override func update(_ currentTime: TimeInterval) {
        let dt = lastUpdateTime == 0 ? 0.05 : min(0.2, currentTime - lastUpdateTime)
        lastUpdateTime = currentTime
        approvalTheater.step(dt: dt, source: theaterSource, projectName: theaterProjectName, worldSize: currentWorldSize)

        // Ambient espresso steam (every ~1.1s)
        ambientTimer += dt
        if ambientTimer >= 1.1 {
            ambientTimer = 0
            ambientFrame ^= 1
            let atlas = PixelArtAtlas.shared
            animatedEspresso?.texture = atlas.espressoBar[ambientFrame]
        }

        // Active monitor code scroll & Swarm hub pulse (every ~0.45s)
        screenTimer += dt
        if screenTimer >= 0.45 {
            screenTimer = 0
            screenFrame ^= 1
            let atlas = PixelArtAtlas.shared
            for entry in animatedSoloDesks {
                entry.node.texture = atlas.soloDeskFrames[entry.running ? (1 + screenFrame) : 0]
            }
            for entry in animatedSwarmTables where entry.running {
                entry.node.texture = atlas.swarmTableTexture(artWidth: entry.artW, artHeight: entry.artH, hubFrame: screenFrame)
            }
        }

        // Animated optional remote GPU rig & GPU compute sparks when active
        if let deskRig = animatedDesktopRig, deskRig.online, deskRig.running {
            gpuTimer += dt
            if gpuTimer >= 0.38 {
                gpuTimer = 0
                gpuFrame ^= 1
                let f = deskRig.highLoad ? (gpuFrame == 0 ? 3 : 4) : (2 + gpuFrame)
                deskRig.node.texture = PixelArtAtlas.shared.desktopRigFrames[f]
                desktopGaugeBorder?.strokeColor = deskRig.highLoad
                    ? NSColor(calibratedRed: 0.99, green: 0.46, blue: 0.36, alpha: gpuFrame == 0 ? 0.98 : 0.65)
                    : NSColor(calibratedRed: 0.30, green: 0.92, blue: 0.72, alpha: gpuFrame == 0 ? 0.92 : 0.58)
            }
            gpuSparkTimer += dt
            if gpuSparkTimer >= 0.85 {
                gpuSparkTimer = 0
                let spark = SKSpriteNode(
                    color: deskRig.highLoad ? NSColor(calibratedRed: 1.0, green: 0.52, blue: 0.28, alpha: 0.90) : NSColor(calibratedRed: 0.32, green: 0.96, blue: 0.78, alpha: 0.85),
                    size: CGSize(width: 4, height: 4)
                )
                spark.position = CGPoint(x: deskRig.pos.x + CGFloat.random(in: 12...24), y: deskRig.pos.y + 18)
                spark.zPosition = deskRig.node.zPosition + 4
                propsLayer.addChild(spark)
                let move = SKAction.moveBy(x: CGFloat.random(in: -4...4), y: 18, duration: 0.8)
                let fade = SKAction.fadeOut(withDuration: 0.8)
                spark.run(SKAction.sequence([SKAction.group([move, fade]), SKAction.removeFromParent()]))
            }
        }

        // Tick living employees
        for emp in employees.values {
            emp.tick(dt: dt, corridorY: corridorY)
        }

        // Tick In-World Roaming Secretary (strictly corridor & non-project rooms!)
        tickSecretary(dt: dt)

        // Subtle Swarm sync pulse rings over active conference tables
        rippleTimer += dt
        if rippleTimer >= 2.8 {
            rippleTimer = 0
            for hubPt in activeSwarmHubPoints {
                let ring = SKShapeNode(circleOfRadius: 6)
                ring.position = hubPt
                ring.zPosition = 900
                ring.strokeColor = NSColor(calibratedRed: 0.30, green: 0.88, blue: 0.98, alpha: 0.85)
                ring.fillColor = .clear
                ring.lineWidth = 1.6
                propsLayer.addChild(ring)
                let expand = SKAction.scale(to: 3.4, duration: 1.05)
                let fade = SKAction.fadeOut(withDuration: 1.05)
                ring.run(SKAction.sequence([SKAction.group([expand, fade]), SKAction.removeFromParent()]))
            }
        }

        // Refresh time-of-day lighting every 60s
        timeLightTimer += dt
        if timeLightTimer >= 60.0 {
            timeLightTimer = 0
            updateTimeOfDayTint()
        }
    }

}
