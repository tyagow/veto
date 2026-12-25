import Foundation
import MiniBoxCore

/// Checks an answer in English against the text it speaks of, as `PresentationSupport` and the names of `VetoAnswer` do in
/// Portuguese. A name that the text does not have is an invention. An addition that nothing in the text speaks of is cut.
///
/// When it cannot tell, it keeps the sentence: a false drop deletes something true, and the original is one click away.
struct EnglishGrounding: Sendable {
    /// Without accents and capitals: every word, the parts of "PostgreSQL" and "Rota-Verde", and two words written as one.
    private var known = Set<String>()
    /// The ones that have a capital in the text.
    private var capitals = Set<String>()
    /// Common forms of the words, and their first letters, so another form of the same word is found. Only for a text in English.
    private var roots = Set<String>(), beginnings = Set<String>()
    /// The first letters of the main words in a row, with and without the small ones between them: "Service Level Agreement"
    /// has "sla". Any other word breaks the row, or a long text would have every acronym somewhere.
    private var initials = "", mainInitials = ""
    private var acronyms = Set<String>()
    /// What is written in addresses, where a name has no spaces: "ricardo.tavares@vertix.com".
    private var addresses = ""
    /// The words can only be compared in the same language. The names can be compared in any that uses the same letters.
    let isEnglish: Bool
    let clauses: [Clause]

    /// Nil when nothing can be compared: the answers are not in English, or the text has no words or uses other letters.
    /// `also` has names that the model saw outside the text, such as the name of the window and of the person who reads.
    init?(_ source: PresentationSource, also: [String] = [], answers: InterfaceLanguage = .current) {
        guard answers == .english, !source.lines.isEmpty else { return nil }
        self = Self.last.grounding(for: source.lines.joined(separator: "\n"), also: also)
        guard !known.isEmpty else { return nil }
    }

    /// Every piece of a growing answer is checked against the same text, so what was read of the last text is kept.
    private static let last = Last()
    private final class Last: @unchecked Sendable {
        private let lock = NSLock()
        private var text = "", also: [String] = [], grounding = EnglishGrounding()

        func grounding(for text: String, also: [String]) -> EnglishGrounding {
            lock.withLock {
                if self.text != text || self.also != also { (self.text, self.also, grounding) = (text, also, EnglishGrounding(text: text, also: also) ?? EnglishGrounding()) }
                return grounding
            }
        }
    }
    /// Without a word: nothing can be compared.
    private init() { isEnglish = false; clauses = [] }

    init?(text: String, also: [String] = []) {
        let words = Self.words(text)
        guard !words.isEmpty, !Self.hasOtherLetters(text) else { return nil }
        isEnglish = Self.isEnglish(words)
        clauses = isEnglish ? Self.clauses(words) : []
        for list in [words] + also.map(Self.words) { learn(list) }
        for match in text.matches(of: /\S+@\S+|(?:https?:\/\/|www\.)\S+/) { addresses += Self.fold(String(match.output)).filter(\.isLetter) + " " }
    }

    private mutating func learn(_ words: [Word]) {
        var before = ""
        for word in words {
            for part in word.parts {
                known.insert(part)
                if word.isCapital { capitals.insert(part) }
            }
            known.insert(before + word.plain)
            before = word.plain
            if word.isAcronym { acronyms.insert(word.plain) }
            if word.endsSentenceBefore { initials.append(" "); mainInitials.append(" ") }
            let isSmall = Self.isSmall(word), first = isSmall || !EnglishWords.grammar.contains(word.plain) ? word.plain.first ?? " " : " "
            initials.append(first)
            if !isSmall { mainInitials.append(first) }
            guard isEnglish else { continue }
            roots.insert(EnglishWords.root(word.plain))
            if word.plain.count >= 5 { beginnings.insert(String(word.plain.prefix(5))) }
        }
    }

    /// "Bank of America", "Banco do Brasil": an acronym leaves these out.
    private static func isSmall(_ word: Word) -> Bool { word.plain.count <= 3 && !word.isCapital }

    // MARK: Words

    struct Word: Sendable {
        /// As it is in the text, without an "'s".
        let text: String
        /// Without accents, capitals and apostrophes.
        let plain: String
        /// "Rota-Verde" and "PresentationDeck" also count by their parts.
        let parts: [String]
        let isCapital: Bool, isNegation: Bool
        /// The capital may come only from its place: the start of a sentence, of a quote or of what follows ":".
        let isStart: Bool
        /// The marks between the word before and this one.
        let before: String
        /// The number right after it: "1" in "Option 1" and in "Q1", "2.3" in "version 2.3".
        var number = ""

