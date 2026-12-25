import AppKit
import MiniBoxCore
import MiniBoxPresentation
import Observation

/// The talk: hears a sentence, does what can be done at once, and asks the AI for the rest. No window here.
@MainActor
@Observable
final class BrainstormSession {
    enum Status: Equatable { case ready, reading, thinking, looking(String), failed(String) }
    /// What the person can give it at the start.
    struct Offer: Equatable { var copied: String?, last: String? }

    private(set) var record = BrainstormRecord()
    private(set) var status = Status.ready
    /// The last sentence that was understood, to show what was heard.
    private(set) var heard = ""
    /// Options that were thought of ahead.
    private(set) var drawer: [BrainstormDraft] = []
    private(set) var offer = Offer()
    /// "Qual delas?" waits for a number.
    private(set) var asks: ((BrainstormCommand.Which) -> BrainstormCommand)?
    /// What the window at the side shows. Nil when it is hidden.
    enum Side: Equatable { case talk, plan }
    var side: Side? = .talk
    /// An empty talk has nothing to show.
    var shownSide: Side? { side == .talk && record.turns.isEmpty ? nil : side }
    @ObservationIgnored private var lastSide = Side.talk
    func toggleSide() { if let side { lastSide = side; self.side = nil } else { side = lastSide } }
    var showsPlan: Bool {
        get { side == .plan }
        set { if newValue { side = .plan } else if side == .plan { side = .talk } }
    }
    private(set) var isFinished = false
    var showsHelp = false
    var showsTranscript = false
    private(set) var copied = false
    private(set) var canUndo = false
    private(set) var canRedo = false
    /// The option whose details are on their way.
    private(set) var opening: Int?

    var board: BrainstormBoard { record.board }
    var isBlank: Bool { record.isEmpty }
    let ear: MiniBoxListener
    /// Says the answers, when the person chose a voice.
    let voice: MiniBoxTalkVoice
    /// Hears and speaks in place of both, when the person chose a live voice. What to answer still comes from the private AI.
    let live: MiniBoxLiveTalk
    /// The live voice is closed, so nothing is paid, and opens with the next spoken sentence.
    private(set) var isResting = false
    var isListening: Bool { ear.isOn || live.isOn }
    /// What the person is saying now, and how loud.
    var words: String { live.isOn ? live.words : ear.words }
    var level: Double { live.isOn ? live.level : ear.level }

    /// A window was moved by hand.
    var isMoved = false
    @ObservationIgnored var onTidy: () -> Void = {}
    @ObservationIgnored var onClose: () -> Void = {}
    /// Shows a folder or a file in the Finder.
    @ObservationIgnored var onOpen: (String) -> Void = { _ in }
    @ObservationIgnored var onCopy: (String) -> Void = { _ in }
    @ObservationIgnored var onSave: (_ name: String, _ text: String) -> Void = { _, _ in }
    /// Reads the screen or the copy. Nil when there was nothing.
    @ObservationIgnored var onRead: (PresentationSource.Kind) async -> BrainstormSource? = { _ in nil }

    @ObservationIgnored private let thinker: BrainstormThinker
    @ObservationIgnored let store: BrainstormStore
    @ObservationIgnored private let looker: BrainstormLooker
    /// The names of the folders are read one time, when the studio opens.
    @ObservationIgnored private var folders: Task<MiniBoxFolderFinder, Never>?
    /// The sentence that is being said or was already said.
    @ObservationIgnored private var spoken = ""
    /// How many times in a row the studio looked at the Mac without a word of the person.
    @ObservationIgnored private var looks = 0
    @ObservationIgnored private var past: [BrainstormBoard] = []
    @ObservationIgnored private var future: [BrainstormBoard] = []
    @ObservationIgnored private(set) var work: Task<Void, Never>?
    @ObservationIgnored private(set) var aheadWork: Task<Void, Never>?
    @ObservationIgnored private var asked: BrainstormThinker.Ask?
    @ObservationIgnored private var request = 0
    /// The AI works ahead after this long without a word.
    @ObservationIgnored var rest: Duration = .milliseconds(900)

