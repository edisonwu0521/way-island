import Foundation

public enum AIWireProtocol: String, Codable, Sendable {
    case gemini
    case openAICompatible
    case anthropic
}

public enum AIProviderPreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case gemini
    case openai
    case anthropic
    case deepseek
    case openrouter
    case ollama
    case customOpenAI

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .gemini: return "Google Gemini"
        case .openai: return "OpenAI"
        case .anthropic: return "Anthropic Claude"
        case .deepseek: return "DeepSeek"
        case .openrouter: return "OpenRouter"
        case .ollama: return "Ollama (Local)"
        case .customOpenAI: return "Custom OpenAI"
        }
    }

    public var wireProtocol: AIWireProtocol {
        switch self {
        case .gemini: return .gemini
        case .anthropic: return .anthropic
        case .openai, .deepseek, .openrouter, .ollama, .customOpenAI: return .openAICompatible
        }
    }

    public var defaultBaseURL: String {
        switch self {
        case .gemini: return "https://generativelanguage.googleapis.com/v1beta"
        case .openai: return "https://api.openai.com/v1"
        case .anthropic: return "https://api.anthropic.com/v1"
        case .deepseek: return "https://api.deepseek.com/v1"
        case .openrouter: return "https://openrouter.ai/api/v1"
        case .ollama: return "http://127.0.0.1:11434/v1"
        case .customOpenAI: return "https://api.openai.com/v1"
        }
    }

    public var defaultModelId: String {
        switch self {
        case .gemini: return "gemini-3.5-flash-lite"
        case .openai: return "gpt-4o-mini"
        case .anthropic: return "claude-haiku-4-5"
        case .deepseek: return "deepseek-flash"
        case .openrouter: return "google/gemini-3.5-flash-lite"
        case .ollama: return "qwen2.5:7b"
        case .customOpenAI: return "gpt-4o-mini"
        }
    }

    public var envVarName: String? {
        switch self {
        case .gemini: return "GEMINI_API_KEY"
        case .openai: return "OPENAI_API_KEY"
        case .anthropic: return "ANTHROPIC_API_KEY"
        case .deepseek: return "DEEPSEEK_API_KEY"
        case .openrouter: return "OPENROUTER_API_KEY"
        case .ollama, .customOpenAI: return nil
        }
    }

    public var requiresApiKey: Bool {
        switch self {
        case .ollama, .customOpenAI: return false
        case .gemini, .openai, .anthropic, .deepseek, .openrouter: return true
        }
    }

    /// Rough per-1M-token USD estimates for local safety-cap tracking.
    public var estimatedInputUsdPerMillion: Double {
        switch self {
        case .gemini: return 0.10
        case .openai: return 0.15
        case .anthropic: return 0.80
        case .deepseek: return 0.27
        case .openrouter: return 0.10
        case .ollama: return 0.00
        case .customOpenAI: return 0.15
        }
    }

    public var estimatedOutputUsdPerMillion: Double {
        switch self {
        case .gemini: return 0.40
        case .openai: return 0.60
        case .anthropic: return 4.00
        case .deepseek: return 1.10
        case .openrouter: return 0.40
        case .ollama: return 0.00
        case .customOpenAI: return 0.60
        }
    }
}

public struct ParsedAIResponse: Equatable, Sendable {
    public let text: String
    public let promptTokens: Int
    public let completionTokens: Int
    public let thoughtTokens: Int

    public init(text: String, promptTokens: Int, completionTokens: Int, thoughtTokens: Int = 0) {
        self.text = text
        self.promptTokens = promptTokens
        self.completionTokens = completionTokens
        self.thoughtTokens = thoughtTokens
    }
}

public enum AISecretaryProtocol {
    private static let thinkBlockRegex = try! NSRegularExpression(
        pattern: #"<think>[\s\S]*?</think>"#,
        options: [.caseInsensitive]
    )

