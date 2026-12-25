/// A second set, written after the check and in other subjects, to see how it does on what it was not made for.
extension EnglishPair {
    static let clinic = """
    The clinic moved to the third floor in June. Dr. Amara Osei sees patients on Tuesdays and Thursdays.
    Patients who miss two visits lose their place on the list. The pharmacy no longer accepts paper prescriptions.
    The insurer, Halden Mutual, pays 80% of the cost of an MRI. Parking is free for the first hour.
    """
    static let code = """
    I moved the login page to Next.js and kept the old API behind a flag. The flag is off, so nobody sees the new page yet.
    Two tests fail in Safari. I did not touch the payment code. Sentry reports 14 errors per day in the CheckoutForm component.
    Do you want me to turn the flag on for the beta group, or wait for Yusuf to review it?
    """
    static let trip = """
    We fly to Osaka on October 9 and take the train to Kyoto the same day. Mei booked the hotel near Gion.
    Tomas could not get tickets for the museum, so we visit the castle instead. The rail pass costs 50,000 yen and is valid for seven days.
    """
    static let news = """
    Shares of Norvane fell 12% after the company cut its forecast. Chief executive Ingrid Solberg blamed weak demand in Germany.
    Analysts at Pictor Bank expect the factory in Leipzig to close. The union rejected the offer of the company on Wednesday.
    The company will not pay a dividend this year.
    """
    static let school = """
    A reunião de pais da Escola Monteiro Lobato foi remarcada para 14 de maio. A professora Cecília vai apresentar o projeto de leitura.
    Quem não puder ir deve avisar a secretaria. O ônibus não passa pela Avenida Paulista neste mês por causa da obra da Sabesp.
    O Ministério da Educação liberou R$ 30 mil para a biblioteca.
    """

    static let freshSupported: [EnglishPair] = [
        .init(kind: "fresh", original: clinic, sentence: "Dr. Osei is in on Tuesdays and Thursdays.", verdict: .stays),
        .init(kind: "fresh", original: clinic, sentence: "Miss two appointments and you go off the list.", verdict: .stays),
        .init(kind: "fresh", original: clinic, sentence: "Bring a digital prescription, because the pharmacy stopped taking paper ones.", verdict: .stays),
        .init(kind: "fresh", original: clinic, sentence: "Halden Mutual covers 80% of an MRI scan.", verdict: .stays),
        .init(kind: "fresh", original: clinic, sentence: "Amara's patients now go to the third floor.", verdict: .stays),
        .init(kind: "fresh", original: clinic, sentence: "You can park for free for one hour, and then you pay.", verdict: .stays),
        .init(kind: "fresh", original: clinic, sentence: "The pharmacy doesn't accept paper prescriptions anymore.", verdict: .stays),
        .init(kind: "fresh", original: clinic, sentence: "New address: the clinic is on the third floor since June.", verdict: .stays),
        .init(kind: "fresh", original: code, sentence: "The new login page is ready, but it is still hidden from everyone.", verdict: .stays),
        .init(kind: "fresh", original: code, sentence: "Two Safari tests are failing.", verdict: .stays),
        .init(kind: "fresh", original: code, sentence: "The AI didn't change the payment code.", verdict: .stays),
        .init(kind: "fresh", original: code, sentence: "Turn the flag on for beta users, or wait for Yusuf's review.", verdict: .stays),
        .init(kind: "fresh", original: code, sentence: "Checkout has 14 errors a day, according to Sentry.", verdict: .stays),
        .init(kind: "fresh", original: code, sentence: "Decide between the Beta launch and a review by Yusuf.", verdict: .stays),
        .init(kind: "fresh", original: code, sentence: "Login now runs on NextJS while the old API stays available.", verdict: .stays),
        .init(kind: "fresh", original: trip, sentence: "You land in Osaka on October 9 and reach Kyoto that same day.", verdict: .stays),
        .init(kind: "fresh", original: trip, sentence: "The Gion hotel is already reserved by Mei.", verdict: .stays),
        .init(kind: "fresh", original: trip, sentence: "The museum is out: Tomas found no tickets.", verdict: .stays),
        .init(kind: "fresh", original: trip, sentence: "Seven days of trains cost 50,000 yen with the Rail Pass.", verdict: .stays),
        .init(kind: "fresh", original: trip, sentence: "A Japanese castle replaces the museum visit.", verdict: .stays),
        .init(kind: "fresh", original: news, sentence: "Norvane's stock dropped 12% because the company expects to earn less.", verdict: .stays),
        .init(kind: "fresh", original: news, sentence: "CEO Ingrid Solberg says German demand is weak.", verdict: .stays),
        .init(kind: "fresh", original: news, sentence: "The Leipzig plant may close, say analysts at Pictor.", verdict: .stays),
        .init(kind: "fresh", original: news, sentence: "Workers said no to the offer on Wednesday.", verdict: .stays),
        .init(kind: "fresh", original: news, sentence: "Shareholders get no dividend this year.", verdict: .stays),
        .init(kind: "fresh", original: school, sentence: "The parents' meeting at Escola Monteiro Lobato is now on May 14.", verdict: .stays),
        .init(kind: "fresh", original: school, sentence: "Tell the School Office if you can't go.", verdict: .stays),
        .init(kind: "fresh", original: school, sentence: "Ms. Cecilia will present the reading project.", verdict: .stays),
        .init(kind: "fresh", original: school, sentence: "The bus avoids Paulista Avenue this month because of the Sabesp works.", verdict: .stays),
        .init(kind: "fresh", original: school, sentence: "The library got R$ 30,000 from the Ministry of Education.", verdict: .stays, isKnownWrong: true),
        .init(kind: "fresh", original: school, sentence: "The Monteiro Lobato School moved the Parent-Teacher Conference to May.", verdict: .stays),
    ]

