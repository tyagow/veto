import Foundation
import MiniBoxCore
import MiniBoxPresentation
import Observation

/// One prompt being made. The first version comes whole, with the recommended answers already in it: every question can be left alone.
@MainActor
@Observable
final class PromptSession {
    enum Status: Equatable { case looking, waiting, writing, ready, failed(String) }

    private(set) var status = Status.looking
    private(set) var place = PromptPlace()
    /// What the person said or wrote, as it was.
    private(set) var draft = ""
    /// No whole version was written yet: what is said now is still the draft.
    private(set) var isFirst = true
    /// The text that goes to the conversation. The person may change it by hand.
    var prompt = ""
    private(set) var questions: [PromptQuestion] = []
    /// What was said after the first version.
    private(set) var changes: [String] = []
    /// The conversation that this seems to belong to, when it is not the open one.
    private(set) var other: PromptWriter.Other?
    /// The versions before this one, with what had been answered then.
    struct Step: Equatable { var prompt: String, questions: [PromptQuestion] = [], changes: [String] = [] }
    private(set) var past: [Step] = []
    /// A talk: one question at a time, each one born from the last answer, until nothing is missing.
    private(set) var isTalk = false
    /// The person said that it is enough.
    private(set) var isDone = false
    /// How far the talk goes.
    private(set) var level = PromptLevel.medium
    /// Says each question aloud.
    private(set) var speaks = false
    /// The person asked for it while a change was being written: it goes when the change is in.
    private(set) var isGivenWhenReady = false
    /// Said once, about what just happened.
    var notice = ""
    /// What was being made when the window closed without giving it to anyone.
    private(set) var left: PromptWriter.Work?
    /// What the AI changed in the words of the person, found without AI.
    private(set) var change = MiniBoxTextChange()
    /// Something was said or typed in this window. Text that only came from the message box is still there.
    private(set) var isSpoken = false
    /// It listens for some seconds and nobody was heard.
    private(set) var hearsNothing = false
    /// Another app has the microphone, so it did not start alone.
    var isMicrophoneTaken = false
    /// What a talk is shown and given as.
    private(set) var form = PromptForm.prompt
    /// The prompt as a list, and the prompt that it was made from.
    private(set) var tasks = (text: "", of: "")

    let ear: MiniBoxListener
    private(set) var brain: PromptBrain
    private(set) var brains: [PromptBrain] = [.here]

    @ObservationIgnored var onDeliver: () -> Void = {}
    @ObservationIgnored private(set) var work: Task<Void, Never>?
    @ObservationIgnored private var pause: Task<Void, Never>?
    @ObservationIgnored private var warming: Task<Void, Never>?
    @ObservationIgnored private var check: Task<Void, Never>?
    @ObservationIgnored private var ahead: Task<Void, Never>?
    /// The request that is being made, and the ones that were started before they are needed.
    @ObservationIgnored private var runs: [PromptRun] = []
    /// What had been answered when this version arrived.
    @ObservationIgnored private var stable = Step(prompt: "")
    /// The person asked for more: the AI cannot end before this many answers.
    @ObservationIgnored private var least = 0
    /// The question that the last spoken sentence answered: the next sentence goes on with the same answer.
    @ObservationIgnored private var answering: String?
    /// The mark of an answer is seen before the next question takes its place.
    @ObservationIgnored private var answered: ContinuousClock.Instant?
    @ObservationIgnored private var voice: MiniBoxTalkVoice?
    @ObservationIgnored private let makeVoice: @MainActor () -> MiniBoxTalkVoice
    @ObservationIgnored private var request = 0
    @ObservationIgnored private var others: [PromptWriter.Other] = []
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let complete: PromptWriter.Complete?
    /// Where the work is kept. Nil keeps nothing, as in tests.
    @ObservationIgnored private let store: PromptStore?
    @ObservationIgnored var canKeep: () -> Bool = { true }
    /// The file of this work, and of the one that was left.
    @ObservationIgnored private(set) var record = UUID()
    @ObservationIgnored private var leftRecord = UUID()
    @ObservationIgnored private var leftGiven: Date?
    /// It had a file, so without the file it was sent to the Trash.
    @ObservationIgnored private var isLeftKept = false
    @ObservationIgnored private var given: Date?
    /// It came back from the disk before the window behind was read.
    @ObservationIgnored private var isResumed = false
    /// Where work that came back was made for.
    @ObservationIgnored private var madeFor = PromptPlace()
    /// It is work of before, and the message box may have something newer.
    @ObservationIgnored private(set) var isBack = false
    /// The person turned the microphone off here, so it does not start alone.
    @ObservationIgnored private(set) var isEarOff = false
    @ObservationIgnored private var silence: Task<Void, Never>?
    @ObservationIgnored private var listing: Task<Void, Never>?
    @ObservationIgnored var patience: Duration = .seconds(7)
    /// A person thinks between two sentences. The AI starts after this long without a word.
    @ObservationIgnored var rest: Duration = .milliseconds(2_200)
    /// An answer is shorter than an idea.
    @ObservationIgnored var shortRest: Duration = .milliseconds(900)

