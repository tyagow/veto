/// The third set. It was written when the check was ready and looks for its weak places: true sentences that look like a denied
/// fact or like a swap, translated names, and names in unusual places.
extension EnglishPair {
    static let meeting = """
    Priya presented the numbers of the quarter. Revenue did not grow in Brazil, but it grew in Mexico.
    Omar asked for two more engineers. Priya did not agree to hire anyone before July.
    Not all customers got the email. The team only answers tickets during business hours.
    The new pricing page was not approved by Legal. Omar, who leads sales, wants to launch it anyway.
    Nadia's team fixed the bug, and Omar's team wrote the announcement.
    """
    static let lease = """
    The landlord, Mr. Whitcombe, will not renew the lease of the shop on Alder Street. The tenant has to leave by August 31.
    The deposit is returned within 30 days if there is no damage. Pets are not allowed in the building.
    Rent did not go up last year. The agency Brightkey handles the visits and charges nothing for them.
    """
    static let study = """
    Researchers at the University of Oslo followed 1,200 adults for six years. People who slept less than six hours did not lose weight.
    The study does not prove that short sleep causes weight gain. Coffee had no effect on the results.
    Lead author Signe Dahl said the group will study teenagers next. The Norwegian Research Council paid for the work.
    """
    static let mailPortuguese = """
    Oi, Renata. A Construtora Alvorada mandou o orçamento da reforma: R$ 48.900, com entrega em março.
    O engenheiro Wagner acha que o telhado aguenta mais um inverno. A Prefeitura ainda não liberou o alvará.
    Se você aprovar, a equipe da Alvorada começa na quarta. O pagamento é por Pix ou boleto do Banco do Brasil.
    Abraço, Cláudia
    """
    static let memoPortuguese = """
    O Conselho Nacional de Justiça mudou a regra. A Lei Geral de Proteção de Dados vale também para os cartórios.
    O Tribunal de Contas da União vai fiscalizar em 2027. O sistema Prisma não fica fora do ar na migração.
    A Diretoria de Compras pediu prazo ao fornecedor TecnoVale, de Joinville.
    """

