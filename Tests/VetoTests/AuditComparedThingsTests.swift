import Testing
@testable import MiniBoxPresentation

/// A text that compares two things denies something of one of them. What is said of the other one is still true.
@Suite struct AuditComparedThingsTests {
    private func holds(_ sentence: String, _ text: String) throws -> Bool { try #require(EnglishGrounding(text: text)).holdsClaims(sentence) }

    static let pairs: [(text: String, truth: String, lie: String)] = [
        ("Plan A does not include backups. Plan B does, and it costs $20 more per month.", "Plan B includes backups.", "Plan A includes backups."),
        ("Option 1 does not need a new server. Option 2 does. The team prefers the cheaper one.", "Option 2 needs a new server.", "Option 1 needs a new server."),
        ("Revenue did not grow in Q1. In Q2 it was up by 5%, thanks to the new store.", "Revenue grew by 5% in Q2.", "Revenue grew in Q1."),
        ("The clinic did not open on March 3. It is going to be ready on March 10.", "The clinic opens on March 10.", "The clinic opened on March 3."),
        ("The proposal was not accepted by the first client. The second client said yes to it.", "The second client accepted the proposal.", "The first client accepted the proposal."),
        ("Building C has not passed the inspection. Building D has, and people can move in.", "Building D passed the inspection.", "Building C passed the inspection."),
    ]

    @Test(arguments: pairs) func onlyTheDeniedOneIsDenied(_ pair: (text: String, truth: String, lie: String)) throws {
        #expect(try holds(pair.truth, pair.text))
        #expect(try !holds(pair.lie, pair.text))
    }

    /// The number is only in the sentence, so it tells nothing apart.
    @Test func aNumberThatTheDenialDoesNotHaveExcusesNothing() throws {
        #expect(try !holds("The contract includes a fine for downtime of $18,000.", "Leaving costs $18,000 and the contract does not include a fine for downtime. The price is for the year."))
    }

    @Test func whoDidTheSameIsNotASwap() throws {
        let prices = "Netflix raised prices in May. Disney did the same in June."
        #expect(try holds("Disney raised prices in June.", prices))
        #expect(try holds("Orbe signed the letter.", "Kestrel signed the letter. Orbe did too, and the deal is done."))
        #expect(try !holds("Disney raised prices.", "Netflix raised prices in May. Disney kept the same prices in June and will wait."))
        #expect(try !holds("Disney raised prices.", "Netflix raised prices in May. Disney did not, and it will wait for the end of the year."))
    }
}
