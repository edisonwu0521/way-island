import AgentIslandCore
import AppKit
import Combine
import SpriteKit
import SwiftUI


// MARK: - Interactive SKView

final class InteractiveSKView: SKView {
    var onHoverWorker: ((String?) -> Void)?
    var onHoverConversation: ((String, String) -> Void)?
    var onHoverDesktop: (() -> Void)?
    var onHoverDepartment: ((String?) -> Void)?
    var onClickWorker: ((String, Int) -> Void)?
    var onClickConversation: ((String, String, Int) -> Void)?
    var onClickDesktop: (() -> Void)?
    var onClickDepartment: ((String) -> Void)?
    var onClickEmptyFloor: (() -> Void)?
    private var trackingAreaRef: NSTrackingArea?
    private var lastHoverKey: String = ""

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef {
            removeTrackingArea(trackingAreaRef)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    private static func parseConvHit(_ name: String) -> (String, String)? {
        let raw = String(name.dropFirst("conv::".count))
        guard let sep = raw.range(of: "::") else { return nil }
        return (String(raw[..<sep.lowerBound]), String(raw[sep.upperBound...]))
    }

    private static func isEffectivelyVisible(_ node: SKNode) -> Bool {
        var cur: SKNode? = node
        while let n = cur {
            if n.isHidden || n.alpha <= 0.1 { return false }
            cur = n.parent
        }
        return true
    }

    override func mouseMoved(with event: NSEvent) {
        guard let skScene = scene else { return }
        let viewPt = convert(event.locationInWindow, from: nil)
        let scenePt = convert(viewPt, to: skScene)
        let hitNodes = skScene.nodes(at: scenePt)
        if let workerHit = hitNodes.first(where: { ($0.name ?? "").hasPrefix("worker::") }),
           let name = workerHit.name {
            let wid = String(name.dropFirst("worker::".count))
            let key = "worker:\(wid)"
            guard lastHoverKey != key else { return }
            lastHoverKey = key
            onHoverWorker?(wid)
            onHoverDepartment?(nil)
            NSCursor.pointingHand.set()
            return
        }
        if hitNodes.contains(where: { ($0.name ?? "").hasPrefix("desktop::") }) {
            let key = "desktop"
            guard lastHoverKey != key else { return }
            lastHoverKey = key
            onHoverDesktop?()
            onHoverDepartment?(nil)
            NSCursor.pointingHand.set()
            return
        }
        if let convHit = hitNodes.first(where: { ($0.name ?? "").hasPrefix("conv::") }),
           let name = convHit.name,
           Self.isEffectivelyVisible(convHit),
           let (pid, cid) = Self.parseConvHit(name) {
            let key = "conv:\(pid):\(cid)"
            guard lastHoverKey != key else { return }
            lastHoverKey = key
            onHoverConversation?(pid, cid)
            onHoverDepartment?(pid)
            NSCursor.pointingHand.set()
            return
        }
        if let deptHit = hitNodes.first(where: { ($0.name ?? "").hasPrefix("dept::") }),
           let name = deptHit.name {
            let pid = String(name.dropFirst("dept::".count))
            let key = "dept:\(pid)"
            guard lastHoverKey != key else { return }
            lastHoverKey = key
            onHoverWorker?(nil)
            onHoverDepartment?(pid)
            if (skScene as? PixelOfficeSKScene)?.camera?.xScale ?? 1.0 > 0.7 {
                NSCursor.pointingHand.set()
            } else {
                NSCursor.arrow.set()
            }
        } else {
            let key = "none"
            guard lastHoverKey != key else { return }
            lastHoverKey = key
            onHoverWorker?(nil)
            onHoverDepartment?(nil)
            NSCursor.arrow.set()
        }
    }

    override func mouseExited(with event: NSEvent) {
        guard lastHoverKey != "none" else { return }
        lastHoverKey = "none"
        onHoverWorker?(nil)
        onHoverDepartment?(nil)
        NSCursor.arrow.set()
    }

    override func mouseUp(with event: NSEvent) {
        guard let skScene = scene else { return }
        let viewPt = convert(event.locationInWindow, from: nil)
        let scenePt = convert(viewPt, to: skScene)
        let hitNodes = skScene.nodes(at: scenePt)

        if let workerHit = hitNodes.first(where: { ($0.name ?? "").hasPrefix("worker::") }),
           let name = workerHit.name {
            onClickWorker?(String(name.dropFirst("worker::".count)), event.clickCount)
            return
        }
        if hitNodes.contains(where: { ($0.name ?? "") == "secretary::hq" }) {
            onClickEmptyFloor?()
            return
        }
        if hitNodes.contains(where: { ($0.name ?? "").hasPrefix("desktop::") }) {
            onClickDesktop?()
            return
        }
        if let convHit = hitNodes.first(where: { ($0.name ?? "").hasPrefix("conv::") }),
           let name = convHit.name,
           Self.isEffectivelyVisible(convHit),
           let (pid, cid) = Self.parseConvHit(name) {
            onClickConversation?(pid, cid, event.clickCount)
            return
        }
        if let deptHit = hitNodes.first(where: { ($0.name ?? "").hasPrefix("dept::") }),
           let name = deptHit.name {
            onClickDepartment?(String(name.dropFirst("dept::".count)))
            return
        }
        onClickEmptyFloor?()
    }
}

// MARK: - Controller & SwiftUI Wrapper

@MainActor
final class PixelOfficeController: ObservableObject {
    let scene: PixelOfficeSKScene
    weak var skView: InteractiveSKView?
    private var isSceneActive = false
    private var pendingProjects: [ProjectItem] = []
    private var pendingAllProjects: [ProjectItem]? = nil
    private var pendingDesktop: DesktopStatus? = nil
    private var hasPendingReconcile = false
    private var pendingBubbles: [String: String]? = nil

