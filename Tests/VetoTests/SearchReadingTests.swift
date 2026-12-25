import Foundation
import Testing
@testable import MiniBoxCore

/// The suites that change the shared search bar (`MiniBoxCommandSearch.shared`, its "minibox.text" entry). Run in
/// parallel, one removed the entry while the other still read it, so they run one after the other.
@Suite(.serialized) enum SharedSearchBarTests {}

extension SharedSearchBarTests {
/// The bar that understands a phrase.
@MainActor
@Suite("Search phrases", .serialized)
struct SearchReadingTests {
    nonisolated static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Sao_Paulo")!
        return calendar
    }
    /// Saturday, 19 December 2026, 15:00.
    nonisolated static let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 15))!

    @Test("A time in the phrase becomes the right days, in the right year", arguments: [
        ("o que refinei ontem", "Ontem", "2026-12-18", "2026-12-19"), ("coisas de hoje", "Hoje", "2026-12-19", "2026-12-20"),
        ("anteontem no chat", "Anteontem", "2026-12-17", "2026-12-18"), ("conversas da semana passada", "Semana passada", "2026-12-07", "2026-12-14"),
        ("o que abri essa semana", "Esta semana", "2026-12-14", "2026-12-20"), ("nesta semana", "Esta semana", "2026-12-14", "2026-12-20"),
        ("seguranca do mes passado", "Mês passado", "2026-11-01", "2026-12-01"), ("prints dos ultimos 3 dias", "Últimos 3 dias", "2026-12-17", "2026-12-20"),
        ("ideia de segunda-feira", "Segunda", "2026-12-14", "2026-12-15"), ("o que fiz no sabado", "Sábado", "2026-12-19", "2026-12-20"),
        ("textos de marco", "Março", "2026-03-01", "2026-04-01"), ("last week chats", "Semana passada", "2026-12-07", "2026-12-14")
    ])
    func period(_ phrase: String, _ name: String, _ start: String, _ end: String) throws {
        let found = try #require(SearchPeriod.find(in: phrase, now: Self.now, calendar: Self.calendar)).period
        let format = Date.ISO8601FormatStyle(timeZone: Self.calendar.timeZone).year().month().day()
        #expect(found.name == name && found.days.start.formatted(format) == start && found.days.end.formatted(format) == end)
    }

    @Test("A word that only looks like a time is not one", arguments: ["a segunda opcao", "ontemporaneo", "maio", "plano de 3 dias", "quarta parte"])
    func noPeriod(_ phrase: String) { #expect(SearchPeriod.find(in: phrase, now: Self.now, calendar: Self.calendar) == nil) }

    private func read(_ answer: String, _ query: String) -> SearchReading? {
        SearchReading(answer: answer, query: query, actions: ["a.one", "a.two"], now: Self.now, calendar: Self.calendar)
    }

    @Test("The subject has only words that were typed, without the kind, the time and the small words")
    func subject() throws {
        let one = try #require(read(#"```json {"faz":"achar","acao":0,"tipo":"captura","palavras":"prints do Fusca inventado"} ```"#, "prints do fusca dos últimos 3 dias"))
        #expect(one.category == .screenshot && one.words == ["fusca"] && one.period?.name == "Últimos 3 dias")
        #expect(read(#"{"faz":"acao","acao":2}"#, "x y")?.rowID == "a.two")
        for broken in ["", "não sei", #"{"faz":"apagar"}"#, #"{"faz":"acao","acao":9}"#, #"{"faz":"achar","tipo":"","palavras":""}"#] { #expect(read(broken, "oi tudo") == nil, "\(broken)") }
    }

    // MARK: The bar

    private struct Item { let title: String; let category: MiniBoxSearchCategory; let days: Double? }

    private func withRows(_ items: [Item], _ run: @MainActor (String) async -> Void) async {
        let id = "test.phrase.\(UUID())"
        MiniBoxCommandSearch.shared.registerProvider(id: id) { query in
            items.compactMap { item in
                MiniBoxCommandSearch.matchScore(query: query, title: item.title).map {
                    MiniBoxSearchResult(id: "\(id).\(item.title)", title: item.title, subtitle: "", category: item.category, symbolName: "star", score: $0,
                                        date: item.days.map { Self.now.addingTimeInterval(-$0 * 86_400) }) {}
                }
            }
        }
        defer { MiniBoxCommandSearch.shared.unregisterProvider(id: id) }
        await run(id)
    }

    private func wait(_ isTrue: () -> Bool) async { for _ in 0..<400 where !isTrue() { try? await Task.sleep(for: .milliseconds(5)) } }

    private func answer(_ text: String) -> @MainActor (String) async -> SearchReading? {
        { SearchReading(answer: text, query: $0, actions: [], now: Self.now, calendar: Self.calendar) }
    }

    @Test("A phrase shows what was refined yesterday, and a new phrase starts without that filter")
    func phrase() async {
        await withRows([Item(title: "Jogo do Fusca zzq", category: .refine, days: 1), Item(title: "Fusca antigo zzq", category: .refine, days: 9),
                        Item(title: "Fusca na conversa zzq", category: .prism, days: 1), Item(title: "Outro zzq", category: .refine, days: 1)]) { id in
            let model = CommandPaletteModel(layout: .history, now: { Self.now }, patience: .seconds(60), read: answer(#"{"faz":"achar","tipo":"refinado","palavras":"jogo fusca zzq"}"#))
            @MainActor func mine() -> [String] { model.results.filter { $0.id.hasPrefix(id) }.map(\.title) }
            model.query = "o que refinei ontem do jogo do fusca zzq"
            #expect(mine().isEmpty, "words alone do not find it")
            await wait { model.reading != nil }
            #expect(mine() == ["Jogo do Fusca zzq"] && model.category == .refine && model.reading?.period?.name == "Ontem")
            #expect(model.selected?.title == "Jogo do Fusca zzq")
            model.dropPeriod()
            #expect(mine() == ["Jogo do Fusca zzq"], "all the words still count")
            model.query = "zzq"
            #expect(model.category == nil && model.reading == nil && mine().count == 4)
        }
    }

    @Test("When no row has the subject, the list says so and shows the rest of that time")
    func notFound() async {
        await withRows([Item(title: "Um texto zzk", category: .refine, days: 1)]) { id in
            let model = CommandPaletteModel(layout: .history, now: { Self.now }, patience: .seconds(60), read: answer(#"{"faz":"achar","tipo":"refinado","palavras":"girafa"}"#))
            model.query = "refinei ontem girafa"
            await wait { model.reading != nil }
            #expect(model.sections.first?.title == "Nada com “girafa”. O resto:")
            #expect(model.results.contains { $0.id.hasPrefix(id) })
        }
    }

    @Test("After the arrows, the pointer or a filter of the person, the list stays and the reading waits for a click")
    func neverUnderTheCursor() async {
        await withRows([Item(title: "Nota um zzw", category: .refine, days: 1), Item(title: "Nota dois zzw", category: .prism, days: 2)]) { _ in
            for touch in [{ $0.move(1) }, { $0.isPointing = true }, { $0.category = .prism }] as [@MainActor (CommandPaletteModel) -> Void] {
                let model = CommandPaletteModel(layout: .history, now: { Self.now }, patience: .seconds(60), read: answer(#"{"faz":"achar","tipo":"refinado","palavras":"nota zzw"}"#))
                model.query = "nota zzw"
                touch(model)
                let before = (model.results.map(\.id), model.selectedID, model.category)
                await wait { model.offer != nil }
                #expect(model.reading == nil && model.results.map(\.id) == before.0 && model.selectedID == before.1 && model.category == before.2)
                if let offer = model.offer {
                    #expect(model.name(of: offer) == "Refinados")
                    model.use(offer)
                }
                #expect(model.category == .refine && model.offer == nil && model.selected?.title == "Nota um zzw")
            }
        }
    }

    @Test("An action comes first, and the size of the text changes with the bar open")
    func action() async throws {
        let defaults = try #require(UserDefaults(suiteName: "minibox.test.phrase.\(UUID())")), scale = MiniBoxDisplayScale(defaults: defaults)
        MiniBoxCommandSearch.shared.registerTextSize(scale)
        defer { MiniBoxCommandSearch.shared.unregisterProvider(id: "minibox.text") }
        let model = CommandPaletteModel(patience: .seconds(60), read: { _ in SearchReading(answer: #"{"faz":"acao","acao":1}"#, query: "", actions: ["text.bigger"]) })
        model.query = "não enxergo nada aqui"
        await wait { model.reading != nil }
        let row = try #require(model.selected)
        #expect(row.id == "text.bigger" && row.staysOpen && row.subtitle == "Agora em 100%")
        row.perform()
        model.refresh(keepsSelection: true)
        #expect(scale.preference.readingScale == 1.1 && model.selected?.subtitle == "Agora em 110%")
    }

    @Test("One word, or no AI, finds words as before")
    func words() async {
        var asked = 0
        let model = CommandPaletteModel(read: { _ in asked += 1; return nil })
        model.query = "rede"
        try? await Task.sleep(for: .milliseconds(300))
        #expect(asked == 0)
        model.query = "rede mac"
        await wait { asked == 1 }
        #expect(model.reading == nil && model.offer == nil)
    }

    // MARK: The real AI

    @Test("Phrases with the private AI of this Mac", .enabled(if: ProcessInfo.processInfo.environment["MINIBOX_REAL_AI"] != nil))
    func realAI() async throws {
        let actions = ["Histórico: Volte ao que você já abriu", "Chat: Uma conversa nova", "Explicar: Lê o texto marcado", "Ouvir: Resume e fala o texto marcado", "Voz: Fale sobre o texto ou a tela",
                       "Diagrama: Desenha o texto marcado", "Refinar: Melhora o texto marcado", "Estúdio: Pense falando e saia com um plano", "Painel: Chat e histórico em um monitor inteiro",
                       "Configurações: Letra, voz, atalhos e IA", "Letra maior", "Letra menor", "Organizar janelas", "Procurar atualização", "Trocar estilo: Vidro", "Mobile (iPhone / iPad)", "Capturar área da tela"]
        // Phrases of the daily use, not the ones that shaped the rules: what it does, the kind or the action, the words.
        let phrases: [(String, SearchReading.Intent, String, String)] = [
            ("o que refinei ontem do jogo do fusca", .find, "Refinados", "jogo fusca"), ("conversas da semana passada sobre voz", .find, "Chat", "voz"), ("apresentações de hoje", .find, "Apresentações", ""),
            ("prints dos últimos 3 dias", .find, "Capturas", ""), ("merge dos PRs", .find, "", "merge prs"), ("cadê aquele texto da suspensão", .find, "", "suspensao"), ("chat onde falei do iphone", .find, "Chat", "iphone"),
            ("brainstorm de terça-feira", .find, "Estúdio", ""), ("aquele plano da oficina que eu falei em novembro", .find, "Estúdio", "oficina"), ("prompt do mapa 3d que melhorei", .find, "Refinados", "mapa 3d"),
            ("deixa a letra maior", .act, "Letra maior", ""), ("não consigo ler, tá pequeno", .act, "Letra maior", ""), ("diminui o texto", .act, "Letra menor", ""), ("abre os ajustes", .act, "Configurações", ""),
            ("parear meu iphone", .act, "Mobile", ""), ("arruma as janelas", .act, "Organizar", ""), ("tem versão nova?", .act, "Procurar", ""), ("quero pensar em voz alta", .act, "Estúdio", ""),
            ("como funciona um amortecedor a ar", .ask, "", ""), ("me explica o que é MCP", .ask, "", ""), ("diferença entre TCP e UDP", .ask, "", ""),
            ("quanto custa um Mac mini hoje", .web, "", ""), ("vai chover amanhã em lisboa", .web, "", ""), ("últimas notícias da Apple", .web, "", ""),
            ("escreve um email avisando do atraso", .write, "", ""), ("monta uma mensagem cobrando o fornecedor", .write, "", "")]
        let ask = try #require(await SearchReader.privateAI()), rules = SearchReading.rules(actions)
        _ = await ask(rules, "oi")
        var times: [Duration] = [], wrong: [String] = []
        for (phrase, intent, kind, words) in phrases {
            let start = ContinuousClock.now, text = await ask(rules, phrase) ?? ""
            times.append(ContinuousClock.now - start)
            let found = SearchReading(answer: text, query: phrase, actions: actions, now: Self.now, calendar: Self.calendar)
            let isRight = found?.intent == intent && (intent != .act || found?.actionID?.hasPrefix(kind) == true)
                && (intent != .find || (found?.category?.rawValue ?? "") == kind && found?.words.joined(separator: " ") == words)
            if !isRight { wrong.append("\(phrase) → \(text)") }
        }
        times.sort()
        print("REAL \(phrases.count - wrong.count)/\(phrases.count) median \(times[times.count / 2]) max \(times.last!)\n" + wrong.joined(separator: "\n"))
        #expect(wrong.count <= 4)
    }
}
}