    init(thinker: BrainstormThinker = BrainstormThinker(), store: BrainstormStore = .standard, ear: MiniBoxListener = MiniBoxListener(),
         voice: MiniBoxTalkVoice = MiniBoxTalkVoice(), live: MiniBoxLiveTalk = MiniBoxLiveTalk(), looker: BrainstormLooker = BrainstormLooker()) {
        self.thinker = thinker
        self.store = store
        self.ear = ear
        self.voice = voice
        self.live = live
        self.looker = looker
        ear.onSentence = { [weak self] in self?.wake(); self?.hear($0) }
        live.onAsk = { [weak self] in self?.hear($0, isLive: true) }
        live.onAside = { [weak self] in self?.aside($0, $1) }
        live.onEnd = { [weak self] in self?.closed($0) }
    }

    // MARK: Start and end

    /// A new talk. What was there is already on disk.
    func begin(with source: BrainstormSource?, copied: String? = nil) {
        stopThinking()
        record = BrainstormRecord()
        past = []; future = []; drawer = []
        heard = ""; asks = nil; isFinished = false; showsHelp = false; showsTranscript = false; side = .talk; self.copied = false
        hush(); spoken = ""; looks = 0; trouble = ""; live.resetCost()
        if folders == nil { folders = Task { [looker] in await looker.names() } }
        marks()
        offer = Offer(copied: source == nil ? copied : nil, last: source == nil ? store.all().first?.title : nil)
        status = .ready
        if let source { add(source) }
    }

    func reading() { status = .reading }

    /// The newest talk, as it was.
    func goOn() {
        if let last = store.all().first { goOn(with: last) }
    }

    func goOn(with last: BrainstormRecord) {
        begin(with: nil)
        record = last
        offer = Offer()
        if last.turns.isEmpty { showsPlan = last.board.hasPlan }
    }

    func end() {
        stopThinking()
        hush()
        deafen()
        folders = nil
        save()
    }

    func add(_ source: BrainstormSource) {
        guard !source.text.isEmpty || source.image != nil else { return }
        let isFirst = isBlank
        if source.image != nil { record.sources.removeAll { $0.image != nil } }
        record.sources.append(source)
        offer = Offer()
        save()
        if isFirst { think(.start) } else { turn(L("Olhe isto: \(source.name).")); think(.talk) }
    }

    func remove(_ source: BrainstormSource) {
        record.sources.removeAll { $0.id == source.id }
        save()
    }

    func read(_ kind: PresentationSource.Kind) {
        stopThinking()
        status = .reading
        request += 1
        let mine = request
        work = Task { [weak self] in
            let source = await self?.onRead(kind)
            guard let self, self.request == mine, !Task.isCancelled else { return }
            self.status = .ready
            if let source { self.add(source) } else { self.tell(PresentationSource.missing(kind)) }
            self.settleLive()
        }
    }

    // MARK: Hearing

    /// Opens the microphone. The ear of this Mac always comes first: a live voice opens with the first sentence, so an open
    /// studio where nobody speaks costs nothing.
    func listen() {
        trouble = ""
        isResting = voice.choice.live != nil
        ear.start()
    }

    func deafen() {
        isResting = false
        live.stop()
        ear.stop()
    }

    /// Closes the paid line and goes on hearing on this Mac.
    func restLive() {
        live.stop()
        isResting = true
        ear.start()
    }

    private func wake() {
        guard isResting, let service = voice.choice.live else { return }
        isResting = false
        ear.stop()
        live.start(service, instructions: BrainstormLiveBrief.text(record.turns))
    }

    /// Why the live voice closed.
    private(set) var trouble = ""

    private func closed(_ end: MiniBoxLiveTalk.End) {
        isResting = end == .rest
        // It goes on hearing on this Mac, and answers in writing. It never opens another paid voice by itself.
        if case .failed(let problem) = end { trouble = problem.message + L(" Continuo ouvindo neste Mac e respondo por escrito.") }
        if end != .failed(.microphoneDenied) || ear.state == .off { ear.start() }
    }

    /// The live voice answered a "good morning" by itself, or the person only thought aloud.
    private func aside(_ person: String, _ said: String) {
        let isOrder = asks != nil || BrainstormCommand.parse(person, options: board.table) != nil
        if isOrder || said.isEmpty && person.split(separator: " ").count > 3 { return hear(person, isLive: true) }
        heard = person
        turn(person)
        if !said.isEmpty { record.turns.append(.init(isPerson: false, text: said)); save() }
    }