    /// `complete` is for tests: the same answer whatever the brain is.
    init(defaults: UserDefaults = .standard, ear: MiniBoxListener = MiniBoxListener(), store: PromptStore? = nil, voice: @escaping @MainActor () -> MiniBoxTalkVoice = { MiniBoxTalkVoice() }, complete: PromptWriter.Complete? = nil) {
        self.defaults = defaults
        self.ear = ear
        self.complete = complete
        self.store = store
        makeVoice = voice
        speaks = defaults.bool(forKey: Self.speaksKey)
        brain = .remembered(in: defaults)
        level = .remembered(in: defaults)
        ear.onSentence = { [weak self] in self?.hear($0) }
    }

    private func writer(_ brain: PromptBrain) -> PromptWriter { PromptWriter(complete: complete ?? brain.complete) }
    var isListening: Bool { ear.isOn }
    var hasText: Bool { !draft.isEmpty || !prompt.isEmpty }
    /// The first doubt that still waits.
    var open: PromptQuestion? { questions.first(where: \.isOpen) }
    /// In a talk, the answered question stays until the next one takes its place.
    var shown: PromptQuestion? { open ?? (status == .writing && !isDone ? questions.last : nil) }
    /// Nothing more is asked: what the person takes from the talk is what counts now.
    var isAtEnd: Bool { isOver || isTalk && isDone && !isFirst }
    var isOver: Bool { isTalk && !isFirst && status == .ready && open == nil }

    // MARK: Start and end

    func look(isTalk: Bool = false) {
        keepWords()
        stop()
        if hasText { leave() }
        clear()
        // After a new start of the app it is only on the disk.
        if left != nil, isLeftKept, store?.find(leftRecord) == nil { left = nil }
        if left == nil, canKeep(), let last = store?.unfinished() { (left, leftRecord, leftGiven, isLeftKept) = (last.work, last.id, nil, true) }
        self.isTalk = isTalk
        level = .remembered(in: defaults)
        if isTalk { voice = makeVoice() }
        notice = ""; others = []; place = PromptPlace()
    }

    func begin(_ text: String, at place: PromptPlace, others: [PromptWriter.Other] = []) {
        if isResumed {
            isResumed = false
            // The words of before stay. Only what the window behind shows is new.
            if !place.app.isEmpty { self.place = place }
            self.others = others
            checkPlace()
            if isFirst { write() }
            return
        }
        self.place = place
        self.others = others
        // The microphone may have been faster than the reading of the window.
        let said = draft
        draft = [text.trimmingCharacters(in: .whitespacesAndNewlines), said].filter { !$0.isEmpty }.joined(separator: "\n")
        status = .waiting
        if draft.isEmpty { warm() } else if pause == nil { write() } else { prepare() }
    }

    /// The conversation is read while the person still speaks, so the first words come sooner.
    private func warm() {
        guard brain.isPrivate, !place.talk.isEmpty || !place.screen.isEmpty else { return }
        let writer = writer(brain), ask = PromptWriter.Work(draft: "…", place: place, isTalk: isTalk, level: level)
        warming = Task {
            let (words, first) = AsyncStream<Void>.makeStream()
            let work = Task { _ = try? await writer.write(ask) { _ in first.yield() }; first.finish() }
            await withTaskCancellationHandler { for await _ in words { break } } onCancel: { work.cancel() }
            work.cancel()
        }
    }

    /// Nothing is lost: what was made comes back with one press.
    func close(isDelivered: Bool) {
        if isDelivered { given = .now } else { keepWords() }
        if isDelivered || !hasText { keep(); left = nil } else { leave() }
        stop()
        clear()
    }

