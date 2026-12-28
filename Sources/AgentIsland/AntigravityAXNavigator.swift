import AgentIslandCore
import AppKit
import ApplicationServices
import Foundation

/// Silently navigates the Antigravity desktop Electron app to a target conversation (and optionally
/// expands collapsed project groups or focuses a Swarm role tab) using macOS Accessibility (`AXUIElement`).
enum AntigravityAXNavigator {
    private static let serialQueue = DispatchQueue(label: "\(AppConstants.subsystem).axnav", qos: .userInitiated)

    static func isTrusted(prompt: Bool) -> Bool {
        if prompt {
            let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            let opts = [key: true] as CFDictionary
            return AXIsProcessTrustedWithOptions(opts)
        }
        return AXIsProcessTrusted()
    }

    static func navigate(
        conversationTitle: String,
        projectName: String,
        swarmMemberRole: String?,
        completion: @escaping (Bool, String) -> Void
    ) {
        let targetTitle = conversationTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetProject = projectName.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetRole = swarmMemberRole?.trimmingCharacters(in: .whitespacesAndNewlines)

        serialQueue.async {
            guard AXIsProcessTrusted() else {
                appendLog("fail reason=accessibility_not_trusted title=\(targetTitle)")
                DispatchQueue.main.async {
                    completion(false, L10n.t("请在「系统设置 → 隐私与安全性 → 辅助功能」中授权 WayIsland", "Grant Accessibility permission in System Settings → Privacy & Security"))
                }
                return
            }

            guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.google.antigravity").first else {
                appendLog("fail reason=app_not_running title=\(targetTitle)")
                DispatchQueue.main.async {
                    completion(false, L10n.t("未检测到运行中的 Antigravity", "Antigravity is not running"))
                }
                return
            }

            let appElem = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(appElem, 0.5)
            // Enable Electron Chromium accessibility tree exposure silently
            AXUIElementSetAttributeValue(appElem, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            AXUIElementSetAttributeValue(appElem, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)

            // Wait briefly for window focus / Electron AX initialization
            Thread.sleep(forTimeInterval: 0.08)

            guard let window = resolveTargetWindow(for: appElem) else {
                appendLog("fail reason=no_window pid=\(app.processIdentifier) title=\(targetTitle)")
                DispatchQueue.main.async {
                    completion(false, L10n.t("已切到 Antigravity（未检测到可用窗口）", "Switched to Antigravity (no active window)"))
                }
                return
            }

            let winTitle = stringAttr(window, kAXTitleAttribute) ?? ""
            let winMinX = originPoint(of: window)?.x ?? 0

            // Scan 1: direct search for conversation in sidebar
            var scan1 = scanTree(
                root: window,
                target: targetTitle,
                winMinX: winMinX,
                preferSidebar: true,
                restrictToMainArea: false
            )
            if scan1.visitedNodes < 25 {
                Thread.sleep(forTimeInterval: 0.15)
                scan1 = scanTree(
                    root: window,
                    target: targetTitle,
                    winMinX: winMinX,
                    preferSidebar: true,
                    restrictToMainArea: false
                )
            }

            if let match = scan1.bestElement, pressClickableAncestor(of: match) {
                focusSwarmRoleIfNeeded(role: targetRole, window: window, winMinX: winMinX)
                appendLog("ok step=direct nodes=\(scan1.visitedNodes) score=\(scan1.bestScore) title=\(targetTitle)")
                DispatchQueue.main.async {
                    completion(true, L10n.t("已直达「\(targetTitle)」", "Jumped to \"\(targetTitle)\""))
                }
                return
            }

            // Scan 2: if collapsed, try expanding project group in sidebar then rescan
            if !targetProject.isEmpty && targetProject != "未分类对话" && targetProject != "Uncategorized" {
                let projScan = scanTree(
                    root: window,
                    target: targetProject,
                    winMinX: winMinX,
                    preferSidebar: true,
                    restrictToMainArea: false
                )
                if let projElem = projScan.bestElement, pressClickableAncestor(of: projElem) {
                    Thread.sleep(forTimeInterval: 0.18)
                    let scan2 = scanTree(
                        root: window,
                        target: targetTitle,
                        winMinX: winMinX,
                        preferSidebar: true,
                        restrictToMainArea: false
                    )
                    if let match2 = scan2.bestElement, pressClickableAncestor(of: match2) {
                        focusSwarmRoleIfNeeded(role: targetRole, window: window, winMinX: winMinX)
                        appendLog("ok step=expanded_project project=\(targetProject) nodes=\(scan2.visitedNodes) score=\(scan2.bestScore) title=\(targetTitle)")
                        DispatchQueue.main.async {
                            completion(true, L10n.t("已展开并直达「\(targetTitle)」", "Expanded and jumped to \"\(targetTitle)\""))
                        }
                        return
                    }
                }
            }

            appendLog("miss nodes=\(scan1.visitedNodes) win=\(winTitle) project=\(targetProject) title=\(targetTitle)")
            DispatchQueue.main.async {
                completion(false, L10n.t("已切到 Antigravity（侧边栏未直接找到「\(targetTitle)」）", "Switched to Antigravity (\"\(targetTitle)\" not found in sidebar)"))
            }
        }
    }