        var isAcronym: Bool { let text = text.hasSuffix("s") ? text.dropLast() : text[...]; return text.count >= 2 && text.allSatisfy(\.isUppercase) }
        /// "GitHub": nobody writes a common word this way.
        var hasInnerCapital: Bool { !isAcronym && isCapital && text.dropFirst().contains(where: \.isUppercase) && text.contains(where: \.isLowercase) }
        /// The dot of "token_cache.ts" ends nothing.
        var endsSentenceBefore: Bool { before.contains("\n") || before.contains { ".!?".contains($0) } && before.contains(where: \.isWhitespace) }
    }

    static func fold(_ text: String) -> String { text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased() }

    private static let titles: Set<String> = ["mr", "mrs", "ms", "dr", "prof", "st", "sr", "sra", "dra"]

    /// "Dr. Prado agrees." is one sentence, and the rule that looks for the end of a sentence cuts it after "Dr.".
    static func withTitles(_ sentences: [String]) -> [String] {
        sentences.reduce(into: []) { out, sentence in
            if let last = out.last, last.hasSuffix("."), !sentence.hasPrefix("\n"), let word = last.split(whereSeparator: \.isWhitespace).last, titles.contains(fold(String(word.dropLast()))) {
                out[out.count - 1] = last + " " + sentence
            } else { out.append(sentence) }
        }
    }

    /// A number after the end of a sentence belongs to the next one.
    private static func firstNumber(_ marks: String) -> String { marks.firstMatch(of: /^[^\n.!?,;:\d]*(\d+(?:[.,:]\d+)*)/).map { String($0.output.1) } ?? "" }

    static func words(_ text: String) -> [Word] {
        var words: [Word] = [], marks = "", isFirst = true
        func isApostrophe(_ character: Character) -> Bool { character == "'" || character == "’" }
        let letters = Array(text)
        var index = 0
        while index < letters.count {
            guard letters[index].isLetter else { marks.append(letters[index]); index += 1; continue }
            var end = index
            while end < letters.count, letters[end].isLetter || isApostrophe(letters[end]) && end + 1 < letters.count && letters[end + 1].isLetter { end += 1 }
            var written = String(letters[index..<end]).replacingOccurrences(of: "’", with: "'")
            let lower = written.lowercased()
            let isNegation = lower.hasSuffix("n't") || EnglishWords.negations.contains(lower)
            for ending in ["'s", "'re", "'ll", "'ve", "'d", "'m"] where lower.hasSuffix(ending) { written = String(written.dropLast(ending.count)) }
            let folded = fold(written), plain = folded.filter(\.isLetter)
            var parts = [plain] + (folded.contains("'") ? folded.split(separator: "'").map(String.init) : [])
            if written.dropFirst().contains(where: \.isUppercase), written.contains(where: \.isLowercase) {
                var part = ""
                for letter in written {
                    if letter.isUppercase, part.last?.isLowercase == true { parts.append(fold(part)); part = "" }
                    part.append(letter)
                }
                parts.append(fold(part))
            }
            // "Dr. Prado" and "J. Prado" go on, and so does what is inside brackets.
            let last = words.last, isShort = marks == ". " && last.map { titles.contains($0.plain) || $0.text.count == 1 && $0.isCapital && $0.plain != "i" } == true
            let isStart = isFirst || !isShort && marks != "." && marks.contains { ".!?:;\n\"“”‘«•*#|>–—[".contains($0) } || marks.hasPrefix(" - ")
            if !words.isEmpty { words[words.count - 1].number = firstNumber(marks) }
            words.append(Word(text: written, plain: plain, parts: parts, isCapital: written.first?.isUppercase == true, isNegation: isNegation, isStart: isStart, before: isShort ? " " : marks))
            marks = ""; isFirst = false; index = end
        }
        if !words.isEmpty { words[words.count - 1].number = firstNumber(marks) }
        // The mark at the end says if it was a question. It goes with an empty word.
        words.append(Word(text: "", plain: "", parts: [], isCapital: false, isNegation: false, isStart: true, before: marks + "\n"))
        return words
    }

