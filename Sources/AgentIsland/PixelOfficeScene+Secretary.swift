import AgentIslandCore
import AppKit
import Combine
import SpriteKit
import SwiftUI


extension PixelOfficeSKScene {
    // MARK: - Faint Cross-Conversation Path & Roaming Secretary

    func updateWalkRouteOverlay(workerId: String, points: [CGPoint]?) {
        activeRouteNodes[workerId]?.removeFromParent()
        activeRouteNodes.removeValue(forKey: workerId)

        guard let points, points.count >= 2 else { return }
        let path = CGMutablePath()
        path.move(to: points[0])
        for pt in points.dropFirst() {
            path.addLine(to: pt)
        }
        let dashed = path.copy(dashingWithPhase: 0, lengths: [6.0, 4.5])
        let container = SKNode()

        let underlay = SKShapeNode(path: path)
        underlay.strokeColor = NSColor(calibratedRed: 0.04, green: 0.14, blue: 0.24, alpha: 0.45)
        underlay.lineWidth = 4.8
        underlay.lineCap = .round
        underlay.lineJoin = .round
        container.addChild(underlay)

        let line = SKShapeNode(path: dashed)
        line.strokeColor = NSColor(calibratedRed: 0.24, green: 0.90, blue: 1.0, alpha: 0.88)
        line.lineWidth = 2.6
        line.lineCap = .round
        line.lineJoin = .round
        container.addChild(line)

        if let end = points.last {
            let halo = SKShapeNode(circleOfRadius: 7.0)
            halo.position = end
            halo.strokeColor = NSColor(calibratedRed: 0.24, green: 0.90, blue: 1.0, alpha: 0.72)
            halo.fillColor = .clear
            halo.lineWidth = 1.4
            container.addChild(halo)

            let dot = SKShapeNode(circleOfRadius: 3.8)
            dot.position = end
            dot.fillColor = NSColor(calibratedRed: 0.24, green: 0.90, blue: 1.0, alpha: 0.95)
            dot.strokeColor = .clear
            container.addChild(dot)
        }
        routeLayer.addChild(container)
        activeRouteNodes[workerId] = container
    }

    func ensureSecretarySpawned(defaultPos: CGPoint) {
        let atlas = PixelArtAtlas.shared
        if secretaryNode == nil {
            let sh = SKSpriteNode(texture: atlas.walkShadow, size: CGSize(width: 30, height: 12))
            sh.position = CGPoint(x: 0, y: 1)
            sh.alpha = 0.46
            sh.zPosition = -2

            let sec = SKSpriteNode(texture: atlas.secretaryIdle, size: CGSize(width: 38, height: 52))
            sec.anchorPoint = CGPoint(x: 0.5, y: 0.0)
            sec.position = defaultPos
            sec.zPosition = zForY(defaultPos.y)
            sec.name = "secretary::hq"
            sec.addChild(sh)

            // Crisp miniature floating "秘书" pill above head
            let badgeBg = SKShapeNode(rectOf: CGSize(width: 28, height: 13), cornerRadius: 4)
            badgeBg.fillColor = NSColor(calibratedRed: 0.11, green: 0.16, blue: 0.25, alpha: 0.90)
            badgeBg.strokeColor = NSColor(calibratedRed: 0.42, green: 0.88, blue: 0.99, alpha: 0.72)
            badgeBg.lineWidth = 0.8
            badgeBg.position = CGPoint(x: 0, y: 60)
            badgeBg.zPosition = 5
            badgeBg.name = "secretary::hq"

            let lbl = SKLabelNode(fontNamed: "PingFangSC-Semibold")
            lbl.text = L10n.t("秘书", "SEC")
            lbl.fontSize = 8.0
            lbl.fontColor = NSColor(calibratedRed: 0.62, green: 0.92, blue: 1.0, alpha: 1.0)
            lbl.verticalAlignmentMode = .center
            lbl.horizontalAlignmentMode = .center
            lbl.name = "secretary::hq"
            badgeBg.addChild(lbl)
            sec.addChild(badgeBg)
            secretaryTagNode = badgeBg

            secretaryBubbleNode.position = CGPoint(x: 0, y: 82)
            secretaryBubbleNode.zPosition = 4300
            secretaryBubbleNode.isHidden = true
            secretaryBubbleBg.fillColor = NSColor(calibratedRed: 0.05, green: 0.09, blue: 0.16, alpha: 0.96)
            secretaryBubbleBg.strokeColor = NSColor(calibratedRed: 0.42, green: 0.88, blue: 0.99, alpha: 0.92)
            secretaryBubbleBg.lineWidth = 1.4
            secretaryBubbleTail.fillColor = NSColor(calibratedRed: 0.05, green: 0.09, blue: 0.16, alpha: 0.96)
            secretaryBubbleTail.strokeColor = NSColor(calibratedRed: 0.42, green: 0.88, blue: 0.99, alpha: 0.92)
            secretaryBubbleTail.lineWidth = 1.2
            secretaryBubbleLabel.fontSize = 11.5
            secretaryBubbleLabel.fontColor = NSColor(calibratedRed: 0.86, green: 0.97, blue: 1.0, alpha: 1.0)
            secretaryBubbleLabel.horizontalAlignmentMode = .center
            secretaryBubbleLabel.verticalAlignmentMode = .center
            secretaryBubbleNode.addChild(secretaryBubbleBg)
            secretaryBubbleNode.addChild(secretaryBubbleTail)
            secretaryBubbleNode.addChild(secretaryBubbleLabel)
            sec.addChild(secretaryBubbleNode)

            employeeLayer.addChild(sec)
            secretaryShadow = sh
            secretaryTagNode = badgeBg
            secretaryNode = sec
        }
    }

