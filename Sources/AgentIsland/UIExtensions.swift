import AgentIslandCore
import AppKit
import SwiftUI

extension ContextSegment {
    var color: Color {
        switch colorKey {
        case "emerald": return Color(red: 0.25, green: 0.82, blue: 0.58)
        case "sky":     return Color(red: 0.36, green: 0.72, blue: 0.98)
        case "indigo":  return Color(red: 0.56, green: 0.52, blue: 0.98)
        case "amber":   return Color(red: 0.96, green: 0.72, blue: 0.28)
        case "pink":    return Color(red: 0.94, green: 0.48, blue: 0.72)
        default:        return Color(red: 0.55, green: 0.62, blue: 0.72)
        }
    }
}

extension HarnessKind {
    var accentColor: Color {
        switch self {
        case .antigravity: return Color(red: 0.32, green: 0.72, blue: 1.0)
        case .codex:       return Color(red: 0.24, green: 0.90, blue: 0.60)
        case .claudeCode:  return Color(red: 0.96, green: 0.62, blue: 0.34)
        case .workbuddy:   return Color(red: 0.61, green: 0.55, blue: 1.0)
        case .cursor:      return Color(red: 0.16, green: 0.84, blue: 0.94)
        }
    }

    var nsAccentColor: NSColor {
        switch self {
        case .antigravity: return NSColor(calibratedRed: 0.32, green: 0.72, blue: 1.0, alpha: 1.0)
        case .codex:       return NSColor(calibratedRed: 0.24, green: 0.90, blue: 0.60, alpha: 1.0)
        case .claudeCode:  return NSColor(calibratedRed: 0.96, green: 0.62, blue: 0.34, alpha: 1.0)
        case .workbuddy:   return NSColor(calibratedRed: 0.61, green: 0.55, blue: 1.0, alpha: 1.0)
        case .cursor:      return NSColor(calibratedRed: 0.16, green: 0.84, blue: 0.94, alpha: 1.0)
        }
    }
}

struct HarnessBadgePill: View {
    let source: HarnessKind
    var compact: Bool = false

    var body: some View {
        Text(source.shortCode)
            .font(.system(size: compact ? 8.0 : 9.0, weight: .bold, design: .rounded))
            .padding(.horizontal, compact ? 4 : 5)
            .padding(.vertical, compact ? 1 : 1.5)
            .background(source.accentColor.opacity(0.20))
            .foregroundStyle(source.accentColor)
            .overlay(
                Capsule().stroke(source.accentColor.opacity(0.45), lineWidth: 0.6)
            )
            .clipShape(Capsule())
    }
}

enum Formatters {
    static func tokens(_ n: Int) -> String {
        if n >= 1_000_000 {
            let val = Double(n) / 1_000_000.0
            return val == floor(val) ? "\(Int(val))M" : String(format: "%.1fM", val)
        }
        if n >= 1_000 {
            return "\(Int(round(Double(n) / 1_000.0)))K"
        }
        return "\(n)"
    }

    static func relativeTime(from epoch: Int) -> String {
        guard epoch > 0 else { return "—" }
        let diff = max(0, Int(Date().timeIntervalSince1970) - epoch)
        if diff < 60 { return L10n.t("刚刚", "now") }
        if diff < 3600 { return L10n.t("\(diff / 60)m前", "\(diff / 60)m ago") }
        if diff < 86400 { return L10n.t("\(diff / 3600)h前", "\(diff / 3600)h ago") }
        return L10n.t("\(diff / 86400)d前", "\(diff / 86400)d ago")
    }

    static func statusColor(_ status: String) -> Color {
        switch status {
        case "working":     return Color(red: 0.22, green: 0.86, blue: 0.56)
        case "needs_reply": return Color(red: 0.98, green: 0.42, blue: 0.38)
        case "unread":      return Color(red: 0.28, green: 0.78, blue: 0.98)
        case "waiting":     return Color(red: 0.28, green: 0.86, blue: 0.96)
        default:            return Color.white.opacity(0.35)
        }
    }

    static func statusLabel(_ status: String) -> String {
        switch status {
        case "working":     return L10n.t("工作中", "Working")
        case "needs_reply": return L10n.t("待回复", "Reply")
        case "unread":      return L10n.t("未读", "Unread")
        case "waiting":     return L10n.t("后台等待", "Waiting")
        default:            return L10n.t("空闲", "Idle")
        }
    }

    static func workspaceLabel(_ mode: String) -> String? {
        switch mode.lowercased() {
        case "share":  return L10n.t("独立副本", "Shared")
        case "branch": return L10n.t("分支隔离", "Branched")
        default:       return nil
        }
    }

    static func bgKindBadge(_ kind: String) -> (label: String, color: Color) {
        switch kind.lowercased() {
        case "schedule":
            return (L10n.t("定时", "Cron"), Color(red: 0.98, green: 0.74, blue: 0.28))
        case "subagent", "invoke_subagent":
            return (L10n.t("分身", "Agent"), Color(red: 0.68, green: 0.66, blue: 0.99))
        case "run_command":
            return (L10n.t("命令", "Cmd"), Color(red: 0.44, green: 0.82, blue: 0.99))
        case "daemon":
            return (L10n.t("常驻", "Daemon"), Color(red: 0.30, green: 0.90, blue: 0.62))
        case "run_workflow":
            return (L10n.t("流程", "Flow"), Color(red: 0.88, green: 0.56, blue: 0.98))
        default:
            return (L10n.t("任务", "Task"), Color.white.opacity(0.75))
        }
    }

    static func bgStatusBadge(_ status: String) -> (label: String, color: Color) {
        switch status.lowercased() {
        case "running", "active":
            return (L10n.t("运行中", "Running"), Color(red: 0.30, green: 0.90, blue: 0.62))
        case "waiting":
            return (L10n.t("等待中", "Waiting"), Color(red: 0.98, green: 0.74, blue: 0.28))
        case "done", "completed":
            return (L10n.t("已完成", "Done"), Color.white.opacity(0.55))
        case "failed", "error":
            return (L10n.t("异常", "Error"), Color(red: 0.98, green: 0.42, blue: 0.38))
        default:
            return (L10n.t("进行中", "Active"), Color.white.opacity(0.65))
        }
    }

    static func poseLabel(_ pose: String) -> String {
        switch pose {
        case "needs_reply", "hand_raising": return L10n.t("待回复", "Needs reply")
        case "unread_sign":                 return L10n.t("未读", "Unread")
        case "coding", "typing", "researching", "thinking": return L10n.t("工作中", "Working")
        case "walking":                     return L10n.t("跨对话协作", "Collaborating")
        case "waiting_bg", "coffee":        return L10n.t("后台等待", "Waiting")
        case "sleeping":                    return L10n.t("空闲休息", "Sleeping")
        default:                            return L10n.t("空闲休息", "Idle")
        }
    }

    static func alertColor(_ level: String) -> Color {
        switch level {
        case "danger", "warn": return Color(red: 0.98, green: 0.62, blue: 0.18)
        default:               return Color(red: 0.22, green: 0.86, blue: 0.56)
        }
    }
}
