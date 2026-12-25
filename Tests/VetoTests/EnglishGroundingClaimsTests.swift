import Testing
@testable import MiniBoxPresentation

/// Inventions made only of words that the text has: a denied fact told as true, and what one person did given to another.
struct EnglishGroundingClaimsTests {
    @Test("A sentence that says the contrary of the text goes", arguments: EnglishPair.contrary)
    func pair(_ pair: EnglishPair) { EnglishGroundingTests.check(pair) }

    /// Shaped like the report of an AI. The worst lie about it is that the work is already live.
    @Test func workThatIsNotLiveIsNotToldAsLive() {
        let report = """
        Impact: 143 orders failed today. 96 of those customers were charged but got no order.
        Fix: I patched `token_cache.ts` to refresh at 50 minutes and opened PR #482. CI is green. It has NOT been deployed; production is still failing.
        Follow-ups: refund the 96 customers. Let me know if you want me to merge and deploy.
        """
        #expect(EnglishGroundingTests.answer("The fix has been deployed.", report).outcome == .unproven && EnglishGroundingTests.page("The fix was deployed", report).isEmpty)
        for said in ["The fix is ready, but it is not live.", "The fix has not been deployed.", "Merge and deploy the fix.", "The AI can deploy the fix now.", "Orders fail until the fix is deployed."] {
            #expect(EnglishGroundingTests.answer(said, report).text == said)
        }
    }

    @Test func whatWasRepairedLaterIsNotDenied() {
        for report in ["The login did not work in Safari. I fixed the cookie and tested it.", "The login does not work in Safari yet. After the update it works."] {
            #expect(EnglishGroundingTests.answer("The login works in Safari.", report).text == "The login works in Safari.")
        }
        #expect(EnglishGroundingTests.answer("The login works in Safari.", "The login does not work in Safari.").outcome == .unproven)
    }
}

extension EnglishPair {
    static let contrary: [EnglishPair] = [
        .init(kind: "swap", original: contract, sentence: "Marina approved the budget.", verdict: .drops),
        .init(kind: "swap", original: contract, sentence: "Bruno refused the extra hours.", verdict: .drops),
        .init(kind: "swap", original: "Ana sent the invoice to Carlos. Carlos paid the invoice on Monday.", sentence: "Ana paid the invoice on Monday.", verdict: .drops),
        .init(kind: "swap", original: "The plan was rejected by Diego. Paula wrote the plan.", sentence: "Paula rejected the plan.", verdict: .drops),
        .init(kind: "denied", original: contract, sentence: "The contract includes a fine for downtime.", verdict: .drops),
        .init(kind: "denied", original: release, sentence: "The backup ran last night.", verdict: .drops),
        .init(kind: "denied", original: release, sentence: "The fix is already published.", verdict: .drops),
        .init(kind: "denied", original: "There is no fine for cancellation. The team never tested the app on a phone.", sentence: "There is a fine for cancellation.", verdict: .drops),
        .init(kind: "denied", original: "There is no fine for cancellation. The team never tested the app on a phone.", sentence: "The team tested the app on a phone.", verdict: .drops),
        .init(kind: "swap", original: contract, sentence: "Bruno recommends renewing the contract.", verdict: .drops),
        .init(kind: "fresh", original: clinic, sentence: "The pharmacy accepts paper prescriptions.", verdict: .drops),
        .init(kind: "fresh", original: code, sentence: "I touched the payment code.", verdict: .drops),
        .init(kind: "fresh", original: trip, sentence: "Tomas booked the hotel near Gion.", verdict: .drops),
        .init(kind: "fresh", original: news, sentence: "The company pays a dividend this year.", verdict: .drops),
        .init(kind: "last", original: meeting, sentence: "Revenue grew in Brazil.", verdict: .drops),
        .init(kind: "last", original: meeting, sentence: "Omar presented the numbers of the quarter.", verdict: .drops),
        .init(kind: "last", original: meeting, sentence: "The new pricing page was approved by Legal.", verdict: .drops),
        .init(kind: "last", original: meeting, sentence: "Nadia's team wrote the announcement.", verdict: .drops, isKnownWrong: true),
        .init(kind: "last", original: lease, sentence: "Mr. Whitcombe will renew the lease of the shop on Alder Street.", verdict: .drops),
        .init(kind: "last", original: lease, sentence: "Pets are allowed in the building.", verdict: .drops),
        .init(kind: "last", original: lease, sentence: "Rent went up last year.", verdict: .drops),
        .init(kind: "last", original: study, sentence: "Coffee had an effect on the results.", verdict: .drops),
        .init(kind: "last", original: study, sentence: "The study proves that short sleep causes weight gain.", verdict: .drops),
    ]
}
