import Foundation

/// A time that the person wrote, as the days it means. Rules find it: an AI gets the year and the month wrong.
struct SearchPeriod: Equatable, Sendable {
    let name: String
    let days: DateInterval

    func contains(_ date: Date) -> Bool { date >= days.start && date < days.end }

    private static let months = ["janeiro", "fevereiro", "marco", "abril", "maio", "junho", "julho", "agosto", "setembro", "outubro", "novembro", "dezembro"]
    private static let weekdays = ["domingo", "segunda", "terca", "quarta", "quinta", "sexta", "sabado"]
    /// Only the English interface listens for these. The other phrases have both languages.
    private static let englishMonths = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"]
    private static let englishWeekdays = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]

    /// The period, and the query without the words that say it. `query` has no accents and no capital letters.
    static func find(in query: String, now: Date = Date(), calendar base: Calendar = .current) -> (period: SearchPeriod, rest: String)? {
        let isEnglish = InterfaceLanguage.current == .english
        var calendar = base
        calendar.firstWeekday = 2
        let today = calendar.startOfDay(for: now), tomorrow = calendar.date(byAdding: .day, value: 1, to: today)!
        func back(_ count: Int, _ unit: Calendar.Component = .day, from date: Date? = nil) -> Date { calendar.date(byAdding: unit, value: -count, to: date ?? today)! }
        let week = calendar.dateInterval(of: .weekOfYear, for: now)!.start, month = calendar.dateInterval(of: .month, for: now)!.start

        func match(_ pattern: String) -> (text: [String], rest: String)? {
            guard let expression = try? NSRegularExpression(pattern: #"(?<![\p{L}\d])(?:(?:de|da|do|na|no|em|desde) )?"# + pattern + #"(?![\p{L}\d])"#),
                  let found = expression.firstMatch(in: query, range: NSRange(query.startIndex..., in: query)), let whole = Range(found.range, in: query) else { return nil }
            let groups = (0..<found.numberOfRanges).map { Range(found.range(at: $0), in: query).map { String(query[$0]) } ?? "" }
            return (groups, query.replacingCharacters(in: whole, with: " "))
        }
        func period(_ name: String, _ start: Date, _ end: Date, _ rest: String) -> (SearchPeriod, String) { (SearchPeriod(name: name, days: DateInterval(start: start, end: end)), rest) }

        if let found = match("(?:anteontem|day before yesterday)") { return period(L("Anteontem"), back(2), back(1), found.rest) }
        if let found = match("(?:ontem|yesterday)") { return period(L("Ontem"), back(1), today, found.rest) }
        if let found = match("(?:hoje|today)") { return period(L("Hoje"), today, tomorrow, found.rest) }
        if let found = match("(?:semana passada|ultima semana|last week)") { return period(L("Semana passada"), back(7, from: week), week, found.rest) }
        if let found = match("(?:n?d?ess?ta? semana|n?d?essa semana|this week)") { return period(L("Esta semana"), week, tomorrow, found.rest) }
        if let found = match("(?:mes passado|ultimo mes|last month)") { return period(L("Mês passado"), back(1, .month, from: month), month, found.rest) }
        if let found = match("(?:n?d?este mes|n?d?esse mes|this month)") { return period(L("Este mês"), month, tomorrow, found.rest) }
        if let found = match(#"(?:(?:n?os |the )?ultim[oa]s|last) (\d{1,3}) (dias?|semanas?|meses|days?|weeks?|months?)"#), let count = Int(found.text[1]), count > 0 {
            let unit: (Calendar.Component, String) = found.text[2].hasPrefix("d") ? (.day, L("dias")) : found.text[2].hasPrefix("m") ? (.month, L("meses")) : (.weekOfYear, L("semanas"))
            return period(L("Últimos \(count) \(unit.1)"), unit.0 == .day ? back(count - 1) : back(count, unit.0), tomorrow, found.rest)
        }
        // "segunda" alone can be "the second one", so a day of the week needs "na" or "-feira".
        let names = weekdays.joined(separator: "|")
        if let found = match("(?:(\(names))[- ]feira)") ?? match("(?<=na |no )(\(names))")
            ?? (isEnglish ? match("(?:(?:on|last) )?(\(Self.englishWeekdays.joined(separator: "|")))") : nil),
           let index = weekdays.firstIndex(of: found.text[1]) ?? Self.englishWeekdays.firstIndex(of: found.text[1]) {
            let start = back((calendar.component(.weekday, from: today) - 1 - index + 7) % 7)
            return period([L("Domingo", use: "day"), L("Segunda", use: "day"), L("Terça", use: "day"), L("Quarta", use: "day"), L("Quinta", use: "day"), L("Sexta", use: "day"), L("Sábado", use: "day")][index], start, calendar.date(byAdding: .day, value: 1, to: start)!, found.rest)
        }
        if let found = match("(?<=em |de )(\(months.joined(separator: "|")))")
            ?? (isEnglish ? match("in (\(Self.englishMonths.joined(separator: "|")))") : nil),
           let index = months.firstIndex(of: found.text[1]) ?? Self.englishMonths.firstIndex(of: found.text[1]) {
            let start = back((calendar.component(.month, from: now) - 1 - index + 12) % 12, .month, from: month)
            return period(isEnglish ? Self.englishMonths[index].capitalized : index == 2 ? "Março" : months[index].capitalized, start, calendar.date(byAdding: .month, value: 1, to: start)!, found.rest)
        }
        return nil
    }
}

