import Foundation

public enum AppLanguage: String, Codable, CaseIterable, Identifiable, Sendable {
    case auto
    case en
    case zh

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .auto: return L10n.t("自动", "Auto")
        case .en:   return "EN"
        case .zh:   return "中文"
        }
    }
}

/// Zero-dependency lightweight localization helper (English / Simplified Chinese).
/// Precedence: `--lang en|zh` CLI flag > AppConfig setting > macOS system locale.
public enum L10n {
    private static let lock = NSLock()
    private static var _cliOverride: AppLanguage?

    public static var cliOverride: AppLanguage? {
        get { lock.lock(); defer { lock.unlock() }; return _cliOverride }
        set { lock.lock(); _cliOverride = newValue; lock.unlock() }
    }

    public static func parseCLIArgs(_ args: [String] = CommandLine.arguments) {
        guard let idx = args.firstIndex(of: "--lang"), idx + 1 < args.count else { return }
        switch args[idx + 1].lowercased() {
        case "en", "en-us", "en-gb", "english":
            cliOverride = .en
        case "zh", "zh-cn", "zh-hans", "chinese":
            cliOverride = .zh
        default:
            break
        }
    }

    public static var isEnglish: Bool {
        let mode = cliOverride ?? AppConfig.shared.language
        switch mode {
        case .en: return true
        case .zh: return false
        case .auto:
            let preferred = Locale.preferredLanguages.first?.lowercased() ?? "en"
            return !preferred.hasPrefix("zh")
        }
    }

    public static func t(_ zh: String, _ en: String) -> String {
        isEnglish ? en : zh
    }
}
