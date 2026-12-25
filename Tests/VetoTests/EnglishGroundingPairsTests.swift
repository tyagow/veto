/// Pairs written by hand: a text, and one sentence in English that a model could write about it.
/// The verdict was written before the check existed. `isKnownWrong` marks what the check still gets wrong, on purpose.
struct EnglishPair: Sendable, CustomStringConvertible {
    enum Verdict: Equatable, Sendable {
        case stays
        case drops
        /// Only the addition at the end goes.
        case becomes(String)
    }

    let kind: String, original: String, sentence: String, verdict: Verdict
    var isKnownWrong = false

    var description: String { "[\(kind)] \(sentence)" }

    // MARK: Originals

    static let contract = """
    The contract with Orbe ends on March 3. Helena Prado recommends renewing it for one year.
    Leaving costs $18,000 and the contract does not include a fine for downtime.
    The service went down three times this quarter, and the longest failure took 47 minutes.
    Legal must review the new clause before Friday. Bruno approved the budget, but Marina refused the extra hours.
    """
    static let release = """
    The calendar fix is ready but it is not published. 96 customers were charged and never received the order.
    I ran the tests on GitHub Actions. The backup didn't run last night because the disk was full.
    The team uses PostgreSQL and a REST API. The Service Level Agreement promises 99.9% of uptime.
    I can publish the fix tonight if you approve it.
    """
    static let library = """
    In 1998 the town of Harrow Creek had one library. The roof leaked, and the council planned to close it.
    Volunteers started opening the building two evenings a week with battery lanterns.
    A grant paid for a new roof. A café inside the building lost money for three years and closed in 2012.
    The World Health Organization praised the reading program. Anyone who lives in the town can vote.
    """
    static let portuguese = """
    O contrato com a Orbe vence em 3 de março. A Helena Prado recomenda renovar por um ano.
    O Jurídico precisa revisar a cláusula nova até sexta-feira. O João pediu a chave do portão ao pintor.
    A filial de São Paulo fica aberta, mas a de Lisboa fecha em dezembro.
    O Banco Central e a Receita Federal ainda não responderam. A IA pergunta se pode publicar na segunda.
    """
    static let spanish = """
    El contrato con Orbe termina el 3 de marzo. Lucía Fernández recomienda renovar por un año.
    La oficina de Londres cierra en diciembre y el equipo de Alemania sigue igual.
    """

    // MARK: What the text supports

