import Testing
@testable import MiniBoxCore
@testable import MiniBoxPresentation

/// In an answer in English a name or an addition that the text does not have is taken out, as in Portuguese.
struct EnglishGroundingTests {
    private static func source(_ text: String, image: Bool = false) -> PresentationSource { .init(kind: .window, name: "Mail", text: text, image: image ? .init([1]) : nil) }

    static func answer(_ sentence: String, _ text: String, question: String = "", answers: InterfaceLanguage = .english) -> VetoAnswer {
        .parse("LINHAS: 1\nRESPOSTA: " + sentence, isComplete: true).grounded(in: source(text), isComplete: true, question: question, answers: answers)
    }

    /// What is left of a sentence on the page.
    static func page(_ sentence: String, _ text: String) -> String {
        PresentationDeck(essence: "Ok.", core: [sentence]).grounded(in: source(text), answers: .english).core?.first ?? ""
    }

    private static let all = EnglishPair.supported + EnglishPair.invented + EnglishPair.freshSupported + EnglishPair.freshInvented + EnglishPair.lastSupported + EnglishPair.lastInvented

    @Test("Each pair has its verdict in a question and on the page", arguments: all)
    func pair(_ pair: EnglishPair) { Self.check(pair) }

    static func check(_ pair: EnglishPair) {
        let wanted = switch pair.verdict { case .stays: pair.sentence; case .drops: ""; case .becomes(let text): text }
        // "The AI asks if" moves to the place of what is asked.
        let moves = pair.sentence.hasPrefix("The AI asks")
        guard !pair.isKnownWrong else {
            withKnownIssue { #expect(answer(pair.sentence, pair.original).text == wanted && page(pair.sentence, pair.original) == wanted) }
            return
        }
        #expect(answer(pair.sentence, pair.original).text == wanted)
        if !moves { #expect(page(pair.sentence, pair.original) == wanted) }
    }

    @Test func aSentenceWithAnInventedNameGoesAndTheRestStays() {
        let found = Self.answer("The contract ends on March 3. Ricardo Tavares wrote the clause. Leaving costs $18,000.", EnglishPair.contract)
        #expect(found.text == "The contract ends on March 3. Leaving costs $18,000." && found.outcome == .said)
        #expect(Self.answer("Ricardo Tavares wrote the clause.", EnglishPair.contract).outcome == .unproven)
        // A person who is asked about may be named to say that the text does not have them.
        #expect(Self.answer("No, it is not for Ricardo.", EnglishPair.contract, question: "Is it for Ricardo?").text == "No, it is not for Ricardo.")
        #expect(Self.answer("Yes, it is for Ricardo.", EnglishPair.contract, question: "Is it for Ricardo?").outcome == .unproven)
        #expect(Self.answer("Dr. Osei sees patients. Dr. Whitfield is away.", EnglishPair.clinic).text == "Dr. Osei sees patients.")
    }

    @Test func aSentenceShowsUpToItsFirstAdditionWhileItArrives() {
        let raw = "LINHAS: 1\nRESPOSTA: Leaving costs $18,000, but it avoids expensive problems with foreign suppliers. Bruno approved the budget."
        let end = VetoAnswer.parse(raw, isComplete: true).grounded(in: Self.source(EnglishPair.contract), isComplete: true, answers: .english).text
        #expect(end == "Leaving costs $18,000. Bruno approved the budget.")
        for count in 1...raw.count {
            let now = VetoAnswer.parse(String(raw.prefix(count)), isComplete: false).grounded(in: Self.source(EnglishPair.contract), isComplete: false, answers: .english).text
            #expect(!now.contains("avoids") && end.hasPrefix(now), "\(now)")
        }
    }

    @Test func everyPartOfThePageIsChecked() throws {
        let raw = #"{"essencia":"Ricardo Tavares wants to renew with Orbe.","pontos":["$18,000: cost of leaving","Three failures: the longest took 47 minutes"],"voce":"Send the clause to Souza","temas":["#
            + #"{"titulo":"Renew with Orbe","frase":"Helena recommends one more year.","natureza":"decisao","condicoes":["Legal reads the clause","Everyone at Vertix agrees"],"itens":[{"rotulo":"Budget","valor":"approved","quem":"Bruno","fala":"Bruno approved the budget."},{"rotulo":"Extra hours","valor":"refused","quem":"Ricardo","fala":"Ricardo refused the extra hours.","contexto":"Diego asked for them."}],"porque":"The price stays with Orbe.","acao":"Call Priya","linhas":[1]},"#
            + #"{"titulo":"Move to Salesforce","frase":"It is safer.","natureza":"conceito","itens":[]}]}"#
        let deck = PresentationDeck.parse(raw).grounded(in: Self.source(EnglishPair.contract), answers: .english)
        #expect(deck.essence == "$18,000: cost of leaving", "the first fact takes the place of a headline that does not hold")
        #expect(deck.core == ["Three failures: the longest took 47 minutes"] && deck.ask == nil)
        let theme = try #require(deck.themes.first)
        #expect(deck.themes.count == 1 && theme.line == "Helena recommends one more year." && theme.why == "The price stays with Orbe." && theme.action.isEmpty)
        #expect(theme.conditions == ["Legal reads the clause"] && theme.items.map(\.who) == ["Bruno", ""])
        #expect(theme.items.map(\.sentence) == ["Bruno approved the budget.", ""] && theme.items[1].context.isEmpty)
        // "and" and "with" are English here, and stay so.
        #expect(Self.page("Renew with Orbe and read the clause", EnglishPair.contract) == "Renew with Orbe and read the clause")
    }

    @Test func nothingIsCheckedWhenItCannotBeCompared() {
        let sentence = "The clause was written by Ricardo Tavares."
        #expect(EnglishGrounding(Self.source(EnglishPair.contract), answers: .portuguese) == nil)
        #expect(EnglishGrounding(Self.source(""), answers: .english) == nil)
        #expect(EnglishGrounding(Self.source("Рикардо Таварес написал пункт договора."), answers: .english) == nil)
        // The name may be in the picture that goes with the text.
        let pictured = PresentationDeck(essence: "Ok.", core: [sentence]).grounded(in: Self.source(EnglishPair.contract, image: true), answers: .english)
        #expect(pictured.core == [sentence])
        // The window has a name, and the model saw it.
        let window = PresentationSource(kind: .window, name: "Vertix · Inbox", text: EnglishPair.contract)
        #expect(PresentationDeck(essence: "The message is open in Vertix.").grounded(in: window, answers: .english).essence == "The message is open in Vertix.")
    }

    @Test func onlyTheAnswersInEnglishChange() {
        // The words of an answer in Portuguese about a text in English were never compared, and still are not.
        let sentence = "Quem decide é o Ricardo, mas isso evita problemas caros com fornecedores estrangeiros."
        #expect(Self.answer(sentence, EnglishPair.contract, answers: .portuguese).text == sentence)
        #expect(Self.answer(sentence, EnglishPair.portuguese, answers: .portuguese).outcome == .unproven)
        #expect(Self.answer("Quem recomenda é a Helena.", EnglishPair.portuguese, answers: .portuguese).outcome == .said)
    }

    @Test func aWordOfATextInAnotherLanguageIsNotCompared() {
        let sentence = "Helena wants to renew, because switching suppliers usually brings expensive surprises."
        #expect(Self.answer(sentence, EnglishPair.portuguese).text == sentence)
        #expect(EnglishGrounding(text: EnglishPair.portuguese)?.isEnglish == false && EnglishGrounding(text: EnglishPair.spanish)?.isEnglish == false && EnglishGrounding(text: EnglishPair.contract)?.isEnglish == true)
        // Half in each language: the words may have been translated.
        #expect(EnglishGrounding(text: EnglishPair.contract + EnglishPair.portuguese)?.isEnglish == false)
    }

    @Test func theRootOfAWordIsTheSameInItsForms() {
        for forms in [["refuse", "refuses", "refused", "refusing"], ["plan", "plans", "planned", "planning"], ["try", "tries", "tried"], ["send", "sent"], ["box", "boxes"], ["call", "called"]] {
            #expect(Set(forms.map(EnglishWords.root)).count == 1, "\(forms)")
        }
    }
}
