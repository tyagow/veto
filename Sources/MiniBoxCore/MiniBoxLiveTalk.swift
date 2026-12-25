import Foundation
import Observation

/// A talk with a live service: opens the line, carries the sound in both directions and gives the app each thing the person
/// asked. The app answers with `answer` or `settle`. Nothing is opened before `start`, and a quiet talk closes by itself,
/// because an open line costs money.
@MainActor
@Observable
public final class MiniBoxLiveTalk {
    public enum State: Equatable, Sendable { case off, connecting, listening, speaking }

    public enum Problem: Error, Equatable, Sendable {
        case noKey(MiniBoxLiveService), badKey(MiniBoxLiveService), noCredit(MiniBoxLiveService), noModel(MiniBoxLiveService)
        case microphoneDenied, noMicrophone, noAnswer(MiniBoxLiveService), filtered(MiniBoxLiveService), refused(MiniBoxLiveService, String)

        public var message: String {
            switch self {
            case .noKey(let service): L("Falta a chave da \(service.company) nos Ajustes.")
            case .badKey(let service): L("A \(service.company) não aceitou a chave. Confira nos Ajustes.")
            case .noCredit(let service): L("A conta da \(service.company) está sem crédito ou passou do limite.")
            case .noModel(let service): L("Esta conta da \(service.company) não tem acesso a \(service.model).")
            case .microphoneDenied: L("Falta a permissão do Microfone.")
            case .noMicrophone: L("Não encontrei um microfone ligado.")
            case .noAnswer(let service): L("A \(service.company) não respondeu. Confira a internet.")
            case .filtered(let service): L("A \(service.company) fechou a conversa pelo filtro dela.")
            case .refused(let service, let text): L("A \(service.company) recusou: \(text.prefix(140))")
            }
        }

        static func from(_ error: any Error, _ service: MiniBoxLiveService) -> Problem {
            switch error {
            case let problem as Problem: return problem
            case is MiniBoxListener.Problem: return .noMicrophone
            case let line as MiniBoxLiveBreak:
                let reason = line.reason.lowercased()
                if [401, 403].contains(line.status) || reason.contains("api key") || reason.contains("credential") { return .badKey(service) }
                if line.status == 429 || reason.contains("quota") || reason.contains("exhausted") { return .noCredit(service) }
                if line.status == 404 { return .noModel(service) }
                if let status = line.status { return .refused(service, L("resposta \(status)")) }
                return line.reason.isEmpty ? .noAnswer(service) : .refused(service, line.reason)
            default: return .noAnswer(service)
            }
        }
    }

    public enum End: Equatable, Sendable {
        /// Nobody spoke for a while, or the service reached its time.
        case rest
        case failed(Problem)
    }

    public private(set) var state = State.off
    /// What the person is saying now.
    public private(set) var words = ""
    public private(set) var level = 0.0
    /// Dollars, about: the bill of the company is the one that counts. Adds up until `resetCost`.
    public private(set) var cost = 0.0
    public private(set) var service = MiniBoxLiveService.bossa
    public var isOn: Bool { state != .off }

    /// Something the app must answer.
    @ObservationIgnored public var onAsk: (String) -> Void = { _ in }
    /// The service answered by itself: what the person said and what it said.
    @ObservationIgnored public var onAside: (_ person: String, _ voice: String) -> Void = { _, _ in }
    /// It closed without the person asking for it.
    @ObservationIgnored public var onEnd: (End) -> Void = { _ in }

    @ObservationIgnored var rest: TimeInterval = 60
    @ObservationIgnored private let key: (MiniBoxAIKeyProvider) -> String?
    @ObservationIgnored private let open: (URLRequest) -> any MiniBoxLiveSocket
    @ObservationIgnored private let makeSound: () -> any MiniBoxLiveSound
    @ObservationIgnored private let mayListen: () async -> Bool
    @ObservationIgnored private let clock: () -> TimeInterval

    @ObservationIgnored private var dialect = MiniBoxLiveDialect(.bossa)
    @ObservationIgnored private var run = 0
    @ObservationIgnored private var work: [Task<Void, Never>] = []
    @ObservationIgnored private var socket: (any MiniBoxLiveSocket)?
    @ObservationIgnored private var sound: (any MiniBoxLiveSound)?
    @ObservationIgnored private var outbox: AsyncStream<String>.Continuation?
    /// Questions without an answer yet.
    @ObservationIgnored private var asked: [String] = []
    @ObservationIgnored private var spoken = ""
    /// An answer that came before the line was open.
    @ObservationIgnored private var waiting = ""
    /// What it says now is ours, so it is not news.
    @ObservationIgnored private var isOurs = false
    @ObservationIgnored private var isHushed = false
    @ObservationIgnored private var lastWord = 0.0
    @ObservationIgnored private var lastAsk = -10.0
    @ObservationIgnored private var lastLife = 0.0
    @ObservationIgnored private var lastTick = 0.0
    @ObservationIgnored private var opened = 0.0

