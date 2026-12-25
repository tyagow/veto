import Foundation

/// One thing the app knows: a Radar item, a conversation, a meeting. `id` is "source:own id" and opens it again.
public struct MiniBoxKnowledgeItem: Codable, Equatable, Sendable, Identifiable {
    public static let waitingMark = "Espera resposta."
    public let source: String
    public let itemID: String
    public let title: String
    public let date: Date
    public let text: String

    public var id: String { source + ":" + itemID }

    public init(source: String, itemID: String, title: String, date: Date, text: String) {
        self.source = source
        self.itemID = itemID
        self.title = title
        self.date = date
        self.text = text
    }
}

/// How a part of the app is at this moment, in one line. With an `itemID` the answer can link to the thing.
public struct MiniBoxKnowledgeLine: Codable, Equatable, Sendable {
    public let text: String
    public let itemID: String?

    public init(_ text: String, itemID: String? = nil) {
        self.text = text
        self.itemID = itemID
    }
}

/// What one part of the app lets the private assistant read. The catalog writes these; no mini-app sees another (R01).
public struct MiniBoxKnowledgeSource {
    public let id: String
    /// The word on the screen and in the answer: "Radar", "Reuniões".
    public let name: String
    /// Starts a slow read in the background, such as the scan of the machines. It never waits.
    public var prepare: @MainActor () -> Void
    public var now: @MainActor () -> [MiniBoxKnowledgeLine]
    /// Everything that can be searched and opened.
    public var items: @MainActor () async -> [MiniBoxKnowledgeItem]
    public var open: @MainActor (String) -> Bool

    public init(id: String, name: String, prepare: @escaping @MainActor () -> Void = {}, now: @escaping @MainActor () -> [MiniBoxKnowledgeLine],
                items: @escaping @MainActor () async -> [MiniBoxKnowledgeItem] = { [] },
                open: @escaping @MainActor (String) -> Bool = { _ in false }) {
        self.id = id
        self.name = name
        self.prepare = prepare
        self.now = now
        self.items = items
        self.open = open
    }
}

@MainActor
public final class MiniBoxKnowledge {
    public static let shared = MiniBoxKnowledge()

    public private(set) var sources: [MiniBoxKnowledgeSource] = []

    public init() {}

    /// The same id replaces the old source.
    public func register(_ source: MiniBoxKnowledgeSource) {
        if let index = sources.firstIndex(where: { $0.id == source.id }) { sources[index] = source } else { sources.append(source) }
    }

    public func prepare() { sources.forEach { $0.prepare() } }

    /// Names and ids are both good, because a model may write either.
    public func items(in name: String? = nil) async -> [MiniBoxKnowledgeItem] {
        let wanted = name.map(MiniBoxKnowledgeSearch.fold) ?? ""
        let chosen = wanted.isEmpty ? [] : sources.filter { MiniBoxKnowledgeSearch.fold($0.name) == wanted || $0.id == wanted }
        var all: [MiniBoxKnowledgeItem] = []
        for source in chosen.isEmpty ? sources : chosen { all += await source.items() }
        return all
    }

    public func name(of sourceID: String) -> String { sources.first { $0.id == sourceID }?.name ?? MiniBoxHost.name }

    @discardableResult
    public func open(_ id: String) -> Bool {
        guard let split = id.firstIndex(of: ":"), let source = sources.first(where: { $0.id == id[..<split] }) else { return false }
        return source.open(String(id[id.index(after: split)...]))
    }
}

/// A link in an answer that opens the thing in the app: "[Title](veto-item:radar:1234)". It never reaches the browser.
public enum MiniBoxKnowledgeLink {
    public static let scheme = "veto-item"

    public static func markdown(_ item: MiniBoxKnowledgeItem, label: String? = nil) -> String {
        let title = (label ?? item.title).filter { !"[]()*`".contains($0) }.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let short = title.count > 40 ? title.prefix(39).trimmingCharacters(in: .whitespaces) + "…" : title
        let id = item.id.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: "-._:"))) ?? ""
        return "[\(short.isEmpty ? L("Abrir") : short)](\(scheme):\(id))"
    }

    public static func id(from url: URL) -> String? {
        guard url.scheme == scheme else { return nil }
        let id = String(url.absoluteString.dropFirst(scheme.count + 1))
        return id.contains(":") ? id.removingPercentEncoding : nil
    }
}

/// Plain word search: no index, no model, nothing leaves the Mac.
public enum MiniBoxKnowledgeSearch {
    public struct Hit: Equatable, Sendable {
        public let item: MiniBoxKnowledgeItem
        public let score: Double
        public let excerpt: String
    }

    public static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "pt_BR"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let common: Set<String> = [
        "que", "com", "por", "para", "pra", "uma", "uns", "umas", "dos", "das", "nos", "nas", "aos", "isso", "isto", "esse", "essa",
        "este", "esta", "esses", "essas", "aquilo", "aquele", "aquela", "ele", "ela", "eles", "elas", "meu", "minha", "meus", "minhas",
        "seu", "sua", "seus", "suas", "voce", "mim", "comigo", "sobre", "qual", "quais", "quando", "onde", "quem", "como", "porque",
        "foi", "era", "ser", "sao", "estou", "esta", "estao", "tem", "ter", "tenho", "vai", "vou", "faz", "fazer", "fiz", "pode",
        "mais", "menos", "muito", "muita", "tudo", "todo", "toda", "todos", "todas", "nao", "sim", "agora", "hoje", "ontem", "semana",
        "mes", "dia", "dias", "ultimo", "ultima", "ultimos", "ultimas", "fala", "fale", "falar", "falou", "diz", "dizer", "disse",
        "conta", "conte", "mostra", "mostre", "quero", "queria", "preciso", "precisa", "saber", "sabe", "sei", "algo", "alguma",
        "algum", "coisa", "coisas", "ainda", "depois", "antes", "entre", "ate", "sem", "seja", "cada", "the", "and", "what", "about",
        "resumo", "resuma", "lembra", "lembre", "mudou", "favor",
    ]