/// What a phrase in the bar asks for. It only changes what is shown first: nothing opens or changes without ↩ or a click.
struct SearchReading: Equatable, Sendable {
    enum Intent: String, Sendable { case find = "achar", act = "acao", ask = "perguntar", web, write = "escrever" }

    var intent: Intent
    var actionID: String?
    var category: MiniBoxSearchCategory?
    var period: SearchPeriod?
    /// The subject, without the words that only say the kind or the time.
    var words: [String] = []

    /// The row that answers it, when it is not a search.
    var rowID: String? {
        switch intent {
        case .find: nil
        case .act: actionID
        case .ask: "prism.quickchat.ask"
        case .web: "prism.quickchat.web"
        case .write: "refine.write"
        }
    }

    private static let kinds: [(name: String, category: MiniBoxSearchCategory, stems: [String])] = [
        ("chat", .prism, ["convers", "chat"]), ("refinado", .refine, ["refin"]), ("apresentacao", .presentation, ["apresent"]),
        ("estudio", .studio, ["estudio", "ideia", "brainstorm", "plano"]), ("captura", .screenshot, ["print", "captur", "screenshot", "foto"]), ("radar", .ticker, ["radar", "aviso"])
    ]
    static let noise = Set("a o as os um uma uns umas de da do das dos em na no nas nos e que eu me meu minha com sobre para pra pro por aquela aquele aquilo essa esse isso the of my i did what about with from in on".split(separator: " ").map(String.init))

    /// Nil when the answer is not what was asked for.
    init?(answer: String, query: String, actions: [String], now: Date = Date(), calendar: Calendar = .current) {
        guard let start = answer.firstIndex(of: "{"), let end = answer[start...].firstIndex(of: "}"),
              let all = (try? JSONSerialization.jsonObject(with: Data(answer[start...end].utf8))) as? [String: Any],
              let intent = (all["faz"] as? String).flatMap(Intent.init) else { return nil }
        self.intent = intent
        switch intent {
        case .act:
            guard let number = all["acao"] as? Int, actions.indices.contains(number - 1) else { return nil }
            actionID = actions[number - 1]
        case .find:
            let query = MiniBoxCommandSearch.folded(query), timed = SearchPeriod.find(in: query, now: now, calendar: calendar)
            period = timed?.period
            let kind = Self.kinds.first { $0.name == all["tipo"] as? String }
            category = kind?.category
            // Only words that the person typed count.
            let typed = Set(Self.split(timed?.rest ?? query))
            words = Self.split(MiniBoxCommandSearch.folded(all["palavras"] as? String ?? "")).filter { word in
                typed.contains(word) && !Self.noise.contains(word) && !(kind?.stems.contains { word.hasPrefix($0) } ?? false)
            }
            if words.isEmpty, period == nil, category == nil { return nil }
        case .ask, .web, .write: break
        }
    }

