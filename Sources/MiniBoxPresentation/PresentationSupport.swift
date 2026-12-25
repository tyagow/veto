import Foundation
import MiniBoxCore
import NaturalLanguage

/// Cuts what a small model adds on its own: "Custa mais R$ 6.400, mas evita uma segunda mobilização" keeps only the cost when
/// nothing in the material speaks of that. It compares word stems, so a paraphrase stays and only a foreign claim goes.
struct PresentationSupport: Sendable {
    private let stems: Set<String>

    /// Nil when words cannot be compared: a picture, a text that is not in Portuguese, or an answer in English about it.
    init?(_ source: PresentationSource, answers: InterfaceLanguage = .current) {
        let text = source.lines.joined(separator: "\n")
        guard answers != .english, source.image == nil, Self.language(of: text) == .portuguese else { return nil }
        stems = Set(Self.stems(of: text))
    }

    /// The language of the words alone. Marks and code confuse the system: with "🔴" and "✅" in it, a text in Portuguese was
    /// taken for Turkish, and then nothing that the model added was checked.
    static func language(of text: String) -> NLLanguage? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(words(of: text))
        return recognizer.dominantLanguage
    }

    static func words(of text: String) -> String {
        text.replacingOccurrences(of: #"`[^`\n]*`|https?://\S+|[^\p{L}\p{M}\s.,!?'’-]"#, with: " ", options: .regularExpression)
    }

    /// The text without its unsupported parts. Empty when even the main statement is not in the material.
    /// A reason nobody needs in order to act asks for more: see `least`.
    func kept(_ text: String, least: Double = 0.25) -> String {
        guard !text.isEmpty else { return text }
        var parts: [Substring] = [], start = text.startIndex
        for match in text.matches(of: /[,;]\s+(?:mas|e|então|porque|pois|enquanto|o que|para|sem)\s|;\s+/) {
            parts.append(text[start..<match.range.lowerBound])
            start = match.range.lowerBound
        }
        parts.append(text[start...])
        guard let first = parts.first, support(first) >= least else { return "" }
        let kept = first + parts.dropFirst().filter { support($0) > 0.5 }.joined()
        guard kept.count < text.count, let end = text.last, ".!?".contains(end), kept.last != end else { return String(kept) }
        return kept + String(end)
    }

    /// The share of its words that the material has. One or two words prove nothing, so they pass. A number was already checked
    /// against the material, so a part that has one stands on it: "economizando R$ 7.440" says "R$ 7.440 a menos" in other words.
    /// An addition ("mas evita…") needs more than half. The main statement may use the model's own words.
    private func support(_ part: Substring) -> Double {
        let words = Self.stems(of: String(part))
        return words.count < 3 || part.contains(where: \.isNumber) ? 1 : Double(words.filter(stems.contains).count) / Double(words.count)
    }

    static func stems(of text: String) -> [String] {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
            .split { !$0.isLetter }.filter { $0.count >= 5 }.map { String($0.prefix(5)) }
    }
}