    /// The words that say what the question is about, folded, without the plural "s".
    public static func terms(_ question: String) -> [String] {
        var seen = Set<String>()
        return fold(question).split { !$0.isLetter && !$0.isNumber }.compactMap { word in
            let word = String(word)
            guard word.count > 2 || word.contains(where: \.isNumber), !common.contains(word) else { return nil }
            let stem = word.count > 4 && word.hasSuffix("s") ? String(word.dropLast()) : word
            return seen.insert(stem).inserted ? stem : nil
        }
    }

    /// The best items for the words. Rare words weigh more, a title weighs more than a text, and a new item goes before an old one.
    /// With no useful word it returns the newest items.
    public static func rank(_ query: String, in items: [MiniBoxKnowledgeItem], limit: Int, since: Date? = nil, excerpt: Int = 600,
                            now: Date = Date()) -> [Hit] {
        let items = since.map { limit in items.filter { $0.date >= limit } } ?? items
        let terms = terms(query)
        guard !terms.isEmpty else {
            return items.sorted { $0.date > $1.date }.prefix(limit).map { Hit(item: $0, score: 0, excerpt: Self.excerpt($0.text, terms: [], limit: excerpt)) }
        }
        let folded = items.map { (title: fold($0.title), text: fold($0.text)) }
        let weights = terms.map { term -> Double in
            let found = folded.reduce(0) { $0 + ($1.title.contains(term) || $1.text.contains(term) ? 1 : 0) }
            return log(1 + Double(items.count + 1) / Double(found + 1))
        }
        let scored = items.indices.compactMap { index -> (Int, Double)? in
            var score = 0.0, matched = 0
            for (term, weight) in zip(terms, weights) {
                let title = folded[index].title.contains(term)
                let count = occurrences(of: term, in: folded[index].text, upTo: 5)
                guard title || count > 0 else { continue }
                matched += 1
                score += weight * ((title ? 2.5 : 0) + (count > 0 ? 1 + 0.15 * Double(count) : 0))
            }
            guard matched > 0 else { return nil }
            let coverage = Double(matched) / Double(terms.count)
            let days = max(0, now.timeIntervalSince(items[index].date)) / 86_400
            return (index, score * (0.4 + 0.6 * coverage) * (1 + 0.4 * exp(-days / 14)))
        }
        return scored.sorted { $0.1 == $1.1 ? items[$0.0].date > items[$1.0].date : $0.1 > $1.1 }.prefix(limit).map { index, score in
            Hit(item: items[index], score: score, excerpt: Self.excerpt(items[index].text, terms: terms, limit: excerpt))
        }
    }

    private static func occurrences(of term: String, in text: String, upTo limit: Int) -> Int {
        var count = 0, from = text.startIndex
        while count < limit, let range = text.range(of: term, range: from..<text.endIndex) {
            count += 1
            from = range.upperBound
        }
        return count
    }

    /// The parts of a long text that have the words, in their own order, with "…" where something was left out.
    public static func excerpt(_ text: String, terms: [String], limit: Int) -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count > limit else { return text }
        let pieces = pieces(of: text, size: max(120, limit / 4))
        var order = Array(pieces.indices)
        if !terms.isEmpty {
            let scores = pieces.map { piece -> Int in
                let piece = fold(piece)
                return terms.reduce(0) { $0 + (piece.contains($1) ? 1 : 0) }
            }
            order.sort { scores[$0] == scores[$1] ? $0 < $1 : scores[$0] > scores[$1] }
            // A match needs the lines around it to make sense; a piece without any word only fills what is left.
            order = order.filter { scores[$0] > 0 }.flatMap { [$0, $0 + 1] }.filter { $0 < pieces.count } + order.filter { scores[$0] == 0 }
        }
        var chosen = Set<Int>(), used = 0
        for index in order where !chosen.contains(index) {
            guard used + pieces[index].count <= limit || chosen.isEmpty else { break }
            chosen.insert(index)
            used += pieces[index].count + 1
        }
        var out = "", last = -1
        for index in chosen.sorted() {
            if index != last + 1 { out += "\n…\n" } else if !out.isEmpty { out += "\n" }
            out += pieces[index]
            last = index
        }
        return last < pieces.count - 1 ? out + "\n…" : out
    }

    /// Whole lines, grouped up to `size`; a longer line is cut between words.
    private static func pieces(of text: String, size: Int) -> [String] {
        var pieces: [String] = [], current = ""
        func close() {
            if !current.isEmpty { pieces.append(current) }
            current = ""
        }
        for line in text.split(separator: "\n") {
            if current.count + line.count > size { close() }
            if line.count <= size {
                current += current.isEmpty ? String(line) : "\n" + line
                continue
            }
            for word in line.split(separator: " ") {
                if current.count + word.count > size { close() }
                current += current.isEmpty ? String(word.prefix(size)) : " " + word.prefix(size)
            }
            close()
        }
        close()
        return pieces
    }
}