    public init(key: @escaping (MiniBoxAIKeyProvider) -> String? = { MiniBoxAIKeyVault.resolveKey(for: $0) },
                open: ((URLRequest) -> any MiniBoxLiveSocket)? = nil, sound: (() -> any MiniBoxLiveSound)? = nil,
                mayListen: (() async -> Bool)? = nil, clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.key = key
        self.open = open ?? { MiniBoxWebSocket($0) }
        makeSound = sound ?? { MiniBoxLiveSpeaker() }
        self.mayListen = mayListen ?? { await MiniBoxVoiceDictationController.requestMicrophoneAccess() }
        self.clock = clock
    }

    public func hasKey(for service: MiniBoxLiveService) -> Bool { key(service.provider) != nil }

    // MARK: Opening and closing

    public func start(_ service: MiniBoxLiveService, instructions: String) {
        guard !isOn else { return }
        run += 1
        let mine = run, dialect = MiniBoxLiveDialect(service)
        self.service = service
        self.dialect = dialect
        state = .connecting
        words = ""; spoken = ""; asked = []; isOurs = false; isHushed = false
        opened = clock(); lastTick = opened; lastWord = opened; lastLife = opened; lastAsk = -10
        guard let key = key(service.provider) else { return finish(.failed(.noKey(service))) }
        work = [Task { [weak self, open, mayListen] in
            do {
                guard await mayListen() else { throw Problem.microphoneDenied }
                guard let self, self.run == mine else { return }
                let socket = open(dialect.request(key: key))
                self.socket = socket
                try await socket.send(dialect.hello(instructions))
                while self.run == mine {
                    let data = try await socket.receive()
                    guard self.run == mine else { return }
                    for event in dialect.read(data) where self.run == mine { self.take(event) }
                }
            } catch {
                guard let self, self.run == mine else { return }
                let problem = Problem.from(error, service)
                // Closed by the service after a long time is not a fault.
                let isLate = (error as? MiniBoxLiveBreak).map { $0.code == 1_000 || $0.reason.contains("inactivity") } ?? false
                self.finish(self.state != .connecting && isLate ? .rest : .failed(problem))
            }
        }, Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard let self, self.run == mine, !Task.isCancelled else { return }
                self.tick()
            }
        }]
    }

    /// The person turned it off.
    public func stop() {
        guard isOn else { return }
        count()
        run += 1
        work.forEach { $0.cancel() }
        work = []
        sound?.close()
        sound = nil
        outbox?.finish()
        outbox = nil
        if let socket {
            // The service writes the bill right only when it is told goodbye.
            Task { [bye = dialect.bye] in
                if let bye { try? await socket.send(bye); try? await Task.sleep(for: .milliseconds(600)) }
                socket.close()
            }
        }
        socket = nil
        state = .off
        words = ""; level = 0; asked = []; waiting = ""
    }

    private func finish(_ end: End) {
        stop()
        onEnd(end)
    }

    public func resetCost() { cost = 0 }

    private func begin() {
        guard state == .connecting, let socket else { return }
        let mine = run, (messages, outbox) = AsyncStream<String>.makeStream()
        self.outbox = outbox
        work.append(Task { [weak self] in
            for await message in messages {
                do { try await socket.send(message) } catch { return } // The reader gets the same break and says why.
                guard self?.run == mine else { return }
            }
        })
        do { try listen() } catch { return finish(.failed(Problem.from(error, service))) }
        state = .listening
        lastWord = clock(); lastLife = lastWord
        if !waiting.isEmpty { let text = waiting; waiting = ""; answer(text) }
    }

    private func listen() throws {
        let mine = run, sound = makeSound(), opened = clock()
        self.sound = sound
        try sound.start(rate: service.rate, { [dialect, outbox] in outbox?.yield(dialect.sound($0)) }, ended: { [weak self] in
            Task { @MainActor in
                // Other headphones, for example: the line stays and only the sound opens again.
                guard let self, self.run == mine, self.sound === sound else { return }
                sound.close()
                do { if self.clock() - opened < 2 { throw Problem.noMicrophone }; try self.listen() } catch { self.finish(.failed(.noMicrophone)) }
            }
        })
    }

    private func send(_ messages: [String]) { messages.forEach { outbox?.yield($0) } }

    // MARK: The app speaks

    /// Says it aloud, also as the answer to what was asked.
    public func answer(_ text: String) {
        guard isOn, !text.isEmpty else { return }
        guard state != .connecting else { waiting = text; return }
        send(dialect.answer(text, to: asked))
        asked = []
        spoken = ""
        isOurs = true
        isHushed = false
        lastLife = clock()
    }

    /// What was asked is done and needs no word.
    public func settle() {
        guard isOn, !asked.isEmpty else { return }
        send(dialect.settle(asked))
        asked = []
        isOurs = true
    }

    /// Silence now. It speaks again with the next answer or after the person spoke.
    public func hush() {
        guard let sound, sound.isPlaying || !spoken.isEmpty else { return }
        sound.clear()
        isHushed = true
        if let hush = dialect.hush { send([hush]) }
    }

    // MARK: The service speaks

    func take(_ event: MiniBoxLiveEvent) {
        let now = clock()
        switch event {
        case .ready: begin()
        case .sound(let pcm): if !isHushed { sound?.play(pcm) }
        case .heard(let text):
            if words.isEmpty { isOurs = false; isHushed = false; spoken = "" }
            words = words.isEmpty ? String(text.drop { $0.isWhitespace }) : words + text
            lastWord = now; lastLife = now
        case .said(let text): spoken += text; lastWord = now; lastLife = now
        case .asks(let id, let text): asked.append(id); lastAsk = now; lastLife = now; ask(text)
        case .withdrawn(let ids): asked.removeAll { ids.contains($0) }
        case .interrupted: sound?.clear()
        case .turnEnded: isHushed = false; if asked.isEmpty { aside() }
        case .used: break
        case .refused(let code, let message):
            if code.contains("quota") || code.contains("rate_limit") { return finish(.failed(.noCredit(service))) }
            // After the start it refuses one message and the talk goes on.
            if state == .connecting { finish(.failed(.refused(service, message))) }
        case .closed(let reason): finish(reason == "content" ? .failed(.filtered(service)) : reason == "connection_lost" ? .failed(.noAnswer(service)) : .rest)
        }
    }

    /// The last words can arrive a moment after the question.
    private func ask(_ text: String) {
        let mine = run
        work.append(Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard let self, self.run == mine, !self.asked.isEmpty else { return }
            let said = self.words.trimmingCharacters(in: .whitespacesAndNewlines)
            self.words = ""
            self.spoken = ""
            if !said.isEmpty || !text.isEmpty { self.onAsk(said.isEmpty ? text : said) } else { self.answer(L("Não ouvi bem. Pode repetir?")) }
        })
    }

    /// The service answered by itself, or the person only thought aloud.
    private func aside() {
        let person = words.trimmingCharacters(in: .whitespacesAndNewlines), voice = isOurs ? "" : spoken.trimmingCharacters(in: .whitespacesAndNewlines)
        words = ""
        spoken = ""
        // A piece that came late belongs to the question before it.
        let isTail = lastWord - lastAsk < 2 && person.split(separator: " ").count < 3
        if !person.isEmpty, !isTail { onAside(person, voice) }
    }

    func tick() {
        let now = clock()
        guard state != .connecting else {
            if now - opened > 15 { finish(.failed(.noAnswer(service))) }
            return
        }
        count()
        let isPlaying = sound?.isPlaying ?? false, next = (sound?.level ?? 0) * 0.6 + level * 0.4
        if abs(next - level) > 0.01 { level = next }
        if state != (isPlaying ? .speaking : .listening) { state = isPlaying ? .speaking : .listening }
        if isPlaying || !asked.isEmpty && now - lastAsk < 120 { lastLife = now }
        // This one does not say when a turn ends.
        if service != .gemini, !words.isEmpty, asked.isEmpty, !isPlaying, now - lastWord > 2.5 { aside() }
        if now - lastLife > rest { finish(.rest) }
    }

    private func count() {
        let now = clock()
        if state != .connecting, state != .off { cost += (now - lastTick) / 60 * (service.price.open + (state == .speaking ? service.price.speaking : 0)) }
        lastTick = now
    }
}