    public static func normalizedOrigin(for rawURL: String, defaultBaseURL: String) -> String? {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let effective = trimmed.isEmpty ? defaultBaseURL.trimmingCharacters(in: .whitespacesAndNewlines) : trimmed
        guard let comps = URLComponents(string: effective),
              let scheme = comps.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = comps.host?.lowercased().trimmingCharacters(in: .whitespacesAndNewlines),
              !host.isEmpty else {
            return nil
        }
        let port = comps.port ?? (scheme == "https" ? 443 : 80)
        return "\(scheme)://\(host):\(port)"
    }

    public static func allowsEnvironmentKey(for provider: AIProviderPreset, baseURL: String) -> Bool {
        guard provider.envVarName != nil else { return false }
        guard let effectiveOrigin = normalizedOrigin(for: baseURL, defaultBaseURL: provider.defaultBaseURL),
              let defaultOrigin = normalizedOrigin(for: "", defaultBaseURL: provider.defaultBaseURL) else {
            return false
        }
        return effectiveOrigin == defaultOrigin
    }

    public static func keychainAccount(
        baseAccount: String,
        provider: AIProviderPreset,
        baseURL: String
    ) -> String? {
        guard let effectiveOrigin = normalizedOrigin(for: baseURL, defaultBaseURL: provider.defaultBaseURL) else {
            return nil
        }
        return "\(baseAccount).\(provider.rawValue).\(effectiveOrigin)"
    }

