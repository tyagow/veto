import Foundation
@testable import MiniBoxCore
import Testing

/// Names and texts here are made up.
@MainActor
struct RecallTests {
    private var calendar: Calendar { var one = Calendar(identifier: .gregorian); one.timeZone = TimeZone(identifier: "America/Sao_Paulo")!; return one }
    private func at(_ day: Int, _ hour: Int) -> Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))! }

    @Test func aPhraseIsATimeAKindAndTheWordsThatCount() {
        let now = at(24, 17)
        let asked = SearchRecall("aquele da Orbe de ontem à tarde", now: now, calendar: calendar)
        #expect(asked.words == ["orbe"] && asked.when.contains("tarde") && asked.when.lowercased().contains("ontem"), "\(asked)")
        #expect(SearchRecall("a prompt do botão salvar", now: now, calendar: calendar).words == ["botao", "salvar"])
        #expect(SearchRecall("renovação", now: now, calendar: calendar).when.isEmpty)
    }

    /// Thursday 24 December 2026.
    @Test func aNightGoesOnAfterMidnightAndADayNeedsNoSmallWord() {
        func fits(_ phrase: String, _ date: Date, now: Date) -> Bool {
            SearchRecall(phrase, now: now, calendar: calendar).fits(MiniBoxSearchResult(id: "a", title: "a", subtitle: "", category: .presentation, symbolName: "star", date: date, perform: {}), calendar: calendar)
        }
        let morning = at(24, 9)
        #expect(fits("ontem à noite", at(23, 22), now: morning) && fits("ontem à noite", at(24, 1), now: morning))
        #expect(!fits("ontem à noite", at(23, 1), now: morning) && !fits("ontem à noite", at(23, 15), now: morning) && !fits("ontem à noite", at(24, 5), now: morning))
        #expect(fits("hoje de manhã", at(24, 8), now: morning) && !fits("hoje de manhã", at(23, 8), now: morning) && fits("hoje de madrugada", at(24, 1), now: morning))
        // Some minutes after midnight, what was read before it is of yesterday.
        let late = at(24, 0)
        #expect(fits("ontem", at(23, 23), now: late) && fits("ontem à noite", at(23, 23), now: late) && !fits("hoje", at(23, 23), now: late) && fits("hoje", at(24, 0), now: late))
        for (phrase, day) in [("sexta", 18), ("aquele da Orbe de sexta", 18), ("sábado", 19), ("o que eu li domingo", 20), ("segunda de manhã", 21), ("na terça", 22), ("quarta-feira", 23)] {
            let asked = SearchRecall(phrase, now: morning, calendar: calendar)
            #expect(fits(phrase, at(day, 10), now: morning) && !fits(phrase, at(day - 1, 10), now: morning) && !fits(phrase, at(day + 1, 10), now: morning), "\(phrase)")
            #expect(asked.words == (phrase.contains("Orbe") ? ["orbe"] : []) && !asked.when.isEmpty, "\(asked)")
        }
        #expect(SearchRecall("a segunda opção", now: morning, calendar: calendar).when.isEmpty)
    }

    @Test func aSubjectOrATimeIsEnough() {
        let search = MiniBoxCommandSearch(), now = at(24, 17)
        let items: [(String, MiniBoxSearchCategory, Date?)] = [
            ("A renovação com a Orbe sobe 12%", .presentation, at(23, 15)), ("Arrume o botão Salvar", .prompt, at(23, 10)),
            ("O teste de pagamentos passou", .presentation, at(24, 9)), ("Como funciona o estorno?", .prism, at(20, 21)), ("Ler a tela", .action, nil),
        ]
        search.registerProvider(id: "made") { query in
            items.compactMap { item in
                MiniBoxCommandSearch.matchScore(query: query, title: item.0).map { MiniBoxSearchResult(id: item.0, title: item.0, subtitle: "", category: item.1, symbolName: "star", score: $0, date: item.2, perform: {}) }
            }
        }
        func found(_ phrase: String) -> [String] { search.recall(phrase, now: now, calendar: calendar).map { String($0.title.prefix(12)) } }
        #expect(found("") == ["O teste de p", "A renovação ", "Arrume o bot", "Como funcion"], "newest first, and no action")
        #expect(found("ontem") == ["A renovação ", "Arrume o bot"])
        #expect(found("ontem de manhã") == ["Arrume o bot"])
        #expect(found("aquela leitura da Orbe") == ["A renovação "])
        #expect(found("prompt") == ["Arrume o bot"])
        // One word was heard wrong: what has the others still comes.
        #expect(found("renovação da Orbi") == ["A renovação "])
        #expect(found("bicicleta").isEmpty)
    }
}