    /// The window closes while a sentence is being said: it is part of the work too.
    private func keepWords() {
        let last = ear.words.trimmingCharacters(in: .whitespacesAndNewlines)
        if !last.isEmpty, Self.order(last) == nil { take(last) }
    }

    private func leave() {
        keep()
        // Copied: it was used, and has nothing to come back for.
        left = given == nil ? current : nil
        (leftRecord, leftGiven, isLeftKept) = (record, nil, store?.find(record) != nil)
    }

    /// There is something here that would be lost with the window.
    var hasWork: Bool { isSpoken || !isFirst && !prompt.isEmpty }
    var isUsed: Bool { given != nil }
    var isKept: Bool { store != nil && canKeep() }

    /// Written at each step, so nothing depends on how the window ends.
    private func keep() {
        guard let store, canKeep(), hasWork, hasText else { return }
        let now = PromptRecord(id: record, work: current, given: given)
        // Opened and closed again: it keeps its day.
        if let old = store.find(record), old.isSame(as: now) { return }
        try? store.save(now)
    }

    /// It was copied, so it is in use from now on.
    func markGiven() { given = .now; keep() }

    /// Work that was found again in the history.
    func resume(_ found: PromptRecord) {
        (left, leftRecord, leftGiven, isLeftKept) = (found.work, found.id, found.given, true)
        goBack()
    }

    private func clear() {
        status = .looking
        isFirst = true
        isGivenWhenReady = false
        isDone = false; least = 0; answering = nil; answered = nil; stable = Step(prompt: "")
        draft = ""; prompt = ""; questions = []; changes = []; past = []; other = nil
        change = MiniBoxTextChange(); form = .prompt; tasks = ("", "")
        isSpoken = false; hearsNothing = false; isMicrophoneTaken = false; isResumed = false
        isBack = false; isEarOff = false; madeFor = PromptPlace()
        record = UUID(); given = nil
    }

    func goBack() {
        guard let left else { return }
        let isReading = status == .looking, wasListening = ear.isOn
        stop()
        draft = left.draft; prompt = left.prompt; questions = left.questions; changes = left.changes
        // The window behind is where it goes now, also when it was made for another one.
        if place.app.isEmpty { place = left.place }
        madeFor = left.place
        self.left = nil
        record = leftRecord; given = leftGiven; isSpoken = true; isBack = true; isResumed = isReading
        if left.isTalk, voice == nil { voice = makeVoice() }
        isTalk = left.isTalk; level = left.level; least = left.least; isDone = left.isEnough
        isFirst = prompt.isEmpty
        stable = Step(prompt: prompt, questions: questions, changes: changes)
        compare()
        if !isReading { checkPlace() }
        if !isFirst { status = .ready } else if !isReading { write() }
        // Asked for by voice: the next answer is said too.
        if wasListening, isTalk { ear.start() }
    }

    /// Said before it is given, with the way to go there when that conversation is still known.
    private func checkPlace() {
        guard !madeFor.conversation.isEmpty, !place.app.isEmpty, madeFor.name != place.name else { return }
        other = others.first { $0.project == madeFor.project && $0.title == madeFor.conversation }
        if other == nil { notice = L("Feita para outra conversa") }
    }

    private func stop() {
        request += 1
        work?.cancel(); pause?.cancel(); pause = nil; warming?.cancel(); check?.cancel(); ahead?.cancel()
        silence?.cancel(); listing?.cancel()
        drop()
        hush(); voice = nil
        ear.stop()
    }

    private var current: PromptWriter.Work { .init(draft: draft, place: place, prompt: isFirst ? "" : prompt, questions: questions, changes: changes, isTalk: isTalk, level: level, least: least, isEnough: isDone) }

    // MARK: What the person says

    func toggleListening() {
        isMicrophoneTaken = false
        isEarOff = ear.isOn
        guard ear.isOn else { return listen() }
        silence?.cancel(); hearsNothing = false
        ear.stop(keepsWords: true)
        if pause != nil { settle() }
    }

    /// A microphone that is off or far away looks the same as a person who thinks. After some seconds the window says so.
    private func listen() {
        ear.start()
        hearsNothing = false
        silence?.cancel()
        silence = Task { [weak self, patience] in
            try? await Task.sleep(for: patience)
            guard !Task.isCancelled, let self, self.ear.isOn, self.ear.words.isEmpty else { return }
            self.hearsNothing = true
        }
    }

