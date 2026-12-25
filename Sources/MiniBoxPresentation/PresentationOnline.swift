import Foundation
import MiniBoxCore

/// ⌥⇧O: the same presentation, made by Claude on the reader's subscription. Only this way does the text leave the Mac.
package enum PresentationOnline {
    package enum Level: String, CaseIterable {
        case fast, best
        package var title: String { self == .fast ? "Sonnet 5.6" : "Opus 5.6" }
        var profile: MiniBoxAIProfile {
            MiniBoxAIProfile(backend: .claudeCLI, model: self == .fast ? "claude-sonnet-5-6" : "claude-opus-5-6",
                             effort: self == .fast ? .low : .medium, timeoutSeconds: 180)
        }
    }

    /// About 130 thousand tokens. A longer text is read in parts.
    static let requestCharacters = 400_000

    static func planner(_ level: Level) -> PresentationPlanner {
        var planner = PresentationPlanner { system, user, jpeg, onPartial in
            try await MiniBoxCLI.readWithClaude(level.profile, system: system, prompt: user, jpeg: jpeg, onPartial: onPartial)
        }
        planner.isOnline = true
        return planner
    }

    static let secret = L("Parece haver uma senha ou chave aqui. Não enviei nada. ⌥⇧P lê só com a IA deste Mac ou da sua rede.")
    static let onlyOnline = L("Parece haver uma senha ou chave aqui, e a sua lista só tem IAs online. Não enviei nada.")

    static func holdsSecret(_ source: PresentationSource) -> Bool {
        let text = source.name + "\n" + source.originalText
        return redactLikelySecrets(text) != text
    }

    @TaskLocal private static var staysHome = false

    /// The same question, and only the machines of the person get it when the text seems to hold a password or a key.
    static func asking(_ source: PresentationSource, _ complete: @escaping PresentationPlanner.Complete) -> PresentationPlanner.Complete {
        guard holdsSecret(source) else { return complete }
        return { system, user, jpeg, onPartial in try await $staysHome.withValue(true) { try await complete(system, user, jpeg, onPartial) } }
    }

    /// Who may answer the question being asked now.
    static func readers(in defaults: UserDefaults = .standard) throws -> [MiniBoxAIReader] {
        let all = MiniBoxAIOrder.readers(in: defaults), own = staysHome ? all.filter(\.isPrivate) : all
        guard !own.isEmpty else { throw MiniBoxAIRunnerError.localFailed(onlyOnline) }
        return own
    }

    static func reason(_ error: Error) -> String {
        let local = L(" ⌥⇧P lê com as IAs da sua lista.")
        if (error as? URLError)?.code == .timedOut { return L("O Claude demorou demais.") + local }
        return switch error as? MiniBoxAIRunnerError {
        case .executableNotFound: L("O Claude Code não está instalado.") + local
        case .localFailed(let words): words
        case .emptyResponse: L("O Claude respondeu, mas sem separar os assuntos.") + local
        default: L("O Claude não respondeu. Veja a internet, o login do Claude Code ou o limite da assinatura.") + local
        }
    }
}