    // MARK: - Helpers

    private static func focusSwarmRoleIfNeeded(role: String?, window: AXUIElement, winMinX: CGFloat) {
        guard let role, !role.isEmpty else { return }
        Thread.sleep(forTimeInterval: 0.18)
        let roleScan = scanTree(
            root: window,
            target: role,
            winMinX: winMinX,
            preferSidebar: false,
            restrictToMainArea: true
        )
        if let roleElem = roleScan.bestElement {
            _ = pressClickableAncestor(of: roleElem)
        }
    }

    private struct ScanResult {
        var bestElement: AXUIElement?
        var bestScore: Int = 0
        var visitedNodes: Int = 0
    }

    private static func scanTree(
        root: AXUIElement,
        target: String,
        winMinX: CGFloat,
        preferSidebar: Bool,
        restrictToMainArea: Bool,
        maxNodes: Int = 3200,
        maxDepth: Int = 26
    ) -> ScanResult {
        let normTarget = normalize(target)
        guard !normTarget.isEmpty else { return ScanResult() }

        var queue: [(AXUIElement, Int)] = [(root, 0)]
        var head = 0
        var result = ScanResult()

        while head < queue.count && result.visitedNodes < maxNodes {
            let (elem, depth) = queue[head]
            head += 1
            result.visitedNodes += 1

            let elemX = originPoint(of: elem)?.x
            let isSidebar: Bool
            let isMainArea: Bool
            if let elemX {
                let relX = elemX - winMinX
                isSidebar = relX < 420
                isMainArea = relX >= 240
            } else {
                isSidebar = true
                isMainArea = false
            }

            if !restrictToMainArea || isMainArea {
                let candidates = [
                    stringAttr(elem, kAXTitleAttribute),
                    stringAttr(elem, kAXValueAttribute),
                    stringAttr(elem, kAXDescriptionAttribute),
                    stringAttr(elem, kAXHelpAttribute),
                ].compactMap { $0 }

                for raw in candidates {
                    let score = matchScore(
                        candidate: raw,
                        normTarget: normTarget,
                        isSidebar: isSidebar,
                        preferSidebar: preferSidebar,
                        exactOnly: restrictToMainArea
                    )
                    if score > result.bestScore {
                        result.bestScore = score
                        result.bestElement = elem
                        if score >= 100 && !restrictToMainArea {
                            return result
                        }
                    }
                }
            }

            if depth < maxDepth {
                let children = childElements(of: elem)
                for child in children {
                    queue.append((child, depth + 1))
                }
            }
        }

        return result
    }

    private static func matchScore(
        candidate: String,
        normTarget: String,
        isSidebar: Bool,
        preferSidebar: Bool,
        exactOnly: Bool
    ) -> Int {
        let normCand = normalize(candidate)
        guard !normCand.isEmpty else { return 0 }

        if normCand == normTarget {
            if exactOnly { return 100 }
            return (preferSidebar && isSidebar) ? 100 : 70
        }

        guard !exactOnly else { return 0 }

        if normTarget.count >= 4 && normCand.count <= normTarget.count + 24 {
            if normCand.hasPrefix(normTarget) || normCand.contains(normTarget) {
                return (preferSidebar && isSidebar) ? 80 : 50
            }
        }
        return 0
    }

