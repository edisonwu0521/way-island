import Foundation
import XCTest
@testable import AgentIslandCore

final class AISecretaryProtocolTests: XCTestCase {
    func testAllSevenPresetsExistWithValidDefaultEndpoints() {
        XCTAssertEqual(AIProviderPreset.allCases.count, 7)
        for preset in AIProviderPreset.allCases {
            let resolved = AISecretaryProtocol.resolveEndpointURL(
                provider: preset,
                baseURL: "",
                model: preset.defaultModelId
            )
            XCTAssertNotNil(resolved, "Preset \(preset.rawValue) should resolve a valid default URL")
            XCTAssertFalse(preset.defaultModelId.isEmpty)
        }
        XCTAssertEqual(AIProviderPreset.deepseek.defaultModelId, "deepseek-flash")
    }

    func testURLSecurityAllowsHTTPSAndLocalHTTPButRejectsPublicHTTPAndFile() {
        XCTAssertTrue(AISecretaryProtocol.isAllowedEndpointURL(URL(string: "https://api.openai.com/v1")!))
        XCTAssertTrue(AISecretaryProtocol.isAllowedEndpointURL(URL(string: "http://127.0.0.1:11434/v1")!))
        XCTAssertTrue(AISecretaryProtocol.isAllowedEndpointURL(URL(string: "http://localhost:1234/v1")!))
        XCTAssertTrue(AISecretaryProtocol.isAllowedEndpointURL(URL(string: "http://[::1]:11434/v1")!))
        // Loopback-only plain HTTP: private LAN cleartext HTTP is now rejected.
        XCTAssertFalse(AISecretaryProtocol.isAllowedEndpointURL(URL(string: "http://mac-mini.local:11434/v1")!))
        XCTAssertFalse(AISecretaryProtocol.isAllowedEndpointURL(URL(string: "http://192.168.1.50:8000/v1")!))
        XCTAssertFalse(AISecretaryProtocol.isAllowedEndpointURL(URL(string: "http://10.0.0.12:8000/v1")!))
        XCTAssertFalse(AISecretaryProtocol.isAllowedEndpointURL(URL(string: "http://172.16.0.5:8000/v1")!))

        XCTAssertFalse(AISecretaryProtocol.isAllowedEndpointURL(URL(string: "http://api.openai.com/v1")!))
        XCTAssertFalse(AISecretaryProtocol.isAllowedEndpointURL(URL(string: "http://172.32.0.5:8000/v1")!))
        XCTAssertFalse(AISecretaryProtocol.isAllowedEndpointURL(URL(string: "file:///etc/passwd")!))
        XCTAssertFalse(AISecretaryProtocol.isAllowedEndpointURL(URL(string: "ftp://example.com/v1")!))
    }

    func testKeyRequirementAllowsKeylessLocalEndpointsOnly() {
        XCTAssertFalse(AISecretaryProtocol.requiresApiKey(for: .ollama, baseURL: ""))
        XCTAssertFalse(AISecretaryProtocol.requiresApiKey(for: .customOpenAI, baseURL: "http://127.0.0.1:11434/v1"))
        XCTAssertTrue(AISecretaryProtocol.requiresApiKey(for: .customOpenAI, baseURL: "https://example.com/v1"))
        XCTAssertTrue(AISecretaryProtocol.requiresApiKey(for: .openai, baseURL: ""))
        XCTAssertTrue(AISecretaryProtocol.requiresApiKey(for: .anthropic, baseURL: ""))
        XCTAssertTrue(AISecretaryProtocol.requiresApiKey(for: .gemini, baseURL: ""))
    }