    /// The person does not have to wait for the pause to be noticed.
    func saidAll() {
        let goesOn = isTalk && ear.isOn
        if ear.isOn { ear.stop(keepsWords: true); isEarOff = !goesOn }
        silence?.cancel(); hearsNothing = false
        if pause != nil { settle() }
        if goesOn { ear.start() }
    }

    /// One sentence that was spoken. More may come, so the AI waits for a pause.
    func hear(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        hush()
        silence?.cancel(); hearsNothing = false
        guard !obey(text) else { return }
        let isAnswer = isTalk && !questions.isEmpty
        take(text)
        prepare()
        pause?.cancel()
        pause = Task { [weak self, rest = isAnswer ? shortRest : rest] in
            try? await Task.sleep(for: rest)
            guard !Task.isCancelled else { return }
            self?.settle()
        }
    }

    /// Typed: it is whole.
    func say(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !obey(text) else { return }
        take(text)
        settle()
    }

    private func take(_ text: String) {
        notice = ""; isSpoken = true; given = nil
        defer { keep() }
        if isTalk, let index = questions.firstIndex(where: { $0.isOpen || pause != nil && $0.id == answering }) {
            // Said in other words, or with more than was asked.
            questions[index].chosen = questions[index].chosen.map { $0 + " " + text } ?? text
            answering = questions[index].id
            answered = .now
        } else if isFirst, questions.isEmpty {
            work?.cancel()
            draft += (draft.isEmpty ? "" : "\n") + text
            if status == .writing { request += 1; prompt = ""; status = .waiting }
        } else { changes.append(text) }
    }

    private func settle() {
        pause?.cancel()
        pause = nil
        answering = nil
        // Still reading the window: it starts as soon as that is known.
        if status != .looking { write() }
    }

    /// The AI of this Mac starts while the person still speaks. If more is said, it starts again; if not, the answer is ready sooner.
    private func prepare() { prepare(current) }

    private func prepare(_ next: PromptWriter.Work) {
        guard brain.isPrivate, status != .looking, !next.draft.isEmpty, !runs.contains(where: { $0.work == next }) else { return }
        // What was being written does not have the last sentence.
        if status == .writing { request += 1; work?.cancel() }
        warming?.cancel(); ahead?.cancel()
        drop()
        runs = [PromptRun(next, writer(brain))]
    }

    private func drop(except kept: PromptRun? = nil) {
        for run in runs where run !== kept { run.cancel() }
        runs = kept.map { [$0] } ?? []
    }

    /// A sentence that is nothing but an order. The same words inside a longer thought are part of the thought.
    enum Order: Equatable { case answer(Int), agree, skip, enough, deliver, undo, level(PromptLevel), deeper, shallower, resume, restore, form(PromptForm)
        var level: PromptLevel? { if case .level(let level) = self { level } else { nil } }
    }

    static func order(_ text: String) -> Order? {
        let words = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        guard (1...5).contains(words.count) else { return nil }
        if InterfaceLanguage.current == .english, let order = english(words) { return order }
        switch words.joined(separator: " ") {
        case "pula", "pular", "pula essa", "pode pular", "tanto faz", "proxima", "skip": return .skip
        case "pode trocar", "troca la", "pode trocar la", "troca", "manda la", "coloca la", "pronto pode trocar": return .deliver
        case "desfaz", "desfazer", "volta": return .undo
        case "sim", "isso", "isso mesmo", "concordo", "pode ser", "a recomendada", "a que voce recomenda", "vai nessa", "fechado", "beleza", "ok": return .agree
        case "chega", "ja chega", "e so isso", "so isso", "ta bom assim", "esta bom assim", "chega de pergunta", "chega de perguntas", "sem mais perguntas": return .enough
        case "mais fundo", "vai mais fundo", "quero ir mais fundo", "pergunta mais", "mais perguntas", "continua perguntando": return .deeper
        case "menos perguntas", "mais rapido", "so o essencial": return .shallower
        // One word alone, as "média", may be the answer to the question.
        case "modo rapido", "nivel rapido", "entrevista rapida", "quick overview": return .level(.quick)
        case "modo medio", "nivel medio", "entrevista media", "modo meio termo": return .level(.medium)
        case "modo profundo", "nivel profundo", "entrevista profunda", "deep dive", "vai fundo", "aprofunda", "aprofundar": return .level(.deep)
        case "continua", "continuar", "continua de onde parou", "continua a anterior", "volta a anterior", "volta para a anterior": return .resume
        case "poe de volta", "coloca de volta", "bota de volta", "poe isso de volta", "coloca isso de volta": return .restore
        case "quero as tarefas", "quero a lista", "quero a lista de tarefas", "lista de tarefas", "so as tarefas", "faz a lista": return .form(.tasks)
        case "quero as decisoes", "lista de decisoes", "so as decisoes", "as decisoes": return .form(.decisions)
        case "quero a prompt", "so a prompt", "volta para a prompt": return .form(.prompt)
        default: break
        }
        let numbers = ["1": 0, "primeira": 0, "primeiro": 0, "2": 1, "segunda": 1, "segundo": 1, "3": 2, "terceira": 2, "terceiro": 2]
        let found = words.compactMap { numbers[$0] }, rest = words.filter { numbers[$0] == nil && !["a", "o", "quero", "opcao", "pode", "ser", "numero", "e", "escolho"].contains($0) }
        return found.count == 1 && rest.isEmpty ? .answer(found[0]) : nil
    }

