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
        }
    }

    var nsAccentColor: NSColor {
        switch self {
        case .antigravity: return NSColor(calibratedRed: 0.32, green: 0.72, blue: 1.0, alpha: 1.0)
        case .codex:       return NSColor(calibratedRed: 0.24, green: 0.90, blue: 0.60, alpha: 1.0)
        case .claudeCode:  return NSColor(calibratedRed: 0.96, green: 0.62, blue: 0.34, alpha: 1.0)
        case .workbuddy:   return NSColor(calibratedRed: 0.61, green: 0.55, blue: 1.0, alpha: 1.0)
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
        if diff < 60 { return "刚刚" }
        if diff < 3600 { return "\(diff / 60)m前" }
        if diff < 86400 { return "\(diff / 3600)h前" }
        return "\(diff / 86400)d前"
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
        case "working":     return "工作中"
        case "needs_reply": return "待回复"
        case "unread":      return "未读"
        case "waiting":     return "后台等待"
        default:            return "空闲"
        }
    }

    static func workspaceLabel(_ mode: String) -> String? {
        switch mode.lowercased() {
        case "share":  return "独立副本"
        case "branch": return "分支隔离"
        default:       return nil
        }
    }

    static func bgKindBadge(_ kind: String) -> (label: String, color: Color) {
        switch kind.lowercased() {
        case "schedule":
            return ("定时", Color(red: 0.98, green: 0.74, blue: 0.28))
        case "subagent", "invoke_subagent":
            return ("分身", Color(red: 0.68, green: 0.66, blue: 0.99))
        case "run_command":
            return ("命令", Color(red: 0.44, green: 0.82, blue: 0.99))
        case "daemon":
            return ("常驻", Color(red: 0.30, green: 0.90, blue: 0.62))
        case "run_workflow":
            return ("流程", Color(red: 0.88, green: 0.56, blue: 0.98))
        default:
            return ("任务", Color.white.opacity(0.75))
        }
    }

    static func bgStatusBadge(_ status: String) -> (label: String, color: Color) {
        switch status.lowercased() {
        case "running", "active":
            return ("运行中", Color(red: 0.30, green: 0.90, blue: 0.62))
        case "waiting":
            return ("等待中", Color(red: 0.98, green: 0.74, blue: 0.28))
        case "done", "completed":
            return ("已完成", Color.white.opacity(0.55))
        case "failed", "error":
            return ("异常", Color(red: 0.98, green: 0.42, blue: 0.38))
        default:
            return ("进行中", Color.white.opacity(0.65))
        }
    }

    static func poseLabel(_ pose: String) -> String {
        switch pose {
        case "needs_reply", "hand_raising": return "待回复"
        case "unread_sign":                 return "未读"
        case "coding", "typing", "researching", "thinking": return "工作中"
        case "walking":                     return "跨对话协作"
        case "waiting_bg", "coffee":        return "后台等待"
        case "sleeping":                    return "空闲休息"
        default:                            return "空闲休息"
        }
    }

    static func alertColor(_ level: String) -> Color {
        switch level {
        case "danger", "warn": return Color(red: 0.98, green: 0.62, blue: 0.18)
        default:               return Color(red: 0.22, green: 0.86, blue: 0.56)
        }
    }
}
