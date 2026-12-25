import Foundation

/// Going back to something by what a person remembers of it: a subject, a time, or both, said or typed as it comes.
/// "aquele da orbe de ontem à tarde" is the time, the word "orbe", and nothing else.
package struct SearchRecall: Equatable, Sendable {
    /// "Ontem · tarde". Empty when no time was said.
    package private(set) var when = ""
    package private(set) var words: [String] = []
    private var period: SearchPeriod?
    private var hours: Range<Int>?
    private var isNight = false
    private var kinds: Set<MiniBoxSearchCategory> = []

    package init(_ phrase: String, now: Date = Date(), calendar: Calendar = .current) {
        // The end of a spoken sentence has a dot.
        var rest = MiniBoxCommandSearch.folded(phrase).lowercased()
        for part in Self.parts {
            guard let found = rest.range(of: #"(?<![\p{L}\d])(?:de |da |na |no |a |pela )?"# + part.word + #"(?![\p{L}\d])"#, options: .regularExpression) else { continue }
            (hours, isNight) = (part.hours, part.name == "noite")
            when = part.title
            rest.replaceSubrange(found, with: " ")
            break
        }
        rest = rest.split(separator: " ").joined(separator: " ")
        if let timed = SearchPeriod.find(in: rest, now: now, calendar: calendar) ?? Self.withDay(rest, isTimed: hours != nil).flatMap({ SearchPeriod.find(in: $0, now: now, calendar: calendar) }) {
            period = timed.period
            rest = timed.rest
            when = [timed.period.name, when].filter { !$0.isEmpty }.joined(separator: " · ")
        }
        for word in rest.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "%" }).map(String.init) {
            if let kind = Self.kinds.first(where: { $0.stems.contains { word.hasPrefix($0) } }) { kinds.formUnion(kind.categories) }
            else if !SearchReading.noise.contains(word), !Self.noise.contains(word) { words.append(word) }
        }
        // Only the kind was said, as "prompt". It is also a word of many titles.
        if period == nil, hours == nil, words.isEmpty, kinds.isEmpty { words = rest.split(whereSeparator: \.isWhitespace).map(String.init) }
    }

    /// "de sexta", "sábado" and "segunda de manhã" are days, in the words that `SearchPeriod` knows. "A segunda opção" is not one.
    private static func withDay(_ text: String, isTimed: Bool) -> String? {
        func find(_ pattern: String) -> Range<String.Index>? { text.range(of: #"(?<![\p{L}\d])"# + pattern + #"(?![\p{L}\d])"#, options: .regularExpression) }
        let days = "(?:segunda|terca|quarta|quinta|sexta)", others = text.split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { !SearchReading.noise.contains($0) && !noise.contains($0) }
        guard let found = find("(?:de )?(?:sabado|domingo)") ?? find("de " + days) ?? (isTimed || others.count == 1 ? find(days) : nil), let day = text[found].split(separator: " ").last else { return nil }
        return text.replacingCharacters(in: found, with: "na " + day)
    }

    func fits(_ item: MiniBoxSearchResult, calendar: Calendar = .current) -> Bool {
        // The night of a day goes on after midnight.
        guard let date = item.date.map({ isNight ? $0.addingTimeInterval(-4 * 3_600) : $0 }), item.category != .action, kinds.isEmpty || kinds.contains(item.category), period?.contains(date) ?? true else { return false }
        return hours?.contains(calendar.component(.hour, from: date)) ?? true
    }

    /// The night is 18h to 4h, four hours back.
    private static let parts: [(word: String, name: String, title: String, hours: Range<Int>)] = [
        ("madrugada", "madrugada", L("madrugada"), 0..<6), ("manha", "manhã", L("manhã"), 5..<12), ("tarde", "tarde", L("tarde"), 12..<18), ("noite", "noite", L("noite"), 14..<24),
    ] + (isEnglish ? [
        ("(?:in the |this )?morning", "manhã", L("manhã"), 5..<12), ("(?:in the |this )?afternoon", "tarde", L("tarde"), 12..<18),
        ("(?:in the |at |this |last )?(?:night|evening)", "noite", L("noite"), 14..<24),
    ] : [])
    private static let kinds: [(stems: [String], categories: Set<MiniBoxSearchCategory>)] = [
        (["leitura", "leram", "lemos", "leio"], [.presentation]), (["convers", "pergunt", "chat"], [.prism]), (["prompt"], [.prompt]),
        (["brainstorm", "ideia", "plano"], [.prompt, .studio]), (["refin", "respost"], [.refine]),
    ] + (isEnglish ? [(["reading"], [.presentation]), (["question"], [.prism]), (["idea"], [.prompt, .studio]), (["answer", "repl"], [.refine])] : [])
    private static let noise = Set("li lendo ler vi ver abri abre abrir acha achar ache mostra mostrar procura procurar busca buscar cade quero queria la aquelas aqueles coisa coisas negocio texto falei fiz fizemos escrevi disse tinha tem foi era estava quando onde qual volta voltar".split(separator: " ").map(String.init))
        .union(isEnglish ? "read saw see open opened find show search want wanted thing things text said wrote was when where which one that there back go".split(separator: " ").map(String.init) : [])
    /// The English interface listens for English words too.
    private static var isEnglish: Bool { InterfaceLanguage.current == .english }
}

extension MiniBoxCommandSearch {
    /// What was opened before, the best answer first. With an empty phrase it is everything, the newest first.
    package func recall(_ phrase: String, limit: Int = 60, now: Date = Date(), calendar: Calendar = .current) -> [MiniBoxSearchResult] {
        func newest(_ items: [MiniBoxSearchResult]) -> [MiniBoxSearchResult] { items.sorted { $0.date ?? .distantPast > $1.date ?? .distantPast } }
        let asked = SearchRecall(phrase, now: now, calendar: calendar)
        func opened(_ words: String) -> [MiniBoxSearchResult] { search(query: words, limit: .max).filter { asked.fits($0, calendar: calendar) } }
        guard !asked.words.isEmpty else { return Array(newest(opened("")).prefix(limit)) }
        // The title that has the words comes before the text that has them. Among equals, the newest.
        let every = opened(asked.words.joined(separator: " "))
        if !every.isEmpty || asked.words.count == 1 { return Array(every.prefix(limit)) }
        // One word may have been heard wrong: the ones with most of the words.
        var hits: [String: (item: MiniBoxSearchResult, count: Int)] = [:]
        for word in Set(asked.words) { for item in opened(word) { hits[item.id] = (item, (hits[item.id]?.count ?? 0) + 1) } }
        let most = hits.values.map(\.count).max() ?? 0
        return Array(newest(hits.values.filter { $0.count == most }.map(\.item)).prefix(limit))
    }
}