    static let supported: [EnglishPair] = [
        .init(kind: "paraphrase", original: contract, sentence: "Helena Prado thinks you should renew with Orbe for another year.", verdict: .stays),
        .init(kind: "paraphrase", original: contract, sentence: "Ending the deal costs $18,000.", verdict: .stays),
        .init(kind: "paraphrase", original: contract, sentence: "The worst outage lasted 47 minutes.", verdict: .stays),
        .init(kind: "paraphrase", original: release, sentence: "Nobody can use the correction yet, since it is still waiting for your approval.", verdict: .stays),
        .init(kind: "paraphrase", original: library, sentence: "Every resident of Harrow Creek has a vote.", verdict: .stays),
        .init(kind: "plural", original: contract, sentence: "The services failed three times.", verdict: .stays),
        .init(kind: "plural", original: release, sentence: "The team works with REST APIs and PostgreSQL.", verdict: .stays),
        .init(kind: "plural", original: library, sentence: "The grants paid for the roofs of the library.", verdict: .stays),
        .init(kind: "verb form", original: contract, sentence: "Bruno approves the budget, but Marina is refusing the extra hours.", verdict: .stays),
        .init(kind: "verb form", original: library, sentence: "The council was planning to close the library.", verdict: .stays),
        .init(kind: "verb form", original: release, sentence: "The tests are running on GitHub Actions, and the customers received no order.", verdict: .stays),
        .init(kind: "negation", original: release, sentence: "The backup did not run last night.", verdict: .stays),
        .init(kind: "negation", original: release, sentence: "The fix isn't published.", verdict: .stays),
        .init(kind: "negation", original: contract, sentence: "The contract doesn't include a fine for downtime.", verdict: .stays),
        .init(kind: "negation", original: contract, sentence: "There is no fine for downtime in the contract.", verdict: .stays),
        .init(kind: "negation", original: release, sentence: "The backup failed last night.", verdict: .stays),
        .init(kind: "acronym", original: library, sentence: "The reading program was praised by the WHO.", verdict: .stays),
        .init(kind: "acronym", original: release, sentence: "The uptime in the SLA is 99.9%.", verdict: .stays),
        .init(kind: "acronym", original: "The WHO praised the program. The SLA promises an answer in one day.", sentence: "The program was praised by the World Health Organization.", verdict: .stays),
        .init(kind: "acronym", original: "The WHO praised the program. The SLA promises an answer in one day.", sentence: "An answer in one day is in the Service Level Agreement.", verdict: .stays),
        .init(kind: "possessive", original: contract, sentence: "The renewal is Helena's recommendation.", verdict: .stays),
        .init(kind: "possessive", original: contract, sentence: "The end of Orbe’s contract is on March 3.", verdict: .stays),
        .init(kind: "possessive", original: "Marcos' report says the painter needs the key.", sentence: "The painter needs the key, in the report of Marcos.", verdict: .stays),
        .init(kind: "sentence start", original: contract, sentence: "Renewing keeps the price. Switching costs $18,000.", verdict: .stays),
        .init(kind: "sentence start", original: contract, sentence: "Lawyers must read the new clause before Friday.", verdict: .stays),
        .init(kind: "sentence start", original: release, sentence: "Customers paid: Orders never arrived.", verdict: .stays),
        .init(kind: "sentence start", original: library, sentence: "“Volunteers opened the building at night.”", verdict: .stays),
        .init(kind: "calendar", original: "The meeting is on 12/03 and the invoice is due one week later.", sentence: "The meeting is on a Thursday in December or in March.", verdict: .stays),
        .init(kind: "calendar", original: contract, sentence: "Legal has until Friday, and the contract ends in March.", verdict: .stays),
        .init(kind: "AI", original: release, sentence: "Approve it and the AI publishes the fix tonight.", verdict: .stays),
        .init(kind: "AI", original: release, sentence: "The fix is ready, so an AI can publish it.", verdict: .stays),
        .init(kind: "capital", original: contract, sentence: "The clause goes to the Legal Department and then to the Board.", verdict: .stays),
        .init(kind: "capital", original: "the github actions of the team run on postgres", sentence: "The team runs GitHub Actions on PostgreSQL.", verdict: .stays),
        .init(kind: "capital", original: contract, sentence: "The failure was LONG and I did NOT expect it.", verdict: .stays),
        .init(kind: "capital", original: contract, sentence: "Renew the Contract with Orbe Before the Deadline", verdict: .stays),
        .init(kind: "address", original: "From: ricardo.tavares@vertix.com\nPlease send the key of the gate to the painter.", sentence: "Send the key to the painter, as Ricardo Tavares of Vertix asks.", verdict: .stays),
        .init(kind: "nickname", original: "Alexandre and Fernanda will send the signed contract on Monday.", sentence: "The contract comes from Alex and Fernanda.", verdict: .stays),
        .init(kind: "addition", original: contract, sentence: "Leaving costs $18,000, but the contract has no fine for downtime.", verdict: .stays),
        .init(kind: "addition", original: contract, sentence: "Renew the contract, because Helena recommends one more year.", verdict: .stays),
        .init(kind: "addition", original: library, sentence: "The café closed in 2012, because it lost money for three years.", verdict: .stays),
        .init(kind: "denied", original: "We do not ship the order before Friday.", sentence: "The order ships after Friday.", verdict: .stays),
        .init(kind: "denied", original: "The contract does not end until May.", sentence: "The contract ends in May.", verdict: .stays),
        .init(kind: "denied", original: "The budget is not approved. Please read it today.", sentence: "Approve the budget.", verdict: .stays),
        .init(kind: "denied", original: "In January the budget was not approved. In March the board approved the budget.", sentence: "The budget was approved.", verdict: .stays),
        .init(kind: "swap", original: "Ana and Bruno approved the budget.", sentence: "Ana approved the budget.", verdict: .stays),
        .init(kind: "swap", original: "The budget was approved by Ana. Bruno asked for it.", sentence: "Ana approved the budget that Bruno requested.", verdict: .stays),
        // The text is in Portuguese or in Spanish, and the answer is in English.
        .init(kind: "translated", original: portuguese, sentence: "The contract with Orbe ends on March 3, and Helena Prado recommends renewing it.", verdict: .stays),
        .init(kind: "translated", original: portuguese, sentence: "The Legal Department must review the new clause by Friday.", verdict: .stays),
        .init(kind: "translated", original: portuguese, sentence: "Now João wants the painter to have the key.", verdict: .stays),
        .init(kind: "translated", original: portuguese, sentence: "Yes, Joao asked the painter for the gate key.", verdict: .stays),
        .init(kind: "translated", original: portuguese, sentence: "The office in Sao Paulo stays open, but the Lisbon one closes in December.", verdict: .stays),
        .init(kind: "translated", original: portuguese, sentence: "Both the Central Bank and the Federal Revenue Service have not answered.", verdict: .stays),
        .init(kind: "translated", original: portuguese, sentence: "The AI asks if it can publish on Monday.", verdict: .stays),
        .init(kind: "translated", original: "O PIB do Brasil caiu e a ONU publicou o relatório em Genebra.", sentence: "The GDP of Brazil fell, and the UN report came out in Geneva.", verdict: .stays),
        .init(kind: "translated", original: "A nota da Fase 1 vai para o Financeiro. O Depósito da Zona Leste reabre depois do Carnaval.", sentence: "The invoice of Phase 1 goes to Finance, and the East Zone Warehouse reopens after Carnival.", verdict: .stays),
        .init(kind: "translated", original: spanish, sentence: "The London office closes in December, and the team in Germany stays the same.", verdict: .stays),
        .init(kind: "translated", original: spanish, sentence: "The renewal is what Lucia Fernandez recommends.", verdict: .stays),
    ]