    init() {
        self.scene = PixelOfficeSKScene(size: CGSize(width: 1024, height: 736))
    }

    func reconcile(projects: [ProjectItem], allProjects: [ProjectItem]? = nil, desktop: DesktopStatus? = nil) {
        guard isSceneActive else {
            pendingProjects = projects
            pendingAllProjects = allProjects
            pendingDesktop = desktop
            hasPendingReconcile = true
            return
        }
        hasPendingReconcile = false
        scene.reconcile(projects: projects, allProjects: allProjects, desktop: desktop)
    }

    func flyCamera(toProjectId projectId: String?, animated: Bool) {
        scene.flyCamera(toProjectId: projectId, animated: animated && isSceneActive)
    }

    func setActive(_ active: Bool) {
        isSceneActive = active
        if active {
            if hasPendingReconcile {
                hasPendingReconcile = false
                scene.reconcile(projects: pendingProjects, allProjects: pendingAllProjects, desktop: pendingDesktop)
            }
            if let bubbles = pendingBubbles {
                pendingBubbles = nil
                scene.updateTheaterBubbles(bubbles)
            }
        }
        skView?.isPaused = !active
        scene.isPaused = !active
    }

    func setHighlightedWorker(_ id: String?) {
        scene.setHighlightedWorker(id)
    }

    func setSelectedWorker(_ id: String?) {
        scene.setSelectedWorker(id)
    }

    func setPointerHoveredWorker(_ id: String?) {
        scene.setPointerHoveredWorker(id)
    }

    func setTagHighlight(matchingWorkerIds: Set<String>?, color: NSColor?) {
        scene.setTagHighlight(matchingWorkerIds: matchingWorkerIds, color: color)
    }

    func updateTheaterBubbles(_ bubbles: [String: String]) {
        guard isSceneActive else {
            pendingBubbles = bubbles
            return
        }
        pendingBubbles = nil
        scene.updateTheaterBubbles(bubbles)
    }

    func dispatchSecretaryCheckIn(workerId: String) {
        scene.dispatchSecretaryCheckIn(workerId: workerId)
    }

    func deliverSecretaryCheckInReply(workerId: String, bubbleText: String) {
        scene.deliverSecretaryCheckInReply(workerId: workerId, bubbleText: bubbleText)
    }

    func endSecretaryCheckIn(immediate: Bool) {
        scene.endSecretaryCheckIn(immediate: immediate)
    }
}

struct PixelOfficeCanvasView: NSViewRepresentable {
    @ObservedObject var controller: PixelOfficeController
    @ObservedObject var store: StateStore
    var isActive: Bool = true

