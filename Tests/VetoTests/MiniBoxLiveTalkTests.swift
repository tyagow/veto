import AVFoundation
import Foundation
@testable import MiniBoxBrainstorm
@testable import MiniBoxCore
import MiniBoxPresentation
import os
import Testing

/// A service that says what the test tells it to and keeps what it got.
final class FakeLine: MiniBoxLiveSocket {
    private let got = OSAllocatedUnfairLock(initialState: [String]()), shut = OSAllocatedUnfairLock(initialState: false)
    private let messages: AsyncThrowingStream<Data, any Error>, feed: AsyncThrowingStream<Data, any Error>.Continuation
    init() { (messages, feed) = AsyncThrowingStream<Data, any Error>.makeStream() }
    var sent: [String] { got.withLock { $0 } }
    var isClosed: Bool { shut.withLock { $0 } }
    /// All but the sound of the microphone.
    var orders: [String] { sent.filter { !$0.contains("input_audio.append") && !$0.contains("audio/pcm;rate") } }
    func say(_ text: String) { feed.yield(Data(text.utf8)) }
    func fail(_ error: MiniBoxLiveBreak) { feed.finish(throwing: error) }
    func send(_ text: String) async throws { got.withLock { $0.append(text) } }
    func receive() async throws -> Data { for try await data in messages { return data }; throw MiniBoxLiveBreak(code: 1_000) }
    func close() { shut.withLock { $0 = true }; feed.finish() }
}

final class FakeRoom: MiniBoxLiveSound, @unchecked Sendable {
    struct Now { var played = Data(), isPlaying = false, isOpen = false, rate = 0.0, cleared = 0 }
    let now = OSAllocatedUnfairLock(initialState: Now())
    private let take = OSAllocatedUnfairLock<(@Sendable (Data) -> Void)?>(initialState: nil), gone = OSAllocatedUnfairLock<(@Sendable () -> Void)?>(initialState: nil)
    var level: Double { 0.5 }
    var isPlaying: Bool { now.withLock { $0.isPlaying } }
    func start(rate: Double, _ take: @escaping @Sendable (Data) -> Void, ended: @escaping @Sendable () -> Void) throws {
        now.withLock { $0.isOpen = true; $0.rate = rate }
        self.take.withLock { $0 = take }; gone.withLock { $0 = ended }
    }
    func hear(_ pcm: Data) { take.withLock { $0 }?(pcm) }
    func unplug() { gone.withLock { $0 }?() }
    func play(_ pcm: Data) { now.withLock { $0.played += pcm; $0.isPlaying = true } }
    func clear() { now.withLock { $0.isPlaying = false; $0.cleared += 1 } }
    func close() { now.withLock { $0.isOpen = false; $0.isPlaying = false } }
}

@MainActor
final class LiveBench {
    var time = 1_000.0, lines: [FakeLine] = [], rooms: [FakeRoom] = [], requests: [URLRequest] = []
    var asked: [String] = [], asides: [[String]] = [], ends: [MiniBoxLiveTalk.End] = []
    var line: FakeLine { lines[lines.count - 1] }
    var room: FakeRoom { rooms[rooms.count - 1] }
    private(set) var talk: MiniBoxLiveTalk!

    /// The closures keep the bench alive: the tasks of a talk can end after the test.
    init(key: String? = "segredo") {
        talk = MiniBoxLiveTalk(key: { _ in key }, open: { self.requests.append($0); self.lines.append(FakeLine()); return self.line },
                               sound: { self.rooms.append(FakeRoom()); return self.room }, mayListen: { true }, clock: { self.time })
        talk.onAsk = { self.asked.append($0) }
        talk.onAside = { self.asides.append([$0, $1]) }
        talk.onEnd = { self.ends.append($0) }
    }