    func testEndpointNormalizationAvoidsDuplicatePaths() {
        XCTAssertEqual(
            AISecretaryProtocol.resolveEndpointURL(provider: .openai, baseURL: "https://api.openai.com/v1/", model: "gpt-4o-mini")?.absoluteString,
            "https://api.openai.com/v1/chat/completions"
        )
        XCTAssertEqual(
            AISecretaryProtocol.resolveEndpointURL(provider: .openai, baseURL: "https://api.openai.com/v1/chat/completions", model: "gpt-4o-mini")?.absoluteString,
            "https://api.openai.com/v1/chat/completions"
        )
        XCTAssertEqual(
            AISecretaryProtocol.resolveEndpointURL(provider: .ollama, baseURL: "http://localhost:11434", model: "qwen2.5:7b")?.absoluteString,
            "http://localhost:11434/v1/chat/completions"
        )
        XCTAssertEqual(
            AISecretaryProtocol.resolveEndpointURL(provider: .anthropic, baseURL: "https://api.anthropic.com/v1/messages", model: "claude-haiku-4-5")?.absoluteString,
            "https://api.anthropic.com/v1/messages"
        )
        XCTAssertEqual(
            AISecretaryProtocol.resolveEndpointURL(provider: .gemini, baseURL: "https://generativelanguage.googleapis.com/v1beta/", model: "models/gemini-2.5-flash-lite")?.absoluteString,
            "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash-lite:generateContent"
        )
        XCTAssertEqual(
            AISecretaryProtocol.resolveEndpointURL(provider: .gemini, baseURL: "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash-lite:generateContent", model: "gemini-2.5-flash-lite")?.absoluteString,
            "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash-lite:generateContent"
        )
    }

