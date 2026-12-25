import AppKit
import MiniBoxCore
import Observation

/// What the reader sees and where the reader is. No window and no drawing here.
@MainActor
@Observable
package final class PresentationStageModel {
    package enum Status: Equatable {
        case capturing
        case thinking
        case ready
        /// The private models did not answer: the screen shows the text's own structure and says why.
        case local(String)
        case empty
    }

    package enum Key: Equatable { case close, back, shallower, deeper, next, pause, pick(Int), larger, smaller, normalSize, settings, copy, write
        /// 1 is down. A page, or a few lines.
        case scroll(CGFloat, page: Bool)
    }

    enum Panel: Equatable { case reading, library }

    enum Writing: Equatable {
        case waiting, writing, ready
        /// The private model gave no advice: the slide shows what the presentation already knows.
        case failed
    }

    package var readingIsShown: Bool { isShown }
    package var sourceName: String? { source?.name }
    private(set) var source: PresentationSource? { didSet { asking.follow(source) } }
    /// The questions made on the page itself.
    let asking = VetoAsking()
    private(set) var look: PresentationLook?
    /// The words of the picture were found, so the camera has places to go to.
    private(set) var hasSight = false
    /// This reading goes to Claude. Every way to a new reading says it again, so it never stays on by itself.
    package internal(set) var isOnline = false
    var picture: NSImage? { look?.image }
    private(set) var deck = PresentationDeck()
    package private(set) var status = Status.capturing
    private(set) var emptyReason = ""
    /// What was copied is not a text to read: a link that stays closed, a password, a phone. It never goes to the history.
    private(set) var thing: CopiedThing?
    /// The site that is being read, while its page arrives.
    var fetching = "" { didSet { asksForBrowser = false } }
    /// macOS is asking whether the Veto may use the browser.
    var asksForBrowser = false
    private(set) var layer = PresentationLayer.essence { didSet { if arrived != nil { settle() } } }
    private(set) var selected: Int? { didSet { if arrived != nil { settle() } } }
    /// Which sentence of the open subject is on screen.
    private(set) var beat = 0
    /// Subjects read to their last sentence.
    private(set) var seen: Set<Int> = []
    /// The last slide: what to do, and the words to answer with. It comes after the last subject, or at once.
    private(set) var isAtEnd = false
    private(set) var answer = PresentationAnswer()
    private(set) var writing = Writing.waiting
    /// Which of the replies is shown.
    private(set) var chosen = 0
    /// The last text that was copied from here.
    private(set) var copied: String?
    /// What was just copied, said in words for a moment. Without it nobody knows that the press worked, and presses again.
    private(set) var copiedNote = ""
    @ObservationIgnored private var copiedNoteEnds: Task<Void, Never>?
    /// The reader asked for the copy before the words were ready.
    private(set) var wantsCopy = false
    /// The app whose field can take the answer. Nil when no field was found.
    var target: String?
    /// Another template for one subject, only until the stage closes.
    private(set) var templates: [Int: PresentationTemplate] = [:]
    /// How far the presentation that plays by itself is. Nil before it starts.
    private(set) var showStep: Int? { didSet { if arrived != nil { settle() } } }
    private(set) var isPaused = false
    /// The idea is being said, so its sentence is not on screen.
    private(set) var isVoiced = false
    /// The reader asked for all the subjects, so the windows are the way back.
    private var showsAll = false
    /// The subjects in their own windows: which the reader closed, and the sentence each of them is on.
    private var closedCards: Set<Int> = []
    var panel: Panel? { didSet { if panel != oldValue { speak() } } }
    /// A pointer resting under the stage must not light a window nobody pointed at.
    var usesPointer = false
    /// True from the Tab key until the next move: the space bar then belongs to the button with the ring.
    var usesFocus = false
    /// False while the stage is out of sight, so nothing is drawn.
    var isShown = true
    /// The reader left while it reads. The page is out of sight, the reading goes on and says when it is done.
    var isAside = false
    /// Takes the page out of the way. Nil in a test that has no window.
    @ObservationIgnored var onStepAside: (() -> Void)?
    /// The end of the reading that is out of sight was already told.
    @ObservationIgnored var isAsideTold = false
    /// The reader was promised to be told about it, and another reading took its place. It goes on by itself.
    private struct Promised { var record: PresentationRecord; let work: Task<Void, Never>; let isTold: Bool }
    @ObservationIgnored private var promised: [Int: Promised] = [:]
    @ObservationIgnored var onPromised: (AsideNews, PresentationRecord) -> Void = { _, _ in }
    /// The large sheet is a window among the others, and not the whole display.
    var isSheetFree = false
    package var readingID: String { record?.id.uuidString ?? UUID().uuidString }
    private(set) var readingStyle = ReadingStyle.standard
    private(set) var readTrail: [PresentationRecord] = []
    package var readSelection: Int? {
        didSet {
            guard oldValue != readSelection else { return }
            readingPoint = nil
            if readSelection == nil, let grown { self.grown = nil; show(grown) }
        }
    }
    var readingPoint: Int?
    var keyboardTopic: Int?
    var readLayer = VetoReadLayer.proof
    /// The reader went past the first page. What is needed to act is already there, so nothing opens the list by itself.
    var showsDetails = false
    /// Two texts side by side ask for more attention, so the original comes only when it is called.
    var wantsOriginalBeside = false
    /// The reader does not want the reply left in the field when this reading closes.
    var refusesReply = false
    /// What the reader decided for the reply, by the place it fills, and the place that has the keys.
    var decisions: [String: String] = [:]
    var decisionFocus = ""
    var isTypingDecision = false
    /// Goes up each time the place that has the keys has to show itself again.
    var decisionAsks = 0
    /// What the pointer or the arrows are on, for the original beside the list.
    let proofFocus = VetoProofFocus()
    private(set) var hasPartialReading = false
    @ObservationIgnored package var reviewProfile: MiniBoxAIProfile?
    /// Reads the other half of a long text at the same time.
    @ObservationIgnored package var secondProfile: MiniBoxAIProfile?
    @ObservationIgnored private(set) var reviewWork: Task<Void, Never>?
    private(set) var review: PresentationReview.Result?
    private(set) var reviewStatus = ""
    private(set) var partStatus = ""
    /// How many lines of the list have already come in. Coming back to the list does not play their entrance again.
    @ObservationIgnored var enteredRows = 0
    /// The list on the page came from the summary. The longer one takes its place whole, once, and never under an open subject.
    private(set) var isGrowing = false
    @ObservationIgnored private var grown: PresentationDeck?
    var showingFirst = false
    @ObservationIgnored package var onAskReading: (PresentationSource) -> Void = { _ in }
    @ObservationIgnored package var onThinkReading: (PresentationSource) -> Void = { _ in }
    /// The reply is decided, word by word: it goes to the field as it is.
    @ObservationIgnored package var onReplyDecided: ((String, PresentationSource) -> Void)?
    @ObservationIgnored package var onReplyReading: ((String, PresentationSource) -> Void)?
    func hearReading() {
        if let source { _ = voice.say(source.lines.joined(separator: "\n")) {} }
    }
    package let preferences: PresentationPreferences

    @ObservationIgnored var onClose: () -> Void = {}
    /// Opens what was copied, outside of the Veto. Tests put something else here.
    @ObservationIgnored package var onOpen: ([URL]) -> Void = { urls in
        for url in urls { if url.isFileURL { NSWorkspace.shared.activateFileViewerSelecting([url]) } else { NSWorkspace.shared.open(url) } }
    }
    @ObservationIgnored package var onSource: (PresentationSource.Kind) -> Void = { _ in }
    @ObservationIgnored var onCopy: (String) -> Void = { _ in }
    @ObservationIgnored var onWrite: (String) -> Void = { _ in }
    @ObservationIgnored private let planner: PresentationPlanner
    @ObservationIgnored private(set) var warming: Task<Void, Never>?
    @ObservationIgnored private var lastUse: Date?
    @ObservationIgnored private let onlinePlanner: (PresentationOnline.Level) -> PresentationPlanner
    @ObservationIgnored private let writer: PresentationWriter?
    @ObservationIgnored private(set) var writerWork: Task<Void, Never>?
    /// Where the reader was before the last slide.
    @ObservationIgnored private var place: (layer: PresentationLayer, selected: Int?, beat: Int) = (.essence, nil, 0)
    @ObservationIgnored private(set) var work: Task<Void, Never>?
    @ObservationIgnored private(set) var sightWork: Task<Void, Never>?
    @ObservationIgnored private var request = 0
    @ObservationIgnored private let voice: PresentationVoice
    @ObservationIgnored private var advance: Task<Void, Never>?
    /// What is left of this idea's time, for a pause.
    @ObservationIgnored private var left: Duration?
    @ObservationIgnored private var began = ContinuousClock.now
    /// Points that came for the subject that is open.
    @ObservationIgnored private var arrived: PresentationDeck?
    /// The last finished deck of a text: it opens at once the second time. Memory only, and never a picture of the screen.
    @ObservationIgnored private var finished: (source: PresentationSource, deck: PresentationDeck, isOnline: Bool)?
    /// What was opened before, on disk. Nil keeps nothing.
    @ObservationIgnored private let history: PresentationHistory?
    /// The presentation on the stage, as the history has it.
    @ObservationIgnored private(set) var record: PresentationRecord?
    @ObservationIgnored private var answered: (source: PresentationSource, answer: PresentationAnswer)?

    init(planner: PresentationPlanner = PresentationPlanner(), online: @escaping (PresentationOnline.Level) -> PresentationPlanner = PresentationOnline.planner, writer: PresentationWriter? = nil, preferences: PresentationPreferences, voice: PresentationVoice = PresentationVoice(),
         history: PresentationHistory? = nil) {
        self.history = history
        self.voice = voice
        self.planner = planner
        onlinePlanner = online
        self.writer = writer
        self.preferences = preferences
    }

    var theme: PresentationTheme? { deck.themes.first { $0.id == selected } }

    // MARK: Templates

    /// The reader's templates that this subject has the data for. The sentence is always there when none of them fits.
    func options(for theme: PresentationTheme) -> [PresentationTemplate] {
        let fitting = preferences.templates(for: theme.nature).filter(theme.works)
        return fitting.isEmpty ? [.sentence] : fitting
    }

    /// Two subjects of the same category take turns over the reader's templates.
    func template(for theme: PresentationTheme) -> PresentationTemplate {
        let options = options(for: theme)
        if let chosen = templates[theme.id], options.contains(chosen) { return chosen }
        let before = deck.themes.prefix { $0.id != theme.id }.filter { $0.nature == theme.nature }.count
        return options[before % options.count]
    }

    /// A light page under the controls: they need a line around them.
    var isOnPage: Bool { layer == .essence || layer >= .theme && theme.map { template(for: $0).isPage } == true }

    func beats(of theme: PresentationTheme) -> [PresentationBeat] { theme.beats(template(for: theme)) }

    func another() {
        guard let theme else { return }
        let options = options(for: theme), now = options.firstIndex(of: template(for: theme)) ?? 0
        templates[theme.id] = options[(now + 1) % options.count]
        beat = 0
        speak()
    }

    // MARK: Content

    func beginCapture() {
        keepOpenDecisions()
        stop()
        readTrail.removeAll()
        record = nil
        source = nil
        look = nil
        hasSight = false
        thing = nil
        fetching = ""
        restart(.capturing)
    }

    func show(_ thing: CopiedThing) {
        beginCapture()
        self.thing = thing
        status = .empty
    }

    func showEmpty(_ reason: String = L("Marque um texto, ou escolha abaixo de onde ler.")) {
        beginCapture()
        emptyReason = reason
        status = .empty
    }

    /// The stage closed: the text and the picture stay only in the history, when it is on.
    func clear() {
        beginCapture()
        isOnline = false
        panel = nil
    }

    func changeDepth(_ style: ReadingStyle) {
        guard let source, style != readingStyle else { return }
        if let index = readTrail.lastIndex(where: { ($0.style ?? .standard) == style }) {
            readTrail.removeSubrange((index + 1)...)
            return goBackReading()
        }
        if let record, status == .ready { readTrail.append(record) }
        present(source, style: style)
    }

    /// Set for the next reading only: what the summary found stays on the page while the longer one is made.
    @ObservationIgnored private var growsFromSummary = false

    /// The small page already said what matters, so the long reading opens on its list, at once.
    func openLonger() {
        growsFromSummary = compactReading && status == .ready
        changeDepth(.standard)
        growsFromSummary = false
        showsDetails = true
    }

    func goBackReading() {
        guard let previous = readTrail.popLast() else { return onClose() }
        present(previous.source, saved: previous, style: previous.style ?? .standard)
    }

    /// A reading is about to be asked for. The private model gets the instructions now, so the first words take 1 s and
    /// not 4 (measured 2026-12-22). It sends no text of anybody, and does nothing when it was used a short time ago.
    package func warmUp(now: Date = Date()) {
        guard source == nil || !readingBusy, warming == nil, lastUse.map({ now.timeIntervalSince($0) > 1_800 }) ?? true else { return }
        lastUse = now
        let styles = preferences.form == .folha && preferences.defaultStyle != .short ? [preferences.defaultStyle, .short] : [preferences.defaultStyle]
        warming = Task { [weak self, planner] in
            for style in styles where !Task.isCancelled { await planner.warm(style) }
            self?.warming = nil
        }
    }

    /// `saved`: from the history. What the AI said then opens at once, without asking it again.
    func present(_ source: PresentationSource, again: Bool = false, saved: PresentationRecord? = nil, style override: ReadingStyle? = nil) {
        keepOpenDecisions()
        stop()
        thing = nil
        fetching = ""
        // The person does not wait for a warm-up: the reading itself does the same.
        warming?.cancel()
        warming = nil
        lastUse = Date()
        if !again, override == nil { readTrail.removeAll() }
        if let saved { isOnline = saved.online ?? false }
        let isOnline = isOnline
        // A fresh ⌥⇧C should cut down the copied text before offering a full presentation.
        let brief = preferences.form == .folha && preferences.defaultStyle == .standard
            && source.kind == .clipboard && source.image == nil
        let initial: ReadingStyle = brief ? .short : preferences.defaultStyle
        let style = override ?? saved.map { $0.style ?? .standard } ?? (again ? readingStyle : initial)
        if style != readingStyle {
            finished = nil
            answered = nil
            readingStyle = style
        }
        let fromHistory = saved != nil
        let saved = saved ?? history?.find(source, style: style, online: isOnline)
        // Opening an older recording must not make its layout the cache for a fresh shortcut.
        let available = saved?.deck ?? (finished?.source == source && finished?.isOnline == isOnline ? finished?.deck : nil)
        if let answer = saved?.answer, answered?.source != source { answered = (source, answer) }
        // Another look at the same thing is the same line of the history, now on top.
        record = PresentationRecord(id: saved?.id ?? (again ? record?.id : nil) ?? UUID(), source: source, deck: again ? nil : saved?.deck, answer: again ? nil : saved?.answer)
        if !again, let saved, saved.deck != nil { record?.synthesisVersion = saved.synthesisVersion }
        if !again { record?.decisions = saved?.decisions; record?.way = saved?.way; record?.replied = saved?.replied }
        record?.style = style == .standard ? nil : style
        record?.online = isOnline ? true : nil
        keep()
        self.source = source
        look = source.image.flatMap(PresentationLook.init)
        study()
        if !again, let available {
            restart(.ready)
            deck = available
            record?.deck = deck
            decisions = record?.decisions ?? [:]
            chosen = record?.way ?? 0
            speak()
            advise(on: source, again: false)
            let request = request
            work = Task { [weak self] in await self?.deepen(source, request) }
            if !fromHistory { reviewInBackground(source, request) }
            return
        }
        let grows = growsFromSummary && style.depth != .short && !deck.themes.isEmpty
        let kept = grows || again && hasPartialReading ? deck : nil
        growsFromSummary = false
        restart(.thinking)
        if isOnline, PresentationOnline.holdsSecret(source) {
            status = .local(PresentationOnline.secret)
            finishWriting(nil)
            return
        }
        let planner = isOnline ? onlinePlanner(preferences.onlineLevel) : planner
        if let kept { deck = kept }
        isGrowing = grows
        // The reply was already on the summary, so it does not go away and come back.
        if grows, let reply = kept?.reply { finishWriting(reply) }
        let request = request
        // The same text again: one reading of it is enough.
        for (id, old) in promised where old.record.source == source && (old.record.online ?? false) == isOnline {
            old.work.cancel()
            promised[id] = nil
        }
        // A long text is read by two machines of the person at the same time.
        let secondReader = !isOnline && preferences.reviewsReadings && preferences.form == .folha ? secondProfile : nil
        work = Task { [weak self] in
            do {
                let deck = try await planner.plan(source, style: style, secondReader: secondReader, progress: { [weak self] status, preview in
                    guard let self, self.request == request, !Task.isCancelled else { return }
                    self.partStatus = status
                    if let preview, !self.isGrowing { self.show(PresentationDeck(essence: preview)) }
                }) { partial in
                    Task { @MainActor in self?.receive(partial, request: request) }
                }
                guard let self, !Task.isCancelled else { return }
                guard self.request == request else { return self.finishPromised(request, deck) }
                self.finished = source.image == nil ? (source, deck, isOnline) : nil
                self.keep { $0.deck = deck }
                self.partStatus = ""
                self.status = .ready
                let waits = self.isGrowing && self.readSelection != nil
                self.isGrowing = false
                if waits { self.grown = deck } else { self.show(deck) }
                if deck.evidenceLines != nil { self.reviewInBackground(source, request) }
                self.advise(on: source, again: again)
                await self.deepen(source, request)
            } catch {
                guard let self, !Task.isCancelled else { return }
                guard self.request == request else { return self.finishPromised(request, nil, isOnline ? PresentationOnline.reason(error) : Self.reason(error)) }
                self.isGrowing = false
                let wasInParts = !self.partStatus.isEmpty
                self.partStatus = ""
                if wasInParts, self.deck.themes.isEmpty {
                    self.show(PresentationDeck())
                    self.status = .local(L("Leitura incompleta. Tente de novo ou abra o original."))
                } else if self.preferences.form == .folha, self.deck.themes.isEmpty, source.lines.count == 1,
                   source.image == nil, case MiniBoxAIRunnerError.emptyResponse = error {
                    self.status = .empty
                } else {
                    self.status = .local(isOnline ? PresentationOnline.reason(error) : Self.reason(error))
                    self.hasPartialReading = self.preferences.form == .folha && !self.deck.themes.isEmpty
                    if !self.hasPartialReading { self.show(PresentationDeck.local(from: source)) }
                }
                // The reply of the summary is still good: only the longer list did not come.
                if !grows || self.writing != .ready { self.finishWriting(nil) }
            }
        }
        if !source.needsParts { reviewInBackground(source, request) }
    }

    /// It ended with another reading on the page: the history gets it, and the reader is told once.
    private func finishPromised(_ request: Int, _ deck: PresentationDeck?, _ problem: String = "") {
        guard let promise = promised.removeValue(forKey: request) else { return }
        var record = promise.record
        if let deck {
            (record.deck, record.answer) = (deck, deck.reply)
            history?.save(record)
        }
        guard !promise.isTold else { return }
        onPromised(deck.map { AsideNews($0, origin: record.source.name) } ?? AsideNews(problem: problem), record)
    }

    /// A separate task keeps the first reading usable even if the other Mac is busy or offline.
    private func reviewInBackground(_ source: PresentationSource, _ request: Int) {
        // What Claude wrote is not rewritten by a smaller model.
        guard !isOnline, let reviewProfile, preferences.reviewsReadings, preferences.form == .folha, !source.lines.isEmpty else { return }
        guard !source.needsParts || deck.evidenceLines != nil else { return }
        let reviewer = PresentationReview(profile: reviewProfile, source: source, style: readingStyle, evidence: deck.evidenceLines)
        reviewStatus = deck.evidenceLines == nil ? L("Conferindo o original…") : L("Conferindo os trechos…")
        reviewWork = Task { [weak self, work] in
            do {
                let study = try await reviewer.study()
                guard self?.request == request, !Task.isCancelled else { return }
                if study.dependeDeRegistro { self?.reviewStatus = L("Pesquisando no MiniBox…") }
                let hits = study.dependeDeRegistro ? await PresentationReview.evidence(study.busca) : []
                await work?.value
                guard let self, self.request == request, !Task.isCancelled, self.status == .ready else { return }
                self.reviewStatus = L("Comparando as leituras…")
                let result = try await reviewer.resolve(study, first: self.initialSummary, evidence: hits)
                guard self.request == request, !Task.isCancelled else { return }
                self.review = result
                self.reviewStatus = result.conclusion.isEmpty ? L("Leitura revisada") : L("Síntese revisada")
            } catch {
                guard self?.request == request, !Task.isCancelled else { return }
                self?.reviewStatus = L("Primeira leitura · revisão indisponível")
            }
        }
    }

    /// The points of the subjects that came only with their sentence. The reader is already at the first one.
    private func deepen(_ source: PresentationSource, _ request: Int) async {
        let deck = grown ?? deck
        guard deck.themes.contains(where: \.isBrief) else { return }
        let whole = await planner.deepen(source, deck, style: readingStyle) { [weak self] deck in await self?.take(deck, request) }
        take(whole, request)
    }

    private func take(_ next: PresentationDeck, _ request: Int) {
        guard self.request == request, !Task.isCancelled, let source else { return }
        if source.image == nil, record?.synthesisVersion == PresentationRecord.currentSynthesis { finished = (source, next, isOnline) }
        keep { $0.deck = next }
        if grown != nil { grown = next; return }
        arrived = next
        settle()
    }

    /// What the reader is looking at: the open subject, or the idea that is passing. In windows of their own the points
    /// come under a sentence that stays, so nothing has to wait.
    private var read: Int? {
        if layer >= .theme { return selected }
        guard !isSpread, let showStep, ideas.indices.contains(showStep - 1) else { return nil }
        return ideas[showStep - 1].subject
    }

    /// Shows what arrived, but never moves the words that are being read: those wait until the reader goes on.
    private func settle() {
        guard var next = arrived else { return }
        arrived = nil
        if let read, let now = deck.themes.first(where: { $0.id == read }), let index = next.themes.firstIndex(where: { $0.id == read }), next.themes[index] != now {
            arrived = next
            next.themes[index] = now
        }
        if next != deck { deck = next }
    }

    /// Finds the words in the picture, away from the main thread. The stage does not wait for it.
    private func study() {
        hasSight = false
        guard let look, let pixels = look.pixels else { return }
        let reading = Task.detached(priority: .userInitiated) { await PresentationSight.read(pixels) }
        sightWork = Task { [weak self] in
            let sight = await withTaskCancellationHandler { await reading.value } onCancel: { reading.cancel() }
            guard let self, self.look === look, !Task.isCancelled else { return }
            look.sight = sight
            self.hasSight = true
        }
    }

    func keep(_ change: (inout PresentationRecord) -> Void = { _ in }) {
        guard var record else { return }
        change(&record)
        self.record = record
        history?.save(record)
    }

    package func retry() {
        if let source { present(source, again: true) }
    }

    /// The person's own machines did not answer, or Claude did not. One press asks the other. Only this press sends the text out.
    func retry(online: Bool) {
        guard let source else { return }
        isOnline = online
        present(source, again: true)
    }

    /// The advice and the replies come after the presentation, while the reader is already looking at it.
    private func advise(on source: PresentationSource, again: Bool) {
        // The longer reading may still wait behind an open subject, and its reply does not have to.
        let deck = grown ?? deck
        let copiedNote = preferences.form == .folha && source.kind == .clipboard && source.image == nil
            && !deck.themes.contains { $0.nature == .tarefa }
        // It already came with the reading, right after the first page.
        if preferences.form == .folha, let reply = deck.reply {
            // What the page already shows is what is kept: the choices belong to these words.
            let shown = writing == .ready ? answer : reply
            keep { $0.answer = shown }
            if source.image == nil { answered = (source, shown) }
            if writing != .ready { finishWriting(reply) }
            return
        }
        if !again, let answered, answered.source == source { finishWriting(answered.answer); return }
        if readingStyle.depth == .short || copiedNote { finishWriting(PresentationAnswer()); return }
        guard let writer else { finishWriting(PresentationAnswer()); return }
        writing = .writing
        let request = request
        writerWork = Task { [weak self] in
            let made = try? await writer.write(source, deck: deck) { partial in
                Task { @MainActor in
                    // Partials hop on their own: a late one must not take words away.
                    guard let self, self.request == request, self.writing == .writing, Self.size(partial) >= Self.size(self.answer) else { return }
                    self.answer = partial
                }
            }
            guard let self, self.request == request, !Task.isCancelled else { return }
            if let made, source.image == nil { self.answered = (source, made) }
            if let made { self.keep { $0.answer = made } }
            self.finishWriting(made)
        }
    }

    private static func size(_ answer: PresentationAnswer) -> Int { answer.action.count + answer.why.count + answer.replies.reduce(0) { $0 + $1.text.count } }

    private func finishWriting(_ made: PresentationAnswer?) {
        answer = made ?? PresentationAnswer()
        writing = made == nil ? .failed : .ready
        chosen = min(chosen, max(0, answer.replies.count - 1))
        if isAtEnd { speak() }
        if wantsCopy { wantsCopy = false; copy() }
    }

    func stop() {
        reviewWork?.cancel()
        reviewWork = nil
        review = nil
        reviewStatus = ""
        partStatus = ""
        showingFirst = false
        writerWork?.cancel()
        writerWork = nil
        sightWork?.cancel()
        sightWork = nil
        if isAside, status == .thinking, let record, let work {
            promised[request] = Promised(record: record, work: work, isTold: isAsideTold)
        } else { work?.cancel() }
        request += 1
        work = nil
    }

    private func restart(_ status: Status) {
        self.status = status
        grown = nil
        readSelection = nil
        keyboardTopic = nil
        readLayer = .proof
        showsDetails = false
        decisions = [:]
        decisionFocus = ""
        isTypingDecision = false
        refusesReply = false
        proofFocus.reset()
        hasPartialReading = false
        isGrowing = false
        deck = PresentationDeck()
        enteredRows = 0
        arrived = nil
        layer = .essence
        selected = nil
        beat = 0
        seen = []
        isAtEnd = false
        templates = [:]
        answer = PresentationAnswer()
        writing = .waiting
        chosen = 0
        copied = nil
        wantsCopy = false
        showStep = nil
        isPaused = false
        isVoiced = false
        showsAll = false
        closedCards = []
        hush()
    }

    private func receive(_ partial: PresentationDeck, request: Int) {
        // Partials hop to the main actor on their own: a late one must not undo a longer one.
        guard self.request == request, status == .thinking, !isGrowing, partial.themes.count >= deck.themes.count, partial != deck else { return }
        show(partial)
        if preferences.form == .folha, writing == .waiting, let reply = partial.reply { finishWriting(reply) }
    }

    /// A newer deck may not have the theme on screen any more: the picture's own window becomes the model's theme about it.
    private func show(_ next: PresentationDeck) {
        if selected == PresentationDeck.pictureID, !next.themes.contains(where: { $0.id == selected }) {
            selected = next.themes.first { $0.nature == .imagem }?.id
        }
        deck = next
        if let theme { beat = min(beat, beats(of: theme).count - 1) } else if layer >= .theme { layer = .essence; selected = nil; beat = 0 }
        if let step = showStep { showStep = min(step, ideas.count + 1) }
        // What already plays is not started again by the rest of the answer.
        if layer == .essence, !isAtEnd, form == .windows || showStep == nil { speak() }
    }

    static func reason(_ error: Error) -> String {
        guard let error = error as? MiniBoxAIRunnerError else { return L("A IA não respondeu.") }
        return switch error {
        case .serverUnreachable, .blockedByATS: L("Nenhuma das suas IAs respondeu agora. Veja a ordem em Ajustes.")
        case .localFailed(let words): words
        case .emptyResponse: L("A IA respondeu, mas sem separar os assuntos.")
        case .httpError(let code, _): L("A IA respondeu com o erro \(code).")
        default: L("A IA não respondeu.")
        }
    }

    // MARK: Moving

    func open(_ id: Int, beat: Int = 0) {
        guard let theme = deck.themes.first(where: { $0.id == id }) else { return }
        isAtEnd = false
        selected = id
        self.beat = min(max(0, beat), beats(of: theme).count - 1)
        layer = .theme
        markSeen()
        speak()
    }

    private func markSeen() {
        if let theme, beat >= beats(of: theme).count - 1 { seen.insert(theme.id) }
    }

    /// Windows that are still arriving would move the ones already there, so until the answer is whole the way goes
    /// straight to the first subject.
    private var canShowWindows: Bool { !isSpread && (form == .windows || showsAll) && status != .thinking && !deck.themes.isEmpty }

    var canGoOn: Bool { !deck.themes.isEmpty }

    /// The only thing a tired reader has to press.
    func next() {
        if isShowing {
            if let showStep, showStep > ideas.count { finish() } else if showStep != nil { go(by: 1) }
            return
        }
        guard let first = deck.themes.first else { return }
        let unread = deck.themes.first { !seen.contains($0.id) }
        switch layer {
        case .essence:
            // The last slide waits for a decision: one press too many must not close it.
            if isAtEnd { return }
            if canShowWindows { layer = .windows; speak() } else { open(first.id) }
        case .windows:
            open((unread ?? first).id)
        case .original:
            layer = .theme
            advanceSentence(unread)
        case .theme:
            advanceSentence(unread)
        }
    }

    private func advanceSentence(_ unread: PresentationTheme?) {
        guard let theme else { return }
        if beat < beats(of: theme).count - 1 {
            beat += 1
            markSeen()
            speak()
        } else if isSpread || form != .windows && !showsAll {
            returnToShow(after: theme.id)
        } else if let following = deck.themes.drop(while: { $0.id != theme.id }).dropFirst().first(where: { !seen.contains($0.id) }) ?? unread {
            open(following.id)
        } else if status != .thinking {
            finish()
        }
    }

    // MARK: The last slide

    var canFinish: Bool { status != .thinking && status != .capturing && !deck.themes.isEmpty }
    var reply: PresentationAnswer.Reply? { answer.replies.indices.contains(chosen) ? answer.replies[chosen] : nil }
    var isWriting: Bool { writing == .waiting || writing == .writing }

    /// What to do, in one sentence, and why. Empty while the model has not said it yet.
    var advice: (action: String, why: String) {
        if !answer.action.isEmpty { return (answer.action, answer.why) }
        return isWriting ? ("", "") : deck.advice
    }

    /// What Copiar takes: the reply, or the list of what to do, or the summary.
    var copyText: String { reply?.text ?? (isWriting ? "" : deck.list.text) }

    var copyTitle: String {
        if !copyText.isEmpty, copied == copyText { return L("Copiado") }
        if wantsCopy { return L("Copio já") }
        if reply != nil || isWriting { return L("Copiar resposta") }
        return deck.list.isTasks ? L("Copiar tarefas") : L("Copiar resumo")
    }
    static let copyTitles = [L("Copiar resposta"), L("Copiar tarefas"), L("Copiar resumo"), L("Copiado"), L("Copio já")]

    func finish() {
        guard canFinish, !isAtEnd else { return }
        place = (layer == .original ? .theme : layer, selected, beat)
        layer = .essence
        isAtEnd = true
        selected = nil
        speak()
    }

    /// One click from anywhere: the words are on the clipboard, and on the screen to be checked.
    func copy() {
        guard canFinish else { return }
        finish()
        guard !isWriting else { wantsCopy = true; return }
        copied = copyText
        onCopy(copyText)
    }

    /// Only from the last slide, where the words are in view.
    func write() {
        guard canFinish else { return }
        guard isAtEnd else { return finish() }
        guard target != nil, !isWriting, let reply else { return }
        onWrite(reply.text)
    }

    /// Nothing to copy leaves the clipboard as it is.
    func take(_ text: String, _ note: String) {
        guard !text.isEmpty else { return }
        onCopy(text)
        copiedNote = note
        copiedNoteEnds?.cancel()
        copiedNoteEnds = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.8))
            if !Task.isCancelled { self?.copiedNote = "" }
        }
    }

    func choose(_ index: Int) {
        if answer.replies.indices.contains(index) { chosen = index }
    }

    func back() {
        if isAtEnd {
            isAtEnd = false
            (layer, selected, beat) = place
            speak()
            return
        }
        switch layer {
        case .original: layer = .theme
        case .theme:
            if beat > 0 { beat -= 1 } else { shallower(); return }
        case .essence where isShowing: go(by: -1); return
        case .windows, .essence: shallower(); return
        }
        speak()
    }

    /// Out of the subject at once, whatever sentence it was on.
    func shallower() {
        switch layer {
        case .original: layer = .theme
        case .theme:
            layer = canShowWindows ? .windows : .essence
            isPaused = false
        case .windows:
            layer = .essence
            showsAll = false
        case .essence: isAtEnd = false
        }
        speak()
    }

    func deeper() {
        if isShowing { openIdea(max(0, min(showStep ?? 0, ideas.count) - 1)); return }
        switch layer {
        case .essence, .windows: next()
        case .theme: showSource()
        case .original: break
        }
    }

    func showSource() {
        guard theme != nil else { return }
        layer = layer == .original ? .theme : .original
        hush()
    }

    package func handle(_ key: Key) {
        // Over a panel every way out closes the panel first.
        if panel != nil, [.close, .back, .shallower].contains(key) { panel = nil; return }
        switch key {
        case .close: if layer == .essence { onClose() } else { back() }
        case .back: back()
        case .shallower: shallower()
        case .deeper: deeper()
        case .next: if panel == nil { next() }
        case .pause: if panel == nil { togglePause() }
        case .pick(let number):
            guard panel == nil else { return }
            if isAtEnd, !answer.replies.isEmpty { choose(number - 1) } else if isShowing, number <= ideas.count { openIdea(number - 1) } else if deck.themes.indices.contains(number - 1) { open(deck.themes[number - 1].id) }
        case .copy: if panel == nil { copy() }
        case .write: if panel == nil { write() }
        case .larger: preferences.stepText(1)
        case .smaller: preferences.stepText(-1)
        case .normalSize: preferences.text = 1
        case .settings: panel = panel == .reading ? nil : .reading
        case .scroll: break
        }
    }

    // MARK: Voice and pace

    /// What is said now, for the voice and for VoiceOver.
    var spoken: String {
        switch layer {
        case .essence where isShowing && !ideas.isEmpty && isStarted:
            guard let step = showStep, step <= ideas.count else { return ([essence, note] + ideas.map(\.text)).filter { !$0.isEmpty }.joined(separator: " ") }
            return step == 0 ? essence : ideas[step - 1].text
        case .essence: return (isAtEnd ? [advice.action, advice.why] : [essence, under]).filter { !$0.isEmpty }.joined(separator: " ")
        case .windows: return deck.themes.enumerated().map { "\($0.offset + 1). \($0.element.title)" }.joined(separator: ". ")
        case .theme, .original:
            guard let theme else { return "" }
            let beats = beats(of: theme)
            return beats.indices.contains(beat) ? beats[beat].text : ""
        }
    }

    func hush() {
        advance?.cancel()
        advance = nil
        voice.stop()
        left = nil
    }

    /// Reads the sentence aloud and goes on by itself, when the reader asked for it.
    func speak() {
        hush()
        guard preferences.form != .folha else { return }
        if isShowing { if !isPaused { play() }; return }
        guard preferences.readsAloud || preferences.advances, panel == nil, layer != .original, isShown, status != .capturing, status != .thinking || layer == .theme else { return }
        let text = spoken
        let said = preferences.readsAloud && voice.say(text) { [weak self] in self?.goOn(after: .seconds(1)) }
        if !said { goOn(after: .milliseconds(2_200 + 330 * text.split(separator: " ").count)) }
    }

    private func goOn(after pause: Duration) {
        guard preferences.advances, !isAtEnd else { return }
        advance = Task { [weak self] in
            try? await Task.sleep(for: pause)
            guard !Task.isCancelled, let self, self.panel == nil, self.isShown else { return }
            self.next()
        }
    }

    // MARK: What plays by itself

    /// VoiceOver has its own pace: then everything is there at once.
    var form: PresentationPreferences.Form {
        if isSpread { return preferences.form == .still || NSWorkspace.shared.isVoiceOverEnabled ? .still : .builds }
        return preferences.form != .windows && NSWorkspace.shared.isVoiceOverEnabled ? .still : preferences.form
    }
    var ideas: [PresentationIdea] { PresentationIdea.list(from: deck) }
    /// The screen belongs to the presentation that plays by itself, also while it waits for the answer.
    var isShowing: Bool { preferences.form != .folha && form != .windows && layer == .essence && !isAtEnd && status != .empty }
    var isStarted: Bool { showStep != nil }
    /// It goes on without the reader now, or will after a pause.
    var isPlaying: Bool { isShowing && showStep.map { $0 <= ideas.count } == true }
    /// Three subjects are enough to begin. A picture that is the subject itself comes first, and that is known only at the end.
    private var canPlay: Bool {
        guard !deck.themes.isEmpty else { return false }
        return status != .thinking || deck.image?.comesFirst != true && deck.themes.count { $0.id != PresentationDeck.pictureID } >= PresentationIdea.most
    }

    var show: PresentationShow? {
        guard isShowing else { return nil }
        if isSpread { return PresentationShow(form: .farol, isAlone: true) }
        guard let step = showStep else { return PresentationShow(form: form) }
        return PresentationShow(form: form, ideas: ideas, step: step, hasWords: !(form == .voice && isVoiced))
    }

    private func play() {
        guard canPlay, panel == nil, isShown else { return }
        let ideas = ideas, step = showStep ?? (form == .still ? ideas.count + 1 : 0)
        showStep = step
        guard step <= ideas.count else { isVoiced = false; return }
        let text = step == 0 ? essence : ideas[step - 1].text
        // Before the first idea the words are the conclusion, which is always written.
        isVoiced = (form == .voice || preferences.readsAloud) && voice.say(text) { [weak self] in self?.wait(step == 0 ? 0.6 : PresentationShow.rest) }
        if !isVoiced { wait(PresentationShow.pace(text) + (step == 0 ? 0 : PresentationShow.rest + PresentationShow.move)) }
    }

    private func wait(_ seconds: Double) { wait(.milliseconds(Int(seconds * 1_000))) }

    private func wait(_ time: Duration) {
        left = time
        began = .now
        guard !isPaused else { return }
        advance?.cancel()
        advance = Task { [weak self] in
            try? await Task.sleep(for: time)
            guard !Task.isCancelled else { return }
            self?.go(by: 1)
        }
    }

    private func go(by steps: Int) {
        showStep = min(max(0, (showStep ?? 0) + steps), ideas.count + 1)
        isPaused = false
        speak()
    }

    /// The space bar, or a click. At the end there is nothing to hold, so it goes on.
    func togglePause() {
        guard isPlaying else { return next() }
        isPaused.toggle()
        if isPaused {
            advance?.cancel()
            if let left { self.left = max(.milliseconds(400), left - began.duration(to: .now)) } else { voice.pause() }
        } else if let left { wait(left) } else if isVoiced { voice.goOn() } else { play() }
    }

    /// From the beginning, in the form that is chosen now.
    func replay() {
        showStep = nil
        isPaused = false
        showsAll = false
        closedCards = []
        if isAtEnd || layer <= .windows { isAtEnd = false; layer = .essence }
        speak()
    }

    /// The same form again is the way to see it again.
    func choose(_ form: PresentationPreferences.Form) {
        preferences.form = form
        replay()
    }

    func openIdea(_ index: Int) {
        guard isStarted, ideas.indices.contains(index) else { return }
        let idea = ideas[index]
        guard let theme = deck.themes.first(where: { $0.id == idea.subject }) else { return }
        open(theme.id, beat: idea.item.flatMap { item in beats(of: theme).firstIndex { $0.item == item } } ?? 0)
    }

    private func returnToShow(after subject: Int) {
        let index = ideas.lastIndex { $0.subject == subject } ?? 0
        layer = .essence
        isPaused = false
        showStep = min(ideas.count + 1, max(showStep ?? 0, index + 2))
        speak()
    }

    var hasMore: Bool { status != .thinking && deck.themes.count > PresentationIdea.most && !(isSpread && showsAll) }

    func showAll() {
        guard hasMore else { return }
        showsAll = true
        if isSpread { showStep = ideas.count + 1 } else { layer = .windows }
        speak()
    }

    // MARK: Each subject in its own window

    var isSpread: Bool { preferences.form != .folha && preferences.place == .spread }

    /// All the windows there will be. Only `cards` are open now. Each one shows its subject whole, in words: opening it
    /// gives the larger templates, one sentence at a time.
    var family: [PresentationScreen.Window] {
        if showsAll { return deck.themes.map { .init(theme: $0, template: .sentence, beats: [$0.whole], isPlain: true) } }
        return ideas.map { idea in
            if let theme = deck.themes.first(where: { $0.id == idea.theme.id }) { return .init(theme: theme, template: .sentence, beats: [theme.whole], isPlain: true) }
            return .init(theme: idea.theme, template: .sentence, beats: [PresentationBeat(text: idea.text, mark: idea.value, item: idea.theme.items.isEmpty ? nil : 0)], isPlain: true)
        }
    }

    /// They open one by one after the conclusion, and stay: what was read never leaves by itself.
    var cards: [PresentationCard] {
        guard isSpread, let showStep else { return [] }
        return family.prefix(showsAll ? family.count : showStep).enumerated().map { PresentationCard(window: $0.element, number: $0.offset + 1) }.filter { !closedCards.contains($0.id) }
    }

    /// The last slide, a subject and the panels need more room than the conclusion.
    var needsRoom: Bool { panel != nil || isAtEnd || layer != .essence || status == .empty }

    /// Two options with an edge that the hand moves.
    var holdsEdge: Bool { layer == .theme && theme.map { template(for: $0) == .worlds } == true }

    func closeCard(_ card: PresentationCard) { closedCards.insert(card.id) }

    /// The whole subject, with the words it came from, in the window of the conclusion.
    func openCard(_ card: PresentationCard) {
        if let theme = deck.themes.first(where: { $0.id == card.id }) {
            open(theme.id)
        } else if let index = ideas.firstIndex(where: { $0.theme.id == card.id }) { openIdea(index) }
    }

    /// The windows inside the full screen have no meaning when each subject has its own.
    func placeChanged() {
        if isSpread, layer == .windows { layer = .essence; showsAll = false }
        if layer == .essence, !isAtEnd { speak() }
    }

    /// The keyboard of the stage. Nil lets the key reach the control that has the focus.
    static func key(code: UInt16, characters: String, modifiers: NSEvent.ModifierFlags,
                    layer: PresentationLayer = .essence, usesFocus: Bool = false, isPlaying: Bool = false) -> Key? {
        let held = modifiers.intersection([.command, .option, .control])
        if held == .command {
            return switch characters {
            case "+", "=": .larger
            case "-": .smaller
            case "0": .normalSize
            case ",": .settings
            case "c": .copy
            case "\r", "\u{3}": .write
            default: nil
            }
        }
        guard held.isEmpty else { return nil }
        switch code {
        case 53: return .close
        // There is nothing under the original words, so there the arrows read on.
        case 126: return layer == .original ? .scroll(-1, page: false) : .shallower
        case 125: return layer == .original ? .scroll(1, page: false) : .deeper
        case 116: return .scroll(-1, page: true)
        case 121: return .scroll(1, page: true)
        case 51, 123: return .back
        case 124: return .next
        case 49, 36, 76: return usesFocus ? nil : isPlaying ? .pause : .next
        default: return Int(characters).flatMap { (1...9).contains($0) ? .pick($0) : nil }
        }
    }

    // MARK: What is drawn

    var essence: String {
        if !deck.essence.isEmpty { return deck.essence }
        return switch status {
        case .capturing: L("Olhando para você…")
        case .thinking: L("Lendo para você…")
        case .empty: L("Nada para mostrar ainda")
        case .ready, .local: deck.themes.first?.title ?? L("Não achei um assunto neste texto")
        }
    }

    private var cut: String { source?.wasTruncated == true ? L(" O texto é muito longo: li só a primeira parte.") : "" }

    /// What the reader must know about the page itself. Empty when all is well.
    var note: String {
        if case .local(let reason) = status {
            if deck.themes.isEmpty { return reason }
            return L("\(reason) Esta é a divisão do próprio texto, sem interpretação.") + cut
        }
        return cut.trimmingCharacters(in: .whitespaces)
    }

    var under: String {
        let count = source?.lines.count ?? 0
        let what = [count == 0 ? nil : count == 1 ? L("1 linha") : L("\(count) linhas"), source?.image == nil ? nil : L("1 imagem")].compactMap { $0 }.joined(separator: L(" e "))
        switch status {
        case .capturing: return ""
        case .thinking:
            if !partStatus.isEmpty { return L("Prévia · ") + partStatus }
            return L("\(what) de \(source?.name ?? "").  ") + (isOnline ? L("Online, com o Claude.") : L("Você não precisa ler nada agora."))
        case .empty: return emptyReason
        case .ready: return L("\(what) em \(deck.themes.count == 1 ? L("1 assunto") : L("\(deck.themes.count) assuntos")).") + cut
        case .local: return note
        }
    }

    /// Up to 34 bars for the whole source, each with the subject that uses most of its lines.
    private var bars: [PresentationScreen.Bar] {
        guard let lines = source?.lines, !lines.isEmpty else { return [] }
        let groups = min(34, lines.count), longest = CGFloat(max(40, min(140, lines.map(\.count).max() ?? 40)))
        var owner: [Int: Int] = [:]
        for theme in deck.themes { for line in theme.lines where owner[line] == nil { owner[line] = theme.id } }
        return (0..<groups).map { group in
            let range = (group * lines.count / groups)..<((group + 1) * lines.count / groups)
            let length = range.map { CGFloat(min(140, lines[$0].count)) }.reduce(0, +) / CGFloat(range.count)
            return .init(length: max(0.1, length / longest), window: range.lazy.compactMap { owner[$0 + 1] }.first)
        }
    }

    func screen(others: [CGRect]) -> PresentationScreen {
        let show = show
        return PresentationScreen(
            layer: layer, isAtEnd: isAtEnd, hasBar: true, essence: isAtEnd ? "" : essence, essenceMark: PresentationTheme.mark(in: deck.essence, among: []), under: isAtEnd ? "" : show.map { !$0.ideas.isEmpty } == true ? note : under,
            windows: deck.themes.map { theme in
                let template = template(for: theme)
                return .init(theme: theme, template: template, beats: theme.beats(template))
            },
            selected: layer >= .theme ? selected : nil, beat: beat, seen: seen, bars: isAtEnd || show?.isAlone == true && !deck.essence.isEmpty ? [] : bars, picture: look, isThinking: status == .thinking, others: others, show: show)
    }
}