    /// The same orders in English. Only for the interface in English, where the window teaches these words.
    static func english(_ words: [String]) -> Order? {
        switch words.joined(separator: " ") {
        case "skip", "skip it", "skip this", "skip this one", "next", "whatever": return .skip
        case "replace it", "replace", "you can replace it", "send it there", "insert it", "put it there": return .deliver
        case "undo", "undo it", "undo that", "go back": return .undo
        case "yes", "yeah", "right", "i agree", "agreed", "sounds good", "the recommended one", "the one you recommend", "go for it", "deal", "okay", "ok": return .agree
        case "enough", "that is enough", "that s enough", "that is all", "that s all", "that s it", "that is it", "no more questions", "enough questions": return .enough
        case "deeper", "go deeper", "ask more", "more questions", "keep asking": return .deeper
        case "fewer questions", "less questions", "faster", "only the essential": return .shallower
        case "quick mode", "quick level", "quick interview", "quick overview": return .level(.quick)
        case "medium mode", "medium level", "medium interview": return .level(.medium)
        case "deep mode", "deep level", "deep interview", "deep dive": return .level(.deep)
        case "continue", "continue where you left off", "continue the last one", "continue the previous one", "back to the last one": return .resume
        case "put it back", "put that back", "put this back", "bring it back": return .restore
        case "i want the tasks", "i want the list", "task list", "the task list", "only the tasks", "make the list": return .form(.tasks)
        case "i want the decisions", "decision list", "only the decisions", "the decisions": return .form(.decisions)
        case "i want the prompt", "only the prompt", "back to the prompt": return .form(.prompt)
        default: break
        }
        // "The second one", "option two", "I want the first".
        var words = words
        if words.count > 1, words.last == "one", !["option", "number"].contains(words[words.count - 2]) { words.removeLast() }
        let numbers = ["1": 0, "one": 0, "first": 0, "2": 1, "two": 1, "second": 1, "3": 2, "three": 2, "third": 2]
        let found = words.compactMap { numbers[$0] }, rest = words.filter { numbers[$0] == nil && !["the", "i", "want", "option", "number", "choose", "pick"].contains($0) }
        return found.count == 1 && rest.isEmpty ? .answer(found[0]) : nil
    }

    private func obey(_ text: String) -> Bool {
        guard let order = Self.order(text) else { return false }
        switch order {
        case .level, .deeper, .shallower:
            guard isTalk else { return false }
            if order == .deeper { goDeeper() } else { go(to: order == .shallower ? level.shallower : order.level ?? level) }
            return true
        case .resume:
            guard left != nil, !hasText else { return false }
            goBack()
            return true
        default: guard !isFirst || open != nil else { return false }
        }
        switch order {
        case .level, .deeper, .shallower, .resume: return false
        case .restore:
            guard !isTalk, let passage = change.missing.first else { return false }
            restore(passage)
        case .form(let form):
            // While a question waits, the same words may be its answer.
            guard isTalk, open == nil else { return false }
            show(form)
        case .answer(let index):
            guard let open, open.answers.indices.contains(index) else { return false }
            answer(open, open.answers[index])
        case .agree:
            guard isTalk, let open else { return false }
            answer(open, open.answers[0])
        case .enough:
            guard isTalk else { return false }
            finish()
        case .skip:
            guard let open else { return false }
            skip(open)
        case .deliver:
            onDeliver()
        case .undo:
            guard !isFirst, isChanging || !past.isEmpty else { return false }
            undo()
        }
        return true
    }