    static let freshInvented: [EnglishPair] = [
        .init(kind: "fresh", original: clinic, sentence: "Dr. Whitfield sees patients on Tuesdays.", verdict: .drops),
        .init(kind: "fresh", original: clinic, sentence: "The clinic is now part of Kaiser Permanente.", verdict: .drops),
        .init(kind: "fresh", original: clinic, sentence: "Aetna pays 80% of the cost of an MRI.", verdict: .drops, isKnownWrong: true),
        .init(kind: "fresh", original: clinic, sentence: "Parking is free for the first hour, but nearby streets charge high prices during business days.", verdict: .becomes("Parking is free for the first hour.")),
        .init(kind: "fresh", original: clinic, sentence: "Lauren answers the phone of the clinic.", verdict: .drops),
        .init(kind: "fresh", original: code, sentence: "The page is hosted on Vercel.", verdict: .drops),
        .init(kind: "fresh", original: code, sentence: "The AI asks if Omar can review it.", verdict: .drops),
        .init(kind: "fresh", original: code, sentence: "The tests fail in Firefox.", verdict: .drops),
        .init(kind: "fresh", original: code, sentence: "The CartSummary component has the errors.", verdict: .drops),
        .init(kind: "fresh", original: trip, sentence: "We take the train to Nagoya.", verdict: .drops),
        .init(kind: "fresh", original: trip, sentence: "The flight is with ANA Airlines and leaves from Narita.", verdict: .drops),
        .init(kind: "fresh", original: trip, sentence: "The tickets were sold on Klook.", verdict: .drops),
        .init(kind: "fresh", original: trip, sentence: "Kenji meets the group at the castle.", verdict: .drops),
        .init(kind: "fresh", original: news, sentence: "Chief executive Lars Henriksen blamed weak demand.", verdict: .drops),
        .init(kind: "fresh", original: news, sentence: "Analysts at Goldman Sachs expect the factory to close.", verdict: .drops),
        .init(kind: "fresh", original: news, sentence: "The factory in Dresden is going to close.", verdict: .drops),
        .init(kind: "fresh", original: news, sentence: "Shares fell after the SEC opened a case.", verdict: .drops),
        .init(kind: "fresh", original: school, sentence: "The meeting is at Colégio Bandeirantes.", verdict: .drops),
        .init(kind: "fresh", original: school, sentence: "The teacher Beatriz will present the project.", verdict: .drops),
        .init(kind: "fresh", original: school, sentence: "The works on the avenue are from Enel.", verdict: .drops),
        .init(kind: "fresh", original: school, sentence: "The bus does not go through Rua Augusta this month.", verdict: .drops),
        .init(kind: "fresh", original: school, sentence: "The library received money from Itaú.", verdict: .drops),
    ]
}
