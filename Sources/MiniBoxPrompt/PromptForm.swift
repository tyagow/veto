import Foundation
import MiniBoxCore

/// What a talk ends as. The prompt is for an agent; the other two are for people and for the person.
enum PromptForm: String, CaseIterable, Sendable {
    case prompt, decisions, tasks

    var name: String { switch self { case .prompt: "Prompt"; case .decisions: L("Decisões"); case .tasks: L("Tarefas") } }
    var help: String {
        switch self {
        case .prompt: L("O pedido para um agente")
        case .decisions: L("O que foi decidido, sem IA")
        case .tasks: L("Uma lista do que fazer")
        }
    }

    /// What was asked and what the person answered, in their words. No AI writes here, so it is ready at once and invents nothing.
    static func decisions(_ prompt: String, _ questions: [PromptQuestion]) -> String {
        let goal = prompt.split(whereSeparator: \.isNewline).first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
        let said = questions.filter { !$0.isOpen && !$0.isSkipped }.map { "- \($0.text) \($0.answer)" }
        let open = questions.filter(\.isOpen).map { "- \($0.text)" }
        return [goal, said.isEmpty ? "" : L("Decidido:\n") + said.joined(separator: "\n"), open.isEmpty ? "" : L("Falta decidir:\n") + open.joined(separator: "\n")]
            .filter { !$0.isEmpty }.joined(separator: "\n\n")
    }
}

/// A change that is asked for many times, with one touch. It is the same as saying it.
enum PromptTouch: String, CaseIterable, Sendable {
    case shorter, list, english

    var name: String { switch self { case .shorter: L("Mais curta"); case .list: L("Em tópicos"); case .english: L("Em inglês") } }
    var request: String {
        switch self {
        case .shorter: "Deixe bem mais curta, em até metade das palavras. Guarde o resultado que eu quero, os limites, os nomes e os números."
        case .list: "Escreva em tópicos curtos, um pedido em cada linha, com o resultado que eu quero na primeira linha."
        case .english: "Escreva o pedido inteiro em inglês. Os nomes de telas, arquivos e produtos ficam como estão."
        }
    }
}