    /// Names in Cyrillic, Greek, Arabic or Chinese are written in another way in English.
    private static func hasOtherLetters(_ text: String) -> Bool {
        var all = 0, other = 0
        for letter in text.unicodeScalars where letter.properties.isAlphabetic {
            all += 1
            if letter.value > 0x24F, !(0x1E00...0x1EFF).contains(letter.value) { other += 1 }
        }
        return other * 20 > all
    }

    /// Counted by the small words. A text with parts in two languages is not in English: its words may have been translated.
    private static func isEnglish(_ words: [Word]) -> Bool {
        let own = words.count { EnglishWords.marks.contains($0.plain) }, foreign = words.count { EnglishWords.foreignMarks.contains($0.plain) }
        return own >= 2 && own >= foreign * 8 && own * 8 >= words.count
    }

    // MARK: Names

    /// False when the text has a name that the source does not have. `spoken` is what the reader wrote, when it may be repeated.
    func holdsNames(_ text: String, spoken: String = "", isName: Bool = false) -> Bool {
        let words = Self.words(text).dropLast(), said = Set(Self.words(spoken).flatMap(\.parts))
        guard !words.isEmpty else { return true }
        let shouts = text.count(where: \.isUppercase) * 2 > text.count(where: \.isLetter) && words.count > 1
        let isTitle = shouts || Self.isTitle(words, text), long = longForms(words)
        for (index, word) in words.enumerated() where word.isCapital && !long.contains(index) {
            guard word.plain.count >= 3, !word.parts.allSatisfy(said.contains) else { continue }
            let isSure = EnglishWords.names.contains(word.plain) || EnglishWords.names.contains(String(word.plain.dropLast())) && word.plain.hasSuffix("s")
                || word.hasInnerCapital || isEnglish && !shouts && word.isAcronym && (3...5).contains(word.text.count)
            // Elsewhere the capital says that it is a name, unless the place or the style asks for a capital.
            guard isSure || !isTitle && (!word.isStart || isName && isEnglish) else { continue }
            guard !supports(word), !joins(words, index) else { continue }
            // The role of a person ("Painter") is not a name.
            if isName, word.plain.hasSuffix("er") || word.plain.hasSuffix("or"), !isSure { continue }
            return false
        }
        return true
    }

    /// "Renew the Contract Before the Deadline": the capitals are a style.
    private static func isTitle(_ words: ArraySlice<Word>, _ text: String) -> Bool {
        let main = words.dropFirst().filter { $0.plain.count >= 4 && !EnglishWords.grammar.contains($0.plain) }
        let high = main.count(where: \.isCapital), low = main.count - high
        guard high > 0, text.trimmingCharacters(in: .whitespacesAndNewlines).last.map({ ".!?".contains($0) }) == false else { return false }
        return high >= low * 2
    }

    private func supports(_ word: Word) -> Bool {
        let plain = word.plain
        if known.contains(plain) || word.hasInnerCapital && word.parts.dropFirst().allSatisfy(known.contains) { return true }
        if plain.hasSuffix("s"), known.contains(String(plain.dropLast())) { return true }
        if known.contains(plain + "s") { return true }
        if plain.count >= 4, addresses.contains(plain) { return true }
        let isName = EnglishWords.names.contains(plain)
        if !isName, EnglishWords.isOrdinary(plain) { return true }
        if let others = EnglishWords.otherNames[plain], others.contains(where: known.contains) { return true }
        if word.isAcronym {
            // An acronym of another language has other letters: "PIB" is "GDP".
            if !isEnglish, !isName { return true }
            let letters = plain.hasSuffix("s") && word.text.last == "s" ? String(plain.dropLast()) : plain
            if known.contains(letters) || initials.contains(letters) || mainInitials.contains(letters) { return true }
            // "LONG" is a word said aloud.
            if known.contains(where: { $0.hasPrefix(plain) }) && plain.count >= 4 { return true }
            if word.text.count > 5, !isName { return true }
        }
        if isEnglish, !isName, roots.contains(EnglishWords.root(plain)) { return true }
        // "Alex" and "Alexandre", "Postgres" and "PostgreSQL", "Brazilian" and "Brazil". "Roberta" is not "Roberto".
        for other in capitals where other.first == plain.first {
            let short = min(other.count, plain.count), far = abs(other.count - plain.count)
            if short >= (far >= 3 ? 4 : 5), far >= 3 || !isName, other.hasPrefix(plain) || plain.hasPrefix(other) { return true }
        }
        if !isName, plain.count >= 5, known.contains(where: { $0.hasPrefix(plain) }) { return true }
        // "Moscou" and "Moscow". A person has the same name in every language, so it is not for people.
        guard !isEnglish, !EnglishWords.people.contains(plain), plain.count >= 5 else { return false }
        return capitals.contains { $0.count >= 5 && $0.first == plain.first && Self.isNear(Array($0), Array(plain)) }
    }

