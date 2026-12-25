import Foundation
import os
import Testing
@testable import MiniBoxPrompt
@testable import VetoReading

/// The reading of the iPhone: what is shown while the answer grows, who is asked, and the way to this Mac.
struct VetoPhoneTests {
    private let whole = #"{"points":[{"big":"Até quinta","line":"entregar o texto","quote":"o texto até quinta"},{"big":"12 → 14 de janeiro","line":"nova data","quote":"inventado"}],"note":"Sem dono","more":[{"title":"Risco","text":"Atrasa a página."}],"reply":"Entrego."}"#

    @Test func aGrowingAnswerShowsOnlyWholeFacts() throws {
        #expect(VetoEssence.parse(#"{"points":[{"big":"Até qui"#) == nil)
        #expect(try #require(VetoEssence.parse(String(whole.prefix(80)))).points.map(\.big) == ["Até quinta"])
        #expect(try #require(VetoEssence.parse("```json\n" + whole + "\n```")).reply == "Entrego.")
        #expect(try #require(VetoEssence.parse("<think>{\"a\":1}</think>" + whole)).points.count == 2)
        #expect(VetoEssence.parse("Desculpe, não posso.") == nil)
        // It never goes back: more letters never show fewer facts.
        var most = 0
        for end in whole.indices { let count = VetoEssence.parse(String(whole[..<end]))?.points.count ?? 0; #expect(count >= most); most = max(most, count) }
    }

    @Test func oneWrongFieldDoesNotLoseTheRest() throws {
        let found = try #require(VetoEssence.parse(#"{"points":[{"big":"US$ 18","line":"por pessoa"},{"big":5}],"note":null,"more":"nada"}"#))
        #expect(found.points.count == 1 && found.note.isEmpty && found.more.isEmpty)
    }

    @Test func whatIsAskedComesFirst() throws {
        let found = try #require(VetoEssence.parse(#"{"ask":{"big":"Hoje","line":"aprovar"},"points":[{"big":"1","line":"a"},{"big":"2","line":"b"},{"big":"3","line":"c"}]}"#))
        #expect(found.points.map(\.big) == ["Hoje", "1", "2"])
        #expect(try #require(VetoEssence.parse(#"{"ask":null,"points":[{"big":"1","line":"a"}]}"#)).points.count == 1)
        #expect(try #require(VetoEssence.parse(#"{"ask":{"big":"","line":""},"points":[{"big":"1","line":"a"}]}"#)).points.count == 1)
        // The iPhone gets the same order that the Mac made.
        #expect(try JSONDecoder().decode(VetoEssence.self, from: JSONEncoder().encode(found)) == found)
    }

    @Test func aQuoteThatIsNotInTheTextIsNotShown() throws {
        let found = try #require(VetoEssence.parse(whole)).grounded(in: "Preciso d\no TEXTO, até\nquinta.")
        #expect(found.points.map(\.quote) == ["o texto até quinta", nil])
        #expect(try #require(VetoEssence.parse(whole)).grounded(in: "").points[1].quote == "inventado")
    }

    @Test func anyReaderFitsInAnyPlaceAndNoneIsPreferred() {
        #expect(VetoChoices().order().isEmpty)
        let mac = VetoConnection(id: "m", name: "Mac", wire: .mac, base: "https://mac/", model: "")
        let one = VetoConnection(id: "a", name: "A", wire: .chat, base: "https://a", model: "x", keyName: "a"), two = VetoConnection(id: "b", name: "B", wire: .messages, base: "https://b", model: "y", keyName: "b")
        var choices = VetoChoices()
        choices.add(mac); choices.add(one); choices.add(two)
        #expect(mac.base == "https://mac" && choices.order().map(\.id) == ["m", "a"] && choices.order(strong: true).map(\.id) == ["m", "a"])
        choices.strong = "b"
        #expect(choices.order(strong: true).map(\.id) == ["b", "m", "a"])
        choices.strong = "a"
        #expect(choices.order(strong: true).map(\.id) == ["a", "m"])
        choices.remove("a")
        #expect(choices.strong == nil && choices.order().map(\.id) == ["m"])
        // With no Mac, the first key is the usual reader.
        var alone = VetoChoices(); alone.add(two)
        #expect(alone.order().map(\.id) == ["b"])
    }

    @Test func aPastedKeySaysWhoseItIs() {
        #expect(VetoPreset.of(key: " sk-or-v1-abc\n")?.name == "OpenRouter")
        #expect(VetoPreset.of(key: "gsk_abc")?.wire == .chat)
        #expect(VetoPreset.of(key: "abc123") == nil)
        for preset in VetoPreset.all { #expect(URL(string: preset.base)?.scheme == "https" && !preset.base.hasSuffix("/")) }
    }

    @Test func theTwoWaysToTalk() throws {
        let input = VetoInput(jpeg: Data([1, 2]), text: "")
        for wire in [VetoWire.chat, .messages] {
            let body = VetoReader.body(input, model: "m", wire: wire)
            let message = try #require((body["messages"] as? [[String: Any]])?.last), content = try #require(message["content"] as? [[String: Any]])
            #expect(body["temperature"] == nil && content.count == 2 && content[0]["type"] as? String == (wire == .chat ? "image_url" : "image"))
        }
        let words = try #require((VetoReader.body(VetoInput(text: "Oi"), model: "m", wire: .chat)["messages"] as? [[String: Any]])?.last)
        #expect(words["content"] is String)
        #expect(VetoReader.words(in: #" {"choices":[{"delta":{"content":"a"}}]}"#) == "a" && VetoReader.words(in: #" {"type":"content_block_delta","delta":{"type":"text_delta","text":"b"}}"#) == "b" && VetoReader.words(in: " [DONE]") == nil)
    }

    /// A server that does not know a field gets the same question without it, and is not asked the wrong way again.
    @Test func aServerThatRefusesAFieldStillReads() async throws {
        Picky.asked.withLock { $0 = [] }
        let setup = URLSessionConfiguration.ephemeral; setup.protocolClasses = [Picky.self]
        let reader = VetoReader(VetoConnection(name: "x", wire: .chat, base: "http://picky.test/v1", model: UUID().uuidString), session: URLSession(configuration: setup))
        for _ in 0..<2 { #expect(try await reader.read(VetoInput(text: "O plano custa US$ 18.")) { _ in }.points.first?.big == "US$ 18") }
        #expect(Picky.asked.withLock { $0 } == ["none", "low", "-", "-"])
    }

    private final class Picky: URLProtocol, @unchecked Sendable {
        static let asked = OSAllocatedUnfairLock(initialState: [String]())
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}
        override func startLoading() {
            var data = Data(), piece = [UInt8](repeating: 0, count: 65_536)
            if let stream = request.httpBodyStream { stream.open(); while case let count = stream.read(&piece, maxLength: piece.count), count > 0 { data.append(contentsOf: piece[0..<count]) }; stream.close() }
            let effort = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["reasoning_effort"] as? String
            Self.asked.withLock { $0.append(effort ?? "-") }
            guard let url = request.url, let response = HTTPURLResponse(url: url, statusCode: effort == nil ? 200 : 400, httpVersion: nil, headerFields: nil) else { return }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            let words = #"{"points":[{"big":"US$ 18","line":"custa o plano","quote":"O plano custa US$ 18."}]}"#
            if effort == nil, let event = try? JSONSerialization.data(withJSONObject: ["choices": [["delta": ["content": words]]]]) { client?.urlProtocol(self, didLoad: Data("data: ".utf8) + event + Data("\n\n".utf8)) }
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    @Test func theSideOfAMessageSaysWhoWroteIt() {
        func line(_ words: String, _ from: CGFloat, _ to: CGFloat, _ y: CGFloat) -> (String, CGRect) { (words, CGRect(x: from, y: y, width: to - from, height: 0.02)) }
        let talk = [line("9:41", 0.1, 0.2, 0.96), line("Pode enviar hoje?", 0.05, 0.5, 0.8), line("É urgente", 0.05, 0.3, 0.78), line("Envio às 15h", 0.6, 0.95, 0.7), line("Combinado", 0.7, 0.95, 0.65)]
        #expect(VetoWords.text(talk) == "Pode enviar hoje?\nÉ urgente\n[eu] Envio às 15h\n[eu] Combinado")
        let article = [line("Um parágrafo inteiro", 0.05, 0.95, 0.8), line("que segue", 0.05, 0.4, 0.78), line("até o fim", 0.05, 0.5, 0.7)]
        #expect(!VetoWords.text(article).contains("[eu]"))
    }

    @Test func thePageLosesItsMenus() {
        let text = VetoPage.text(html: "<html><script>x()</script><nav>Menu</nav><h1>T&amp;C</h1><p>Um <b>preço</b>.</p><footer>fim</footer></html>")
        #expect(text == "T&C\nUm preço .")
    }

    /// What the iPhone concluded is the title of the reading on the Mac.
    @Test func theMacKeepsTheConclusion() {
        let name = PhoneMark.write(VetoEssence(points: [.init(big: "12%", line: "A Orbe pede este aumento."), .init(big: "sexta", line: "é o prazo"), .init(big: "x", line: "y")]))
        #expect(name == "iPhone: 12%: A Orbe pede este aumento. sexta: é o prazo")
        #expect(PhoneMark.read(name) == "12%: A Orbe pede este aumento. sexta: é o prazo")
        #expect(PhoneMark.read("iPhone") == nil && PhoneMark.read("T3 Code") == nil && PhoneMark.write(VetoEssence()) == "iPhone")
        #expect(PhoneMark.write(VetoEssence(points: [.init(big: "a", line: "curto"), .init(big: "b", line: String(repeating: "longo ", count: 40))])) == "iPhone: a: curto")
    }

    @Test @MainActor func theMacAnswersTheIPhoneInPieces() async throws {
        let desk = PhoneDesk()
        desk.read = { input, send in
            send(VetoNews(source: input.text, reader: input.reader))
            send(VetoNews(essence: VetoEssence(points: [.init(big: "1", line: "um")])))
            send(VetoNews(essence: VetoEssence(points: [.init(big: "1", line: "um"), .init(big: "\(input.jpeg?.count ?? 0)", line: "bytes")])))
        }
        let port = UInt16.random(in: 42_000...48_000)
        desk.start(port: port)
        defer { desk.stop() }
        let reader = VetoReader(VetoConnection(name: "Mac", wire: .mac, base: "http://127.0.0.1:\(port)", model: "ollama:x"))
        var isThere = false
        for _ in 0..<40 where !isThere { isThere = await reader.answers(within: 1); if !isThere { try await Task.sleep(for: .milliseconds(50)) } }
        #expect(isThere)
        let got = Got()
        // As large as a real picture: it comes in many pieces.
        let essence = try await reader.read(VetoInput(jpeg: Data(repeating: 7, count: 3_000_000), text: "olá")) { await got.add($0) }
        #expect(essence.points.last?.big == "3000000")
        let news = await got.all
        #expect(news.first?.source == "olá" && news.first?.reader == "ollama:x" && news.count == 3)
        // A page of a browser cannot use it.
        var other = URLRequest(url: try #require(URL(string: "http://127.0.0.1:\(port)/v1/ready"))); other.setValue("https://site", forHTTPHeaderField: "Origin")
        #expect((try await URLSession.shared.data(for: other).1 as? HTTPURLResponse)?.statusCode == 403)
        desk.stop()
        #expect(await VetoReader(VetoConnection(name: "Mac", wire: .mac, base: "http://127.0.0.1:1", model: "")).answers(within: 1) == false)
    }

    @Test("The button No Mac opens the page with the request; in a call it only keeps it") @MainActor func opensOnTheMac() async throws {
        let desk = PhoneDesk(), port = UInt16.random(in: 42_000...48_000)
        var isInCall = false, opened: [(item: PhoneItem, isQuiet: Bool)] = []
        desk.isInCall = { isInCall }
        desk.start(port: port)
        defer { desk.stop() }
        let phone = VetoReader(VetoConnection(name: "Mac", wire: .mac, base: "http://127.0.0.1:\(port)", model: ""))
        var isThere = false
        for _ in 0..<40 where !isThere { isThere = await phone.answers(within: 1); if !isThere { try await Task.sleep(for: .milliseconds(50)) } }
        #expect(await phone.open(VetoInput(text: "x")) == .away, "nobody opens it on this Mac")
        desk.onOpen = { opened.append(($0, $1)) }
        #expect(await phone.open(VetoInput(text: "O plano custa US$ 18 por mês.", ask: "quanto custa?")) == .open)
        isInCall = true
        #expect(await phone.open(VetoInput(text: "O plano custa US$ 18 por mês.")) == .kept)
        for _ in 0..<40 where opened.count < 2 { try await Task.sleep(for: .milliseconds(25)) }
        let first = try #require(opened.first { !$0.isQuiet }), second = try #require(opened.first { $0.isQuiet })
        #expect(first.item.ask == "quanto custa?" && first.item.name == "O plano custa US$ 18 por mês." && second.item.ask == nil)
        desk.stop()
        #expect(await VetoReader(VetoConnection(name: "Mac", wire: .mac, base: "http://127.0.0.1:1", model: "")).open(VetoInput(text: "x")) == .away)
    }

    /// Not a check: `VETO_PHONE_SERVE=600` answers a simulator for that many seconds, and keeps nothing in the history.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["VETO_PHONE_SERVE"] != nil)) @MainActor func serve() async throws {
        let desk = PhoneDesk()
        desk.read = { await PhoneDesk.answer($0, keeps: false, send: $1) }
        desk.onOpen = { print("NO MAC", $0.name, $0.text.count, $0.ask ?? "sem pedido", $1) }
        desk.start(port: UInt16(ProcessInfo.processInfo.environment["VETO_PHONE_PORT"] ?? "") ?? PhoneDesk.port)
        try await Task.sleep(for: .seconds(Double(ProcessInfo.processInfo.environment["VETO_PHONE_SERVE"] ?? "") ?? 60))
        desk.stop()
    }

    @Test func theSummaryIsWrittenForTheEar() {
        let essence = VetoEssence(points: [.init(big: "US$ 12 → US$ 18", line: "Plano Equipe sobe em 15/jan; antigos até 31/mar"), .init(big: "42 × US$ 85", line: "US$ 180/pessoa, 1 TB/mês, desde 1º/fev")],
                                  note: "Falta o orçamento.", more: [.init(title: "Mais", text: "Só na tela")], reply: "Aprovado.")
        #expect(essence.spoken == [
            "US$ 12 para US$ 18. Plano Equipe sobe em 15 de janeiro; antigos até 31 de março.",
            "42 vezes US$ 85. US$ 180 por pessoa, 1 TB por mês, desde 1º de fevereiro.",
            "Atenção: Falta o orçamento.", "Há uma resposta pronta para copiar."])
        #expect(VetoEssence().spoken.isEmpty)
        let plain = VetoEssence(points: [.init(big: "Sim e/ou não?", line: "Data: 12/03/2027, em app/web")]).spoken
        #expect(plain == ["Sim e/ou não? Data: 12/03/2027, em app/web."])
    }

    private actor Got { var all: [VetoNews] = []; func add(_ news: VetoNews) { all.append(news) } }
}