    /// One sentence, spoken or typed.
    func hear(_ text: String, isLive: Bool = false) {
        answer(text, isLive: isLive)
        settleLive()
    }

    /// The live voice waits for an answer. When everything is done and there was nothing to say, it must know it.
    private func settleLive() {
        switch status { case .ready, .failed: live.settle(); case .thinking, .looking, .reading: break }
    }

    private func answer(_ text: String, isLive: Bool) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        heard = text
        copied = false
        looks = 0
        spoken = ""
        // The live voice already stopped by itself when the person spoke.
        if !isLive { hush() }
        if let asks, let which = BrainstormCommand.which(text) { self.asks = nil; return run(asks(which)) }
        asks = nil
        if let command = BrainstormCommand.parse(text, options: board.table) { return run(command) }
        isFinished = false
        turn(text)
        offer = Offer()
        think(record.turns.count == 1 && record.sources.isEmpty ? .start : .talk)
    }

    private func turn(_ text: String) {
        record.turns.append(.init(isPerson: true, text: text))
        save()
    }

    /// Something the studio says by itself, without the AI.
    private func tell(_ text: String) { record.board.say = text; notice = text; say(text) }
    /// The last thing the studio said by itself. It is shown in the talk and is not part of it.
    private(set) var notice = ""

    /// The last thing the studio said.
    var answer: String { notice.isEmpty ? record.turns.last { !$0.isPerson && $0.find == nil }?.text ?? "" : notice }

    private func run(_ command: BrainstormCommand) {
        if isFinished, ![.finish, .copyPlan, .savePlan, .close, .mute, .showPlan, .showTalk, .voiceOn, .voiceOff].contains(command) { isFinished = false }
        switch command {
        case .choose(let which): with(which, { .choose($0) }) { choose($0) }
        case .refuse(let which): with(which, { .refuse($0) }) { refuse($0) }
        case .putAway(let which): with(which, { .putAway($0) }) { putAway($0) }
        case .open(let which): with(which, { .open($0) }) { open($0) }
        case .join(let first, let second):
            guard let one = option(first), let two = option(second) else { return tell(L("Não achei essas duas na mesa.")) }
            think(.join(one, two))
        case .more: more()
        case .undo: undo()
        case .redo: redo()
        case .stop: stop()
        case .mute: deafen()
        case .clear: change { $0.clearTable() }
        case .showTalk: side = .talk; showsTranscript = true
        case .voiceOn: speak(with: voice.isOn ? voice.choice : .thalita)
        case .voiceOff: speak(with: .off)
        case .showFolder: if let path = lastFolder?.path { onOpen(path) } else { tell(L("Ainda não vi nenhuma pasta. Diga o nome dela.")) }
        case .hideDrawing: change { $0.drawing = "" }
        case .showPlan: showsTranscript = false; showsPlan = true
        case .hidePlan: showsPlan = false
        case .finish: finish()
        case .copyPlan: copyPlan()
        case .savePlan: savePlan()
        case .seeScreen: read(.window)
        case .useCopy: read(.clipboard)
        case .tidy: onTidy()
        case .help: showsHelp = true
        case .close: onClose()
        }
    }

    private func option(_ which: BrainstormCommand.Which) -> BrainstormBoard.Option? {
        switch which {
        case .number(let number): board.option(at: number)
        case .last: board.table.last
        case .this: board.table.count == 1 ? board.table.first : nil
        }
    }

    private func with(_ which: BrainstormCommand.Which, _ again: @escaping (BrainstormCommand.Which) -> BrainstormCommand, _ act: (BrainstormBoard.Option) -> Void) {
        if let found = option(which) { return act(found) }
        guard !board.table.isEmpty else { return tell(L("Não há opções na mesa.")) }
        asks = again
        tell(L("Qual delas: \(["1", L("1 ou 2"), L("1, 2 ou 3")][board.table.count - 1])?"))
    }

    // MARK: What a person does, by voice or by hand

    func choose(_ option: BrainstormBoard.Option) {
        change { $0.choose(option.id) }
        record.turns.append(.init(isPerson: true, text: L("Escolho: \(option.title)")))
        think(.chose(option.title))
    }

    func refuse(_ option: BrainstormBoard.Option) {
        change { $0.refuse(option.id) }
        // An empty table is filled again: there is always something to answer to.
        if board.table.isEmpty { more() }
    }

    func closeDrawing() { change { $0.drawing = "" } }
    func putAway(_ option: BrainstormBoard.Option) { change { $0.putAway(option.id) } }

    func open(_ option: BrainstormBoard.Option) {
        guard option.details.isEmpty else { return }
        think(.open(option))
    }

    /// From the drawer it is instant. The drawer is filled again behind.
    func more() {
        let ready = BrainstormFilter.pick(drawer, on: board, known: known)
        guard ready.count == BrainstormBoard.most else { return think(.more) }
        drawer.removeAll { draft in ready.contains { $0.title == draft.title } || BrainstormFilter.isRepeated(draft.title, in: ready.map(\.title)) }
        change { $0.deal(ready); $0.say = "" }
        thinkAhead()
    }

    func edit(_ line: BrainstormBoard.Line, _ text: String) { change { $0.edit(line.id, text) } }
    func addLine(_ text: String, to part: BrainstormBoard.Part) { change { $0.append(text, to: part, isByHand: true) } }
    func rename(_ idea: String) {
        let idea = idea.trimmingCharacters(in: .whitespacesAndNewlines)
        if !idea.isEmpty, idea != board.idea { change { $0.idea = idea } }
    }

    func finish() {
        guard board.hasPlan else { return tell(L("O plano ainda está vazio. Escolha uma opção primeiro.")) }
        stopThinking()
        status = .ready
        // What was not chosen leaves the screen. "Desfaz" brings it back.
        let open = board.lines(.questions).count
        change {
            $0.clearTable()
            $0.say = open == 0 ? L("Plano fechado. Copie ou salve.") : L("Plano fechado. \(open == 1 ? L("Falta decidir 1 coisa") : L("Falta decidir \(open) coisas")). Copie ou salve.")
        }
        showsPlan = true
        isFinished = true
    }

    func reopen() { isFinished = false }
    func copyPlan() {
        guard board.hasPlan else { return tell(L("O plano ainda está vazio.")) }
        onCopy(board.markdown)
        copied = true
    }
    func savePlan() {
        guard board.hasPlan else { return tell(L("O plano ainda está vazio.")) }
        onSave(board.idea.isEmpty ? L("Plano") : board.idea, board.markdown)
    }

    func canUndoRefusal(_ item: BrainstormBoard.Option) -> Bool {
        item.state == .refused && past.last?.table.contains(where: { $0.id == item.id }) == true
    }

    func undo() {
        isFinished = false
        guard let last = past.popLast() else { return tell(L("Não há o que desfazer.")) }
        stopThinking()
        status = .ready
        future.append(board)
        record.board = last
        marks(); save()
    }

    func redo() {
        guard let next = future.popLast() else { return }
        past.append(board)
        record.board = next
        marks(); save()
    }

    /// Each change of the person, and each answer, is one step back.
    private func change(_ make: (inout BrainstormBoard) -> Void) {
        var next = board
        make(&next)
        guard next != board else { return }
        past.append(board)
        if past.count > 60 { past.removeFirst() }
        future = []
        record.board = next
        marks(); save()
    }

    private func marks() { canUndo = !past.isEmpty; canRedo = !future.isEmpty }

    private func save() {
        guard !record.isEmpty else { return }
        record.changed = Date()
        do { try store.save(record) } catch { status = .failed(L("Não consegui salvar no disco: \(error.localizedDescription)")) }
    }

    // MARK: Thinking

    private var known: String { (record.sources.map(\.text) + record.turns.filter(\.isPerson).map(\.text) + [board.idea] + board.plan.values.flatMap { $0 }.map(\.text)).joined(separator: "\n") }

    func retry() { if let asked { think(asked) } }

    func stopThinking() {
        request += 1
        work?.cancel(); work = nil
        aheadWork?.cancel(); aheadWork = nil
        opening = nil
    }

    // MARK: Speaking

    /// The microphone is deaf while the studio speaks, and a moment after, so it never answers its own words.
    private func say(_ text: String) {
        guard voice.isOn, !text.isEmpty, text != spoken else { return }
        spoken = text
        if live.isOn { return live.answer(text) }
        guard voice.choice.live == nil else { return }
        ear.isHeld = true
        voice.say(text) { [weak self] in
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(250))
                if let self, !self.voice.isBusy { self.ear.isHeld = false }
            }
        }
    }

    /// The person hears the voice at the moment of the choice.
    func speak(with choice: MiniBoxTalkVoice.Choice) {
        hush()
        let wasListening = isListening
        if live.isOn || choice.live != nil { deafen() }
        voice.choice = choice
        trouble = ""
        spoken = ""
        if choice.live != nil { isResting = true; wake() } else if wasListening { listen() }
        say(L("Pronto. Agora eu falo com você."))
    }

    func hush() { voice.stop(); ear.isHeld = false; live.hush() }

    /// Stops what is going on: the voice, the AI and the search.
    func stop() { hush(); stopThinking(); status = .ready }

    // MARK: Looking at this Mac

    /// What was said lately may have the name of a folder, also when it was heard wrong.
    private var lately: String { record.turns.filter(\.isPerson).suffix(3).map(\.text).joined(separator: ". ") }

    var lastFolder: BrainstormFind? { record.turns.last { $0.find?.path != nil }?.find }

    /// "Uma destas": the person points at another folder with a near name.
    func look(at path: String) {
        turn(L("É esta: \(URL(filePath: path).lastPathComponent)"))
        looks = 0
        look(folder: path, search: "")
    }

    private func look(folder: String, search: String) {
        stopThinking()
        looks += 1
        let mine = request, last = lastFolder
        status = .looking(folder.isEmpty ? L("Lendo \(last?.title ?? L("a pasta"))") : L("Procurando a pasta \(URL(filePath: folder).lastPathComponent)"))
        work = Task { [weak self, looker, folders, lately] in
            var found: [BrainstormFind] = []
            var place = last
            if !folder.isEmpty, let finder = await folders?.value { let find = await looker.folder(folder, finder, after: lately); found.append(find); place = find.path == nil ? nil : find }
            if let self, self.request == mine, let find = found.first { self.keep(find) }
            if !search.isEmpty, let path = place?.path {
                do {
                    let find = try await looker.search(search, in: URL(filePath: path), name: place?.place ?? path) { step in
                        Task { @MainActor in if let self, self.request == mine, case .looking = self.status { self.status = .looking(step) } }
                    }
                    found.append(find)
                    if let self, self.request == mine { self.keep(find) }
                } catch {
                    guard let self, self.request == mine, !Task.isCancelled else { return }
                    self.keep(BrainstormFind(title: L("Não consegui ler a pasta"), missing: [error.localizedDescription]))
                }
            }
            guard let self, self.request == mine, !Task.isCancelled else { return }
            self.think(.found(found.last?.title ?? "nada"))
        }
    }

    private func keep(_ find: BrainstormFind) {
        record.turns.append(.init(isPerson: false, text: find.title, find: find))
        if side == nil { side = .talk }
        save()
    }

    private func think(_ ask: BrainstormThinker.Ask) {
        stopThinking()
        let mine = request, start = board
        asked = ask
        status = .thinking
        if case .open(let option) = ask { opening = option.id }
        notice = ""
        work = Task { [weak self, thinker, record, drawer, folders, looker, lately] in
            do {
                let near = if ask.isTalk || ask == .start, BrainstormFilter.asksToLook(lately), let finder = await folders?.value { await looker.near(lately, finder) } else { [String]() }
                let reply = try await thinker.think(ask, material: record.sources, board: start, turns: record.turns, drawer: drawer, folders: near) { partial in
                    Task { @MainActor in self?.show(partial, ask, mine, start) }
                }
                guard let self, self.request == mine else { return }
                self.take(reply, ask, start)
            } catch {
                guard let self, self.request == mine, !Task.isCancelled else { return }
                self.record.board = start
                self.opening = nil
                let why = if case MiniBoxAIRunnerError.localFailed(let words) = error { words } else { L("A IA não respondeu.") }
                self.status = .failed(why + L(" O que você falou está guardado."))
                if self.live.isOn { self.say(why + L(" O que você falou está guardado.")); self.settleLive() }
            }
        }
    }

    /// While it arrives: the sentence, then each option. Nothing is kept until it is whole.
    private func show(_ partial: BrainstormReply, _ ask: BrainstormThinker.Ask, _ mine: Int, _ start: BrainstormBoard) {
        guard request == mine, status == .thinking else { return }
        record.board = applied(partial, ask, to: start)
        // The voice starts with the first sentence and does not wait for the options.
        if !partial.say.isEmpty, !isEcho(partial.say) { say(partial.say) }
    }

    /// The same sentence as the last time. Saying it again helps nobody.
    private func isEcho(_ text: String) -> Bool {
        guard let last = record.turns.last(where: { !$0.isPerson && $0.find == nil })?.text else { return false }
        return BrainstormCommand.words(last) == BrainstormCommand.words(text)
    }

    private func take(_ reply: BrainstormReply, _ ask: BrainstormThinker.Ask, _ start: BrainstormBoard) {
        work = nil
        opening = nil
        status = .ready
        record.board = start
        // It looks at the Mac when the person asked for it, and never because a word is like the name of a folder.
        let looksNow = (!reply.folder.isEmpty || !reply.search.isEmpty) && looks < 3 && BrainstormFilter.asksToLook(lately)
        if ask != .again, !looksNow, isEcho(reply.say), reply.options.isEmpty, reply.drawing.isEmpty { return think(.again) }
        // The talk moved on: what was thought for the last question does not answer this one.
        if !reply.options.isEmpty { drawer = [] }
        change { $0 = applied(reply, ask, to: start) }
        if !reply.say.isEmpty { record.turns.append(.init(isPerson: false, text: reply.say)); save(); say(reply.say) }
        if looksNow { return look(folder: reply.folder, search: reply.search) }
        if board == start, reply.say.isEmpty { tell(L("Não veio nada novo. Tente dizer de outro jeito.")) }
        settleLive()
        thinkAhead()
    }

    private func applied(_ reply: BrainstormReply, _ ask: BrainstormThinker.Ask, to start: BrainstormBoard) -> BrainstormBoard {
        var board = start
        if case .open(let option) = ask {
            board.detail(option.id, Array(reply.details.prefix(3)))
            return board
        }
        if !reply.say.isEmpty { board.say = reply.say }
        if !reply.idea.isEmpty, board.idea.isEmpty || ask.isTalk { board.idea = reply.idea }
        if !reply.drawing.isEmpty, let drawing = BrainstormDrawing.clean(reply.drawing) { board.drawing = drawing }
        // The numbers are the ones of the table the AI saw.
        if ask.isTalk {
            let said = record.turns.last { $0.isPerson }?.text ?? "", table = start.table
            for option in reply.refuse.compactMap({ start.option(at: $0) }) where BrainstormFilter.names(said, option, on: table) { board.refuse(option.id) }
            for option in reply.choose.compactMap({ start.option(at: $0) }) where BrainstormFilter.names(said, option, on: table) { board.choose(option.id) }
            for decision in reply.decisions where BrainstormFilter.isSaid(decision, in: said) { board.append(decision, to: .decisions) }
        }
        if let steps = reply.steps, board.hasPlan { board.suggest(Array(steps.prefix(6)), for: .steps) }
        if let questions = reply.questions { board.suggest(Array(questions.prefix(4)), for: .questions) }
        let options = BrainstormFilter.pick(reply.options, on: board, known: known)
        if case .join(let first, let second) = ask {
            if let one = reply.options.first { board.join(first.id, second.id, as: BrainstormFilter.pick([one], on: BrainstormBoard(), known: known).first ?? one) }
        } else if ask.isTalk {
            board.join(options)
        } else {
            board.deal(options)
        }
        return board
    }

    /// The private AI answers one question at a time, so this waits for a rest and leaves as soon as the person speaks.
    private func thinkAhead() {
        aheadWork?.cancel()
        guard drawer.count < 4, !isFinished, !board.table.isEmpty else { return }
        let mine = request
        aheadWork = Task { [weak self, thinker, rest] in
            try? await Task.sleep(for: rest)
            guard let self, !Task.isCancelled, self.request == mine else { return }
            guard let reply = try? await thinker.think(.ahead, material: self.record.sources, board: self.board, turns: self.record.turns, drawer: self.drawer),
                  self.request == mine, !Task.isCancelled else { return }
            self.drawer = BrainstormFilter.pick(self.drawer + reply.options, on: self.board, known: self.known, most: 9)
        }
    }
}