    /// "Git Hub" for "GitHub".
    private func joins(_ words: ArraySlice<Word>, _ index: Int) -> Bool {
        index > 0 && known.contains(words[index - 1].plain + words[index].plain) || index + 1 < words.count && known.contains(words[index].plain + words[index + 1].plain)
    }

    /// The words that write in full an acronym of the text: "World Health Organization" for "WHO".
    private func longForms(_ words: ArraySlice<Word>) -> Set<Int> {
        guard !acronyms.isEmpty else { return [] }
        let main = words.indices.filter { !Self.isSmall(words[$0]) }
        var found = Set<Int>()
        for acronym in acronyms where acronym.count <= main.count {
            let letters = Array(acronym)
            for start in 0...(main.count - letters.count) where letters.indices.allSatisfy({ words[main[start + $0]].plain.first == letters[$0] && words[main[start + $0]].isCapital }) {
                found.formUnion(main[start..<start + letters.count])
            }
        }
        return found
    }

    /// At most two letters changed, added or gone.
    private static func isNear(_ one: [Character], _ other: [Character]) -> Bool {
        guard abs(one.count - other.count) <= 2 else { return false }
        var row = Array(0...other.count)
        for i in one.indices {
            var corner = row[0]
            row[0] = i + 1
            for j in other.indices {
                let next = min(row[j] + 1, row[j + 1] + 1, corner + (one[i] == other[j] ? 0 : 1))
                corner = row[j + 1]
                row[j + 1] = next
            }
        }
        return row[other.count] <= 2
    }

    // MARK: Additions

    /// Where an addition may begin. English often has no comma before "because".
    private static func turns(_ text: String) -> [String.Index] {
        text.matches(of: /[,;]\s+(?:but|yet|and|so|because|since|as|while|whereas|which|to|for|without|avoiding)\s|;\s+|(?<word>[^\s,;]+)(?=\sbecause\s)/).compactMap { match in
            guard let word = match.output.word else { return match.range.lowerBound }
            // "Not because of the price" is one thing.
            return ["not", "just", "only", "simply", "partly", "mainly", "even", "is", "was"].contains(word.lowercased()) ? nil : match.range.upperBound
        }
    }

    /// While a sentence is still being written, it shows up to its first addition, because the addition may still be cut.
    static func beforeAddition(_ text: String) -> String {
        let end = turns(text + " ").first.map { min($0, text.endIndex) } ?? text.endIndex
        return String(text[..<end])
    }

    /// The text without the parts that the source says nothing about, as `PresentationSupport.kept` does in Portuguese.
    /// A part goes only when it has four words of its own or more and the text has a quarter of them at most.
    func kept(_ text: String, least: Double = 0.25) -> String {
        // An answer in another language than the one asked for cannot be compared by its words.
        guard isEnglish, Self.words(text).contains(where: { EnglishWords.marks.contains($0.plain) }) else { return text }
        var parts: [Substring] = [], start = text.startIndex
        for turn in Self.turns(text) {
            parts.append(text[start..<turn])
            start = turn
        }
        parts.append(text[start...])
        guard let first = parts.first, share(first) >= min(least, 0.25) else { return "" }
        let kept = first + parts.dropFirst().filter { share($0) > 0.25 }.joined()
        guard kept.count < text.count, let end = text.last, ".!?".contains(end), kept.last != end else { return String(kept) }
        return kept + String(end)
    }

    private func share(_ part: Substring) -> Double {
        let words = Self.words(String(part)).filter { Self.isMain($0) }
        guard words.count >= 4, !part.contains(where: \.isNumber) else { return 1 }
        return Double(words.count { hasWord($0.plain) }) / Double(words.count)
    }

    private static func isMain(_ word: Word) -> Bool { word.plain.count >= 3 && !word.isNegation && !EnglishWords.grammar.contains(word.plain) }

    private func hasWord(_ plain: String) -> Bool {
        known.contains(plain) || roots.contains(EnglishWords.root(plain)) || plain.count >= 5 && beginnings.contains(String(plain.prefix(5)))
    }
}
