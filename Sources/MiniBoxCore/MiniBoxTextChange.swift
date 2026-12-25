import Foundation

/// What is worth a look after an AI wrote again what a person said: the words it took for others, and what it left out.
/// Found by comparing letters, with no AI, so it can also show a mistake of the AI. In doubt it says nothing.
package struct MiniBoxTextChange: Equatable, Sendable {
    package struct Swap: Equatable, Hashable, Sendable {
        package var from: String, to: String
        package init(from: String, to: String) { self.from = from; self.to = to }
    }

    /// A word that was heard wrong and the one in its place.
    package var swaps: [Swap] = []
    /// Passages of the draft that are not in the text, as they were said.
    package var missing: [String] = []
    package var before = 0, after = 0

    package init() {}

    package init(from draft: String, to text: String) {
        let said = Self.words(draft), written = Self.words(text)
        before = said.count
        after = written.count
        let known = Set(written.map(\.folded)), roots = Set(written.map(\.root))
        func isThere(_ word: Word) -> Bool { known.contains(word.folded) || roots.contains(word.root) }
        let content = said.filter(\.hasMeaning)
        // In another language, or a new text about the same thing, there is nothing to compare.
        guard !content.isEmpty, Double(content.filter(isThere).count) >= Double(content.count) * 0.4 else { return }

        let old = Set(said.map(\.folded)), oldRoots = Set(said.map(\.root))
        let new = written.filter { !old.contains($0.folded) && $0.hasMeaning && $0.folded.count >= 3 }
        var swapped = Set<String>(), used = Set<String>()
        for word in said where word.hasMeaning && word.folded.count >= 4 && !known.contains(word.folded) && !swapped.contains(word.folded) {
            let best = new.filter { other in
                guard !used.contains(other.folded), !other.isNumber, !word.isNumber else { return false }
                // Another ending is grammar, unless the new word is a name.
                if other.root == word.root || roots.contains(word.root) || oldRoots.contains(other.root) { return other.isName && other.root == word.root }
                return other.isName || word.folded.count >= 5
            }.map { ($0, Self.likeness(word.folded, $0.folded)) }.max { $0.1 < $1.1 }
            // A name that nobody said and that starts with the same letter is nearly always the word that was heard wrong.
            guard let best, best.1 >= (best.0.isName && best.0.folded.first == word.folded.first ? 0.5 : 0.6) else { continue }
            swapped.insert(word.folded)
            used.insert(best.0.folded)
            swaps.append(Swap(from: word.text, to: best.0.text))
        }

        // Four words with a meaning, one after the other, and none of them is there: that passage was left out.
        var run: [Word] = [], found: [Range<String.Index>] = []
        func end() {
            if run.count >= 4, let first = run.first, let last = run.last { found.append(first.range.lowerBound..<last.range.upperBound) }
            run = []
        }
        for word in content {
            if isThere(word) || swapped.contains(word.folded) { end() } else { run.append(word) }
        }
        end()
        // A number or a name counts alone, with the words around it.
        for (index, word) in said.enumerated() where (word.isNumber || word.isName && word.folded.count >= 3) && !isThere(word) && !swapped.contains(word.folded) {
            guard !found.contains(where: { $0.overlaps(word.range) }) else { continue }
            found.append(said[max(0, index - 3)].range.lowerBound..<said[min(said.count - 1, index + 2)].range.upperBound)
        }
        missing = found.sorted { $0.lowerBound < $1.lowerBound }.map { draft[$0].split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        missing = missing.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    // MARK: Words

    private struct Word {
        var text: String, folded: String, range: Range<String.Index>, isName: Bool
        var isNumber: Bool { folded.contains(where: \.isNumber) }
        /// "Preço" and "preços" are one word here.
        var root: String { isNumber ? folded : String(folded.prefix(4)) }
        var hasMeaning: Bool { isNumber || folded.count > 2 && !MiniBoxTextChange.empty.contains(folded) }
    }

    private static func words(_ text: String) -> [Word] {
        var found: [Word] = [], startsSentence = true, last = text.startIndex
        text.enumerateSubstrings(in: text.startIndex..., options: .byWords) { word, range, _, _ in
            guard let word else { return }
            let before = text[last..<range.lowerBound]
            last = range.upperBound
            if before.contains(where: { ".!?:\n•-".contains($0) }) { startsSentence = true }
            let isCapital = word.first?.isUppercase == true, isMixed = word.dropFirst().contains(where: \.isUppercase)
            found.append(Word(text: word, folded: MiniBoxCommandSearch.folded(word).lowercased(), range: range, isName: isMixed || isCapital && !startsSentence))
            startsSentence = false
        }
        return found
    }

    /// From 0 to 1: how many letters are the same, in the same order.
    static func likeness(_ one: String, _ two: String) -> Double {
        let a = Array(one), b = Array(two)
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        var line = Array(0...b.count)
        for i in 1...a.count {
            var corner = line[0]
            line[0] = i
            for j in 1...b.count {
                let next = min(line[j] + 1, line[j - 1] + 1, corner + (a[i - 1] == b[j - 1] ? 0 : 1))
                corner = line[j]
                line[j] = next
            }
        }
        return 1 - Double(line[b.count]) / Double(max(a.count, b.count))
    }

    /// Words that only hold a sentence together, and the ones that a person says while thinking.
    private static let empty = Set("""
    uma uns umas dos das nos nas aos com por para pra pro pela pelo pelas pelos que quem qual quais quando quanto como onde porque pois mas nem sem sob sobre entre ate \
    esta este estas estes essa esse essas esses isso isto aquela aquele aquelas aqueles aquilo ela ele elas eles seu sua seus suas meu minha meus minhas dela dele \
    voce voces nos gente mais menos muito muita muitos muitas cada todo toda todos todas tudo nada algo outra outro outras outros mesmo mesma tambem ainda agora depois antes \
    aqui ali entao assim tipo tal bem bom boa ser sao era eram foi foram sera seja sejam estar estao estava tem tenha tinha tenho temos ter teve ha vai vou vamos pode podem posso \
    deve devem quer quero queria faz fazer faca feito ficar fica fico deixa deixar coloca colocar acho sabe olha cara negocio negocinho coisa coisas trem parada nao sim ne \
    porra caralho merda bosta puta foda puts droga inferno beleza valeu melhor
    """.split(whereSeparator: \.isWhitespace).map(String.init))
}