    private static func split(_ text: String) -> [String] {
        text.split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    static func rules(_ actions: [String]) -> String {
        """
        Você entende o que a pessoa digitou na barra de busca de um app. Responda com uma linha de JSON e nada mais.
        {"faz":"","acao":0,"tipo":"","palavras":""}

        faz, escolha um:
        - achar: voltar a algo que ela já abriu, escreveu, conversou ou viu
        - acao: usar uma das AÇÕES ou mudar algo no app
        - perguntar: uma dúvida que uma IA responde sem internet
        - web: precisa de fato atual: preço, notícia, clima, horário, lançamento
        - escrever: pede um texto novo: email, mensagem, post
        Um assunto solto, sem pergunta e sem pedido, é achar.

        acao: o número da AÇÃO, só quando faz é acao. Senão 0.
        tipo: só quando faz é achar e a pessoa disse o tipo: chat (conversa, chat), refinado (refinei, texto melhorado, prompt), apresentacao (apresentação, apresentei), \
        estudio (ideia, brainstorm, plano falado), captura (print, foto da tela), radar (aviso, recado de agente). Senão "".
        palavras: só o assunto, com as palavras dela. Sem o tipo, o tempo e palavras como "aquela", "sobre", "que eu".

        AÇÕES:
        \(actions.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n"))
        """
    }
}

/// Asks the private AI what a phrase means. It uses a server that is already on, never starts one and never goes to a cloud.
@MainActor
final class SearchReader {
    typealias Ask = @Sendable (_ rules: String, _ query: String) async -> String?

    static let shared = SearchReader()
    private let makeAsk: @Sendable () async -> Ask?
    private var ask: Ask?
    private var opening: Task<Void, Never>?

    init(makeAsk: @escaping @Sendable () async -> Ask? = SearchReader.privateAI) { self.makeAsk = makeAsk }

    /// The bar opened: finds the server, which then reads the list of actions before the first phrase.
    func open() {
        opening?.cancel()
        opening = Task {
            let found = await makeAsk()
            guard !Task.isCancelled else { return }
            ask = found
            if let found { Task { _ = await found(SearchReading.rules(choices().map(\.line)), "oi") } }
        }
    }

    func read(_ query: String) async -> SearchReading? {
        await opening?.value
        guard let ask, !Task.isCancelled else { return nil }
        let actions = choices()
        guard let answer = await ask(SearchReading.rules(actions.map(\.line)), query), !Task.isCancelled else { return nil }
        return SearchReading(answer: answer, query: query, actions: actions.map(\.id))
    }

    /// Always in the same order, so the server keeps what it already read.
    private func choices() -> [(id: String, line: String)] {
        MiniBoxCommandSearch.shared.choices().map { ($0.id, [$0.title, String($0.subtitle.prefix(60))].filter { !$0.isEmpty }.joined(separator: ": ")) }
    }

    nonisolated static func privateAI() async -> Ask? {
        guard let brain = try? await MiniBoxReadingAgent.brain(thisMacOnly: false) else { return nil }
        if brain.isHere, await !MiniBoxPrivateEndpoint.isReachable(brain.profile.resolvedEndpointURL, timeout: .milliseconds(400)) { return nil }
        var profile = brain.profile
        profile.timeoutSeconds = 5
        return { [profile] rules, query in
            try? await MiniBoxAIRunner.shared.complete(profile: profile, systemPrompt: rules, userPrompt: query, temperature: 0, disableThinking: true, enableThinking: false,
                                                       allowFallback: false, allowCloudFallback: false).text
        }
    }
}
