import Foundation

/// The summary for the ear: one piece for each fact, so there is a breath between them.
extension VetoEssence {
    public var spoken: [String] {
        (points.map { Self.sentence($0.big) + " " + Self.sentence($0.line) } + [note.isEmpty ? "" : "Atenção: " + Self.sentence(note), reply.isEmpty ? "" : "Há uma resposta pronta para copiar."])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    private static func sentence(_ words: String) -> String {
        let words = said(words).trimmingCharacters(in: .whitespacesAndNewlines)
        return words.isEmpty || ".!?…:".contains(words.last!) ? words : words + "."
    }

    private static let months = ["jan": "janeiro", "fev": "fevereiro", "mar": "março", "abr": "abril", "mai": "maio", "jun": "junho", "jul": "julho", "ago": "agosto", "set": "setembro", "out": "outubro", "nov": "novembro", "dez": "dezembro"]

    /// What the eye reads in a sign, a voice says in words.
    static func said(_ words: String) -> String {
        var words = words
        for (sign, word) in [("→", "para"), ("->", "para"), ("×", "vezes"), ("·", ",")] { words = words.replacingOccurrences(of: "\\s*\(sign)\\s*", with: sign == "·" ? ", " : " \(word) ", options: .regularExpression) }
        for (short, long) in months { words = words.replacingOccurrences(of: "(?<=\\d|º)/\(short)\\b\\.?", with: " de " + long, options: [.regularExpression, .caseInsensitive]) }
        return words.replacingOccurrences(of: "(?<=\\d|\\d [A-Z]B)/(?=(pessoa|usuário|unidade|hora|dia|semana|mês|ano)\\b)", with: " por ", options: .regularExpression)
    }
}
