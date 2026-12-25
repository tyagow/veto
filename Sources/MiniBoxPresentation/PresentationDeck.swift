import CoreGraphics
import Foundation
import MiniBoxCore

// The data of the full-screen presentation (⌥⇧P, ⌥⇧C). The private model says what each piece of information is; this file
// checks it against the source and picks the template. Nothing here draws.

/// What the person asked to see: numbered lines of text, and the picture when there is one.
package struct PresentationSource: Codable, Equatable, Sendable {
    package enum Kind: String, CaseIterable, Codable, Sendable { case screen, clipboard, selection, window }

    package var kind: Kind
    package var name: String
    package var lines: [String]
    /// The evidence lines drop whitespace and split long paragraphs. Markdown needs the original layout.
    private var formattedText: String?
    var originalText: String { formattedText ?? lines.joined(separator: "\n") }
    private(set) var clipboardStart: Int?
    package var image: Data?
    var imageSize: CGSize?
    /// Older history entries may contain only the beginning of the original.
    var wasTruncated = false

    package init(kind: Kind, name: String, text: String, image: Data? = nil, imageSize: CGSize? = nil) {
        self.kind = kind
        self.name = name
        self.image = image?.isEmpty == false ? image : nil
        self.imageSize = imageSize
        lines = Self.split(text)
        if text != lines.joined(separator: "\n") { formattedText = text }
    }

    /// A short window can be the question to a long copy. A window with a text of its own is the subject, and a copy
    /// longer than this would only take its place and make the reader wait. The copy has a shortcut of its own.
    private var isQuestion: Bool { originalText.count < 1_500 }

    /// A password said in a sentence, the number of a card, or one word of mixed letters and digits. It is a guess on the safe
    /// side: the window goes alone, and the copy still has its own shortcut.
    static func mayHoldPassword(_ text: String) -> Bool {
        let hasDigit = text.contains(where: \.isNumber)
        if hasDigit, text.contains(/\b(?:senhas?|passwords?|passcode|passphrase|pin|cvv|cvc)\b/.ignoresCase()) { return true }
        if text.contains(/\d(?:[ -]?\d){12,18}/) { return true }
        return hasDigit && text.count >= 8 && !text.contains(where: \.isWhitespace) && text.contains(where: \.isUppercase) && text.contains(where: \.isLowercase)
    }

    /// Only a relevant, non-duplicate copy can enter the presentation and its history.
    func includingClipboard(_ text: String, related: @Sendable (String, String) async -> Bool?) async -> Self {
        guard kind == .screen, !lines.isEmpty, !wasTruncated else { return self }
        guard !text.isEmpty, text.count <= 8_000 || isQuestion, redactLikelySecrets(text) == text else { return self }
        // A password, a link or an address says nothing about the window, and a password never goes to a model.
        guard CopiedThing.of(text) == nil, !Self.mayHoldPassword(text) else { return self }
        func words(_ value: String) -> [String] {
            value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
                .replacingOccurrences(of: #"\b([a-z]{2,})-(\d{2,})\b"#, with: "$1$2", options: .regularExpression)
                .split { !$0.isLetter && !$0.isNumber }.map(String.init)
        }
        let screen = words(lines.joined(separator: " ")), copied = words(text)
        guard !copied.isEmpty, !(" " + screen.joined(separator: " ") + " ").contains(" " + copied.joined(separator: " ") + " ") else { return self }
        // Copied from this same window, with other marks or without a part of it.
        func runs(_ words: [String]) -> Set<String> { Set(words.indices.dropLast(4).map { words[$0..<$0 + 5].joined(separator: " ") }) }
        let copiedRuns = runs(copied)
        if copiedRuns.count >= 5, copiedRuns.intersection(runs(screen)).count * 2 >= copiedRuns.count { return self }
        let common: Set<String> = ["para", "como", "pela", "pelo", "esse", "essa", "isso", "esta", "este", "voce", "mais", "sobre", "texto", "projeto", "quando", "with", "from", "that", "this", "your", "https", "http", "email"]
        let shared = Set(screen).intersection(copied).subtracting(common)
        let terms = shared.filter { $0.count >= 4 && $0.contains(where: \.isLetter) }
        let identifier = terms.contains { $0.count >= 5 && $0.contains(where: \.isNumber) }
        // The words decide at once. Asking the model takes 2 s, and the person is waiting for the window they pointed at.
        if !identifier, !isQuestion {
            let own = Set(copied).subtracting(common).filter { $0.count >= 4 && $0.contains(where: \.isLetter) }
            guard terms.count >= max(3, own.count / 3) else { return self }
        } else if !identifier {
            let overlap = terms.count >= 2 || (!terms.isEmpty && shared.contains { $0.count >= 4 && $0.allSatisfy(\.isNumber) })
            let match = await related(originalText, text)
            guard !Task.isCancelled, match ?? overlap else { return self }
        }
        var result = Self(kind: kind, name: name, text: originalText + "\n\n## Texto copiado\n\n" + text, image: image, imageSize: imageSize)
        guard result.lines.count > lines.count + 1 else { return self }
        result.clipboardStart = lines.count + 1
        return result
    }

    package var isEmpty: Bool { lines.isEmpty && image == nil }

    /// One idea per line: a long paragraph becomes sentences, so a highlight marks a sentence and not a wall of text.
    static func split(_ text: String) -> [String] {
        var out: [String] = []
        text.enumerateLines { raw, _ in
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { return }
            guard line.count > 220 else { out.append(line); return }
            var sentences: [String] = []
            line.enumerateSubstrings(in: line.startIndex..., options: .bySentences) { sentence, _, _, _ in
                let clean = sentence?.trimmingCharacters(in: .whitespaces) ?? ""
                if !clean.isEmpty { sentences.append(clean) }
            }
            for sentence in sentences.isEmpty ? [line] : sentences { out += chunks(sentence) }
        }
        return out
    }

    /// Text with no sentence marks (a log, a minified file) still fits the line budget.
    private static func chunks(_ text: String, limit: Int = 600) -> [String] {
        var rest = Substring(text), out: [String] = []
        while let edge = rest.index(rest.startIndex, offsetBy: limit, limitedBy: rest.endIndex), edge < rest.endIndex {
            let head = rest[..<edge]
            let cut = head.lastIndex(of: " ") ?? head.endIndex
            let end = cut > rest.startIndex ? cut : head.endIndex
            out.append(String(rest[..<end]))
            rest = rest[end...].drop { $0 == " " }
        }
        if !rest.isEmpty { out.append(String(rest)) }
        return out
    }
}

/// The kind of information, named by the model. These are the categories of the library.
enum PresentationNature: String, CaseIterable, Codable, Sendable, Identifiable {
    case tarefa, decisao, comparacao, numeros, tempo, causa, passos, conceito, lista, imagem
    var id: String { rawValue }

    var title: String {
        switch self {
        case .tarefa: L("O que fazer")
        case .decisao: L("Opções")
        case .comparacao: L("Comparação")
        case .numeros: L("Números")
        case .tempo: L("Linha do tempo")
        case .causa: L("Causa e efeito")
        case .passos: L("Passos")
        case .conceito: L("Ideia")
        case .lista: L("Lista")
        case .imagem: L("Imagem")
        }
    }
}

/// How a theme is shown. The reader picks the ones they like, for each category.
enum PresentationTemplate: String, CaseIterable, Sendable, Identifiable {
    case sentence, worlds, wheel, machine, reason, next, page
    var id: String { rawValue }

    var title: String {
        switch self {
        case .sentence: L("Uma frase por vez")
        case .worlds: L("Dois mundos")
        case .wheel: L("Roda do tempo")
        case .machine: L("Maquininha")
        case .reason: L("Contexto e tarefa")
        case .next: L("Só a próxima")
        case .page: L("Tudo numa página")
        }
    }

    var summary: String {
        switch self {
        case .sentence: L("Uma frase grande e um desenho que muda com ela.")
        case .worlds: L("As duas opções no mesmo lugar. Só muda o que é diferente.")
        case .wheel: L("A data fica no centro. O tempo acende em volta.")
        case .machine: L("Cada passo é uma máquina que trabalha na sua vez.")
        case .reason: L("Primeiro o que aconteceu. Depois o que isso pede de você.")
        case .next: L("Uma tarefa na tela. A seguinte aparece no mesmo lugar.")
        case .page: L("A lista fica parada. A marca passa e abre o motivo.")
        }
    }

    var categories: [PresentationNature] {
        switch self {
        case .sentence: PresentationNature.allCases
        case .worlds: [.decisao, .comparacao]
        case .wheel: [.tempo]
        case .machine: [.passos]
        case .reason: [.tarefa]
        case .next, .page: [.tarefa, .passos]
        }
    }

    /// The light page, for what has to be done.
    var isPage: Bool { [.reason, .next, .page].contains(self) }
}

struct PresentationItem: Codable, Equatable, Sendable {
    var label: String
    var value = ""
    var note = ""
    /// The whole point said in one short sentence.
    var sentence = ""
    /// Of a task: what happened that makes it necessary, and who waits for it.
    var context = ""
    var who = ""
    /// 1-based line of the source that says it. Zero when the model gave none.
    var line = 0
    /// The number is in the picture and not in the text, so the screen says where it came from.
    var fromImage = false
    // Optional so existing history keeps its original data.
    var group: String?
    var form: ReadingForm?
    var fromPrevious: String?
}

/// The model describes relationships independently of the library's subject tags.
enum ReadingForm: String, Codable, Sendable {
    case cartoes, barras, fluxo, lista, destaque
}

struct ReadingBlock: Identifiable {
    let id: Int
    let title: String
    let form: ReadingForm
    var range: Range<Int>
}

extension PresentationTheme {
    /// Keep the source indices intact for opening a point and returning to its evidence.
    var blocks: [ReadingBlock] {
        let fallback: ReadingForm = switch nature {
        case .tempo, .passos, .causa: .fluxo
        case .numeros, .comparacao: .barras
        case .tarefa, .lista: .lista
        default: .cartoes
        }
        var result: [ReadingBlock] = []
        for (i, item) in items.enumerated() {
            let group = item.group ?? ""
            let form = item.form ?? result.last?.form ?? fallback
            if let last = result.last, last.form == form, group.isEmpty || last.title == group {
                result[result.count - 1].range = last.id..<(i + 1)
            } else {
                result.append(ReadingBlock(id: i, title: group, form: form, range: i..<(i + 1)))
            }
        }
        return result
    }
}

/// One line of a comparison: the same attribute in each option.
struct PresentationRow: Codable, Equatable, Sendable {
    var label: String
    var values: [String]
}

struct PresentationTheme: Codable, Equatable, Sendable, Identifiable {
    var id: Int
    var title: String
    var line = ""
    var nature: PresentationNature
    /// What the reader must know before acting: time, cost, deadline, requirement. Optional for the older history.
    var conditions: [String]?
    var items: [PresentationItem] = []
    var rows: [PresentationRow] = []
    var why = ""
    var action = ""
    /// 1-based lines of the source that prove the theme.
    var lines: [Int] = []
    /// Only its name and its sentence came with the map. Its points are still on the way.
    var isBrief = false
    var supporting: Bool?

    /// A template is only used with the data its drawing needs. The sentence can always be shown.
    func works(_ template: PresentationTemplate) -> Bool {
        guard template.categories.contains(nature) else { return false }
        return switch template {
        case .sentence: true
        case .worlds: items.count == 2 && rows.count >= 2 && rows.contains { $0.values[0] != $0.values[1] }
        case .wheel: items.filter { !$0.value.isEmpty }.count >= 2
        case .machine: (2...8).contains(items.count)
        case .reason: items.contains { !$0.context.isEmpty }
        case .next: !items.isEmpty
        case .page: (2...6).contains(items.count)
        }
    }
}

struct PresentationImageReading: Codable, Equatable, Sendable {
    /// "grafico", "tabela", "tela", "diagrama", "foto" or "documento", in the model's words.
    var kind: String
    var summary: String
    var readings: [PresentationItem] = []

    private var plainKind: String { kind.folding(options: .diacriticInsensitive, locale: nil).lowercased() }

    /// The picture itself is what matters, and not only the place where the words were.
    var comesFirst: Bool { ["grafico", "tabela", "diagrama", "foto"].contains(plainKind) }

    var kindTitle: String {
        switch plainKind {
        case "grafico": L("Gráfico")
        case "tabela": L("Tabela")
        case "tela": L("Tela")
        case "diagrama": L("Diagrama")
        case "foto": L("Foto")
        case "documento": L("Documento")
        default: L("Imagem")
        }
    }
}

package struct PresentationDeck: Codable, Equatable, Sendable {
    var essence = ""
    /// What the reader has to know, in whole sentences. With the headline it is the first page, and it is enough by itself.
    /// Nil in what was read before it existed.
    var core: [String]?
    /// What the text needs from the reader, when the headline does not say it.
    var ask: String?
    /// The answer that came with the reading. Without anyone to answer it is empty; nil when the model did not say.
    var reply: PresentationAnswer?
    var image: PresentationImageReading?
    var themes: [PresentationTheme] = []
    /// Original line numbers retained across passes, also used for review and replies.
    var evidenceLines: [Int]?
}

// MARK: - Numbers

package enum PresentationNumber {
    static func value(_ token: Substring) -> Double? { MiniBoxNumberKey.value(token) }
    static func key(_ token: Substring) -> String { MiniBoxNumberKey.key(token) }
    static func keys(in text: String) -> [String] { MiniBoxNumberKey.keys(in: text) }

    private static let words: [String: Int] = [
        "um": 1, "uma": 1, "dois": 2, "duas": 2, "tres": 3, "quatro": 4, "cinco": 5, "seis": 6, "sete": 7, "oito": 8,
        "nove": 9, "dez": 10, "onze": 11, "doze": 12, "quinze": 15, "vinte": 20, "trinta": 30,
        "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
        "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16, "seventeen": 17, "eighteen": 18, "nineteen": 19,
        "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90,
    ]

    /// Every number a text states, in digits or in words.
    package static func stated(in text: String) -> Set<String> {
        var found = Set(keys(in: text))
        let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
        for number in spelled(in: folded) { found.insert("\(Double(number))") }
        return found
    }

    /// The numbers in words of a folded text. "Twenty-four" is one number, not a twenty and a four.
    private static func spelled(in folded: String) -> [Int] {
        let tens: Set = ["twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"], units: Set = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine"]
        var found: [Int] = [], ten: Int?
        for word in folded.split(whereSeparator: { !$0.isLetter }).map(String.init) {
            guard let number = words[word] else { ten = nil; continue }
            if let whole = ten, units.contains(word) { found[found.count - 1] = whole + number; ten = nil } else { found.append(number); ten = tens.contains(word) ? number : nil }
        }
        return found
    }

    /// "$6,800" in an English text is six thousand. In a Portuguese sentence it reads as six and eighty, so it becomes "$6.800",
    /// and "9.2 million" becomes 9,2. Only a number that is written that way in the source changes, never a version or a date.
    /// An answer in English keeps the numbers as the source has them.
    static func inPortuguese(_ text: String, from source: String, answers: InterfaceLanguage = .current) -> String {
        guard answers != .english else { return text }
        func same(_ number: Substring, _ written: String) -> String { source.contains(number) ? written : String(number) }
        return text.replacing(/(^|[^\d.,])([1-9]\d{0,2}(?:,\d{3})+)(?![\d,])/) { $0.output.1 + same($0.output.2, $0.output.2.replacingOccurrences(of: ",", with: ".")) }
            .replacing(/((?:\$|€|£)\s?\d+\.\d{2})(?![\d.])/) { same($0.output.1, $0.output.1.replacingOccurrences(of: ".", with: ",")) }
            .replacing(/(^|[^\d.,])(\d+\.\d+)(?=\s?(?:%|mil\b|milh|bilh))/) { $0.output.1 + same($0.output.2, $0.output.2.replacingOccurrences(of: ".", with: ",")) }
    }

    /// The numbers a sentence of the model claims. Small counts in words ("as duas opções") are its own way of speaking.
    package static func claimed(in text: String) -> [String] {
        let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
        return keys(in: text) + spelled(in: folded).filter { $0 > 4 }.map { "\(Double($0))" }
    }

    /// The single number of a value and its unit: "R$ 18,40" → (18.4, "r$"). Nil when it has none or more than one.
    static func measure(_ text: String) -> (value: Double, unit: String)? {
        let found = text.matches(of: MiniBoxNumberKey.pattern)
        guard found.count == 1, let match = found.first, let number = value(match.output) else { return nil }
        let before = text[..<match.range.lowerBound], after = text[match.range.upperBound...]
        let negative = before.last == "-" || before.last == "−"
        let unit = (before + " " + after).filter { $0 != "-" && $0 != "−" && $0 != "+" }
            .split(separator: " ").joined(separator: " ").lowercased()
        return (negative ? -number : number, unit)
    }
}

// MARK: - Reading the model

extension PresentationDeck {
    /// Reads what has arrived so far. A theme appears when its object is complete, so the cards come one by one.
    static func parse(_ raw: String) -> PresentationDeck {
        var deck = PresentationDeck()
        if let match = raw.firstMatch(of: /"essencia"\s*:\s*("(?:\\.|[^"\\])*")/),
           let text = try? JSONDecoder().decode(String.self, from: Data(match.output.1.utf8)) {
            deck.essence = clean(text)
        }
        if let start = raw.firstMatch(of: /"pontos"\s*:\s*\[/)?.range.upperBound {
            // Each sentence appears as soon as it is whole.
            let found = raw[start...].prefixMatch(of: /(?:\s*"(?:\\.|[^"\\])*"\s*,?)*/)?.output ?? ""
            let points = found.matches(of: /"(?:\\.|[^"\\])*"/).compactMap { try? JSONDecoder().decode(String.self, from: Data($0.output.utf8)) }
                .map(clean).filter { !$0.isEmpty }
            if !points.isEmpty { deck.core = Array(points.prefix(3)) }
        }
        if let match = raw.firstMatch(of: /"voce"\s*:\s*("(?:\\.|[^"\\])*")/),
           let text = try? JSONDecoder().decode(String.self, from: Data(match.output.1.utf8)), !clean(text).isEmpty {
            deck.ask = clean(text)
        }
        if let start = raw.firstMatch(of: /"resposta"\s*:\s*(?=\{)/)?.range.upperBound, let (fields, _) = object(in: raw, from: start) {
            deck.reply = PresentationAnswer(fields)
        }
        if let start = raw.firstMatch(of: /"imagem"\s*:\s*(?=\{)/)?.range.upperBound,
           let (object, _) = object(in: raw, from: start) {
            let reading = PresentationImageReading(kind: text(object["tipo"]), summary: text(object["resumo"]),
                                                   readings: items(object["leituras"]))
            if !reading.summary.isEmpty || !reading.readings.isEmpty { deck.image = reading }
        }
        guard var cursor = raw.firstMatch(of: /"temas"\s*:\s*\[/)?.range.upperBound else { return deck }
        while let open = raw[cursor...].firstIndex(where: { $0 == "{" || $0 == "]" }), raw[open] == "{" {
            var arriving = false, found = object(in: raw, from: open)
            // What to do and why come before the points, so the line is readable while the rest is still being written.
            if found == nil, let points = raw[open...].firstMatch(of: /,\s*"itens"\s*:/)?.range.lowerBound {
                let head = raw[open..<points] + "}"
                found = object(in: String(head), from: head.startIndex).map { ($0.0, raw.endIndex) }
                arriving = true
            }
            guard let (fields, end) = found else { break }
            cursor = end
            let title = text(fields["titulo"])
            guard !title.isEmpty else { continue }
            let nature = text(fields["natureza"]).folding(options: .diacriticInsensitive, locale: nil).lowercased()
            deck.themes.append(PresentationTheme(
                id: Self.themeID(deck.themes.count), title: title, line: text(fields["frase"]),
                nature: PresentationNature(rawValue: nature) ?? .conceito, conditions: conditions(fields["condicoes"]), items: items(fields["itens"]),
                why: text(fields["porque"]), action: text(fields["acao"]),
                lines: (fields["linhas"] as? [Any] ?? []).compactMap { Int(text($0)) },
                supporting: fields["apoio"] as? Bool))
            let index = deck.themes.count - 1
            let count = deck.themes[index].items.count
            deck.themes[index].rows = rows(fields["quadro"], count: count)
            deck.themes[index].isBrief = arriving
        }
        return deck
    }

    /// The balanced JSON object that starts at `start`, or nil while it is still arriving.
    package static func object(in raw: String, from start: String.Index) -> ([String: Any], String.Index)? {
        var depth = 0, quoted = false, escaped = false
        var index = start
        while index < raw.endIndex {
            let character = raw[index]
            let next = raw.index(after: index)
            if escaped { escaped = false }
            else if quoted { if character == "\\" { escaped = true } else if character == "\"" { quoted = false } }
            else if character == "\"" { quoted = true }
            else if character == "{" { depth += 1 }
            else if character == "}" {
                depth -= 1
                if depth == 0 {
                    let value = try? JSONSerialization.jsonObject(with: Data(raw[start..<next].utf8))
                    return ((value as? [String: Any]) ?? [:], next)
                }
            }
            index = next
        }
        return nil
    }

    /// The points of one subject of the map, from an answer of their own. Nil when it brought none, or none that holds.
    func detailed(_ id: Int, with raw: String, in source: PresentationSource, stated: Set<String>) -> PresentationTheme? {
        guard var theme = themes.first(where: { $0.id == id }), let start = raw.firstIndex(of: "{"), let (fields, _) = Self.object(in: raw, from: start) else { return nil }
        theme.items = Self.items(fields["itens"])
        theme.rows = Self.rows(fields["quadro"], count: theme.items.count)
        let why = Self.text(fields["porque"]), action = Self.text(fields["acao"])
        if !why.isEmpty { theme.why = why }
        if !action.isEmpty { theme.action = action }
        theme.isBrief = false
        let checked = PresentationDeck(essence: essence, image: image, themes: [theme]).grounded(in: source, stated: stated).themes.first { $0.id == id }
        return checked.flatMap { $0.items.isEmpty ? nil : $0 }
    }

    private static func conditions(_ value: Any?) -> [String]? {
        let found = (value as? [Any] ?? []).map(text).filter { !$0.isEmpty }
        return found.isEmpty ? nil : found
    }

    private static func items(_ value: Any?) -> [PresentationItem] {
        (value as? [[String: Any]] ?? []).compactMap { fields in
            let label = text(fields["rotulo"]), value = text(fields["valor"])
            guard !label.isEmpty || !value.isEmpty else { return nil }
            // A step or a list row already gets its number from the template.
            let bare = label.replacing(/^\d{1,2}[.)]\s+/, with: "")
            return PresentationItem(label: bare.isEmpty ? label : bare, value: value, note: text(fields["nota"]),
                                    sentence: text(fields["fala"]), context: text(fields["contexto"]), who: text(fields["quem"]), line: Int(text(fields["linha"])) ?? 0,
                                    group: fields["grupo"].map(text), form: ReadingForm(rawValue: text(fields["forma"]).lowercased()),
                                    fromPrevious: fields["doAnterior"].map(text))
        }
    }

    /// A row must have one value for every option, in the same order.
    private static func rows(_ value: Any?, count: Int) -> [PresentationRow] {
        (value as? [[String: Any]] ?? []).compactMap { fields in
            let label = text(fields["rotulo"]), values = (fields["valores"] as? [Any] ?? []).map(text)
            guard !label.isEmpty, values.count >= 2, (count == 0 || values.count == count), values.allSatisfy({ !$0.isEmpty }) else { return nil }
            return PresentationRow(label: label, values: values)
        }
    }

    private static func text(_ value: Any?) -> String {
        if let string = value as? String { return clean(string) }
        return (value as? NSNumber)?.stringValue ?? ""
    }

    private static func clean(_ text: String) -> String {
        text.replacingOccurrences(of: "**", with: "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    // MARK: Checking it against the source

    /// Removes every number the source does not state. A number seen only in the picture stays, marked as such.
    /// `stated` is every number of the source, so a growing answer does not read the source again.
    /// In an answer in English a name, or a fact, that the source does not have goes the same way as a number.
    func grounded(in source: PresentationSource, stated: Set<String>? = nil, answers: InterfaceLanguage = .current) -> PresentationDeck {
        let stated = stated ?? PresentationNumber.stated(in: source.lines.joined(separator: "\n"))
        let pictured = source.image == nil ? []
            : PresentationNumber.stated(in: (image?.readings ?? []).map { "\($0.label) \($0.value)" }.joined(separator: "\n"))
        let known = stated.union(pictured), support = PresentationSupport(source, answers: answers)
        // The model also saw the name of the window and of the reader. What it saw in a picture cannot be compared.
        let english = source.image == nil ? EnglishGrounding(source, also: [source.name, NSFullUserName()], answers: answers) : nil
        func holds(_ text: String, also count: Int? = nil, isName: Bool = false) -> Bool {
            PresentationNumber.claimed(in: text).allSatisfy { known.contains($0) || $0 == count.map { "\(Double($0))" } }
                && english?.holdsNames(text, isName: isName) != false
        }
        /// For a whole sentence, which can also say the contrary of the source.
        func holdsSentence(_ text: String, also count: Int? = nil) -> Bool { holds(text, also: count) && english?.holdsClaims(text) != false }
        func kept(_ text: String, least: Double = 0.25) -> String { support?.kept(text, least: least) ?? english?.kept(text, least: least) ?? text }
        func checked(_ item: PresentationItem) -> PresentationItem? {
            var item = item
            if !holds(item.value) { item.value = "" }
            if !holds(item.note) { item.note = "" }
            if !holdsSentence(item.sentence) { item.sentence = "" }
            if !holdsSentence(item.context) { item.context = "" }
            if !holds(item.who, isName: true) { item.who = "" }
            if let group = item.group, !holds(group) { item.group = nil }
            if let link = item.fromPrevious, !holds(link) { item.fromPrevious = nil }
            if item.line <= 0 || item.line > source.lines.count { item.line = 0 }
            guard holds(item.label), !item.label.isEmpty || !item.value.isEmpty else { return nil }
            item.fromImage = !PresentationNumber.keys(in: item.value).allSatisfy(stated.contains)
            return item
        }
        var deck = self
        if source.image == nil { deck.image = nil }
        deck.image?.readings = (image?.readings ?? []).compactMap(checked)
        if let image, !holds(image.summary) { deck.image?.summary = "" }
        deck.themes = themes.compactMap { theme in
            var theme = theme
            let originalCount = theme.items.count
            theme.items = theme.items.compactMap(checked)
            if theme.items.count != originalCount {
                theme.rows = []
                for i in theme.items.indices { theme.items[i].fromPrevious = nil }
            }
            theme.rows = theme.rows.filter { row in holds(row.label) && row.values.allSatisfy { holds($0) } }
            let count = theme.items.count
            guard holds(theme.title, also: count) else { return nil }
            if !holdsSentence(theme.line, also: count) { theme.line = "" }
            theme.tidyTable()
            theme.conditions = theme.conditions?.filter { holds($0) }.map(Self.opened)
            if !holdsSentence(theme.why, also: count) { theme.why = "" }
            if !holds(theme.action, also: count) { theme.action = "" }
            if support != nil || english != nil {
                theme.line = kept(theme.line)
                theme.why = kept(theme.why, least: 0.5)
                for i in theme.items.indices {
                    theme.items[i].sentence = kept(theme.items[i].sentence)
                    if let link = theme.items[i].fromPrevious, kept(link).isEmpty { theme.items[i].fromPrevious = nil }
                }
            }
            theme.lines = Set(theme.lines).filter { $0 > 0 && $0 <= source.lines.count }.sorted()
            if theme.lines.isEmpty { theme.lines = source.evidence(for: theme) }
            return theme
        }
        func core(_ text: String) -> String? {
            guard holdsSentence(text) else { return nil }
            // It is asked to use everyday words, so few of them are in the material. Only an addition to a sentence is cut:
            // a warning that disappears without a sign would be worse than one said in other words.
            let text = Self.withoutSides(kept(text, least: 0), in: source.originalText)
            return text.isEmpty ? nil : text
        }
        var points = Array((self.core ?? []).compactMap(core).map(Self.breaths))
        if !holdsSentence(essence, also: deck.themes.count) {
            // The first fact takes the place of a headline that does not hold, so the page never opens without one.
            deck.essence = points.isEmpty ? deck.themes.first { !$0.line.isEmpty }?.line ?? "" : points.removeFirst()
        }
        deck.essence = Self.headline(deck.essence)
        let essence = deck.essence
        deck.core = self.core.map { _ in
            points.reduce(into: []) { kept, point in if !([essence] + kept).contains(where: { Self.repeats(point, $0) }) { kept.append(point) } }
        }
        // Three facts are what a person keeps after one look. The list and the line under the page hold the rest.
        deck.core = deck.core.map { Array($0.prefix(3)) }
        // "A IA pergunta se pode publicar" is what is asked of the reader, and that has a place of its own.
        var asked = ask
        if let index = deck.core?.firstIndex(where: { $0.contains(/^(?:(?:A IA|O agente|O assistente) (?:pergunta|pede|quer saber|espera|aguarda)|The (?:AI|agent|assistant) (?:asks|wants to know|waits|is waiting))\b/) }), let point = deck.core?.remove(at: index), asked == nil { asked = point }
        if deck.core?.isEmpty == true { deck.core = nil }
        deck.reply = reply?.grounded(in: stated.union(PresentationNumber.stated(in: source.name)))
        if deck.reply?.claimsDeeds(besides: source.originalText) == true { deck.reply = PresentationAnswer() }
        // The one who reads checks it at a glance, so for an AI it is always in Portuguese. Without it, the writer is asked.
        if deck.reply?.to == "IA", deck.reply?.isForeign == true { deck.reply = nil }
        deck.reply?.giveAccess(asked: source.originalText)
        deck.ask = asked.flatMap(core).flatMap { ask in ([essence] + (deck.core ?? [])).contains { Self.repeats(ask, $0) } || Self.asksTheSame(ask, essence) ? nil : ask }
        if support != nil { deck.speakPortuguese(besides: source) } else { deck.writeNumbers(from: source.lines.joined(separator: "\n"), answers: answers) }
        return deck.withPicture(source)
    }

    /// "preço vale até 23/12" beside "Entrega em 7 dias" looks like a mistake. A name such as "npm" or "iOS" stays as it is.
    static func opened(_ text: String) -> String {
        let first = text.prefix { !$0.isWhitespace }
        guard first.allSatisfy(\.isLowercase), first.count > 3 || ["até", "sem", "com", "por", "só"].contains(first) else { return text }
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    /// A small model sometimes leaves one English word in a Portuguese sentence ("não expira e anyone pode…"). Only words that
    /// cannot be a name or a term are changed, and never one that the material itself has.
    private static let strays = ["anyone": "qualquer pessoa", "everyone": "todos", "someone": "alguém", "nobody": "ninguém", "anything": "qualquer coisa",
                                 "everything": "tudo", "nothing": "nada", "something": "algo", "already": "já", "without": "sem", "because": "porque",
                                 "however": "porém", "although": "embora", "while": "enquanto", "before": "antes de", "after": "depois de", "until": "até",
                                 "with": "com", "and": "e", "or": "ou", "but": "mas", "when": "quando", "always": "sempre", "never": "nunca", "also": "também"]

    static func portuguese(_ text: String, known: Set<String>) -> String {
        text.replacing(/\b[a-z]{2,10}\b/) { match in
            let word = String(match.output)
            return known.contains(word) ? word : strays[word] ?? word
        }
    }

    private mutating func writeNumbers(from source: String, answers: InterfaceLanguage) {
        func fix(_ text: inout String) { text = PresentationNumber.inPortuguese(text, from: source, answers: answers) }
        fix(&essence)
        core = core?.map { PresentationNumber.inPortuguese($0, from: source, answers: answers) }
        ask = ask.map { PresentationNumber.inPortuguese($0, from: source, answers: answers) }
        for i in themes.indices {
            fix(&themes[i].title); fix(&themes[i].line); fix(&themes[i].why); fix(&themes[i].action)
            themes[i].conditions = themes[i].conditions?.map { PresentationNumber.inPortuguese($0, from: source, answers: answers) }
            for j in themes[i].items.indices { fix(&themes[i].items[j].value); fix(&themes[i].items[j].sentence); fix(&themes[i].items[j].context) }
            for j in themes[i].rows.indices { themes[i].rows[j].values = themes[i].rows[j].values.map { PresentationNumber.inPortuguese($0, from: source, answers: answers) } }
        }
        // A person reads the reply in the language they wrote, with their own numbers.
        guard reply?.to == "IA", var reply else { return }
        for i in reply.replies.indices { fix(&reply.replies[i].text) }
        self.reply = reply
    }

    private mutating func speakPortuguese(besides source: PresentationSource) {
        let known = Set(source.lines.joined(separator: "\n").lowercased().split { !$0.isLetter }.map(String.init))
        func fix(_ text: inout String) { text = Self.portuguese(text, known: known) }
        fix(&essence)
        core = core?.map { Self.portuguese($0, known: known) }
        ask = ask.map { Self.portuguese($0, known: known) }
        for i in themes.indices {
            fix(&themes[i].title); fix(&themes[i].line); fix(&themes[i].why)
            for j in themes[i].items.indices { fix(&themes[i].items[j].sentence) }
        }
        guard var reply else { return }
        for i in reply.replies.indices { fix(&reply.replies[i].text) }
        self.reply = reply
    }

    /// "A diferença cai para R$ 550" does not say who wins. The small model picks a side, and it picked the wrong one.
    static func withoutSides(_ text: String, in source: String) -> String {
        guard !source.localizedCaseInsensitiveContains("a favor") else { return text }
        return text.replacing(/\sa favor d(?:a|o|e|as|os) \p{L}+/, with: "")
    }

    /// A headline of four lines is a paragraph. Past 16 words, what comes before the ":" already says it, and the facts explain it.
    static func headline(_ text: String) -> String {
        guard text.split(separator: " ").count > 16, let colon = text.firstRange(of: ": ") else { return text }
        let first = text[..<colon.lowerBound]
        return (4...14).contains(first.split(separator: " ").count) ? String(first) : text
    }

    /// "96 clientes: cobrados sem receber o pedido" → what the eye catches, and what completes it. A sentence that came whole
    /// is cut at its own first pause, or after the amount it starts with. Nil when it has neither.
    static func highlight(_ point: String) -> (head: String, rest: String)? {
        func fits(_ head: some StringProtocol) -> Bool { !head.isEmpty && head.count <= 44 && head.split(separator: " ").count <= 6 }
        func parts(_ head: some StringProtocol, _ rest: some StringProtocol) -> (head: String, rest: String)? {
            let head = head.trimmingCharacters(in: .whitespaces)
            var rest = rest.trimmingCharacters(in: .whitespaces)
            if rest.hasSuffix("."), !rest.dropLast().contains(". ") { rest.removeLast() }
            return fits(head) && !rest.isEmpty ? (head, rest) : nil
        }
        if let colon = point.firstRange(of: ": "), let found = parts(point[..<colon.lowerBound], point[colon.upperBound...]) { return found }
        if let pause = point.firstMatch(of: /, | (?=mas |porque |porém )/), point[..<pause.range.lowerBound].split(separator: " ").count >= 2,
           let found = parts(point[..<pause.range.lowerBound], point[pause.range.upperBound...]) { return found }
        if let amount = point.prefixMatch(of: /(?:R?\$\s?[\d.,]*\d(?: (?:mil|milhão|milhões))?|\d[\d.,]*%|\d[\d.,]*\s\p{L}{3,})(?=\s)/) {
            return parts(amount.output, point[amount.range.upperBound...])
        }
        return nil
    }

    /// A long point ends before its afterthought ("…, deixando pouca margem"), and what follows a "mas" or a ";" becomes a
    /// sentence of its own. Both stay in the same point: alone in a line, "60% dos alunos desistem ali" says nothing.
    static func breaths(_ point: String) -> String {
        func count(_ text: some StringProtocol) -> Int { text.split(separator: " ").count }
        guard count(point) > 16 else { return point }
        let end = point.last.map { ".!?".contains($0) } == true ? String(point.last!) : ""
        var text = point
        if let cut = text.firstMatch(of: /, (?:deixando|gerando|permitindo|fazendo|causando|tornando|o que)\s/), count(text[..<cut.range.lowerBound]) >= 6 {
            text = text[..<cut.range.lowerBound] + end
        }
        guard count(text) > 16, let turn = text.firstMatch(of: /(?:, (?=mas\s|porém\s|e ainda\s)|; )/) else { return text }
        let first = text[..<turn.range.lowerBound], second = text[turn.range.upperBound...]
        guard count(first) >= 5, count(second) >= 5 else { return text }
        return first + ". " + second.prefix(1).uppercased() + second.dropFirst()
    }

    /// "Aprove a Fase 1 e responda se…" over "Aprove a Fase 1 e decida se…": the same order with another ending. Read twice, it
    /// looks like two things to do. The ways of the reply already carry the ending.
    static func asksTheSame(_ ask: String, _ essence: String) -> Bool {
        func words(_ text: String) -> [String] { text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init) }
        let one = words(ask), other = words(essence)
        guard let verb = one.first, verb.count >= 4, other.contains(verb) else { return false }
        return Set(one.dropFirst().filter { $0.count >= 4 || $0.allSatisfy(\.isNumber) }).intersection(other).count >= 2
    }

    /// The same thing said again: most of its words, and all its numbers, are in the other sentence. A "não" makes it another thing.
    static func repeats(_ text: String, _ other: String) -> Bool {
        let words = PresentationSupport.stems(of: text), known = Set(PresentationSupport.stems(of: other))
        // "no" is a common word of Portuguese, so the English ones count only when the answers are in English.
        func denies(_ text: String) -> Bool {
            text.lowercased().contains(/\b(?:não|nem|nunca|nenhum|ninguém)\b/) || InterfaceLanguage.current == .english && text.lowercased().contains(/\b(?:not|no|never|none|nobody|cannot)\b|n['’]t\b/)
        }
        guard words.count >= 3, denies(text) == denies(other), Set(PresentationNumber.keys(in: text)).isSubset(of: PresentationNumber.keys(in: other)) else { return text == other }
        return Double(words.filter(known.contains).count) / Double(words.count) >= 0.65
    }

    /// The picture is a window of its own, so it is always one click away. A chart, a table or a photo opens the presentation.
    private func withPicture(_ source: PresentationSource) -> PresentationDeck {
        guard source.image != nil, let image else { return self }
        var deck = self
        if let own = themes.firstIndex(where: { $0.nature == .imagem }) {
            if image.comesFirst { deck.themes.insert(deck.themes.remove(at: own), at: 0) }
            return deck
        }
        deck.themes.insert(PresentationTheme(id: Self.pictureID, title: image.kindTitle, line: image.summary, nature: .imagem,
                                             items: image.readings), at: image.comesFirst ? 0 : deck.themes.count)
        return deck
    }

    static let pictureID = 100
    // Old recordings already use 100 for the photo.
    private static func themeID(_ index: Int) -> Int { index < pictureID ? index : index + 1 }
}

extension PresentationSource {
    /// The lines that name a theme's items, when the model gave no line.
    func evidence(for theme: PresentationTheme) -> [Int] {
        let words = theme.items.flatMap { [$0.label, $0.value] }.filter { $0.count >= 4 }
        return lines.indices.filter { index in words.contains { lines[index].localizedStandardContains($0) } }.map { $0 + 1 }
    }
}

// MARK: - Without the model

extension PresentationDeck {
    /// The same screen built from the text alone, for when the private models do not answer: its own headings,
    /// first sentences, lists and "label: value" lines. It interprets nothing, and the screen says so.
    static func local(from source: PresentationSource) -> PresentationDeck {
        var groups: [(title: String, lines: [Int])] = []
        // The signs of Markdown go, and what gives the text its shape (headings, bullets) is read first. The numbers of
        // the lines stay, so the comparison with the original finds the same places.
        let lines = source.lines.map(bare)
        // Text with no headings becomes about five equal parts.
        let part = max(3, (source.lines.count + 4) / 5)
        for (index, line) in lines.enumerated() where !line.isEmpty {
            if let heading = heading(line) {
                groups.append((heading, []))
            } else if groups.isEmpty || groups[groups.count - 1].lines.count >= part {
                groups.append(("", [index + 1]))
            } else {
                groups[groups.count - 1].lines.append(index + 1)
            }
        }
        groups.removeAll { $0.lines.isEmpty }
        var deck = PresentationDeck()
        deck.essence = groups.first.flatMap { $0.lines.first }.map { clean(unlisted(lines[$0 - 1])) } ?? ""
        deck.themes = groups.enumerated().map { id, group in
            var texts = group.lines.map { lines[$0 - 1] }, title = group.title
            // A short first line with no stop names what comes after it. Shown as a sentence it would be the title twice.
            if title.isEmpty, texts.count > 1, texts[0].count <= 60, let last = texts[0].last, last.isLetter || last.isNumber,
               !texts[0].contains(/^(?:[-*•–]|\d{1,2}[.)])\s+/), !texts[0].contains(": ") {
                title = clean(texts.removeFirst())
            }
            let bullets = texts.filter { $0.contains(/^(?:[-*•–]|\d{1,2}[.)])\s+/) }
            let pairs = texts.compactMap { line -> PresentationItem? in
                guard let match = line.wholeMatch(of: /(?:[-*•–]\s+)?([^:]{2,40}):\s+(.{1,40})/) else { return nil }
                return PresentationItem(label: String(match.output.1), value: String(match.output.2))
            }
            let numbered = bullets.filter { $0.first?.isNumber == true }
            var theme = PresentationTheme(id: themeID(id), title: title.isEmpty ? clean(unlisted(texts[0])) : title,
                                          line: clean(unlisted(texts[0])), nature: .conceito, lines: group.lines)
            if theme.title == theme.line { theme.line = "" }
            if pairs.count >= 2 {
                theme.nature = pairs.allSatisfy { PresentationNumber.measure($0.value) != nil } ? .comparacao : .lista
                theme.items = pairs
                theme.line = ""
            } else if bullets.count >= 2 {
                theme.nature = numbered.count == bullets.count ? .passos : .lista
                // The first bullet is already the first item.
                if bullets.first == texts[0] { theme.line = "" }
                theme.items = bullets.map {
                    PresentationItem(label: clean(unlisted($0)))
                }
            } else {
                theme.items = texts.dropFirst().map { PresentationItem(label: clean($0)) }
            }
            return theme
        }
        if source.image != nil {
            // The words of a screen come from many places and only the model can tell them apart. The photo says it better.
            let isScreen = source.kind == .screen || source.kind == .window
            if isScreen { deck.essence = L("Esta é a foto da sua tela") }
            deck.image = PresentationImageReading(kind: isScreen ? "foto" : "", summary: L("A imagem que você tinha na tela."))
        }
        return deck.withPicture(source)
    }

    /// Empty for a rule or the line under the heads of a table.
    private static func bare(_ line: String) -> String {
        if line.wholeMatch(of: /[-*_=|:\s]+/) != nil { return "" }
        // A heading and a bullet keep their sign here: they say what the line is.
        guard let sign = line.prefixMatch(of: /(?:#{1,6}|[-*•–])\s+/)?.output else { return VetoProof.shown(line) ?? line }
        let rest = String(line.dropFirst(sign.count))
        return sign + (VetoProof.shown(rest) ?? rest)
    }

    private static func unlisted(_ line: String) -> String { String(line.replacing(/^(?:[-*•–]|\d{1,2}[.)])\s+/, with: "")) }

    private static func heading(_ line: String) -> String? {
        if let match = line.wholeMatch(of: /#{1,6}\s+(.+)/) { return clean(String(match.output.1)) }
        guard line.count <= 60, line.hasSuffix(":"), !line.contains(". ") else { return nil }
        return String(line.dropLast())
    }
}