    func wait(_ what: String = "", _ done: () -> Bool) async { for _ in 0..<600 where !done() { try? await Task.sleep(for: .milliseconds(5)) }; #expect(done(), "\(what)") }
    func open(_ service: MiniBoxLiveService) async {
        talk.start(service, instructions: "Seja breve.")
        await wait("hello") { !lines.isEmpty && !line.sent.isEmpty }
        line.say(service == .gemini ? #"{"setupComplete":{}}"# : #"{"type":"session.started","session":{"id":"s1"}}"#)
        await wait("open") { talk.state == .listening }
    }
}

@MainActor
@Suite("Voz ao vivo")
struct MiniBoxLiveTalkTests {
    private func object(_ text: String) throws -> [String: Any] { try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]) }

    @Test("the first message of each service has what its page asks for, and the key is only in the header")
    func hello() throws {
        let open = MiniBoxLiveDialect(.bossa), session = try #require(object(open.hello("Oi \"você\""))["session"] as? [String: Any])
        #expect(session["model"] as? String == "gpt-live-1.2" && session["instructions"] as? String == "Oi \"você\"" && session["store"] as? Bool == false)
        #expect((session["delegation"] as? [String: String]) == ["type": "client"])
        #expect(open.hello("x").contains(#""audio":{"format":{"rate":24000,"type":"audio/pcm"},"output":{"voice":"bossa"}}"#))
        #expect(open.request(key: "segredo").value(forHTTPHeaderField: "Authorization") == "Bearer segredo")
        let gemini = MiniBoxLiveDialect(.gemini), setup = try #require(object(gemini.hello("Oi"))["setup"] as? [String: Any])
        #expect(setup["model"] as? String == "models/gemini-live-1" && gemini.hello("x").contains(#""responseModalities":["AUDIO"]"#) && gemini.hello("x").contains(#""name":"pedir_ao_estudio""#))
        #expect(gemini.request(key: "segredo").value(forHTTPHeaderField: "x-goog-api-key") == "segredo")
        for service in MiniBoxLiveService.allCases {
            let dialect = MiniBoxLiveDialect(service)
            #expect(!dialect.request(key: "segredo").url!.absoluteString.contains("segredo") && !dialect.hello("x").contains("segredo"))
            #expect(try !object(dialect.sound(Data([1, 2, 255]))).isEmpty)
            #expect(MiniBoxTalkVoice.Choice(rawValue: service.rawValue)?.live == service)
        }
    }

    @Test("reads what arrives, also many things in one message, and ignores what it does not know")
    func read() {
        let voice = MiniBoxLiveDialect(.tempo), gemini = MiniBoxLiveDialect(.gemini)
        func open(_ text: String) -> [MiniBoxLiveEvent] { voice.read(Data(text.utf8)) }
        #expect(open(#"{"type":"session.output_audio.delta","delta":"AQI="}"#) == [.sound(Data([1, 2]))])
        #expect(open(#"{"type":"session.delegation.created","delegation":{"id":"d1","target":"client"}}"#) == [.asks(id: "d1", text: "")])
        #expect(open(#"{"type":"session.closed","reason":"expired","usage":{"seconds":12}}"#) == [.used(seconds: 12), .closed(reason: "expired")])
        #expect(open(#"{"type":"error","error":{"code":null,"type":"invalid_request_error","message":"não"}}"#) == [.refused(code: "invalid_request_error", message: "não")])
        #expect(open(#"{"type":"session.novidade"}"#).isEmpty && open("isto não é JSON").isEmpty)
        let many = #"{"serverContent":{"interrupted":true,"inputTranscription":{"text":"oi"},"modelTurn":{"parts":[{"inlineData":{"mimeType":"audio/pcm;rate=24000","data":"AQI="}},{"inlineData":{"data":"AwQ="}}]},"outputTranscription":{"text":"olá"},"turnComplete":true}}"#
        #expect(gemini.read(Data(many.utf8)) == [.interrupted, .heard("oi"), .sound(Data([1, 2])), .sound(Data([3, 4])), .said("olá"), .turnEnded])
        #expect(gemini.read(Data(#"{"toolCall":{"functionCalls":[{"id":"1","name":"pedir_ao_estudio","args":{"pedido":"mais opções"}}]}}"#.utf8)) == [.asks(id: "1", text: "mais opções")])
        #expect(gemini.read(Data(#"{"toolCallCancellation":{"ids":["1"]}}"#.utf8)) == [.withdrawn(["1"])])
    }

