import Foundation

/// The parts of the Pi agent that every use has in common: the private model it talks to, and the events it prints.
/// Pi runs with its own folder of settings, so the person's Pi in the terminal never changes.
package enum MiniBoxPi {
    package struct Failure: LocalizedError {
        package let errorDescription: String?
        package init(_ message: String) { errorDescription = message }
    }

    /// A model of a private server, as the server describes it.
    package struct Brain: Sendable {
        package let id: String
        package let base: String
        package let seesImages: Bool
        package let context: Int
        package let efforts: [String]

        package func effort(_ wanted: MiniBoxAIEffort) -> MiniBoxAIEffort {
            if wanted == .off || efforts.isEmpty || efforts.contains(wanted.rawValue) { return wanted }
            return efforts.contains("high") ? .high : efforts.contains("medium") ? .medium : .low
        }
    }

    package static func brain(_ server: MiniBoxAIProfile) async throws -> Brain {
        let base = server.resolvedEndpointURL
        guard MiniBoxPrivateEndpoint.isPrivate(base),
              let url = URL(string: base + "/models"),
              let (data, _) = try? await MiniBoxAIRunner.localNoRedirectSession.data(for: URLRequest(url: url, timeoutInterval: 5)),
              let models = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["data"] as? [[String: Any]],
              let info = models.first(where: { $0["id"] as? String == server.model || server.model == "auto" }),
              let id = info["id"] as? String else {
            throw Failure(L("Modelo privado indisponível. Confira o Splash ou escolha outro modelo local."))
        }
        return Brain(id: id, base: base, seesImages: info["vision"] as? Bool == true, context: info["context_length"] as? Int ?? 32768,
                     efforts: (info["reasoning"] as? [String: Any])?["efforts"] as? [String] ?? [])
    }

    /// `models.json` of Pi: one provider, named "splash", with this model only.
    package static func writeModels(_ brain: Brain, maxTokens: Int = 8192, mediumThinking: String = "low", to folder: URL) throws {
        let model: [String: Any] = [
            "id": brain.id,
            "input": brain.seesImages ? ["text", "image"] : ["text"],
            "reasoning": true,
            "contextWindow": brain.context,
            "maxTokens": maxTokens,
            // Pi lowers `xhigh` to `high` without a word when the model does not say that it has it.
            "thinkingLevelMap": ["off": "none", "medium": mediumThinking].merging(brain.efforts.contains("xhigh") ? ["xhigh": "xhigh"] : [:]) { $1 },
            "compat": ["supportsMidConvoSystemMessages": true, "supportsReasoningEffort": true, "thinkingFormat": "qwen",
                       "thinkingTokenBudgetField": "thinking_token_budget", "maxTokensField": "max_tokens"] as [String: Any],
        ]
        let provider: [String: Any] = ["api": "openai-completions", "baseUrl": brain.base, "apiKey": "local", "models": [model]]
        try JSONSerialization.data(withJSONObject: ["providers": ["splash": provider]]).write(to: folder.appending(path: "models.json"))
    }

    package static func arguments(_ brain: Brain, folder: URL, effort: MiniBoxAIEffort, tools: [String], system: String) -> [String] {
        ["-p", "--mode", "json", "--no-session", "--offline", "--agent-dir", folder.path,
         "--no-approve", "--no-skills", "--no-prompt-templates", "--provider", "splash", "--model", brain.id, "--thinking", effort.rawValue,
         "--tools", tools.joined(separator: ","), "--system-prompt", system]
    }

    /// One line of `--mode json`.
    package enum Event {
        case toolStarted(name: String, arguments: [String: String])
        case toolEnded(isError: Bool)
        case answerStarted
        case text(String)
        case answerEnded(isComplete: Bool)

        package init?(line: String) {
            guard let event = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { return nil }
            let message = event["message"] as? [String: Any], role = message?["role"] as? String
            switch event["type"] as? String {
            case "tool_execution_start":
                let values = (event["args"] as? [String: Any] ?? [:]).compactMapValues { $0 as? String }
                self = .toolStarted(name: event["toolName"] as? String ?? "", arguments: values)
            case "tool_execution_end":
                self = .toolEnded(isError: event["isError"] as? Bool != false)
            case "message_start" where role == nil || role == "assistant":
                self = .answerStarted
            case "message_update":
                guard let part = event["assistantMessageEvent"] as? [String: Any], part["type"] as? String == "text_delta",
                      let delta = part["delta"] as? String else { return nil }
                self = .text(delta)
            case "message_end" where role == "assistant":
                self = .answerEnded(isComplete: message?["stopReason"] as? String == "stop")
            default: return nil
            }
        }
    }
}