    static let lastSupported: [EnglishPair] = [
        .init(kind: "last", original: meeting, sentence: "Revenue grew in Mexico.", verdict: .stays),
        .init(kind: "last", original: meeting, sentence: "Some customers got the email.", verdict: .stays),
        .init(kind: "last", original: meeting, sentence: "Omar wants two extra engineers.", verdict: .stays),
        .init(kind: "last", original: meeting, sentence: "Priya refused to hire before July.", verdict: .stays),
        .init(kind: "last", original: meeting, sentence: "Legal hasn't approved the pricing page, but Omar still wants it live.", verdict: .stays),
        .init(kind: "last", original: meeting, sentence: "Omar leads sales and asked for engineers.", verdict: .stays),
        .init(kind: "last", original: meeting, sentence: "The team answers tickets during business hours.", verdict: .stays),
        .init(kind: "last", original: meeting, sentence: "Nadia's people fixed the bug.", verdict: .stays),
        .init(kind: "last", original: meeting, sentence: "Q3 numbers: Priya showed them to everyone.", verdict: .stays, isKnownWrong: true),
        .init(kind: "last", original: meeting, sentence: "Decide if the Pricing Page goes live without Legal.", verdict: .stays),
        .init(kind: "last", original: lease, sentence: "Whitcombe won't renew, so you leave by August 31.", verdict: .stays),
        .init(kind: "last", original: lease, sentence: "Without damage, the deposit comes back in 30 days.", verdict: .stays),
        .init(kind: "last", original: lease, sentence: "Rent stayed the same last year.", verdict: .stays),
        .init(kind: "last", original: lease, sentence: "Visits with Brightkey are free.", verdict: .stays),
        .init(kind: "last", original: lease, sentence: "No dogs or cats: the building bans Pets.", verdict: .stays),
        .init(kind: "last", original: lease, sentence: "Find another shop, because the one on Alder St. is no longer yours after August.", verdict: .stays),
        .init(kind: "last", original: lease, sentence: "Mr. Whitcombe ends the lease on August 31.", verdict: .stays),
        .init(kind: "last", original: lease, sentence: "Tenants pay nothing for visits.", verdict: .stays),
        .init(kind: "last", original: study, sentence: "Sleeping less than six hours didn't make people thinner.", verdict: .stays),
        .init(kind: "last", original: study, sentence: "The Oslo study can't say that short sleep causes weight gain.", verdict: .stays),
        .init(kind: "last", original: study, sentence: "Coffee made no difference.", verdict: .stays),
        .init(kind: "last", original: study, sentence: "Dahl's group studies teenagers next.", verdict: .stays),
        .init(kind: "last", original: study, sentence: "Norway's Research Council funded it.", verdict: .stays),
        .init(kind: "last", original: study, sentence: "The study followed 1,200 people, and the next one is about teens.", verdict: .stays),
        .init(kind: "last", original: study, sentence: "According to Signe Dahl, teenagers come next.", verdict: .stays),
        .init(kind: "last", original: mailPortuguese, sentence: "Alvorada's quote for the renovation is R$ 48.900.", verdict: .stays),
        .init(kind: "last", original: mailPortuguese, sentence: "The engineer, Wagner, thinks the roof survives one more winter.", verdict: .stays),
        .init(kind: "last", original: mailPortuguese, sentence: "City Hall has not issued the Building Permit yet.", verdict: .stays),
        .init(kind: "last", original: mailPortuguese, sentence: "If you approve it, the crew from Alvorada starts on Wednesday.", verdict: .stays),
        .init(kind: "last", original: mailPortuguese, sentence: "You can pay with Pix or a bank slip from Banco do Brasil.", verdict: .stays),
        .init(kind: "last", original: mailPortuguese, sentence: "Claudia is waiting for your answer.", verdict: .stays),
        .init(kind: "last", original: mailPortuguese, sentence: "The company, Alvorada Construction, delivers in March.", verdict: .stays),
        .init(kind: "last", original: memoPortuguese, sentence: "The National Justice Council changed the rule.", verdict: .stays),
        .init(kind: "last", original: memoPortuguese, sentence: "Notary offices must follow the LGPD too.", verdict: .stays),
        .init(kind: "last", original: memoPortuguese, sentence: "The General Data Protection Law now covers Notary Offices.", verdict: .stays),
        .init(kind: "last", original: memoPortuguese, sentence: "In 2027 the Federal Court of Accounts inspects it.", verdict: .stays),
        .init(kind: "last", original: memoPortuguese, sentence: "During the migration the Prisma system stays up.", verdict: .stays),
        .init(kind: "last", original: memoPortuguese, sentence: "The Purchasing Board asked TecnoVale for more time.", verdict: .stays),
        .init(kind: "last", original: memoPortuguese, sentence: "The supplier in Joinville, Tecnovale, has to answer.", verdict: .stays),
    ]

    static let lastInvented: [EnglishPair] = [
        .init(kind: "last", original: meeting, sentence: "The numbers are in Tableau.", verdict: .drops),
        .init(kind: "last", original: meeting, sentence: "Revenue grew in Mexico and Colombia.", verdict: .drops),
        .init(kind: "last", original: lease, sentence: "The shop on Birchwood Road is the one to leave.", verdict: .drops),
        .init(kind: "last", original: lease, sentence: "The agency Zillow handles the visits.", verdict: .drops),
        .init(kind: "last", original: study, sentence: "Researchers at Harvard followed the adults.", verdict: .drops),
        .init(kind: "last", original: study, sentence: "The paper came out in Nature Medicine.", verdict: .drops, isKnownWrong: true),
        .init(kind: "last", original: study, sentence: "Lead author Erik Lund said teenagers are next.", verdict: .drops),
        .init(kind: "last", original: mailPortuguese, sentence: "The engineer Marcelo thinks the roof is fine.", verdict: .drops),
        .init(kind: "last", original: mailPortuguese, sentence: "The quote came from Construtora Tenda.", verdict: .drops),
        .init(kind: "last", original: mailPortuguese, sentence: "You can pay through Nubank.", verdict: .drops),
        .init(kind: "last", original: mailPortuguese, sentence: "The work happens in Curitiba.", verdict: .drops),
        .init(kind: "last", original: memoPortuguese, sentence: "The supplier Logimax asked for more time.", verdict: .drops),
        .init(kind: "last", original: memoPortuguese, sentence: "The Oracle system stays up in the migration.", verdict: .drops),
        .init(kind: "last", original: memoPortuguese, sentence: "Judge Tavares changed the rule.", verdict: .drops),
    ]
}