    @Test("the person speaks, the app answers, and the sound goes in both directions", arguments: MiniBoxLiveService.allCases)
    func talk(_ service: MiniBoxLiveService) async throws {
        let bench = LiveBench()
        await bench.open(service)
        #expect(bench.room.now.withLock { $0.rate } == service.rate)
        bench.room.hear(Data([9, 9]))
        await bench.wait("sound") { bench.line.sent.contains { $0.contains("CQk=") } }
        let isGemini = service == .gemini
        bench.line.say(isGemini ? #"{"serverContent":{"inputTranscription":{"text":" Quero vender"}}}"# : #"{"type":"session.input_transcript.delta","delta":" Quero vender"}"#)
        await bench.wait("words") { bench.talk.words == "Quero vender" }
        bench.line.say(isGemini ? #"{"toolCall":{"functionCalls":[{"id":"d1","name":"pedir_ao_estudio","args":{"pedido":"vender"}}]}}"# : #"{"type":"session.delegation.created","delegation":{"id":"d1","target":"client"}}"#)
        // The last words come after the question and still count.
        bench.line.say(isGemini ? #"{"serverContent":{"inputTranscription":{"text":" bicicleta"}}}"# : #"{"type":"session.input_transcript.delta","delta":" bicicleta"}"#)
        await bench.wait("asked") { !bench.asked.isEmpty }
        #expect(bench.asked == ["Quero vender bicicleta"] && bench.talk.words.isEmpty)
        bench.talk.answer("Quem compra primeiro?")
        await bench.wait("answer") { bench.line.orders.last?.contains("Quem compra primeiro?") == true }
        let answer = try object(bench.line.orders.last!)
        if isGemini {
            let reply = try #require(((answer["toolResponse"] as? [String: Any])?["functionResponses"] as? [[String: Any]])?.first)
            #expect(reply["id"] as? String == "d1" && reply["scheduling"] as? String == "WHEN_IDLE")
        } else { #expect(answer["type"] as? String == "session.commentary.append" && answer["delegation_id"] as? String == "d1") }
        bench.line.say(isGemini ? #"{"serverContent":{"modelTurn":{"parts":[{"inlineData":{"data":"AQI="}}]}}}"# : #"{"type":"session.output_audio.delta","delta":"AQI="}"#)
        await bench.wait("speaking") { bench.talk.state == .speaking }
        #expect(bench.room.now.withLock { $0.played } == Data([1, 2]))
        // What it says now is the answer of the app, so it is no news.
        bench.line.say(isGemini ? #"{"serverContent":{"outputTranscription":{"text":"Quem compra?"},"turnComplete":true}}"# : #"{"type":"session.output_transcript.delta","delta":"Quem compra?"}"#)
        bench.room.clear(); bench.time += 4
        await bench.wait("quiet") { bench.talk.state == .listening }
        #expect(bench.asides.isEmpty)
        bench.talk.stop()
        #expect(!bench.talk.isOn && !bench.room.now.withLock { $0.isOpen } && bench.ends.isEmpty)
        let line = bench.line
        await bench.wait("closed") { line.isClosed }
        if !isGemini { #expect(line.orders.last?.contains("session.close") == true) }
    }

    @Test("an answer that is ready before the line waits for it, and something done on the screen is settled in silence")
    func early() async {
        let bench = LiveBench()
        bench.talk.start(.bossa, instructions: "")
        bench.talk.answer("Achei 2 pastas.")
        await bench.wait { bench.lines.count == 1 && bench.line.sent.count == 1 }
        bench.line.say(#"{"type":"session.started"}"#)
        await bench.wait { bench.line.orders.count == 2 }
        #expect(bench.line.orders[1].contains("Achei 2 pastas.") && bench.line.orders[1].contains(#""delegation_id":null"#))
        bench.talk.settle()
        bench.talk.take(.asks(id: "d7", text: "desfaz"))
        await bench.wait { bench.asked == ["desfaz"] }
        bench.talk.settle(); bench.talk.settle()
        await bench.wait { bench.line.orders.count == 3 }
        #expect(bench.line.orders[2].contains("thinking.append") && bench.line.orders[2].contains("d7"))
    }

    @Test("stop makes it silent until the person speaks or there is a new answer, and an interruption empties the sound")
    func hush() async {
        let bench = LiveBench()
        await bench.open(.bossa)
        bench.talk.take(.sound(Data([1, 1]))); bench.talk.hush(); bench.talk.take(.sound(Data([2, 2])))
        #expect(bench.room.now.withLock { $0.played } == Data([1, 1]) && !bench.room.isPlaying)
        bench.talk.answer("Outra coisa."); bench.talk.take(.sound(Data([3, 3])))
        #expect(bench.room.now.withLock { $0.played } == Data([1, 1, 3, 3]))
        bench.talk.take(.interrupted)
        #expect(!bench.room.isPlaying)
    }

    @Test("what the service answered by itself is given to the app, and a late piece of a question is not")
    func aside() async {
        let bench = LiveBench()
        await bench.open(.bossa)
        bench.talk.take(.heard("Bom dia, tudo bem")); bench.talk.take(.said("Bom dia!"))
        bench.time += 3; bench.talk.tick()
        #expect(bench.asides == [["Bom dia, tudo bem", "Bom dia!"]])
        bench.talk.take(.heard("mais opções")); bench.talk.take(.asks(id: "d1", text: ""))
        await bench.wait { bench.asked == ["mais opções"] }
        bench.talk.answer("Aqui estão."); bench.talk.take(.heard("por favor"))
        bench.time += 3; bench.talk.tick()
        #expect(bench.asides.count == 1 && bench.talk.words.isEmpty)
    }

    @Test("a quiet line closes by itself, an answer on its way keeps it open, and the minutes are counted")
    func quiet() async {
        let bench = LiveBench()
        await bench.open(.bossa)
        bench.talk.resetCost()
        bench.time += 30; bench.talk.tick()
        #expect(abs(bench.talk.cost - 0.025) < 0.0001)
        bench.talk.take(.asks(id: "d1", text: "pensa"))
        await bench.wait { bench.asked.count == 1 }
        bench.time += 70; bench.talk.tick()
        #expect(bench.talk.isOn)
        bench.talk.answer("Pronto."); bench.time += 59; bench.talk.tick()
        #expect(bench.talk.isOn)
        bench.time += 2; bench.talk.tick()
        #expect(!bench.talk.isOn && bench.ends == [.rest])
    }

    @Test("each failure says what to do, and nothing is opened without a key")
    func failures() async {
        let none = LiveBench(key: nil)
        none.talk.start(.gemini, instructions: "")
        #expect(none.ends == [.failed(.noKey(.gemini))] && none.requests.isEmpty && !none.talk.hasKey(for: .gemini))
        for (line, problem) in [(MiniBoxLiveBreak(status: 401), MiniBoxLiveTalk.Problem.badKey(.bossa)), (.init(status: 429), .noCredit(.bossa)), (.init(), .noAnswer(.bossa)),
                                (.init(code: 1_008, reason: "API key not valid"), .badKey(.bossa)), (.init(status: 404), .noModel(.bossa)), (.init(status: 500), .refused(.bossa, "resposta 500"))] {
            let bench = LiveBench()
            bench.talk.start(.bossa, instructions: "")
            await bench.wait { !bench.lines.isEmpty }
            bench.line.fail(line)
            await bench.wait { !bench.ends.isEmpty }
            #expect(bench.ends == [.failed(problem)] && !bench.talk.isOn)
        }
        let slow = LiveBench()
        slow.talk.start(.bossa, instructions: ""); slow.time += 16; slow.talk.tick()
        #expect(slow.ends == [.failed(.noAnswer(.bossa))])
        // After a talk, the same close is only the end of its time.
        let late = LiveBench()
        await late.open(.gemini)
        late.line.fail(.init(code: 1_008, reason: "Session closed due to client inactivity."))
        await late.wait { !late.ends.isEmpty }
        #expect(late.ends == [.rest])
    }

    @Test("the key is checked without opening a paid line")
    func check() async {
        for service in MiniBoxLiveService.allCases {
            let seen = OSAllocatedUnfairLock<URLRequest?>(uncheckedState: nil)
            #expect(await service.check(key: "segredo") { request in seen.withLockUnchecked { $0 = request }; return 200 } == nil)
            let url = seen.withLockUnchecked { $0?.url?.absoluteString } ?? ""
            #expect(url.hasSuffix("/models/" + service.model) && !url.contains("segredo"))
            #expect(await service.check(key: "x") { _ in 401 } == .badKey(service))
            #expect(await service.check(key: "x") { _ in 404 } == .noModel(service))
            #expect(await service.check(key: "x") { _ in throw URLError(.notConnectedToInternet) } == .noAnswer(service))
        }
    }

    @Test("other headphones open the sound again on the same line")
    func headphones() async {
        let bench = LiveBench()
        await bench.open(.bossa)
        bench.time += 5; bench.room.unplug()
        await bench.wait { bench.rooms.count == 2 }
        #expect(bench.talk.isOn && bench.lines.count == 1 && !bench.rooms[0].now.withLock { $0.isOpen })
        bench.room.hear(Data([7, 7]))
        await bench.wait { bench.line.sent.contains { $0.contains("Bwc=") } }
        // Again at once: there is no device that works.
        bench.room.unplug()
        await bench.wait { !bench.ends.isEmpty }
        #expect(bench.ends == [.failed(.noMicrophone)])
    }

    @Test("sound keeps its shape from the many channels of the microphone to 16 bit and back")
    func samples() throws {
        let many = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)), mono = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: many, frameCapacity: 4))
        buffer.frameLength = 4
        for (index, value) in [Float(0), 0.5, -0.5, 2].enumerated() { buffer.floatChannelData![0][index] = value; buffer.floatChannelData![1][index] = 0.9 }
        let first = try #require(MiniBoxLiveSpeaker.firstChannel(buffer, mono)), pcm = MiniBoxLiveSpeaker.pcm(first)
        #expect(pcm.count == 8)
        let back = try #require(MiniBoxLiveSpeaker.buffer(pcm, mono)), samples = (0..<4).map { back.floatChannelData![0][$0] }
        for (one, two) in zip(samples, [Float(0), 0.5, -0.5, 1]) { #expect(abs(one - two) < 0.001) }
        #expect(MiniBoxLiveSpeaker.buffer(Data(), mono) == nil)
    }
}

@MainActor
@Suite("Estúdio: voz ao vivo")
struct BrainstormLiveTests {
    private func make(_ brain: FakeBrain, _ bench: LiveBench) -> BrainstormSession {
        let voice = MiniBoxTalkVoice(defaults: UserDefaults(suiteName: "ao-vivo-\(UUID().uuidString)")!, player: FakeSpeaker(), synthesize: { _, _ in Data([1]) })
        let folder = FileManager.default.temporaryDirectory.appending(path: "ao-vivo-\(UUID().uuidString)")
        let session = BrainstormSession(thinker: brain.thinker, store: BrainstormStore(folder: folder), ear: MiniBoxListener { _ in QuietEar() }, voice: voice, live: bench.talk,
                                        looker: BrainstormLooker(names: { MiniBoxFolderFinder(home: folder) }))
        session.rest = .seconds(600)
        session.begin(with: nil)
        return session
    }

    @Test("the private AI answers and the live voice only says it; a command needs no word")
    func brain() async {
        let bench = LiveBench(), session = make(FakeBrain([#"{"diga":"Quem compra primeiro?","opcoes":[{"nome":"Turista na praia","linha":"Aluga por hora"}]}"#]), bench)
        session.speak(with: .bossa)
        await bench.wait { !bench.lines.isEmpty && !bench.line.sent.isEmpty }
        bench.line.say(#"{"type":"session.started"}"#)
        await bench.wait("greeting") { bench.line.orders.contains { $0.contains("Agora eu falo com você") } }
        #expect(session.isListening && !session.ear.isOn)
        bench.talk.take(.heard("Quero vender bicicleta na praia")); bench.talk.take(.asks(id: "d1", text: ""))
        await bench.wait("answer") { bench.line.orders.contains { $0.contains("Quem compra primeiro?") && $0.contains("d1") } }
        #expect(session.record.turns.map(\.text) == ["Quero vender bicicleta na praia", "Quem compra primeiro?"])
        bench.talk.take(.heard("abre o plano")); bench.talk.take(.asks(id: "d2", text: ""))
        await bench.wait("settled") { bench.line.orders.last?.contains("d2") == true }
        #expect(session.showsPlan && bench.line.orders.last?.contains("Feito na tela") == true)
        // Small talk stays in the written talk, and the brain is not asked.
        bench.time += 5
        bench.talk.take(.heard("Bom dia")); bench.talk.take(.said("Bom dia!")); bench.time += 3; bench.talk.tick()
        #expect(session.record.turns.suffix(2).map(\.text) == ["Bom dia", "Bom dia!"])
    }

    @Test("a quiet line closes, this Mac goes on hearing, and only a spoken sentence opens it again")
    func rest() async {
        let bench = LiveBench(), session = make(FakeBrain([#"{"diga":"Certo."}"#, #"{"diga":"Onde?"}"#]), bench)
        session.speak(with: .bossa)
        await bench.wait { !bench.lines.isEmpty && !bench.line.sent.isEmpty }
        bench.line.say(#"{"type":"session.started"}"#)
        await bench.wait { session.live.state == .listening }
        bench.time += 61; bench.talk.tick()
        #expect(!session.live.isOn && session.isResting && session.ear.isOn)
        session.hear("escrevi isto")
        #expect(!session.live.isOn)
        session.ear.onSentence("Voltei com outra ideia")
        #expect(session.live.isOn && !session.ear.isOn && !session.isResting)
        await bench.wait { bench.lines.count == 2 && !bench.line.sent.isEmpty }
        #expect(bench.line.sent[0].contains("Pessoa: escrevi isto"))
        session.end()
        #expect(!session.live.isOn && !session.isListening)
    }

    @Test("opening the studio never opens a paid line, and a failure leaves the person heard and answered in writing")
    func careful() async {
        let bench = LiveBench(), session = make(FakeBrain([#"{"diga":"Certo."}"#]), bench)
        session.voice.choice = .tempo
        session.listen()
        #expect(session.isResting && bench.requests.isEmpty)
        session.ear.onSentence("Uma ideia")
        await bench.wait { !bench.lines.isEmpty }
        bench.line.fail(.init(status: 401))
        await bench.wait { !session.trouble.isEmpty }
        #expect(session.trouble.hasPrefix("A OpenAI não aceitou a chave") && session.ear.isOn && !session.isResting && !session.live.isOn)
        session.ear.onSentence("Outra ideia")
        #expect(bench.requests.count == 1)
    }
}

/// An ear that hears nothing.
private final class QuietEar: MiniBoxHearing {
    let words: AsyncStream<String>, end: AsyncStream<String>.Continuation
    init() { (words, end) = AsyncStream<String>.makeStream() }
    var level: Double { 0 }
    func settle() async -> String { "" }
    func next() {}
    func close() async { end.finish() }
}
