import Foundation
import MiniBoxCore

/// The link between the reading and the original: which passages carry each theme, and the exact words that say it.
/// Everything is found on this Mac, by rule. Where no word matches, nothing is marked.
struct VetoProof: Sendable {
    /// One line of the original as it is shown, without the signs of Markdown. `id` is its line number, from 1.
    struct Passage: Identifiable, Sendable {
        let id: Int
        let text: String
        let isHeading: Bool
        /// A greeting, a heading or a signature says nothing that a summary could leave out.
        let counts: Bool
        fileprivate let tokens: [Token]
    }

    enum Kind: Equatable, Sendable {
        /// The same words are in the original.
        case words
        /// The reading names these lines, and none of its words is in them.
        case cited
        case none
    }

    struct Evidence: Equatable, Sendable {
        var kind = Kind.none
        /// The passages, each with the words to mark. In `.cited` the marks are empty.
        var marks: [Int: [Range<String.Index>]] = [:]
        /// Where to look first.
        var best: Int?
        /// From the first passage that is near `best` to the last one, so that all of them can be seen together.
        var near: ClosedRange<Int>?
    }

    let passages: [Passage]
    private(set) var themes: [Evidence] = []
    private(set) var unused: [Int] = []
    private var readers: [Int: [Int]] = [:]
    private let places: [Int: Int]
    /// Where each number that only one subject would have is written.
    private let stated: [String: [Int]]

    /// A picture has no words to mark, and a few lines are read at once.
    static func helps(_ source: PresentationSource?) -> Bool {
        guard let source, source.image == nil, source.lines.count >= 4 else { return false }
        var size = 0
        for line in source.lines {
            size += line.utf8.count
            if size >= 240 { return true }
        }
        return false
    }

    init(_ lines: [String]) {
        passages = lines.enumerated().compactMap { Self.passage($0.element, id: $0.offset + 1) }
        places = Dictionary(uniqueKeysWithValues: passages.enumerated().map { ($0.element.id, $0.offset) })
        var stated: [String: [Int]] = [:]
        for passage in passages {
            for token in passage.tokens where token.isStrong && stated[token.key]?.last != passage.id { stated[token.key, default: []].append(passage.id) }
        }
        self.stated = stated
    }

    init(_ source: PresentationSource, _ themes: [PresentationTheme]) {
        self.init(source.lines)
        read(themes, in: source)
    }

    /// The original is taken apart once. Each new version of the list only looks for its own words.
    mutating func read(_ list: [PresentationTheme], in source: PresentationSource) {
        themes = list.map { theme in
            let cited = theme.lines + theme.items.map(\.line).filter { $0 > 0 }
            return evidence(for: [theme.title, theme.line] + (theme.conditions ?? []), more: [theme.why, theme.action] + theme.items.flatMap { [$0.label, $0.value, $0.sentence] },
                            lines: cited.isEmpty ? source.evidence(for: theme) : cited)
        }
        readers = [:]
        for (index, theme) in themes.enumerated() {
            for line in theme.marks.keys { readers[line, default: []].append(index) }
        }
        unused = list.isEmpty ? [] : passages.filter { $0.counts && readers[$0.id] == nil }.map(\.id)
    }

    subscript(line: Int) -> Passage? { places[line].map { passages[$0] } }

    func readers(of line: Int) -> [Int] { readers[line] ?? [] }

    /// `said` is what is on screen, so its words are the ones to mark. `more` only helps when none of those is in the lines.
    func evidence(for said: [String], more: [String] = [], lines: [Int]) -> Evidence {
        let cited = Set(lines).filter { places[$0] != nil }
        var found = Evidence()
        for texts in [said, said + more] where found.marks.isEmpty {
            let wanted = Wanted(texts)
            guard !wanted.isEmpty else { continue }
            var score: [Int: Int] = [:]
            // The reading can name the wrong line. The number itself finds the right one, unless it is all over the text.
            let numbered = wanted.strong.flatMap { stated[$0] ?? [] }.filter { line in self[line]?.tokens.contains { wanted.states($0) } == true }
            for line in cited.union(numbered.count <= 12 ? numbered : []) {
                guard let passage = self[line] else { continue }
                let isCited = cited.contains(line)
                let match = Self.match(wanted, in: passage)
                guard !match.ranges.isEmpty else { continue }
                found.marks[passage.id] = match.ranges
                score[passage.id] = match.score + (isCited ? 4 : 0)
            }
            found.best = score.min { ($1.value, $0.key) < ($0.value, $1.key) }?.key
        }
        if found.marks.isEmpty {
            guard let first = cited.min() else { return found }
            found.kind = .cited
            found.marks = Dictionary(uniqueKeysWithValues: cited.map { ($0, []) })
            found.best = first
        } else {
            found.kind = .words
            // What the reading names beside the proof is part of it, without a mark.
            for line in cited where found.marks[line] == nil { found.marks[line] = [] }
        }
        if let best = found.best {
            let near = found.marks.keys.filter { abs($0 - best) <= 6 }
            found.near = (near.min() ?? best)...(near.max() ?? best)
        }
        return found
    }

