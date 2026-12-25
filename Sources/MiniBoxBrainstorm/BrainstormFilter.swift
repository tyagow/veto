import Foundation
import MiniBoxCore
import MiniBoxPresentation

/// Cuts what does not help: praise, repetition, an option that is on the table or was refused, and more than three at a
/// time. It never changes a number, a date or a name; it only takes away whole openings and whole options.
enum BrainstormFilter {
    /// Openings that say nothing. Only at the start, and only with their punctuation.
    private static let openings = ["otima ideia", "excelente ideia", "boa ideia", "que otima ideia", "otima pergunta", "excelente pergunta", "boa pergunta", "com certeza", "claro", "boa", "bom", "perfeito", "excelente", "otimo", "entendi", "entendido", "certo", "legal", "maravilha", "sem duvida", "absolutamente", "great idea", "sure", "of course", "great question", "absolutely"]
    private static let empty: Set<String> = ["a", "o", "as", "os", "e", "de", "da", "do", "das", "dos", "em", "no", "na", "um", "uma", "com", "para", "pra", "por", "que", "se", "ou", "mais", "ao", "seu", "sua", "cada", "the", "and", "of", "to", "in"]

    static func cut(_ text: String) -> String {
        var text = text.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: " — ", with: ", ").replacingOccurrences(of: " – ", with: ", ").replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        var isCut = true
        while isCut {
            isCut = false
            let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
            guard folded.count == text.count else { break }
            for opening in openings where folded.hasPrefix(opening) {
                let after = text.index(text.startIndex, offsetBy: opening.count)
                guard after < text.endIndex, "!.,:".contains(text[after]) else { continue }
                let rest = text[text.index(after: after)...].trimmingCharacters(in: .whitespacesAndNewlines)
                guard !rest.isEmpty else { return "" }
                text = rest.prefix(1).uppercased() + rest.dropFirst()
                isCut = true
                break
            }
        }
        return text
    }

    /// The words that carry the meaning, without their endings: "preço" and "preços" are one, "vender" and "venda" too.
    static func roots(_ text: String) -> Set<String> {
        Set(BrainstormCommand.words(text).filter { !empty.contains($0) }.map { $0.contains(where: \.isNumber) ? $0 : String($0.prefix(4)) })
    }

    static func isRepeated(_ text: String, in others: [String]) -> Bool {
        let mine = roots(text)
        guard !mine.isEmpty else { return true }
        return others.contains { other in
            let its = roots(other), both = mine.intersection(its).count, less = min(mine.count, its.count)
            // Two plans that differ only in a number are two plans.
            guard less > 0, numbers(mine) == numbers(its) || numbers(mine).isEmpty || numbers(its).isEmpty else { return false }
            return mine == its || less >= 2 && Double(both) / Double(less) >= 0.75 && Double(both) / Double(max(mine.count, its.count)) >= 0.5
        }
    }

    /// The person decides, never the AI: a choice counts only when the sentence names the option, by its number or by a word
    /// that only this one has, and is not a question.
    static func names(_ said: String, _ option: BrainstormBoard.Option, on table: [BrainstormBoard.Option]) -> Bool {
        guard !said.contains("?"), let index = table.firstIndex(where: { $0.id == option.id }) else { return false }
        if BrainstormCommand.ordinals(said).contains(index + 1) { return true }
        let others = table.filter { $0.id != option.id }.reduce(into: Set<String>()) { $0.formUnion(roots($1.title)) }
        return !roots(option.title).subtracting(others).intersection(roots(said)).isEmpty
    }

    /// A decision is in the words of the person: at least half of it was in the sentence.
    static func isSaid(_ decision: String, in said: String) -> Bool {
        let its = roots(decision)
        return !its.isEmpty && !said.contains("?") && Double(its.intersection(roots(said)).count) >= Double(its.count) / 2
    }

    /// The person talks about something that is on this Mac, or asks to search. Also said in a half sentence.
    static func asksToLook(_ said: String) -> Bool {
        BrainstormCommand.words(said).contains { word in places.contains(word) || InterfaceLanguage.current == .english && englishPlaces.contains(word) || ["procur", "acess", "vasculh", "pesquis"].contains { word.hasPrefix($0) } }
    }

    private static let englishPlaces: Set<String> = ["folders", "project", "projects", "repository", "code", "document", "documents", "computer", "find", "search", "browse"]
    private static let places: Set<String> = ["pasta", "pastas", "projeto", "projetos", "repo", "repositorio", "codigo", "arquivo", "arquivos", "documento", "documentos", "readme", "mac", "computador", "finder", "workspace", "wordspace", "folder", "file", "files"]

    private static func numbers(_ roots: Set<String>) -> Set<String> { roots.filter { $0.contains(where: \.isNumber) } }

    /// `known` is everything the person gave and said: a number that is not there is a guess.
    static func pick(_ drafts: [BrainstormDraft], on board: BrainstormBoard, known: String, most: Int = BrainstormBoard.most) -> [BrainstormDraft] {
        let stated = PresentationNumber.stated(in: known)
        // What is away may come again when it is asked for in other words; refused, chosen and on the table never.
        var seen = board.options.filter { $0.state != .away }.map { ($0.title, $0.said) }
        var kept: [BrainstormDraft] = []
        for draft in drafts {
            var draft = BrainstormDraft(title: cut(draft.title).trimmingCharacters(in: CharacterSet(charactersIn: " .:")), line: cut(draft.line))
            if draft.title.isEmpty { draft.title = draft.line; draft.line = "" }
            guard !draft.title.isEmpty, kept.count < most else { continue }
            let said = draft.line.isEmpty ? draft.title : "\(draft.title): \(draft.line)"
            guard !isRepeated(said, in: seen.map(\.1)), !seen.contains(where: { roots($0.0) == roots(draft.title) }) else { continue }
            draft.isGuess = !PresentationNumber.claimed(in: said).allSatisfy(stated.contains)
            seen.append((draft.title, said))
            kept.append(draft)
        }
        return kept
    }
}