    private static func normalize(_ s: String) -> String {
        let collapsed = s
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
        return collapsed.lowercased()
    }

    private static func pressClickableAncestor(of elem: AXUIElement, maxAscent: Int = 6) -> Bool {
        var current: AXUIElement? = elem
        for _ in 0...maxAscent {
            guard let node = current else { break }
            var namesRef: CFArray?
            if AXUIElementCopyActionNames(node, &namesRef) == .success,
               let names = namesRef as? [String],
               names.contains(kAXPressAction as String) || names.contains("AXPress") {
                if AXUIElementPerformAction(node, kAXPressAction as CFString) == .success {
                    return true
                }
            }
            current = parentElement(of: node)
        }
        return AXUIElementPerformAction(elem, kAXPressAction as CFString) == .success
    }

    private static func resolveTargetWindow(for appElem: AXUIElement) -> AXUIElement? {
        if let focused = elementAttr(appElem, kAXFocusedWindowAttribute) {
            return focused
        }
        if let main = elementAttr(appElem, kAXMainWindowAttribute) {
            return main
        }
        var windowsRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(appElem, kAXWindowsAttribute as CFString, &windowsRef) == .success,
           let windows = windowsRef as? [AXUIElement],
           let first = windows.first {
            return first
        }
        return nil
    }

    private static func elementAttr(_ elem: AXUIElement, _ attr: String) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(elem, attr as CFString, &value) == .success,
              let cfVal = value,
              CFGetTypeID(cfVal) == AXUIElementGetTypeID() else {
            return nil
        }
        return (cfVal as! AXUIElement)
    }

    private static func parentElement(of elem: AXUIElement) -> AXUIElement? {
        elementAttr(elem, kAXParentAttribute)
    }

    private static func childElements(of elem: AXUIElement) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(elem, kAXChildrenAttribute as CFString, &value) == .success,
              let arr = value as? [AXUIElement] else {
            return []
        }
        return arr
    }

    private static func stringAttr(_ elem: AXUIElement, _ attr: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(elem, attr as CFString, &value) == .success,
              let str = value as? String else {
            return nil
        }
        let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func originPoint(of elem: AXUIElement) -> CGPoint? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(elem, kAXPositionAttribute as CFString, &value) == .success,
              let cfVal = value,
              CFGetTypeID(cfVal) == AXValueGetTypeID() else {
            return nil
        }
        let axVal = cfVal as! AXValue
        guard AXValueGetType(axVal) == .cgPoint else { return nil }
        var pt = CGPoint.zero
        return AXValueGetValue(axVal, .cgPoint, &pt) ? pt : nil
    }

    private static let logLock = NSLock()
    private static let logDateFormatter = ISO8601DateFormatter()

    private static func appendLog(_ line: String) {
        logLock.lock()
        defer { logLock.unlock() }
        let dir = AppConstants.cacheDir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let logURL = dir.appendingPathComponent("ax_nav.log")
        if let attrs = try? FileManager.default.attributesOfItem(atPath: logURL.path),
           let size = attrs[.size] as? UInt64,
           size > 128 * 1024,
           let content = try? String(contentsOf: logURL, encoding: .utf8) {
            let tail = content.split(separator: "\n", omittingEmptySubsequences: true).suffix(100)
            let trimmed = tail.joined(separator: "\n") + (tail.isEmpty ? "" : "\n")
            try? trimmed.data(using: .utf8)?.write(to: logURL, options: .atomic)
        }
        let ts = logDateFormatter.string(from: Date())
        let entry = "[\(ts)] \(line)\n"
        guard let data = entry.data(using: .utf8) else { return }
        if FileManager.default.fileExists(atPath: logURL.path) {
            if let handle = try? FileHandle(forWritingTo: logURL) {
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
                try? handle.close()
            }
        } else {
            try? data.write(to: logURL)
        }
    }
}