    // MARK: Questions

    /// The recommendation is already in the prompt, so agreeing with it costs nothing. Another answer writes the prompt again.
    func answer(_ question: PromptQuestion, _ answer: String) {
        guard let index = questions.firstIndex(where: { $0.id == question.id }), questions[index].chosen != answer else { return }
        let before = questions[index].answer
        questions[index].chosen = answer
        questions[index].isSkipped = false
        hush()
        if isTalk { answered = .now; settle() } else if before != answer { later() }
    }

    /// An answer of before, to be answered again.
    func reopen(_ question: PromptQuestion) {
        guard let index = questions.firstIndex(where: { $0.id == question.id }) else { return }
        isDone = false
        questions[index].chosen = nil
    }

    /// No more questions. The recommended answer of the open one is in the prompt already.
    func finish() {
        hush()
        ahead?.cancel()
        isDone = true
        if let open, let index = questions.firstIndex(of: open) { questions[index].chosen = open.answers[0] }
        keep()
    }

    /// Further or shorter, from here. The question on the screen stays, unless the shorter talk has no room for it.
    func go(to next: PromptLevel) {
        guard next != level else { return }
        let isDeeper = next.most > level.most, isAsked = !questions.isEmpty
        level = next
        // Chosen at the start, it is how the person likes it. In the middle, it is about this idea only.
        if !isAsked { next.remember(in: defaults) }
        guard isTalk, status != .looking, !draft.isEmpty else { return }
        least = isDeeper ? questions.filter { !$0.isOpen }.count + 1 : 0
        if isDeeper { isDone = false }
        if !isDeeper, open != nil, questions.count > next.most { return finish() }
        // Words are still coming: they go with the new level.
        guard pause == nil else { return prepare() }
        if open != nil {
            guard status == .ready else { return }
            ahead?.cancel(); drop(); thinkAhead()
        } else if isDeeper || !isAsked { write() }
    }

    /// How many questions still fit, when the person wants more than the AI had.
    var room: Int { max(0, level.deeper.most - questions.count) }

    /// "Mais fundo" at the end. In the deepest level it is one more question, about what nobody touched.
    func goDeeper() {
        guard level == .deep else { return go(to: level.deeper) }
        guard isTalk, room > 0, !isFirst, open == nil, status == .ready, pause == nil else { return }
        isDone = false
        least = questions.count + 1
        write()
    }

    /// The recommendation stays, and the question goes away.
    func skip(_ question: PromptQuestion) {
        guard let index = questions.firstIndex(where: { $0.id == question.id }) else { return }
        // In a talk, leaving it to the AI is agreeing with it.
        if isTalk { return answer(question, question.answers[0]) }
        questions[index].isSkipped = true
    }