    // MARK: - Words

    fileprivate enum Unit: Sendable { case none, percent, money }

    fileprivate struct Token: Sendable {
        let range: Range<String.Index>
        /// The word without accents and in small letters, or the number as a key.
        let key: String
        let isNumber: Bool
        var unit = Unit.none
        var isName = false

        /// A number that only this subject would have. "3" or "2026" can be anywhere.
        var isStrong: Bool {
            guard isNumber else { return false }
            if unit != .none { return true }
            guard let value = Double(key) else { return key.count > 3 }
            return value.rounded() != value || (value >= 100 && !(1900...2100).contains(value))
        }
        var isContent: Bool { isNumber || (key.count > 2 && !VetoProof.common.contains(key)) }
    }

    private struct Wanted {
        var numbers: [String: [Unit]] = [:]
        var strong: Set<String> = []
        var words: Set<String> = []
        /// Longer words by their first letters, so "renovar" finds "renove".
        var stems: [String: [String]] = [:]
        var joining: Set<String> = []
        var isEmpty: Bool { numbers.isEmpty && words.isEmpty }

        init(_ texts: [String]) {
            for text in texts {
                for token in VetoProof.tokens(of: text) {
                    if token.isNumber {
                        numbers[token.key, default: []].append(token.unit)
                        if token.isStrong { strong.insert(token.key) }
                    } else if token.isContent {
                        if words.insert(token.key).inserted, token.key.count >= 5 { stems[String(token.key.prefix(5)), default: []].append(token.key) }
                    } else { joining.insert(token.key) }
                }
            }
        }

        func has(_ token: Token) -> Bool {
            if token.isNumber {
                guard let units = numbers[token.key] else { return false }
                return units.contains { $0 == token.unit || $0 == .none || token.unit == .none }
            }
            guard token.isContent else { return false }
            if words.contains(token.key) { return true }
            guard token.key.count >= 5, let near = stems[String(token.key.prefix(5))] else { return false }
            return near.contains { word in
                let shared = zip(word, token.key).prefix { $0 == $1 }.count
                return shared * 10 >= max(word.count, token.key.count) * 7
            }
        }

        func states(_ token: Token) -> Bool { token.isNumber && strong.contains(token.key) && has(token) }
    }

