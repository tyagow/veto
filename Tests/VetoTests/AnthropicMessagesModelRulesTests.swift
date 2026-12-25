import Foundation
@testable import MiniBoxCore
import Testing

/// Request rules per Claude generation, and the MiniBox mini-apps' own chat path (`MiniBoxAIRunner`).
@Suite struct AnthropicMessagesModelRulesTests {
    private typealias JSON = [String: Any]

    @Test(arguments: [
        "claude-sonnet-4-6", "claude-opus-4-6", "claude-sonnet-4-5", "claude-opus-4-5", "claude-opus-4-1-20250805",
        "claude-sonnet-4-20250514", "claude-haiku-4-5", "claude-haiku-4-5-20251001", "claude-3-5-sonnet-20241022"
    ])
    func claude46AndEarlierKeepTheirRequest(model: String) throws {
        let body = try payload(model: model)
        #expect(body["temperature"] as? Double == 0.3)
        #expect(body["max_tokens"] as? Int == 4096)
    }

    @Test(arguments: [
        "claude-opus-4-7", "claude-opus-4-8", "claude-sonnet-5", "claude-opus-5", "claude-sonnet-5-5",
        "claude-opus-5-5", "claude-haiku-5-5", "claude-fable-5-2", "claude-sonnet-5-6", "claude-opus-5-6",
        "claude-sonnet-7"
    ])
    func laterModelsSendNoTemperatureAndLeaveRoomForThinking(model: String) throws {
        let body = try payload(model: model)
        #expect(body["temperature"] == nil && body["top_p"] == nil && body["top_k"] == nil)
        #expect(body["max_tokens"] as? Int == 16_000)
    }

    @Test func runnerReturnsTheAnswerWithoutTheThinking() async throws {
        #expect(try await run(stopReason: "end_turn") == "Resposta")
    }

    @Test(arguments: ["max_tokens", "model_context_window_exceeded", "refusal"])
    func runnerNeverReportsAnUnfinishedReplyAsComplete(stopReason: String) async throws {
        await #expect {
            _ = try await run(stopReason: stopReason)
        } throws: { error in
            guard case MiniBoxAIRunnerError.incompleteResponse = error else { return false }
            return true
        }
    }

    private func payload(model: String) throws -> JSON {
        let profile = MiniBoxAIProfile(backend: .anthropic, model: model, apiKey: "unused")
        let request = try profile.anthropicRequest(url: #require(URL(string: "https://claude.invalid/v1/messages")),
                                                   system: "", messages: [], temperature: 0.3)
        let bytes = try #require(request.httpBody)
        return try #require(JSONSerialization.jsonObject(with: bytes) as? JSON)
    }

    /// Answers only this suite's fake host. The path names the stop reason, so parallel tests share nothing.
    private final class Server: URLProtocol, @unchecked Sendable {
        static let host = "claude-runner.invalid"
        override class func canInit(with request: URLRequest) -> Bool { request.url?.host == host }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}
        override func startLoading() {
            let url = request.url!
            let stop = url.pathComponents[1]
            let body = """
            data: {"type":"content_block_delta","delta":{"type":"thinking_delta","thinking":"nota"}}

            data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"Resposta"}}

            data: {"type":"message_delta","delta":{"stop_reason":"\(stop)"}}

            data: {"type":"message_stop"}

            """
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    private func run(stopReason: String) async throws -> String {
        URLProtocol.registerClass(Server.self)
        let profile = MiniBoxAIProfile(backend: .anthropic, model: "claude-sonnet-5-6",
                                       endpointURL: "https://\(Server.host)/\(stopReason)", apiKey: "unused")
        return try await MiniBoxAIRunner.shared.complete(
            profile: profile, systemPrompt: "s", userPrompt: "u", allowFallback: false
        ).text
    }
}