    /// Two answers in a row are one change.
    private func later() {
        pause?.cancel()
        pause = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            self?.settle()
        }
    }

    /// A change was asked for and is not in the text: it is still being written, or no AI answered.
    private var isChanging: Bool {
        if case .failed = status { return true }
        return status == .writing || pause != nil
    }

    func undo() {
        // That change is the one to take back. The text is still the one of before, with what was changed in it by hand.
        var before = stable
        before.prompt = prompt
        guard let last = !isFirst && isChanging ? before : past.popLast() else { return }
        request += 1
        work?.cancel(); pause?.cancel(); pause = nil; ahead?.cancel()
        hush()
        isGivenWhenReady = false; isDone = false; answering = nil
        prompt = last.prompt; questions = last.questions; changes = last.changes
        stable = last
        isFirst = false
        status = .ready
        compare(); refreshForm(); keep()
        if isTalk { thinkAhead() }
    }

    // MARK: What changed, and one touch

    /// Only for a draft: in a talk the person already sees each answer.
    private func compare() { change = isTalk || isFirst ? MiniBoxTextChange() : MiniBoxTextChange(from: draft, to: prompt) }

    /// The word was right as it was said.
    func putBack(_ swap: MiniBoxTextChange.Swap) {
        // Only the whole word: "Git" is also inside "GitHub".
        let word = #"(?<![\p{L}\p{N}_])"# + NSRegularExpression.escapedPattern(for: swap.to) + #"(?![\p{L}\p{N}_])"#
        let text = prompt.replacingOccurrences(of: word, with: NSRegularExpression.escapedTemplate(for: swap.from), options: .regularExpression)
        guard status == .ready, text != prompt else { return }
        past.append(Step(prompt: prompt, questions: questions, changes: changes))
        prompt = text
        // The next version must not take it for a mistake again.
        changes.append("A palavra “\(swap.from)” está certa. Não troque por “\(swap.to)”.")
        stable = Step(prompt: prompt, questions: questions, changes: changes)
        compare(); keep()
    }

    func restore(_ passage: String) {
        guard !isFirst else { return }
        take("Isto ficou de fora e precisa entrar: “\(passage)”")
        settle()
    }

    /// The last thing that was asked: pressing it again takes it back.
    func isOn(_ touch: PromptTouch) -> Bool { changes.last == touch.request }

    func press(_ touch: PromptTouch) {
        guard !isFirst else { return }
        if isOn(touch) {
            // The AI gave the same text back: there is no version to go back to.
            if status == .ready, past.last?.changes.contains(touch.request) != false { changes.removeLast() } else { undo() }
            return
        }
        take(touch.request)
        settle()
    }

    /// The AI did not answer: the words go as they were said.
    func useDraft() {
        guard isFirst, !draft.isEmpty else { return }
        request += 1
        work?.cancel(); drop()
        prompt = draft
        isFirst = false
        stable = Step(prompt: prompt)
        status = .ready
        keep()
    }

    // MARK: What a talk ends as

    /// What is on the screen, and what is given.
    var output: String {
        switch form {
        case .prompt: prompt
        case .decisions: PromptForm.decisions(prompt, questions)
        case .tasks: tasks.of == prompt ? tasks.text : ""
        }
    }

    func show(_ form: PromptForm) {
        guard !isFirst || form == .prompt else { return }
        notice = ""
        self.form = form
        refreshForm()
    }

    /// The list follows the prompt. It is asked for only while the person looks at it.
    private func refreshForm() {
        listing?.cancel()
        guard form == .tasks, status == .ready, !prompt.isEmpty, tasks.of != prompt else { return }
        let writer = writer(brain), prompt = prompt
        listing = Task { [weak self] in
            let found = try? await writer.tasks(prompt)
            guard let self, !Task.isCancelled, self.prompt == prompt else { return }
            if let found { self.tasks = (found, prompt) } else {
                self.form = .prompt
                self.notice = L("Não consegui fazer a lista")
            }
            if self.isGivenWhenReady { self.isGivenWhenReady = false; if found != nil { self.onDeliver() } }
        }
    }

    // MARK: Writing

    func choose(_ brain: PromptBrain) {
        guard brain != self.brain else { return }
        self.brain = brain
        brain.remember(in: defaults)
        guard !draft.isEmpty else { return }
        // Another author writes its own version, from what the person said.
        if !isFirst { past.append(Step(prompt: prompt, questions: stable.questions, changes: stable.changes)) }
        prompt = ""
        isFirst = true
        questions = questions.filter { !$0.isOpen }
        write()
    }

    func findBrains() async { brains = await PromptBrain.all() }
    func retry() { write() }

    private func write() {
        guard !draft.isEmpty else { return }
        request += 1
        let mine = request, ask = current, isFirst = isFirst
        work?.cancel(); warming?.cancel(); ahead?.cancel()
        let ready = runs.first { $0.work == ask && !$0.hasFailed }
        drop(except: ready)
        let run = ready ?? PromptRun(ask, writer(brain))
        runs = [run]
        status = .writing
        let mark = isTalk ? answered.map { $0 + .milliseconds(320) } : nil
        work = Task { [weak self] in
            if let mark, mark > .now { try? await Task.sleep(until: mark) }
            guard !Task.isCancelled else { return }
            run.onPartial = { partial in
                guard let self, self.request == mine, self.status == .writing else { return }
                self.arriving(partial, isFirst: isFirst)
            }
            run.onPartial(run.latest)
            do {
                let reply = try await run.reply()
                guard let self, self.request == mine, !Task.isCancelled else { return }
                self.runs = []
                self.arrived(reply, isFirst: isFirst)
            } catch {
                guard let self, self.request == mine, !Task.isCancelled else { return }
                self.runs = []
                if isFirst { self.prompt = "" }
                self.isGivenWhenReady = false
                self.status = .failed(self.brain.isPrivate ? L("Nenhuma das suas IAs respondeu.") : L("\(self.brain.name) não respondeu."))
            }
        }
    }

    private func arriving(_ partial: PromptReply, isFirst: Bool) {
        if isTalk { ask(partial.questions.first) }
        // A new version waits until it is whole: the one on the screen is being read.
        if isFirst, partial.prompt.count > prompt.count { prompt = partial.prompt }
    }

    /// The next question of a talk, one time.
    private func ask(_ question: PromptQuestion?) {
        guard let question, !isDone, open == nil, questions.count < level.most, !questions.contains(where: { $0.id == question.id }) else { return }
        questions.append(question)
        speak(question.text)
    }

    private func arrived(_ reply: PromptReply, isFirst: Bool) {
        if isTalk { return arrivedInTalk(reply, isFirst: isFirst) }
        if !isFirst, prompt != reply.prompt { past.append(Step(prompt: prompt, questions: stable.questions, changes: stable.changes)) }
        prompt = reply.prompt
        self.isFirst = false
        // What was answered stays where it is. A doubt that is still open keeps its place too, unless a better one came.
        let kept = questions.filter { !$0.isOpen }, known = Set(kept.map(\.id))
        questions = kept + reply.questions.filter { !known.contains($0.id) }.prefix(max(0, 3 - kept.count))
        settled(isFirst: isFirst)
    }

    private func arrivedInTalk(_ reply: PromptReply, isFirst: Bool) {
        if !isFirst { past.append(Step(prompt: prompt, questions: stable.questions, changes: stable.changes)) }
        ask(reply.questions.first)
        prompt = reply.prompt
        self.isFirst = false
        settled(isFirst: isFirst)
        if status == .ready { thinkAhead() }
    }

    private func settled(isFirst: Bool) {
        stable = Step(prompt: prompt, questions: questions, changes: changes)
        status = .ready
        compare(); refreshForm(); keep()
        if isFirst { lookElsewhere() }
        if isGivenWhenReady, !output.isEmpty { isGivenWhenReady = false; onDeliver() }
    }

    /// While the person reads the question, the AI of this Mac already works on the first two answers: choosing one of them has no wait.
    private func thinkAhead() {
        guard brain.isPrivate, let open, let index = questions.firstIndex(of: open) else { return }
        let next = open.answers.prefix(2).map { answer in var work = current; work.questions[index].chosen = answer; return work }
        let mine = request
        ahead = Task { [weak self, check] in
            // One thing at a time: the server of this Mac answers in line.
            await check?.value
            for work in next {
                guard let self, self.request == mine, !Task.isCancelled else { return }
                let run = PromptRun(work, self.writer(self.brain))
                self.runs.append(run)
                _ = try? await run.reply()
            }
        }
    }

    // MARK: Saying the question

    private static let speaksKey = "apresentacao.prompt.speaks"
    /// The voice that the person chose in the settings. Nil when there is none that only speaks.
    var voiceName: String? {
        guard let choice = voice?.choice, choice != .off, choice.live == nil else { return nil }
        return choice.title
    }

    func toggleSpeaking() {
        speaks.toggle()
        defaults.set(speaks, forKey: Self.speaksKey)
        if speaks, let open { speak(open.text) } else { hush() }
    }

    /// The microphone is deaf while it speaks, and a moment after, so it never answers its own words.
    private func speak(_ text: String) {
        guard speaks, let voice else { return }
        ear.isHeld = true
        let isSaying = voice.say(text) { [weak self] in
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(250))
                if let self, self.voice?.isBusy != true { self.ear.isHeld = false }
            }
        }
        if !isSaying { ear.isHeld = false }
    }

    private func hush() { voice?.stop(); ear.isHeld = false }

    /// Only the AI of this Mac sees the names of the other conversations.
    private func lookElsewhere() {
        guard !others.isEmpty else { return }
        let mine = request, writer = writer(.here), draft = draft, place = place, others = others
        check = Task { [weak self] in
            let found = await writer.rightPlace(for: draft, here: place, others: others)
            guard let self, self.request == mine, !Task.isCancelled else { return }
            self.other = found
        }
    }

    func waitsToGive() -> Bool {
        guard status == .writing || pause != nil || output.isEmpty else { return false }
        isGivenWhenReady = true
        return true
    }

    func stayHere() { other = nil }
}