    // MARK: What the text does not support

    static let invented: [EnglishPair] = [
        .init(kind: "person", original: contract, sentence: "The renewal depends on Ricardo Tavares.", verdict: .drops),
        .init(kind: "person", original: contract, sentence: "The clause was written by Souza.", verdict: .drops),
        .init(kind: "person", original: contract, sentence: "Ricardo approved the budget.", verdict: .drops),
        .init(kind: "person", original: contract, sentence: "Helena Costa recommends renewing the contract.", verdict: .drops),
        .init(kind: "person", original: library, sentence: "The volunteers were led by Margaret Hollis.", verdict: .drops),
        .init(kind: "person", original: release, sentence: "Ask Priya to publish the fix.", verdict: .drops),
        .init(kind: "person", original: release, sentence: "It was Daniel's test that failed.", verdict: .drops),
        .init(kind: "person", original: "Roberto signed the contract yesterday.", sentence: "The contract was signed by Roberta.", verdict: .drops),
        .init(kind: "company", original: contract, sentence: "The service is hosted by Vertix.", verdict: .drops),
        .init(kind: "company", original: contract, sentence: "Microsoft offers a better price.", verdict: .drops),
        .init(kind: "company", original: release, sentence: "The order went out with FedEx.", verdict: .drops),
        .init(kind: "company", original: library, sentence: "The grant came from Google.", verdict: .drops),
        .init(kind: "company", original: library, sentence: "The café belonged to Starbucks, and it closed in 2012.", verdict: .drops),
        .init(kind: "company", original: release, sentence: "The backup is on AWS.", verdict: .drops),
        .init(kind: "product", original: release, sentence: "The team uses MongoDB for the calendar.", verdict: .drops),
        .init(kind: "product", original: release, sentence: "MySQL holds the orders.", verdict: .drops),
        .init(kind: "product", original: release, sentence: "The fix goes out with Kubernetes tonight.", verdict: .drops),
        .init(kind: "product", original: contract, sentence: "The new clause is in Salesforce.", verdict: .drops),
        .init(kind: "acronym", original: contract, sentence: "The clause must follow the GDPR.", verdict: .drops),
        .init(kind: "city", original: contract, sentence: "Legal meets in Chicago before Friday.", verdict: .drops),
        .init(kind: "city", original: library, sentence: "The town is near Boston.", verdict: .drops),
        .init(kind: "city", original: library, sentence: "The library moved to Cedar Falls.", verdict: .drops),
        .init(kind: "addition", original: contract, sentence: "Leaving costs $18,000, but it avoids expensive problems with foreign suppliers.", verdict: .becomes("Leaving costs $18,000.")),
        .init(kind: "addition", original: contract, sentence: "Renew the contract with Orbe, because competitors usually raise prices after summer holidays.", verdict: .becomes("Renew the contract with Orbe.")),
        .init(kind: "addition", original: library, sentence: "The café closed in 2012 because customers preferred modern coffee chains.", verdict: .becomes("The café closed in 2012.")),
        .init(kind: "translated", original: portuguese, sentence: "The clause was written by Ricardo Tavares.", verdict: .drops),
        .init(kind: "translated", original: portuguese, sentence: "Ricardo asked for the key.", verdict: .drops),
        .init(kind: "translated", original: portuguese, sentence: "The contract with Vertix ends on March 3.", verdict: .drops),
        .init(kind: "translated", original: portuguese, sentence: "The office in Chicago closes in December.", verdict: .drops),
        .init(kind: "translated", original: portuguese, sentence: "The contract is saved in Salesforce.", verdict: .drops),
        .init(kind: "translated", original: spanish, sentence: "The office in Paris closes in December.", verdict: .drops),
        .init(kind: "translated", original: spanish, sentence: "The renewal is what Javier Ortega recommends.", verdict: .drops),
        // Two common words side by side look like a department or a title, so they pass.
        .init(kind: "company", original: contract, sentence: "The service is hosted by Blue River.", verdict: .drops, isKnownWrong: true),
    ]
}