    func makeNSView(context: Context) -> InteractiveSKView {
        let view = InteractiveSKView(frame: NSRect(x: 0, y: 0, width: 826, height: 618))
        view.preferredFramesPerSecond = 20
        view.allowsTransparency = false
        view.ignoresSiblingOrder = true
        view.showsFPS = false
        view.showsNodeCount = false
        view.presentScene(controller.scene)

        controller.skView = view
        controller.setActive(isActive)
        controller.reconcile(projects: store.filteredProjects, allProjects: store.snapshot?.projects, desktop: store.snapshot?.desktop)
        controller.flyCamera(toProjectId: store.selectedProjectId, animated: false)

        view.onHoverWorker = { [weak store, weak controller] wid in
            Task { @MainActor in
                controller?.setHighlightedWorker(wid)
                controller?.setPointerHoveredWorker(wid)
                guard let store else { return }
                if let wid, let info = controller?.scene.workerItem(forId: wid) {
                    store.setHover(worker: info.0, conversation: info.1, projectName: info.2)
                } else {
                    store.setHover(worker: nil)
                }
            }
        }

        view.onHoverDesktop = { [weak store, weak controller] in
            Task { @MainActor in
                controller?.setHighlightedWorker(nil)
                controller?.setPointerHoveredWorker(nil)
                guard let store, let desktop = store.snapshot?.desktop else { return }
                store.setHoverDesktop(desktop)
            }
        }

        view.onHoverConversation = { [weak store, weak controller] pid, cid in
            Task { @MainActor in
                controller?.setHighlightedWorker(nil)
                controller?.setPointerHoveredWorker(nil)
                guard let store, let info = controller?.scene.conversationItem(projectId: pid, convId: cid) else { return }
                store.setHoverConversation(info.0, projectId: pid, projectName: info.1)
            }
        }

        view.onHoverDepartment = { [weak controller] pid in
            Task { @MainActor in
                controller?.scene.setHoveredDepartment(pid)
            }
        }

        view.onClickWorker = { [weak store, weak controller] wid, _ in
            Task { @MainActor in
                guard let store, let info = controller?.scene.workerItem(forId: wid) else { return }
                let target = InspectorTarget.worker(worker: info.0, conversation: info.1, projectName: info.2)
                if store.pinnedInspector && store.inspectorTarget == target {
                    controller?.setSelectedWorker(nil)
                    store.unpinInspector()
                } else {
                    controller?.setSelectedWorker(wid)
                    store.pinTarget(target)
                }
            }
        }

        view.onClickDesktop = { [weak store] in
            Task { @MainActor in
                guard let store, let desktop = store.snapshot?.desktop else { return }
                let target = InspectorTarget.desktop(desktop)
                if store.pinnedInspector && store.inspectorTarget == target {
                    store.unpinInspector()
                } else {
                    store.pinTarget(target)
                }
            }
        }

        view.onClickConversation = { [weak store, weak controller] pid, cid, _ in
            Task { @MainActor in
                guard let store else { return }
                if store.selectedProjectId == nil {
                    store.selectProject(pid)
                    return
                }
                guard let info = controller?.scene.conversationItem(projectId: pid, convId: cid) else { return }
                let target = InspectorTarget.conversation(conversation: info.0, projectId: pid, projectName: info.1)
                if store.pinnedInspector && store.inspectorTarget == target {
                    store.unpinInspector()
                } else {
                    store.pinTarget(target)
                }
            }
        }

        view.onClickDepartment = { [weak store] pid in
            Task { @MainActor in
                guard let store else { return }
                if store.selectedProjectId == nil {
                    store.selectProject(pid)
                } else if store.pinnedInspector {
                    store.unpinInspector()
                }
            }
        }

        view.onClickEmptyFloor = { [weak store] in
            Task { @MainActor in
                if store?.lockedHeaderTag != nil {
                    store?.clearHeaderTagLock()
                }
                if store?.pinnedInspector == true {
                    store?.unpinInspector()
                }
            }
        }

        return view
    }

    final class Coordinator {
        var lastHighlightedId: String?
        var lastSelectedId: String?
        var lastActiveTag: HeaderHighlightTag?
        var lastMatchedIds: Set<String>?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func updateNSView(_ nsView: InteractiveSKView, context: Context) {
        let coord = context.coordinator
        let highlightId = store.inspectorTarget?.highlightedWorkerId
        if coord.lastHighlightedId != highlightId {
            coord.lastHighlightedId = highlightId
            controller.setHighlightedWorker(highlightId)
        }
        let selectedId = store.pinnedInspector ? highlightId : nil
        if coord.lastSelectedId != selectedId {
            coord.lastSelectedId = selectedId
            controller.setSelectedWorker(selectedId)
        }
        let tag = store.activeHeaderTag
        if let tag {
            let matched = store.matchingWorkerIds(for: tag)
            if coord.lastActiveTag != tag || coord.lastMatchedIds != matched {
                coord.lastActiveTag = tag
                coord.lastMatchedIds = matched
                controller.setTagHighlight(matchingWorkerIds: matched, color: Self.nsColor(for: tag))
            }
        } else if coord.lastActiveTag != nil || coord.lastMatchedIds != nil {
            coord.lastActiveTag = nil
            coord.lastMatchedIds = nil
            controller.setTagHighlight(matchingWorkerIds: nil, color: nil)
        }
    }

    private static func nsColor(for tag: HeaderHighlightTag) -> NSColor {
        switch tag {
        case .running:     return NSColor(calibratedRed: 0.30, green: 0.90, blue: 0.62, alpha: 1.0)
        case .unread:      return NSColor(calibratedRed: 0.28, green: 0.78, blue: 0.98, alpha: 1.0)
        case .highContext: return NSColor(calibratedRed: 0.98, green: 0.62, blue: 0.18, alpha: 1.0)
        case .background:  return NSColor(calibratedRed: 0.36, green: 0.86, blue: 0.98, alpha: 1.0)
        case .codex:       return NSColor(calibratedRed: 0.68, green: 0.56, blue: 1.0, alpha: 1.0)
        case .needsInput:  return NSColor(calibratedRed: 0.98, green: 0.42, blue: 0.38, alpha: 1.0)
        }
    }
}
