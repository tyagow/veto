import Foundation
import MiniBoxCore

/// How far the talk goes. It can change at any moment, and what was answered stays.
enum PromptLevel: String, CaseIterable, Codable, Sendable {
    case quick, medium, deep

    var name: String { switch self { case .quick: L("Rápida", use: "level"); case .medium: L("Média"); case .deep: L("Profunda") } }
    var most: Int { switch self { case .quick: 2; case .medium: 5; case .deep: 12 } }
    /// A talk that was opened to go deep does not end at the first sentence that is clear.
    var least: Int { switch self { case .quick: 0; case .medium: 1; case .deep: 7 } }
    var help: String {
        switch self {
        case .quick: L("Só o essencial, até 2 perguntas")
        case .medium: L("O caminho e os limites, até 5 perguntas")
        case .deep: L("Todos os lados da ideia, até 12 perguntas")
        }
    }
    var deeper: PromptLevel { self == .quick ? .medium : .deep }
    var shallower: PromptLevel { self == .deep ? .medium : .quick }

    /// Said beside the last answer, so the long instructions stay the same for the server.
    var instruction: String {
        switch self {
        case .quick: "NÍVEL RÁPIDO: ela quer só o essencial. Pergunte apenas a decisão que muda tudo. Os detalhes ficam com a sua recomendação."
        case .medium: "NÍVEL MÉDIO: o resultado, o caminho e os limites. Os detalhes pequenos ficam com a sua recomendação."
        case .deep: """
            NÍVEL PROFUNDO: ela quer pensar em todos os lados. Depois do principal, abra um assunto que ninguém tocou ainda, um por vez: em que momento ela usa, \
            o que aparece primeiro, o que acontece quando dá errado, as exceções, o que fica de fora, como ela sabe que ficou pronto. \
            Não fique só no assunto da última resposta. O pedido pode passar do dobro do rascunho com o que ela respondeu.
            """
        }
    }

    private static let key = "apresentacao.prompt.level"
    static func remembered(in defaults: UserDefaults) -> PromptLevel { defaults.string(forKey: key).flatMap(PromptLevel.init) ?? .medium }
    func remember(in defaults: UserDefaults) { defaults.set(rawValue, forKey: Self.key) }
}
