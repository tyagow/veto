import Foundation
import MiniBoxCore

public struct RefineResult: Equatable, Sendable {
    public let text: String
    public let engineLabel: String
    public let elapsedMs: Int
    public let usedFallback: Bool
}

public enum RefineEngine {
    /// Who writes: the order of the person, or this Mac alone first.
    static func readers(_ preference: RefineEnginePreference, order: [MiniBoxAIReader] = MiniBoxAIOrder.readers()) -> [MiniBoxAIReader] {
        guard preference == .fastLocal else { return order }
        let here = order.filter { $0.isPrivate && !MiniBoxPrivateEndpoint.isRemote($0.profile) }
        let own = here.isEmpty ? [MiniBoxAIReader(id: "here", name: L("Este Mac"), profile: MiniBoxAIProfile(backend: .splashLocal, model: MiniBoxSplashTier.fast.defaultModelID))] : here
        // Another machine of the person still helps when this one does not answer.
        return own + order.filter { reader in reader.isPrivate && !own.contains { $0.id == reader.id } }
    }

    static func label(_ reader: MiniBoxAIReader) -> String {
        reader.name + " · " + (MiniBoxAIProfile.quantTag(reader.profile.model) ?? MiniBoxAIProfile.shortName(reader.profile.model))
    }

    /// Builds strict output-only prompts so the result is immediately ready to paste without meta-chatter.
    public static func buildPrompts(
        input: String,
        template: RefineTemplate?,
        adHocInstruction: String? = nil,
        previousOutput: String? = nil,
        followUpAdjustment: String? = nil
    ) -> (system: String, user: String) {
        let outputContract = """
        Regras absolutas de saída:
        - Entregue APENAS o texto ou prompt final pronto para colar.
        - NUNCA escreva preâmbulos nem fechamentos ("Claro!", "Aqui está o texto refinado:", "Espero que ajude!").
        - NUNCA envolva a resposta inteira em bloco ```markdown``` ou aspas externas.
        - Preserve o idioma do texto original, salvo se o usuário pedir explicitamente para traduzir.
        """

        let directive: String
        if let template {
            directive = template.systemPrompt
        } else if let adHoc = adHocInstruction?.trimmingCharacters(in: .whitespacesAndNewlines), !adHoc.isEmpty {
            directive = "Aplique exatamente a seguinte diretriz ao texto do usuário:\n\(adHoc)"
        } else {
            directive = RefineTemplate.builtIns[0].systemPrompt
        }

        let system = "\(directive)\n\n\(outputContract)"

        let cleanInput = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if let prev = previousOutput?.trimmingCharacters(in: .whitespacesAndNewlines), !prev.isEmpty,
           let adjust = followUpAdjustment?.trimmingCharacters(in: .whitespacesAndNewlines), !adjust.isEmpty {
            let user = """
            Texto original:
            \"\"\"
            \(cleanInput)
            \"\"\"

            Versão refinada atual:
            \"\"\"
            \(prev)
            \"\"\"

            Ajuste solicitado agora: \(adjust)
            """
            return (system, user)
        }

        return (system, cleanInput)
    }

    /// Strips accidental meta-prefixes or outer code fences so the pasted output is spotless.
    public static func sanitizeOutput(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)

        // Strip accidental single-line preamble like "Aqui está o prompt refinado:\n\n"
        let preamblePattern = #"^(?i)(?:claro[!.,]?\s*)?(?:aqui est[aá]|segue abaixo|vers[aã]o refinada|prompt refinado|texto refinado|here(?:'s| is) the (?:refined|rewritten|improved) (?:text|prompt|message))[^:\n]{0,40}:\s*\n+"#
        if let range = text.range(of: preamblePattern, options: .regularExpression) {
            text.removeSubrange(range)
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        // Strip a single wrapping ```...``` fence if the entire output was fenced.
        if text.hasPrefix("```"), text.hasSuffix("```") {
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
            if lines.count >= 3, lines.first?.hasPrefix("```") == true, lines.last?.trimmingCharacters(in: .whitespaces) == "```" {
                text = lines.dropFirst().dropLast().joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        return text
    }

    public static func run(
        input: String,
        template: RefineTemplate?,
        adHocInstruction: String? = nil,
        previousOutput: String? = nil,
        followUpAdjustment: String? = nil,
        engineOverride: RefineEnginePreference? = nil,
        onStatus: (@Sendable (String) -> Void)? = nil,
        onPartial: (@Sendable (String) -> Void)? = nil
    ) async throws -> RefineResult {
        let trimmedInput = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedInput.isEmpty else {
            throw Failure(L("Nenhum texto para refinar. Selecione, copie ou dite sua ideia primeiro."))
        }

        let preference = engineOverride ?? template?.enginePreference ?? .auto
        let shortThinking = template?.useShortThinking ?? (adHocInstruction != nil)
        let prompts = buildPrompts(
            input: trimmedInput,
            template: template,
            adHocInstruction: adHocInstruction,
            previousOutput: previousOutput,
            followUpAdjustment: followUpAdjustment
        )

        let started = ContinuousClock.now
        let readers = readers(preference)
        let response = try await MiniBoxAIOrder.complete(system: prompts.system, user: prompts.user, temperature: 0.35, effort: shortThinking ? .low : .off,
                                                         readers: readers, onStatus: onStatus) { onPartial?(sanitizeOutput($0)) }

        let parts = (ContinuousClock.now - started).components
        let elapsedMs = max(1, Int(parts.seconds * 1000 + parts.attoseconds / 1_000_000_000_000_000))
        let cleaned = sanitizeOutput(response.text)
        guard !cleaned.isEmpty else {
            throw Failure(L("O modelo retornou uma resposta vazia. Tente novamente."))
        }

        return RefineResult(
            text: cleaned,
            engineLabel: label(response.reader),
            elapsedMs: elapsedMs,
            usedFallback: response.reader.id != readers.first?.id
        )
    }

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }
}