    /// One common word proves nothing. A line needs a name, a number of its own, or two words together.
    private static func match(_ wanted: Wanted, in passage: Passage) -> (ranges: [Range<String.Index>], score: Int) {
        let tokens = passage.tokens
        var hits = tokens.indices.filter { i in
            guard wanted.has(tokens[i]) else { return false }
            // The month of another day is another date: "11 de janeiro" does not say "5 de janeiro".
            // The same for "January 11" and "11 January".
            guard months.contains(tokens[i].key) else { return true }
            let before = i > 1 && ["de", "of"].contains(tokens[i - 1].key) ? i - 2 : i - 1
            let days = [before, i + 1].filter { tokens.indices.contains($0) && isDay(tokens[$0]) }
            return days.isEmpty || days.contains { wanted.has(tokens[$0]) }
        }
        // "3" alone is anywhere. It says something only with the word beside it: "3 parcelas", "5 de janeiro".
        let all = Set(hits)
        hits = hits.filter { i in
            guard tokens[i].isNumber, !tokens[i].isStrong else { return true }
            let next = tokens[(i + 1)...].firstIndex(where: \.isContent), last = tokens[..<i].lastIndex(where: \.isContent)
            return [next, last].contains { $0.map { all.contains($0) && abs($0 - i) <= 2 } == true }
        }
        let strong = hits.filter { tokens[$0].isStrong }.count, names = hits.filter { tokens[$0].isName }.count
        guard strong + names > 0 || Set(hits.map { tokens[$0].key }).count >= 2 else { return ([], 0) }
        var ranges: [Range<String.Index>] = [], last: Int?, words: [[Int]] = []
        for hit in hits {
            // "R$ 7.440 a menos por mês" is one mark, when the small words between are also in the reading.
            if let last, let range = ranges.last, hit - last <= 4, range.upperBound <= tokens[hit].range.lowerBound,
               tokens[(last + 1)..<hit].allSatisfy({ !$0.isNumber && wanted.joining.contains($0.key) }),
               passage.text[range.upperBound..<tokens[hit].range.lowerBound].allSatisfy({ $0.isLetter || $0 == " " || $0 == "/" || $0 == ":" || $0 == "-" }) {
                ranges[ranges.count - 1] = range.lowerBound..<tokens[hit].range.upperBound
                words[words.count - 1].append(hit)
            } else {
                ranges.append(tokens[hit].range)
                words.append([hit])
            }
            last = hit
        }
        // A word that is already in a whole phrase of the passage is not marked alone again.
        let inPhrase = Set(words.filter { $0.count > 1 }.joined().map { tokens[$0].key })
        ranges = zip(ranges, words).filter { $1.count > 1 || tokens[$1[0]].isStrong || !inPhrase.contains(tokens[$1[0]].key) }.map(\.0)
        return (ranges, strong * 3 + names * 2 + hits.count)
    }

    private static let months: Set<String> = ["janeiro", "fevereiro", "marco", "abril", "maio", "junho", "julho", "agosto", "setembro", "outubro", "novembro", "dezembro",
                                               "january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december",
                                               "jan", "feb", "mar", "apr", "jun", "jul", "aug", "sep", "sept", "oct", "nov", "dec"]
    private static func isDay(_ token: Token) -> Bool { token.isNumber && token.unit == .none && Double(token.key).map { (1...31).contains($0) } == true }
    private static let common: Set<String> = Set("""
    a o as os um uma uns umas de do da dos das em no na nos nas por pelo pela pelos pelas para pra com sem sob sobre ate entre e ou mas nem que se como quando
    onde quem qual quais cujo porque pois entao assim ja ainda so tambem mais menos muito muita muitos muitas pouco todo toda todos todas cada outro outra outros outras
    esse essa esses essas desse dessa desses dessas deste desta nesse nessa neste nesta disso nisso este esta estes estas isso isto aquele aquela aquilo ele ela eles elas eu voce voces nos nosso nossa nossos seu sua seus suas meu minha lhe
    ser sao era eram foi foram sera seria esta estao estava estar tem tinha ter teve tendo ha houve haver faz fazer feito fez pode podem poder deve devem vai vao vou ir
    nao sim aqui ali la agora depois antes hoje contra dele dela deles delas num numa ao aos mesmo mesma
    the an and or of to in on at by for with from is are was were be been it its this that these those as if not no your you we our they their he she his her
    has have had will would can could should than then more less
    """.split(whereSeparator: \.isWhitespace).map(String.init))