    func testBuildRequestForGeminiOpenAIAndAnthropic() throws {
        // Gemini 2.5 Flash Lite omits thinkingConfig (does not support thinkingLevel: "minimal")
        let gemReq = try XCTUnwrap(AISecretaryProtocol.buildRequest(
            provider: .gemini,
            baseURL: "",
            model: "gemini-2.5-flash-lite",
            apiKey: "test-gem-key",
            systemInstruction: "Be concise.",
            prompt: "Hi",
            jsonMode: true,
            maxOutputTokens: 128,
            temperature: 0.2
        ))
        XCTAssertEqual(gemReq.value(forHTTPHeaderField: "x-goog-api-key"), "test-gem-key")
        let gemJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(gemReq.httpBody)) as? [String: Any])
        let gemCfg = try XCTUnwrap(gemJSON["generationConfig"] as? [String: Any])
        XCTAssertEqual(gemCfg["responseMimeType"] as? String, "application/json")
        XCTAssertNil(gemCfg["thinkingConfig"])

        // Gemini 3 Pro also omits minimal thinkingLevel
        let gem3ProReq = try XCTUnwrap(AISecretaryProtocol.buildRequest(
            provider: .gemini,
            baseURL: "",
            model: "gemini-3-pro-preview",
            apiKey: "test-gem-key",
            systemInstruction: "Be concise.",
            prompt: "Hi"
        ))
        let gem3ProJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(gem3ProReq.httpBody)) as? [String: Any])
        let gem3ProCfg = try XCTUnwrap(gem3ProJSON["generationConfig"] as? [String: Any])
        XCTAssertNil(gem3ProCfg["thinkingConfig"])

        // Gemini 3.5 Flash Lite supports thinkingLevel: "minimal"
        let gem35Req = try XCTUnwrap(AISecretaryProtocol.buildRequest(
            provider: .gemini,
            baseURL: "",
            model: "gemini-3.5-flash-lite",
            apiKey: "test-gem-key",
            systemInstruction: "Be concise.",
            prompt: "Hi"
        ))
        let gem35JSON = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(gem35Req.httpBody)) as? [String: Any])
        let gem35Cfg = try XCTUnwrap(gem35JSON["generationConfig"] as? [String: Any])
        let gem35Thinking = try XCTUnwrap(gem35Cfg["thinkingConfig"] as? [String: String])
        XCTAssertEqual(gem35Thinking["thinkingLevel"], "minimal")

        // Unknown hyphenated suffix omits thinkingConfig
        let gemCustomReq = try XCTUnwrap(AISecretaryProtocol.buildRequest(
            provider: .gemini,
            baseURL: "",
            model: "gemini-3-flash-custom",
            apiKey: "test-gem-key",
            systemInstruction: "Be concise.",
            prompt: "Hi"
        ))
        let gemCustomJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(gemCustomReq.httpBody)) as? [String: Any])
        let gemCustomCfg = try XCTUnwrap(gemCustomJSON["generationConfig"] as? [String: Any])
        XCTAssertNil(gemCustomCfg["thinkingConfig"])

        // Full custom Gemini URL overrides the model field when deciding thinkingConfig
        let gemMismatchReq = try XCTUnwrap(AISecretaryProtocol.buildRequest(
            provider: .gemini,
            baseURL: "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash-lite:generateContent",
            model: "gemini-3.6-flash",
            apiKey: "test-gem-key",
            systemInstruction: "Be concise.",
            prompt: "Hi"
        ))
        let gemMismatchJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(gemMismatchReq.httpBody)) as? [String: Any])
        let gemMismatchCfg = try XCTUnwrap(gemMismatchJSON["generationConfig"] as? [String: Any])
        XCTAssertNil(gemMismatchCfg["thinkingConfig"])

        // Older Gemini 2.0 omits thinkingConfig
        let gem20Req = try XCTUnwrap(AISecretaryProtocol.buildRequest(
            provider: .gemini,
            baseURL: "",
            model: "gemini-2.0-flash-lite",
            apiKey: "test-gem-key",
            systemInstruction: "Be concise.",
            prompt: "Hi"
        ))
        let gem20JSON = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(gem20Req.httpBody)) as? [String: Any])
        let gem20Cfg = try XCTUnwrap(gem20JSON["generationConfig"] as? [String: Any])
        XCTAssertNil(gem20Cfg["thinkingConfig"])

        // Keyless local Ollama omits Authorization header
        let ollamaReq = try XCTUnwrap(AISecretaryProtocol.buildRequest(
            provider: .ollama,
            baseURL: "",
            model: "qwen2.5:7b",
            apiKey: nil,
            systemInstruction: "Sys",
            prompt: "Ping",
            jsonMode: true
        ))
        XCTAssertNil(ollamaReq.value(forHTTPHeaderField: "Authorization"))
        XCTAssertEqual(ollamaReq.url?.absoluteString, "http://127.0.0.1:11434/v1/chat/completions")
        let ollamaJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(ollamaReq.httpBody)) as? [String: Any])
        XCTAssertEqual(ollamaJSON["model"] as? String, "qwen2.5:7b")
        XCTAssertNotNil(ollamaJSON["response_format"])

        // Anthropic uses x-api-key + anthropic-version
        let antReq = try XCTUnwrap(AISecretaryProtocol.buildRequest(
            provider: .anthropic,
            baseURL: "",
            model: "claude-haiku-4-5",
            apiKey: "test-ant-key",
            systemInstruction: "Sys",
            prompt: "Hi"
        ))
        XCTAssertEqual(antReq.value(forHTTPHeaderField: "x-api-key"), "test-ant-key")
        XCTAssertEqual(antReq.value(forHTTPHeaderField: "anthropic-version"), "2023-06-01")
    }

    func testParseResponsesAndErrorsAcrossProtocols() {
        let gemData = """
        {
          "candidates": [{"content": {"parts": [
            {"text": "internal", "thought": true},
            {"text": "Hello Gemini"}
          ]}}],
          "usageMetadata": {"promptTokenCount": 12, "candidatesTokenCount": 5, "thoughtsTokenCount": 3}
        }
        """.data(using: .utf8)!
        let gemParsed = AISecretaryProtocol.parseResponse(data: gemData, provider: .gemini)
        XCTAssertEqual(gemParsed, ParsedAIResponse(text: "Hello Gemini", promptTokens: 12, completionTokens: 5, thoughtTokens: 3))

        let oaiData = """
        {
          "choices": [{"message": {"content": "<think>plan</think>All clear."}}],
          "usage": {"prompt_tokens": 20, "completion_tokens": 8, "completion_tokens_details": {"reasoning_tokens": 4}}
        }
        """.data(using: .utf8)!
        let oaiParsed = AISecretaryProtocol.parseResponse(data: oaiData, provider: .deepseek)
        XCTAssertEqual(oaiParsed, ParsedAIResponse(text: "All clear.", promptTokens: 20, completionTokens: 8, thoughtTokens: 4))

        let oaiPartsData = """
        {
          "choices": [{"message": {"content": [{"type": "text", "text": "Part A "}, {"type": "text", "text": "Part B"}]}}],
          "usage": {"prompt_tokens": 7, "completion_tokens": 4}
        }
        """.data(using: .utf8)!
        let oaiPartsParsed = AISecretaryProtocol.parseResponse(data: oaiPartsData, provider: .openai)
        XCTAssertEqual(oaiPartsParsed?.text, "Part A Part B")

        let antData = """
        {
          "content": [{"type": "thinking", "thinking": "..."}, {"type": "text", "text": "Hello Claude"}],
          "usage": {"input_tokens": 15, "output_tokens": 6}
        }
        """.data(using: .utf8)!
        let antParsed = AISecretaryProtocol.parseResponse(data: antData, provider: .anthropic)
        XCTAssertEqual(antParsed, ParsedAIResponse(text: "Hello Claude", promptTokens: 15, completionTokens: 6, thoughtTokens: 0))

        let errData = """
        {"error": {"code": 401, "message": "Invalid API key"}}
        """.data(using: .utf8)!
        XCTAssertEqual(AISecretaryProtocol.extractErrorMessage(from: errData), "HTTP 401: Invalid API key")
    }

    func testLegacyConfigDecodesWithoutNewProviderFields() throws {
        let legacyJSON = """
        {
          "buildingName": "My HQ",
          "aiSecretaryEnabled": true,
          "aiModelId": "gemini-2.0-flash-lite"
        }
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(PersistedAppConfig.self, from: legacyJSON)
        XCTAssertEqual(decoded.buildingName, "My HQ")
        XCTAssertFalse(decoded.antigravityQuotaPollingEnabled)
        XCTAssertTrue(decoded.aiSecretaryEnabled)
        XCTAssertEqual(decoded.aiProvider, .gemini)
        XCTAssertEqual(decoded.aiBaseURL, "")
        XCTAssertEqual(decoded.aiModelId, "gemini-2.0-flash-lite")

        // Legacy DeepSeek config auto-migrates retired deepseek-chat -> deepseek-flash
        let legacyDeepSeek = """
        {
          "aiProvider": "deepseek",
          "aiModelId": "deepseek-chat"
        }
        """.data(using: .utf8)!
        let decodedDS = try JSONDecoder().decode(PersistedAppConfig.self, from: legacyDeepSeek)
        XCTAssertEqual(decodedDS.aiProvider, .deepseek)
        XCTAssertEqual(decodedDS.aiModelId, "deepseek-flash")
    }

    func testNormalizedOriginHandlesDefaultPortsAndFallback() {
        XCTAssertEqual(
            AISecretaryProtocol.normalizedOrigin(for: "https://api.openai.com/v1", defaultBaseURL: "https://api.openai.com/v1"),
            "https://api.openai.com:443"
        )
        XCTAssertEqual(
            AISecretaryProtocol.normalizedOrigin(for: "HTTPS://API.OPENAI.COM:443/v1/chat/completions", defaultBaseURL: "https://api.openai.com/v1"),
            "https://api.openai.com:443"
        )
        XCTAssertEqual(
            AISecretaryProtocol.normalizedOrigin(for: "http://127.0.0.1/v1", defaultBaseURL: "http://127.0.0.1:11434/v1"),
            "http://127.0.0.1:80"
        )
        XCTAssertEqual(
            AISecretaryProtocol.normalizedOrigin(for: "  ", defaultBaseURL: "http://127.0.0.1:11434/v1"),
            "http://127.0.0.1:11434"
        )
        XCTAssertNotEqual(
            AISecretaryProtocol.normalizedOrigin(for: "https://api.openai.com/v1", defaultBaseURL: "https://api.openai.com/v1"),
            AISecretaryProtocol.normalizedOrigin(for: "https://other.example.com/v1", defaultBaseURL: "https://api.openai.com/v1")
        )
        XCTAssertNotEqual(
            AISecretaryProtocol.normalizedOrigin(for: "https://api.openai.com:8443/v1", defaultBaseURL: "https://api.openai.com/v1"),
            AISecretaryProtocol.normalizedOrigin(for: "https://api.openai.com/v1", defaultBaseURL: "https://api.openai.com/v1")
        )
    }

    func testMergeDiskPrivacyKeywordsUnionsCaseInsensitively() {
        var existing = PersistedAppConfig()
        existing.privacyBlockedKeywords = ["ClientA", "secret"]

        var disk = PersistedAppConfig()
        disk.privacyBlockedKeywords = ["clienta", " Internal-Repo ", "", "SECRET", "Payroll"]

        let merged = AppConfig.mergeDiskPrivacyKeywords(into: existing, diskConfig: disk)
        XCTAssertEqual(merged.privacyBlockedKeywords, ["ClientA", "secret", "Internal-Repo", "Payroll"])

        let unchanged = AppConfig.mergeDiskPrivacyKeywords(into: existing, diskConfig: nil)
        XCTAssertEqual(unchanged.privacyBlockedKeywords, ["ClientA", "secret"])
    }

    func testAllowsEnvironmentKeyRestrictedToDefaultOrigin() {
        XCTAssertTrue(AISecretaryProtocol.allowsEnvironmentKey(for: .openai, baseURL: ""))
        XCTAssertTrue(AISecretaryProtocol.allowsEnvironmentKey(for: .openai, baseURL: "https://api.openai.com/v1"))
        XCTAssertTrue(AISecretaryProtocol.allowsEnvironmentKey(for: .openai, baseURL: "https://api.openai.com:443/v1"))
        XCTAssertFalse(AISecretaryProtocol.allowsEnvironmentKey(for: .openai, baseURL: "https://proxy.example.com/v1"))
        XCTAssertFalse(AISecretaryProtocol.allowsEnvironmentKey(for: .customOpenAI, baseURL: ""))
        XCTAssertFalse(AISecretaryProtocol.allowsEnvironmentKey(for: .customOpenAI, baseURL: "https://gateway.example.com/v1"))
        XCTAssertFalse(AISecretaryProtocol.allowsEnvironmentKey(for: .ollama, baseURL: ""))
    }

    func testKeychainAccountIsolatesCustomOrigins() {
        let base = "io.github.agent-island.llm"
        XCTAssertEqual(
            AISecretaryProtocol.keychainAccount(baseAccount: base, provider: .gemini, baseURL: ""),
            "\(base).gemini.https://generativelanguage.googleapis.com:443"
        )
        XCTAssertNotEqual(
            AISecretaryProtocol.keychainAccount(baseAccount: base, provider: .gemini, baseURL: ""),
            base
        )
        XCTAssertEqual(
            AISecretaryProtocol.keychainAccount(baseAccount: base, provider: .openai, baseURL: "https://api.openai.com:443/v1"),
            "\(base).openai.https://api.openai.com:443"
        )
        let customAcct = AISecretaryProtocol.keychainAccount(
            baseAccount: base,
            provider: .openai,
            baseURL: "https://gateway.example.com/v1"
        )
        XCTAssertEqual(customAcct, "\(base).openai.https://gateway.example.com:443")
        XCTAssertNotEqual(customAcct, "\(base).openai.https://api.openai.com:443")
        XCTAssertNotEqual(customAcct, "\(base).openai")
        XCTAssertNil(AISecretaryProtocol.keychainAccount(baseAccount: base, provider: .openai, baseURL: "not a url"))
    }
}