    public static func isAllowedEndpointURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(),
              let rawHost = url.host?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawHost.isEmpty else {
            return false
        }
        if scheme == "https" {
            return true
        }
        if scheme == "http" {
            // Plain HTTP is restricted strictly to loopback addresses so API keys and status payloads
            // never traverse LAN/Wi-Fi in cleartext. Use HTTPS for remote or LAN endpoints.
            return isLoopbackHost(rawHost)
        }
        return false
    }

    public static func isLoopbackHost(_ rawHost: String) -> Bool {
        var host = rawHost.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if host.hasPrefix("[") && host.hasSuffix("]") {
            host = String(host.dropFirst().dropLast())
        }
        return host == "localhost" || host == "127.0.0.1" || host == "::1"
    }

    public static func isLocalOrPrivateHost(_ rawHost: String) -> Bool {
        if isLoopbackHost(rawHost) { return true }
        let host = rawHost.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if host.hasSuffix(".local") { return true }
        let octets = host.split(separator: ".").compactMap { Int($0) }
        guard octets.count == 4, octets.allSatisfy({ (0...255).contains($0) }) else {
            return false
        }
        if octets[0] == 10 { return true }
        if octets[0] == 127 { return true }
        if octets[0] == 192 && octets[1] == 168 { return true }
        if octets[0] == 172 && (16...31).contains(octets[1]) { return true }
        return false
    }

    public static func requiresApiKey(for provider: AIProviderPreset, baseURL: String) -> Bool {
        switch provider {
        case .ollama:
            return false
        case .customOpenAI:
            let effective = baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? provider.defaultBaseURL
                : baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let url = URL(string: effective), let host = url.host else { return true }
            return !isLoopbackHost(host)
        case .gemini, .openai, .anthropic, .deepseek, .openrouter:
            return true
        }
    }

    public static func resolveEndpointURL(
        provider: AIProviderPreset,
        baseURL: String,
        model: String
    ) -> URL? {
        var base = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if base.isEmpty {
            base = provider.defaultBaseURL
        }
        while base.hasSuffix("/") {
            base.removeLast()
        }
        guard let parsed = URL(string: base), isAllowedEndpointURL(parsed) else {
            return nil
        }

        let cleanModelInput = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveModel = cleanModelInput.isEmpty ? provider.defaultModelId : cleanModelInput

        switch provider.wireProtocol {
        case .gemini:
            var modelSlug = effectiveModel
            if modelSlug.hasPrefix("models/") {
                modelSlug = String(modelSlug.dropFirst("models/".count))
            }
            guard !modelSlug.isEmpty else { return nil }
            var allowed = CharacterSet.urlPathAllowed
            allowed.remove(charactersIn: ":/?#[]@")
            guard let encodedModel = modelSlug.addingPercentEncoding(withAllowedCharacters: allowed) else {
                return nil
            }
            guard var comps = URLComponents(url: parsed, resolvingAgainstBaseURL: false) else { return nil }
            comps.user = nil
            comps.password = nil
            comps.query = nil
            comps.fragment = nil
            let currentPath = comps.path
            if currentPath.contains(":generateContent") {
                guard let out = comps.url, isAllowedEndpointURL(out) else { return nil }
                return out
            }
            let newPath: String
            if currentPath.isEmpty || currentPath == "/" {
                newPath = "/v1beta/models/\(encodedModel):generateContent"
            } else if currentPath.hasSuffix("/models/\(encodedModel)") || currentPath.hasSuffix("/models/\(modelSlug)") {
                newPath = "\(currentPath):generateContent"
            } else if currentPath.hasSuffix("/models") {
                newPath = "\(currentPath)/\(encodedModel):generateContent"
            } else {
                newPath = "\(currentPath)/models/\(encodedModel):generateContent"
            }
            comps.path = newPath
            guard let out = comps.url, isAllowedEndpointURL(out) else { return nil }
            return out

        case .openAICompatible:
            guard var comps = URLComponents(url: parsed, resolvingAgainstBaseURL: false) else { return nil }
            comps.user = nil
            comps.password = nil
            comps.query = nil
            comps.fragment = nil
            let currentPath = comps.path
            if !currentPath.hasSuffix("/chat/completions") {
                if currentPath.isEmpty || currentPath == "/" {
                    comps.path = "/v1/chat/completions"
                } else {
                    comps.path = "\(currentPath)/chat/completions"
                }
            }
            guard let out = comps.url, isAllowedEndpointURL(out) else { return nil }
            return out

        case .anthropic:
            guard var comps = URLComponents(url: parsed, resolvingAgainstBaseURL: false) else { return nil }
            comps.user = nil
            comps.password = nil
            comps.query = nil
            comps.fragment = nil
            let currentPath = comps.path
            if !currentPath.hasSuffix("/messages") {
                if currentPath.isEmpty || currentPath == "/" {
                    comps.path = "/v1/messages"
                } else {
                    comps.path = "\(currentPath)/messages"
                }
            }
            guard let out = comps.url, isAllowedEndpointURL(out) else { return nil }
            return out
        }
    }

    public static func buildRequest(
        provider: AIProviderPreset,
        baseURL: String,
        model: String,
        apiKey: String?,
        systemInstruction: String,
        prompt: String,
        jsonMode: Bool = false,
        maxOutputTokens: Int = 512,
        temperature: Double = 0.25,
        timeout: TimeInterval = 12.0
    ) -> URLRequest? {
        let effectiveModel = model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? provider.defaultModelId
            : model.trimmingCharacters(in: .whitespacesAndNewlines)

        guard let endpoint = resolveEndpointURL(provider: provider, baseURL: baseURL, model: effectiveModel) else {
            return nil
        }

        let cleanKey = (apiKey ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if requiresApiKey(for: provider, baseURL: baseURL), cleanKey.isEmpty {
            return nil
        }

        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.timeoutInterval = timeout
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let bodyDict: [String: Any]
        switch provider.wireProtocol {
        case .gemini:
            req.setValue(cleanKey, forHTTPHeaderField: "x-goog-api-key")
            var genConfig: [String: Any] = [
                "temperature": temperature,
                "maxOutputTokens": maxOutputTokens
            ]
            let resolvedModel = effectiveGeminiModelSlug(endpoint: endpoint, fallbackModel: effectiveModel)
            if supportsMinimalThinkingLevel(resolvedModel) {
                genConfig["thinkingConfig"] = ["thinkingLevel": "minimal"]
            }
            if jsonMode {
                genConfig["responseMimeType"] = "application/json"
            }
            bodyDict = [
                "systemInstruction": ["parts": [["text": systemInstruction]]],
                "contents": [["role": "user", "parts": [["text": prompt]]]],
                "generationConfig": genConfig
            ]

        case .openAICompatible:
            if !cleanKey.isEmpty {
                req.setValue("Bearer \(cleanKey)", forHTTPHeaderField: "Authorization")
            }
            var messages: [[String: String]] = []
            if !systemInstruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                messages.append(["role": "system", "content": systemInstruction])
            }
            messages.append(["role": "user", "content": prompt])

            var payload: [String: Any] = [
                "model": effectiveModel,
                "messages": messages,
                "temperature": temperature,
                "max_tokens": maxOutputTokens
            ]
            if jsonMode {
                payload["response_format"] = ["type": "json_object"]
            }
            bodyDict = payload

        case .anthropic:
            req.setValue(cleanKey, forHTTPHeaderField: "x-api-key")
            req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            var payload: [String: Any] = [
                "model": effectiveModel,
                "max_tokens": maxOutputTokens,
                "temperature": temperature,
                "messages": [["role": "user", "content": prompt]]
            ]
            let trimmedSys = systemInstruction.trimmingCharacters(in: .whitespacesAndNewlines)
            if jsonMode {
                let jsonDirective = "Respond with a single raw valid JSON object only (no markdown code fences, no prose before or after)."
                payload["system"] = trimmedSys.isEmpty ? jsonDirective : "\(trimmedSys)\n\n\(jsonDirective)"
            } else if !trimmedSys.isEmpty {
                payload["system"] = trimmedSys
            }
            bodyDict = payload
        }

        guard let bodyData = try? JSONSerialization.data(withJSONObject: bodyDict) else {
            return nil
        }
        req.httpBody = bodyData
        return req
    }

    public static func parseResponse(data: Data, provider: AIProviderPreset) -> ParsedAIResponse? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        switch provider.wireProtocol {
        case .gemini:
            guard let candidates = obj["candidates"] as? [[String: Any]],
                  let first = candidates.first,
                  let content = first["content"] as? [String: Any],
                  let parts = content["parts"] as? [[String: Any]] else {
                return nil
            }
            let textParts = parts.compactMap { part -> String? in
                if let isThought = part["thought"] as? Bool, isThought { return nil }
                return part["text"] as? String
            }
            let text = textParts.joined().trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }

            let usage = obj["usageMetadata"] as? [String: Any]
            let promptTok = (usage?["promptTokenCount"] as? NSNumber)?.intValue ?? 0
            let candTok = (usage?["candidatesTokenCount"] as? NSNumber)?.intValue ?? 0
            let thoughtTok = (usage?["thoughtsTokenCount"] as? NSNumber)?.intValue ?? 0
            return ParsedAIResponse(
                text: text,
                promptTokens: promptTok,
                completionTokens: candTok,
                thoughtTokens: thoughtTok
            )

        case .openAICompatible:
            guard let choices = obj["choices"] as? [[String: Any]],
                  let first = choices.first,
                  let message = first["message"] as? [String: Any] else {
                return nil
            }
            let rawText: String
            if let str = message["content"] as? String {
                rawText = str
            } else if let blocks = message["content"] as? [[String: Any]] {
                rawText = blocks.compactMap { block -> String? in
                    if let type = block["type"] as? String, type != "text" { return nil }
                    return block["text"] as? String
                }.joined()
            } else {
                return nil
            }
            let text = stripThinkBlocks(rawText)
            guard !text.isEmpty else { return nil }

            let usage = obj["usage"] as? [String: Any]
            let promptTok = (usage?["prompt_tokens"] as? NSNumber)?.intValue ?? 0
            let compTok = (usage?["completion_tokens"] as? NSNumber)?.intValue ?? 0
            let details = usage?["completion_tokens_details"] as? [String: Any]
            let reasonTok = (details?["reasoning_tokens"] as? NSNumber)?.intValue ?? 0
            // OpenAI-compatible `completion_tokens` already includes `reasoning_tokens`; avoid double-counting.
            let nonReasoningCompTok = max(0, compTok - reasonTok)
            return ParsedAIResponse(
                text: text,
                promptTokens: promptTok,
                completionTokens: nonReasoningCompTok,
                thoughtTokens: reasonTok
            )

        case .anthropic:
            guard let content = obj["content"] as? [[String: Any]] else {
                return nil
            }
            let text = content.compactMap { block -> String? in
                guard (block["type"] as? String) == "text" else { return nil }
                return block["text"] as? String
            }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }

            let usage = obj["usage"] as? [String: Any]
            let promptTok = (usage?["input_tokens"] as? NSNumber)?.intValue ?? 0
            let compTok = (usage?["output_tokens"] as? NSNumber)?.intValue ?? 0
            return ParsedAIResponse(
                text: text,
                promptTokens: promptTok,
                completionTokens: compTok,
                thoughtTokens: 0
            )
        }
    }

    public static func extractErrorMessage(from data: Data) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        if let err = obj["error"] as? [String: Any] {
            let msg = (err["message"] as? String) ?? ""
            if let code = (err["code"] as? NSNumber)?.intValue {
                return "HTTP \(code): \(String(msg.prefix(120)))"
            }
            if let type = err["type"] as? String, !type.isEmpty {
                return "\(type): \(String(msg.prefix(120)))"
            }
            return msg.isEmpty ? nil : String(msg.prefix(120))
        }
        if let errStr = obj["error"] as? String, !errStr.isEmpty {
            return String(errStr.prefix(120))
        }
        if let msg = obj["message"] as? String, !msg.isEmpty {
            return String(msg.prefix(120))
        }
        return nil
    }

    private static func effectiveGeminiModelSlug(endpoint: URL, fallbackModel: String) -> String {
        let path = endpoint.path
        if let modelsRange = path.range(of: "/models/", options: .backwards) {
            let afterModels = path[modelsRange.upperBound...]
            let slug = afterModels.split(separator: ":", maxSplits: 1).first.map(String.init) ?? ""
            let decoded = slug.removingPercentEncoding ?? slug
            if !decoded.isEmpty {
                return decoded
            }
        }
        var fallback = fallbackModel.trimmingCharacters(in: .whitespacesAndNewlines)
        if fallback.hasPrefix("models/") {
            fallback = String(fallback.dropFirst("models/".count))
        }
        return fallback
    }

    private static let minimalThinkingAllowlist: Set<String> = [
        "gemini-3.5-flash-lite",
        "gemini-3.1-flash-lite",
        "gemini-3.6-flash",
        "gemini-3-flash-preview",
        "gemini-3-flash"
    ]

    private static func supportsMinimalThinkingLevel(_ model: String) -> Bool {
        let lower = model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return minimalThinkingAllowlist.contains(lower)
    }

    private static let unclosedThinkRegex = try! NSRegularExpression(
        pattern: #"<think>[\s\S]*$"#,
        options: [.caseInsensitive]
    )

    public static func stripThinkBlocks(_ raw: String) -> String {
        let closedCleaned = thinkBlockRegex.stringByReplacingMatches(
            in: raw,
            range: NSRange(location: 0, length: (raw as NSString).length),
            withTemplate: ""
        )
        let unclosedCleaned = unclosedThinkRegex.stringByReplacingMatches(
            in: closedCleaned,
            range: NSRange(location: 0, length: (closedCleaned as NSString).length),
            withTemplate: ""
        )
        return unclosedCleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