    /// A plain pass over the characters: a text of thousands of lines is taken apart before the list appears.
    private static func tokens(of text: String) -> [Token] {
        var tokens: [Token] = [], starts = true
        let all = text.unicodeScalars
        var i = all.startIndex
        while i < all.endIndex {
            let scalar = all[i]
            if isDigit(scalar) {
                var end = i, next = i
                while next < all.endIndex {
                    if isDigit(all[next]) { next = all.index(after: next); end = next; continue }
                    guard all[next] == "." || all[next] == "," else { break }
                    let after = all.index(after: next)
                    guard after < all.endIndex, isDigit(all[after]) else { break }
                    next = after
                }
                var range = i..<end, unit = Unit.none
                var sign = i
                if sign > all.startIndex, isSpace(all[all.index(before: sign)]) { sign = all.index(before: sign) }
                if sign > all.startIndex, all[all.index(before: sign)] == "$" || all[all.index(before: sign)] == "€" {
                    sign = all.index(before: sign)
                    if all[sign] == "$" { while sign > all.startIndex, isLetter(all[all.index(before: sign)]) || isAccent(all[all.index(before: sign)]) { sign = all.index(before: sign) } }
                    range = sign..<end
                    unit = .money
                    // The letters of "R$" are already there as a word.
                    if let last = tokens.last, last.range.lowerBound >= sign { tokens.removeLast() }
                }
                var after = end
                if after < all.endIndex, isSpace(all[after]) { after = all.index(after: after) }
                if unit == .none, after < all.endIndex, all[after] == "%" {
                    range = i..<all.index(after: after)
                    unit = .percent
                }
                tokens.append(Token(range: range, key: MiniBoxNumberKey.key(text[i..<end]), isNumber: true, unit: unit))
                starts = false
                i = range.upperBound
            } else if isLetter(scalar) {
                let start = i
                var key = ""
                while i < all.endIndex, isLetter(all[i]) || isAccent(all[i]) {
                    if !isAccent(all[i]) { fold(all[i], into: &key) }
                    i = all.index(after: i)
                }
                let isName = !starts && scalar.properties.isUppercase
                tokens.append(Token(range: start..<i, key: key, isNumber: false, isName: isName && key.count > 2 && !common.contains(key)))
                starts = false
            } else {
                // The first word of a sentence has a capital letter without being a name.
                if ".!?:|•·\"“".unicodeScalars.contains(scalar) { starts = true }
                i = all.index(after: i)
            }
        }
        return tokens
    }

    private static func isDigit(_ scalar: Unicode.Scalar) -> Bool { scalar.value >= 48 && scalar.value <= 57 }
    private static func isSpace(_ scalar: Unicode.Scalar) -> Bool { scalar == " " || scalar.value == 0xA0 }
    private static func isAccent(_ scalar: Unicode.Scalar) -> Bool { (0x300...0x36F).contains(scalar.value) }
    private static func isLetter(_ scalar: Unicode.Scalar) -> Bool {
        let value = scalar.value
        if value < 128 { return (value >= 97 && value <= 122) || (value >= 65 && value <= 90) }
        return scalar.properties.isAlphabetic
    }

    private static func plain(_ scalar: Unicode.Scalar) -> String {
        String(scalar).folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
    }
    /// The letters with accents of Portuguese and its neighbours, ready.
    private static let folded: [Unicode.Scalar: String] = Dictionary(uniqueKeysWithValues: (0xC0...0xFF).compactMap(Unicode.Scalar.init).map { ($0, plain($0)) })

    private static func fold(_ scalar: Unicode.Scalar, into key: inout String) {
        if scalar.value < 128 {
            key.unicodeScalars.append(scalar.value <= 90 ? Unicode.Scalar(scalar.value + 32)! : scalar)
        } else {
            key += folded[scalar] ?? plain(scalar)
        }
    }

    // MARK: - The original as text

    /// A line without the signs of Markdown. Nil when nothing else is in it.
    static func shown(_ line: String) -> String? { plain(line)?.text }

    private static func plain(_ line: String) -> (text: String, isHeading: Bool)? {
        var text = Substring(line), isHeading = false
        if text.first == "#" {
            let rest = text.drop { $0 == "#" }
            if rest.first == " " { text = rest.dropFirst(); isHeading = true }
        } else if text.first == ">" {
            text = text.dropFirst()
        } else if text.hasPrefix("- ") || text.hasPrefix("* ") {
            text = "•" + text.dropFirst()
        }
        var plain = String(text).trimmingCharacters(in: .whitespaces)
        if plain.first == "|" {
            plain = plain.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: "  ·  ")
        }
        if plain.contains("*") || plain.contains("`") {
            plain = plain.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
        }
        if plain.contains("](") { plain = plain.replacing(/\[([^\]]+)\]\([^)]*\)/) { String($0.output.1) } }
        // A rule or the line under the heads of a table.
        guard plain.unicodeScalars.contains(where: { isDigit($0) || isLetter($0) }) else { return nil }
        return (plain, isHeading)
    }

    private static func passage(_ line: String, id: Int) -> Passage? {
        guard let (plain, isHeading) = plain(line) else { return nil }
        let tokens = tokens(of: plain)
        return Passage(id: id, text: plain, isHeading: isHeading, counts: !isHeading && (tokens.filter(\.isContent).count >= 3 || tokens.contains(where: \.isStrong)), tokens: tokens)
    }
}
