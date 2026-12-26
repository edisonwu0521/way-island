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
    }

    func testURLSecurityAllowsHTTPSAndLocalHTTPButRejectsPublicHTTPAndFile() {
        XCTAssertTrue(AISecretaryProtocol.isAllowedEndpointURL(URL(string: "https://api.openai.com/v1")!))
        XCTAssertTrue(AISecretaryProtocol.isAllowedEndpointURL(URL(string: "http://127.0.0.1:11434/v1")!))
        XCTAssertTrue(AISecretaryProtocol.isAllowedEndpointURL(URL(string: "http://localhost:1234/v1")!))
        XCTAssertTrue(AISecretaryProtocol.isAllowedEndpointURL(URL(string: "http://[::1]:11434/v1")!))
        XCTAssertTrue(AISecretaryProtocol.isAllowedEndpointURL(URL(string: "http://mac-mini.local:11434/v1")!))
        XCTAssertTrue(AISecretaryProtocol.isAllowedEndpointURL(URL(string: "http://192.168.1.50:8000/v1")!))
        XCTAssertTrue(AISecretaryProtocol.isAllowedEndpointURL(URL(string: "http://10.0.0.12:8000/v1")!))
        XCTAssertTrue(AISecretaryProtocol.isAllowedEndpointURL(URL(string: "http://172.16.0.5:8000/v1")!))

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
        // Gemini 2.5 includes thinkingConfig and x-goog-api-key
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
        XCTAssertNotNil(gemCfg["thinkingConfig"])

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
        XCTAssertTrue(decoded.aiSecretaryEnabled)
        XCTAssertEqual(decoded.aiProvider, .gemini)
        XCTAssertEqual(decoded.aiBaseURL, "")
        XCTAssertEqual(decoded.aiModelId, "gemini-2.0-flash-lite")
    }
}