    func setSecretaryBubble(_ text: String?, xOffset: CGFloat = 0, yPos: CGFloat = 82) {
        secretaryBubbleNode.removeAllActions()
        let trimmed = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            secretaryBubbleNode.isHidden = true
            secretaryBubbleNode.alpha = 1.0
            secretaryBubbleNode.setScale(1.0)
            return
        }

        secretaryBubbleLabel.text = trimmed
        let w = max(64, secretaryBubbleLabel.frame.width + 20)
        let h: CGFloat = 26
        secretaryBubbleBg.path = CGPath(roundedRect: CGRect(x: -w / 2, y: -h / 2, width: w, height: h), cornerWidth: 8, cornerHeight: 8, transform: nil)

        let tailX = max(-w / 2 + 10, min(w / 2 - 10, -xOffset))
        let tail = CGMutablePath()
        tail.move(to: CGPoint(x: tailX - 5.5, y: -h / 2 + 0.5))
        tail.addLine(to: CGPoint(x: tailX + 5.5, y: -h / 2 + 0.5))
        tail.addLine(to: CGPoint(x: tailX, y: -h / 2 - 6.0))
        tail.closeSubpath()
        secretaryBubbleTail.path = tail

        let wasHidden = secretaryBubbleNode.isHidden
        secretaryBubbleNode.position = CGPoint(x: xOffset, y: yPos)
        if wasHidden {
            secretaryBubbleNode.alpha = 0.0
            secretaryBubbleNode.setScale(0.84)
            secretaryBubbleNode.isHidden = false
            secretaryBubbleNode.run(SKAction.group([
                SKAction.fadeAlpha(to: 1.0, duration: 0.14),
                SKAction.sequence([
                    SKAction.scale(to: 1.04, duration: 0.12),
                    SKAction.scale(to: 1.0, duration: 0.07)
                ])
            ]))
        } else {
            secretaryBubbleNode.alpha = 1.0
            secretaryBubbleNode.setScale(1.0)
        }
    }

    func deduplicatedRoute(_ points: [CGPoint]) -> [CGPoint] {
        var out: [CGPoint] = []
        for p in points {
            if let last = out.last, hypot(last.x - p.x, last.y - p.y) < 1.5 {
                continue
            }
            out.append(p)
        }
        return out
    }

    func polylineLength(_ pts: [CGPoint]) -> CGFloat {
        guard pts.count >= 2 else { return 0 }
        var total: CGFloat = 0
        for i in 0..<(pts.count - 1) {
            total += hypot(pts[i + 1].x - pts[i].x, pts[i + 1].y - pts[i].y)
        }
        return total
    }

    func splitPolyline(_ pts: [CGPoint], at targetDist: CGFloat) -> (prefix: [CGPoint], point: CGPoint, suffix: [CGPoint]) {
        guard let first = pts.first else {
            return ([], .zero, [])
        }
        guard pts.count >= 2 else {
            return ([first], first, [first])
        }
        let clamped = max(0, targetDist)
        var acc: CGFloat = 0
        var prefix: [CGPoint] = [first]
        for i in 0..<(pts.count - 1) {
            let a = pts[i]
            let b = pts[i + 1]
            let seg = hypot(b.x - a.x, b.y - a.y)
            if acc + seg >= clamped || i == pts.count - 2 {
                let t = seg > 0.001 ? max(0, min(1, (clamped - acc) / seg)) : 1
                let mid = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
                prefix.append(mid)
                var suffix: [CGPoint] = [mid]
                suffix.append(contentsOf: pts[(i + 1)...])
                return (deduplicatedRoute(prefix), mid, deduplicatedRoute(suffix))
            }
            prefix.append(b)
            acc += seg
        }
        let last = pts.last!
        return (deduplicatedRoute(pts), last, [last])
    }

    func obstacleFreePathFromEmployee(_ node: PixelEmployeeNode) -> [CGPoint] {
        let seat = node.currentSeat
        let exitPts = seat.exitWaypoints.isEmpty
            ? [CGPoint(x: seat.seatPos.x, y: corridorY)]
            : seat.exitWaypoints
        let base = deduplicatedRoute([seat.seatPos] + exitPts)
        guard base.count >= 2 else {
            return [node.position, CGPoint(x: node.position.x, y: corridorY)]
        }
        if hypot(node.position.x - seat.seatPos.x, node.position.y - seat.seatPos.y) < 3.0 {
            return base
        }

        var bestIdx = 0
        var bestDist = CGFloat.greatestFiniteMagnitude
        for i in 0..<(base.count - 1) {
            let a = base[i]
            let b = base[i + 1]
            let abx = b.x - a.x
            let aby = b.y - a.y
            let lenSq = abx * abx + aby * aby
            let t: CGFloat
            if lenSq > 0.001 {
                t = max(0, min(1, ((node.position.x - a.x) * abx + (node.position.y - a.y) * aby) / lenSq))
            } else {
                t = 0
            }
            let px = a.x + abx * t
            let py = a.y + aby * t
            let d = hypot(node.position.x - px, node.position.y - py)
            if d < bestDist {
                bestDist = d
                bestIdx = i
            }
        }

        if bestDist <= 22 {
            return deduplicatedRoute([node.position] + Array(base.dropFirst(bestIdx + 1)))
        }
        let corridorEntry = base.last ?? CGPoint(x: seat.seatPos.x, y: corridorY)
        return deduplicatedRoute([node.position, CGPoint(x: node.position.x, y: corridorY), corridorEntry])
    }

    func secretaryFaceTexture(from pos: CGPoint, toward target: CGPoint) -> SKTexture {
        let atlas = PixelArtAtlas.shared
        let dx = target.x - pos.x
        let dy = target.y - pos.y
        if abs(dx) >= abs(dy) {
            return dx >= 0 ? atlas.secretaryWalkRight[0] : atlas.secretaryWalkLeft[0]
        }
        return dy >= 0 ? atlas.secretaryWalkBack[0] : atlas.secretaryWalkFront[0]
    }

    func computeBubbleOffsets(secPos: CGPoint, empPos: CGPoint) -> (secX: CGFloat, secY: CGFloat, empX: CGFloat, empY: CGFloat) {
        let maxSecY = max(66, currentWorldSize.height - 22 - secPos.y)
        let maxEmpY = max(66, currentWorldSize.height - 32 - empPos.y)

        if abs(secPos.y - empPos.y) <= 24 {
            let secY = min(128, maxSecY)
            let empY = min(82, maxEmpY)
            let dx: CGFloat = (secY - empY < 38) ? 38 : 22
            let secX: CGFloat = secPos.x <= empPos.x ? -dx : dx
            let empX: CGFloat = empPos.x >= secPos.x ? dx : -dx
            return (secX, secY, empX, empY)
        }
        if secPos.y >= empPos.y {
            return (0, min(98, maxSecY), 0, 76)
        }
        return (0, 76, 0, min(100, maxEmpY))
    }

    func dispatchSecretaryCheckIn(workerId: String) {
        guard let sec = secretaryNode, let targetNode = employees[workerId] else { return }

        // Same worker clicked while already conversing face-to-face: refresh prompt state in place cleanly
        if case .conversing(let curWid, let q, let secPos, let empPos, let secExit, _) = secretaryErrand,
           curWid == workerId {
            let offsets = computeBubbleOffsets(secPos: secPos, empPos: empPos)
            setSecretaryBubble(q, xOffset: offsets.secX, yPos: offsets.secY)
            targetNode.setReplyBubble("…", isPending: true, duration: 0, xOffset: offsets.empX, yBase: offsets.empY)
            secretaryErrand = .conversing(
                workerId: curWid,
                question: q,
                secMeetPos: secPos,
                empMeetPos: empPos,
                secExitToCorridor: secExit,
                hasReply: false
            )
            return
        }

        // Clear current bubbles and dismiss previous worker back to desk immediately
        setSecretaryBubble(nil)
        var secToCorridor: [CGPoint] = []
        switch secretaryErrand {
        case .walkingToMeet(let oldWid, _, _, _, let oldSecExit, _, _, _, _),
             .conversing(let oldWid, _, _, _, let oldSecExit, _):
            if oldWid != workerId {
                employees[oldWid]?.dismissCheckInMeeting(immediate: false)
            }
            if abs(sec.position.y - corridorY) > 4, !oldSecExit.isEmpty {
                secToCorridor = deduplicatedRoute([sec.position] + oldSecExit)
            }
        case .returningToCorridor:
            if abs(sec.position.y - corridorY) > 4, !secretaryWaypoints.isEmpty {
                secToCorridor = deduplicatedRoute([sec.position] + secretaryWaypoints)
            }
        default:
            break
        }
        if secToCorridor.isEmpty {
            if abs(sec.position.y - corridorY) > 4 {
                secToCorridor = [sec.position, CGPoint(x: sec.position.x, y: corridorY)]
            } else {
                secToCorridor = [sec.position]
            }
        }
        secToCorridor = deduplicatedRoute(secToCorridor)

        let empToCorridor = obstacleFreePathFromEmployee(targetNode)
        let corridorEntry = empToCorridor.last ?? CGPoint(x: targetNode.currentSeat.seatPos.x, y: corridorY)
        let roomPath = deduplicatedRoute([corridorEntry] + Array(empToCorridor.reversed()))

        let secPrefixForStitch = secToCorridor
        let fullPath = deduplicatedRoute(secPrefixForStitch + roomPath)
        let totalLen = polylineLength(fullPath)

        let secMeetPos: CGPoint
        let empMeetPos: CGPoint
        let secWaypoints: [CGPoint]
        let empWaypoints: [CGPoint]
        let secExit: [CGPoint]

        if totalLen <= 28 {
            secMeetPos = sec.position
            empMeetPos = targetNode.position
            secWaypoints = []
            empWaypoints = []
            secExit = abs(secMeetPos.y - corridorY) <= 4 ? [] : secToCorridor
        } else {
            // Speed ratio weighted midpoint (Secretary 185 pt/s, Employee 155 pt/s), ensuring employee visibly walks out
            let rawCenter = totalLen * (185.0 / (185.0 + 155.0))
            let sCenter = totalLen > 70
                ? min(max(rawCenter, 22), totalLen - 34)
                : (totalLen * 0.52)
            let halfGap = min(22.0, max(12.0, totalLen * 0.28))
            let sSec = max(0, sCenter - halfGap)
            let sEmp = min(totalLen, sCenter + halfGap)

            let secSplit = splitPolyline(fullPath, at: sSec)
            let empSplit = splitPolyline(fullPath, at: sEmp)

            secMeetPos = secSplit.point
            empMeetPos = empSplit.point
            secWaypoints = deduplicatedRoute(Array(secSplit.prefix.dropFirst()))
            let empOutboundFull = deduplicatedRoute(Array(empSplit.suffix.reversed()))
            empWaypoints = deduplicatedRoute(Array(empOutboundFull.dropFirst()))

            if abs(secMeetPos.y - corridorY) <= 4 {
                secExit = []
            } else {
                let secLegLen = polylineLength(secPrefixForStitch)
                if sSec <= secLegLen {
                    let s2 = splitPolyline(secPrefixForStitch, at: sSec)
                    secExit = deduplicatedRoute(Array(s2.suffix.dropFirst()))
                } else {
                    let corridorBridgeLen = polylineLength(deduplicatedRoute([secPrefixForStitch.last ?? sec.position, corridorEntry]))
                    let sRoom = max(0, sSec - secLegLen - corridorBridgeLen)
                    let rSplit = splitPolyline(roomPath, at: sRoom)
                    secExit = deduplicatedRoute(Array(rSplit.prefix.dropLast().reversed()))
                }
            }
        }

        let question = L10n.isEnglish
            ? (["How's it going?", "Status check?", "What's running?"].randomElement() ?? "How's it going?")
            : (["老板问你在忙啥？", "进度咋样啦？", "最近在忙啥呢？"].randomElement() ?? "老板问你在忙啥？")
        secretaryWaypoints = secWaypoints
        targetNode.startCheckInMeeting(
            outboundWaypoints: empWaypoints,
            faceTarget: secMeetPos,
            returnToSeatPath: [targetNode.currentSeat.seatPos]
        )

        let secAlreadyDone = secWaypoints.isEmpty
        let empAlreadyDone = targetNode.isWaitingOrConversingCheckIn
        let initialDist = hypot(sec.position.x - targetNode.position.x, sec.position.y - targetNode.position.y)
        let showNow = initialDist <= 95 || (secAlreadyDone && empAlreadyDone)

        secretaryErrand = .walkingToMeet(
            workerId: workerId,
            question: question,
            secMeetPos: secMeetPos,
            empMeetPos: empMeetPos,
            secExitToCorridor: secExit,
            secArrived: secAlreadyDone,
            empArrived: empAlreadyDone,
            questionShown: showNow,
            pendingReply: nil
        )
        if showNow {
            let offsets = computeBubbleOffsets(secPos: secMeetPos, empPos: empMeetPos)
            setSecretaryBubble(question, xOffset: offsets.secX, yPos: offsets.secY)
        }

        if secAlreadyDone && empAlreadyDone {
            enterCheckInConversation()
        }
    }

    func handleEmployeeArrivedForCheckIn(workerId: String) {
        guard case .walkingToMeet(let wid, let q, let secPos, let empPos, let secExit, let secArrived, _, let qShown, let pending) = secretaryErrand,
              wid == workerId else {
            return
        }
        secretaryErrand = .walkingToMeet(
            workerId: wid,
            question: q,
            secMeetPos: secPos,
            empMeetPos: empPos,
            secExitToCorridor: secExit,
            secArrived: secArrived,
            empArrived: true,
            questionShown: qShown,
            pendingReply: pending
        )
        if secArrived {
            enterCheckInConversation()
        }
    }

    func enterCheckInConversation() {
        guard case .walkingToMeet(let wid, let q, let secPos, let empPos, let secExit, let secArrived, let empArrived, _, let pending) = secretaryErrand,
              secArrived && empArrived else {
            return
        }
        if let sec = secretaryNode {
            sec.texture = secretaryFaceTexture(from: sec.position, toward: empPos)
            sec.zPosition = zForY(sec.position.y)
        }
        let offsets = computeBubbleOffsets(secPos: secPos, empPos: empPos)
        setSecretaryBubble(q, xOffset: offsets.secX, yPos: offsets.secY)
        if let reply = pending {
            employees[wid]?.setReplyBubble(reply, isPending: false, duration: 0, xOffset: offsets.empX, yBase: offsets.empY)
            secretaryErrand = .conversing(
                workerId: wid,
                question: q,
                secMeetPos: secPos,
                empMeetPos: empPos,
                secExitToCorridor: secExit,
                hasReply: true
            )
        } else {
            employees[wid]?.setReplyBubble("…", isPending: true, duration: 0, xOffset: offsets.empX, yBase: offsets.empY)
            secretaryErrand = .conversing(
                workerId: wid,
                question: q,
                secMeetPos: secPos,
                empMeetPos: empPos,
                secExitToCorridor: secExit,
                hasReply: false
            )
        }
    }

    func deliverSecretaryCheckInReply(workerId: String, bubbleText: String) {
        let trimmed = bubbleText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        switch secretaryErrand {
        case .walkingToMeet(let wid, let q, let secPos, let empPos, let secExit, let secArrived, let empArrived, let qShown, _) where wid == workerId:
            secretaryErrand = .walkingToMeet(
                workerId: wid,
                question: q,
                secMeetPos: secPos,
                empMeetPos: empPos,
                secExitToCorridor: secExit,
                secArrived: secArrived,
                empArrived: empArrived,
                questionShown: qShown,
                pendingReply: trimmed
            )
        case .conversing(let wid, let q, let secPos, let empPos, let secExit, _) where wid == workerId:
            let offsets = computeBubbleOffsets(secPos: secPos, empPos: empPos)
            employees[wid]?.setReplyBubble(trimmed, isPending: false, duration: 0, xOffset: offsets.empX, yBase: offsets.empY)
            secretaryErrand = .conversing(
                workerId: wid,
                question: q,
                secMeetPos: secPos,
                empMeetPos: empPos,
                secExitToCorridor: secExit,
                hasReply: true
            )
        default:
            break
        }
    }

    func endSecretaryCheckIn(immediate: Bool) {
        setSecretaryBubble(nil)
        switch secretaryErrand {
        case .walkingToMeet(let wid, _, _, _, let secExit, _, _, _, _),
             .conversing(let wid, _, _, _, let secExit, _):
            employees[wid]?.dismissCheckInMeeting(immediate: immediate)
            if immediate {
                if let sec = secretaryNode, !secExit.isEmpty, let exitPt = secExit.last {
                    sec.position = exitPt
                    sec.zPosition = zForY(exitPt.y)
                }
                secretaryWaypoints = []
                secretaryErrand = .patrolling
                secretaryPauseTimer = 2.0
            } else if !secExit.isEmpty {
                secretaryWaypoints = secExit
                secretaryErrand = .returningToCorridor
            } else {
                secretaryWaypoints = []
                secretaryErrand = .patrolling
                secretaryPauseTimer = 2.0
            }
        case .returningToCorridor:
            if immediate, let sec = secretaryNode {
                if let exitPt = secretaryWaypoints.last {
                    sec.position = exitPt
                    sec.zPosition = zForY(exitPt.y)
                }
                secretaryWaypoints = []
                secretaryErrand = .patrolling
            }
        case .patrolling:
            break
        }
    }

    var secretaryZBoost: CGFloat {
        if case .patrolling = secretaryErrand { return 0 }
        return 820
    }

    func tickSecretary(dt: TimeInterval) {
        guard let sec = secretaryNode else { return }
        let clampedDt = min(dt, 0.2)
        let atlas = PixelArtAtlas.shared

        let animInterval: TimeInterval
        switch secretaryErrand {
        case .walkingToMeet, .returningToCorridor:
            animInterval = 0.13
        default:
            animInterval = 0.22
        }
        secretaryAnimTimer += clampedDt
        if secretaryAnimTimer >= animInterval {
            secretaryAnimTimer = 0
            secretaryAnimFrame = (secretaryAnimFrame + 1) & 3
        }

        if secretaryWaypoints.isEmpty {
            switch secretaryErrand {
            case .patrolling:
                sec.texture = atlas.secretaryIdle
                sec.zPosition = zForY(sec.position.y) + secretaryZBoost
                guard !secretaryAllowedStops.isEmpty else { return }
                secretaryPauseTimer -= clampedDt
                if secretaryPauseTimer <= 0 {
                    let candidates = secretaryAllowedStops.filter { hypot($0.x - sec.position.x, $0.y - sec.position.y) > 36 }
                    guard let nextStop = (candidates.randomElement() ?? secretaryAllowedStops.randomElement()) else { return }
                    // Route via central corridor Y so Patrol Secretary NEVER steps inside any project bay!
                    var route: [CGPoint] = []
                    if abs(sec.position.y - corridorY) > 4 {
                        route.append(CGPoint(x: sec.position.x, y: corridorY))
                    }
                    if abs(nextStop.x - sec.position.x) > 4 {
                        route.append(CGPoint(x: nextStop.x, y: corridorY))
                    }
                    if abs(nextStop.y - corridorY) > 4 {
                        route.append(nextStop)
                    }
                    secretaryWaypoints = route
                    secretaryPauseTimer = Double.random(in: 3.8...6.5)
                }

            case .walkingToMeet(let wid, let q, let secPos, let empPos, let secExit, let secArrived, let empArrived, var qShown, let pending):
                guard let empNode = employees[wid] else {
                    endSecretaryCheckIn(immediate: false)
                    return
                }
                if !qShown, hypot(sec.position.x - empNode.position.x, sec.position.y - empNode.position.y) <= 95 {
                    let offsets = computeBubbleOffsets(secPos: secPos, empPos: empPos)
                    setSecretaryBubble(q, xOffset: offsets.secX, yPos: offsets.secY)
                    qShown = true
                }
                sec.texture = secretaryFaceTexture(from: sec.position, toward: empPos)
                sec.zPosition = zForY(sec.position.y) + secretaryZBoost
                if !secArrived || qShown {
                    secretaryErrand = .walkingToMeet(
                        workerId: wid,
                        question: q,
                        secMeetPos: secPos,
                        empMeetPos: empPos,
                        secExitToCorridor: secExit,
                        secArrived: true,
                        empArrived: empArrived,
                        questionShown: qShown,
                        pendingReply: pending
                    )
                    if empArrived {
                        enterCheckInConversation()
                    }
                }

            case .conversing(let wid, _, _, let empPos, _, _):
                if employees[wid] == nil {
                    endSecretaryCheckIn(immediate: false)
                    return
                }
                sec.texture = secretaryFaceTexture(from: sec.position, toward: empPos)
                sec.zPosition = zForY(sec.position.y) + secretaryZBoost

            case .returningToCorridor:
                sec.texture = atlas.secretaryIdle
                sec.zPosition = zForY(sec.position.y) + secretaryZBoost
                setSecretaryBubble(nil)
                secretaryErrand = .patrolling
                secretaryPauseTimer = 2.0
            }
            return
        }

        guard let target = secretaryWaypoints.first else { return }
        let dx = target.x - sec.position.x
        let dy = target.y - sec.position.y
        let dist = hypot(dx, dy)
        let speed: CGFloat
        switch secretaryErrand {
        case .walkingToMeet: speed = 185.0
        case .returningToCorridor: speed = 140.0
        default: speed = 46.0
        }
        let step = speed * CGFloat(clampedDt)
        if dist <= step || dist < 1.5 {
            sec.position = target
            sec.zPosition = zForY(sec.position.y) + secretaryZBoost
            secretaryWaypoints.removeFirst()
            if secretaryWaypoints.isEmpty {
                sec.texture = atlas.secretaryIdle
            }
            return
        }
        let vx = dx / dist
        let vy = dy / dist
        sec.position = CGPoint(x: sec.position.x + vx * step, y: sec.position.y + vy * step)
        sec.zPosition = zForY(sec.position.y) + secretaryZBoost
        if abs(vx) >= abs(vy) {
            sec.texture = vx >= 0 ? atlas.secretaryWalkRight[secretaryAnimFrame] : atlas.secretaryWalkLeft[secretaryAnimFrame]
        } else {
            sec.texture = vy >= 0 ? atlas.secretaryWalkBack[secretaryAnimFrame] : atlas.secretaryWalkFront[secretaryAnimFrame]
        }

        if case .walkingToMeet(let wid, let q, let secPos, let empPos, let secExit, let secArrived, let empArrived, false, let pending) = secretaryErrand,
           let empNode = employees[wid],
           hypot(sec.position.x - empNode.position.x, sec.position.y - empNode.position.y) <= 95 {
            let offsets = computeBubbleOffsets(secPos: secPos, empPos: empPos)
            setSecretaryBubble(q, xOffset: offsets.secX, yPos: offsets.secY)
            secretaryErrand = .walkingToMeet(
                workerId: wid,
                question: q,
                secMeetPos: secPos,
                empMeetPos: empPos,
                secExitToCorridor: secExit,
                secArrived: secArrived,
                empArrived: empArrived,
                questionShown: true,
                pendingReply: pending
            )
        }
    }
}
