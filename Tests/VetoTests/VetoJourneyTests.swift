import AppKit
import SwiftUI
import Testing
@testable import MiniBoxCore
@testable import MiniBoxPresentation

/// The way of a reading, from the shortcut to the reply that is used, with made-up texts.
@MainActor struct VetoJourneyTests {
    nonisolated static let incident = """
    {"essencia":"A correção está pronta, mas a produção ainda falha.",
    "pontos":["96 clientes: cobrados sem receber o pedido.","30 pedidos por hora: ainda falham agora.","$18.220: valor dos 143 pedidos perdidos hoje."],
    "voce":"Decida: publicar a correção agora ou revisar antes.",
    "resposta":{"para":"IA","caminhos":[{"nome":"Publicar agora","quando":"se a revisão pode esperar","texto":"Pode juntar o PR #482 e publicar agora. Depois, me mande a lista dos 96 clientes para devolver o dinheiro."},{"nome":"Revisar antes","quando":"se prefere conferir","texto":"Espere. Vou revisar o PR #482 antes de publicar. Deixe pronta a lista dos 96 clientes cobrados."}]},
    "temas":[{"titulo":"Publique a correção","frase":"O PR #482 passou nos testes e não foi publicado.","natureza":"decisao","itens":[{"forma":"lista","rotulo":"PR #482","fala":"CI verde, sem publicar.","linha":4}],"linhas":[4]},
    {"titulo":"Devolva o dinheiro de 96 clientes","frase":"Foram cobrados e não têm pedido.","natureza":"tarefa","linhas":[3,5]},
    {"titulo":"O token vence em 1 hora","frase":"O sistema guardava o token por 24 horas.","natureza":"causa","linhas":[2]}]}
    """

    nonisolated static let long = (1...60).map { "Item \($0). A equipe revisou o contrato da loja \($0) e achou uma multa de R$ \($0 * 130) por atraso de entrega, que vale até o dia \($0 % 28 + 1) de janeiro." }.joined(separator: "\n")

    private struct Scene { var name: String, source: PresentationSource?, style = ReadingStyle.standard, ready: @MainActor (PresentationStageModel) async -> Void = { _ in } }

    static func preferences(_ defaults: UserDefaults, _ style: ReadingStyle = .standard) -> PresentationPreferences {
        let preferences = PresentationPreferences(defaults: defaults)
        preferences.form = .folha
        preferences.motion = .still
        preferences.defaultStyle = style
        return preferences
    }

    static func scratch() -> (UserDefaults, String) { let name = UUID().uuidString; return (UserDefaults(suiteName: name)!, name) }

    /// `raw` nil never answers. `partial` is sent first.
    static func model(_ defaults: UserDefaults, raw: String?, partial: String? = nil, error: MiniBoxAIRunnerError? = nil, style: ReadingStyle = .standard) -> PresentationStageModel {
        PresentationStageModel(planner: PresentationPlanner { _, _, _, send in
            if let partial { send(partial) }
            if let error { throw error }
            guard let raw else { try await Task.sleep(for: .seconds(600)); return "" }
            return raw
        }, preferences: preferences(defaults, style))
    }

    static func press(_ model: PresentationStageModel, _ code: UInt16, _ text: String = "", _ held: NSEvent.ModifierFlags = []) -> Bool {
        model.takeReadingKey(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: held, timestamp: 0, windowNumber: 0, context: nil,
                                              characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!)
    }

    static func whole(_ model: PresentationStageModel) async {
        await model.work?.value
        for _ in 0..<50 { await Task.yield() }
    }

    /// Pictures only when a folder is named: VETO_FOTOS=/folder swift test --filter VetoJourneyTests
    @Test(.enabled(if: ProcessInfo.processInfo.environment["VETO_FOTOS"] != nil)) func pictures() async throws {
        let (defaults, name) = Self.scratch()
        defer { defaults.removePersistentDomain(forName: name) }
        let window = PresentationSource(kind: .screen, name: "Claude", text: VetoSampleTexts.incident)
        let copied = PresentationSource(kind: .clipboard, name: "Texto copiado", text: VetoSampleTexts.incident)
        let text = PresentationSource(kind: .clipboard, name: "Texto copiado", text: Self.long)
        let screen = CGSize(width: 1512, height: 948)
        func shoot(_ name: String, _ model: PresentationStageModel, time: TimeInterval = 4, sizes: [(String, CGSize)]? = nil, scale: CGFloat = 1, dark: Bool = true) throws {
            let small = model.compactReading || model.thing != nil
            let area = small ? PresentationStageController.summarySize(on: screen, text: scale) : screen
            for (tag, size) in sizes ?? [("", area)] {
                let shot = VetoTestWindow(VetoReadSheet(model: model), screen: screen, form: small ? .pequena : .cheia, scale: scale, dark: dark, size: size, singleColumn: !small, wait: .at(time))
                defer { shot.window.contentView = nil }
                RunLoop.main.run(until: Date().addingTimeInterval(0.15))
                try shot.photo(name + tag)
            }
        }
        let sizes = [("", screen), ("-estreita", CGSize(width: 760, height: 900)), ("-baixa", CGSize(width: 1200, height: 560))]

        for (tag, source) in [("tela", window), ("copia", copied)] {
            let waiting = Self.model(defaults, raw: nil)
            waiting.onStepAside = {}
            waiting.present(source)
            try shoot("02-lendo-" + tag, waiting)
            waiting.stop()

            let done = Self.model(defaults, raw: Self.incident)
            done.target = "T3 Code"
            done.present(source)
            await Self.whole(done)
            try shoot("04-pronta-" + tag, done, sizes: tag == "tela" ? sizes : nil)
            try shoot("04-pronta-grande-" + tag, done, scale: 1.44)
            try shoot("04-pronta-clara-" + tag, done, dark: false)
            done.openAsking()
            try shoot("07-perguntar-" + tag, done)
            done.asking.close()
            done.openDecisions()
            try shoot("08-responder-" + tag, done)

            let broken = Self.model(defaults, raw: nil, error: .serverUnreachable("local"))
            broken.present(source)
            await Self.whole(broken)
            try shoot("05-erro-" + tag, broken, sizes: tag == "tela" ? sizes : nil)
            try shoot("05-erro-grande-" + tag, broken, scale: 1.44)
        }
        let news = VetoNewsCard(news: .init(title: "A correção está pronta, mas a produção ainda falha.", line: "Decida: publicar a correção agora ou revisar antes.", isDone: true), open: {}, close: {})
        for (tag, scale, dark) in [("", CGFloat(1), true), ("-clara-grande", 1.44, false)] {
            let shot = VetoTestWindow(news, screen: screen, form: .pequena, scale: scale, dark: dark, size: CGSize(width: 640 * scale, height: 130 * scale))
            defer { shot.window.contentView = nil }
            try shot.photo("10-aviso" + tag)
        }
        let quick = Self.model(defaults, raw: Self.incident)
        quick.present(copied)
        await Self.whole(quick)
        quick.onCopy = { _ in }
        quick.take(quick.coreText, "Resumo copiado")
        try shoot("11-copiado", quick)
        quick.openLonger()
        try shoot("12-ver-mais", quick)
        quick.stop()

        let capture = Self.model(defaults, raw: nil)
        capture.beginCapture()
        try shoot("01-captura", capture)

        let half = Self.model(defaults, raw: nil, partial: String(Self.incident.prefix(260)))
        half.present(window)
        for _ in 0..<2000 where half.deck.essence.isEmpty { await Task.yield() }
        try shoot("03-parcial", half)
        half.stop()

        let access = Self.model(defaults, raw: nil)
        access.showEmpty(PresentationSource.missing(.screen, canSeeScreen: false))
        try shoot("06-sem-permissao", access)
        let empty = Self.model(defaults, raw: nil)
        empty.showEmpty(PresentationSource.missing(.clipboard))
        try shoot("06-vazio-copia", empty, sizes: sizes)
        empty.showEmpty(PresentationSource.missing(.screen))
        try shoot("06-vazio-tela", empty)

        for (tag, words) in [("senha", "xK9mPq2LvT8nRw4Z"), ("link", "https://github.com/exemplo/loja/pull/482")] {
            guard let thing = CopiedThing.of(words) else { continue }
            empty.show(thing)
            try shoot("06-" + tag, empty)
        }

        let big = Self.model(defaults, raw: nil)
        big.present(text)
        for _ in 0..<2000 where big.partStatus.isEmpty { await Task.yield() }
        try shoot("09-longo", big)
        big.stop()
    }

    /// Sends each answer when the test says so.
    @MainActor private final class Gate {
        private var open: [CheckedContinuation<Void, Never>] = [], free = 0
        func wait() async { if free > 0 { free -= 1 } else { await withCheckedContinuation { open.append($0) } } }
        var isWaited: Bool { !open.isEmpty }
        func pass() { if open.isEmpty { free += 1 } else { open.removeFirst().resume() } }
    }

    private static func until(_ done: () -> Bool) async { for _ in 0..<5_000 where !done() { await Task.yield() } }

    private static let source = PresentationSource(kind: .clipboard, name: "Texto copiado", text: VetoSampleTexts.incident)

    // MARK: Copying

    @Test func aCopySaysThatItHappened() async {
        let (defaults, name) = Self.scratch()
        defer { defaults.removePersistentDomain(forName: name) }
        let model = Self.model(defaults, raw: Self.incident)
        var copied: [String] = []
        model.onCopy = { copied.append($0) }
        model.take("", "Resumo copiado")
        #expect(copied.isEmpty && model.copiedNote.isEmpty, "An empty copy would erase the clipboard")
        model.present(Self.source)
        await Self.whole(model)
        // ⌘C on the summary takes what is on the page, with what is asked from the reader.
        #expect(Self.press(model, 8, "c", .command) && copied == [model.coreText] && model.copiedNote == "Resumo copiado")
        model.readLayer = .original
        #expect(Self.press(model, 8, "c", .command) && copied.last == model.readingText && model.copiedNote == "Original copiado")
        model.readLayer = .proof
        model.openDecisions()
        #expect(Self.press(model, 8, "c", .command) && model.copiedNote == "Resposta copiada")
    }

    // MARK: Not waiting in front of the page

    @Test func theReaderCanLeaveWhileItReads() async {
        let (defaults, name) = Self.scratch()
        defer { defaults.removePersistentDomain(forName: name) }
        let gate = Gate()
        let model = PresentationStageModel(planner: PresentationPlanner { _, _, _, _ in await gate.wait(); return Self.incident }, preferences: Self.preferences(defaults))
        let stage = PresentationStageController(model: model)
        var closed = false, news: [PresentationStageModel.AsideNews] = []
        model.onClose = { closed = true }
        model.onStepAside = { stage.goAside() }
        stage.isInCall = { false }
        stage.onAsideNews = { item, _ in news.append(item) }
        model.beginCapture()
        #expect(model.waitTitle == "Parar", "There is no text yet, so nothing can go on without the page")
        model.present(Self.source)
        #expect(model.waitTitle == "Avisar quando terminar")
        #expect(Self.press(model, 36, "\r") && model.isAside && !closed && model.status == .thinking)
        // The same text asked for again is the same reading, and another text is not.
        #expect(model.isReading(Self.source) && !model.isReading(PresentationSource(kind: .clipboard, name: "", text: "Outro texto")))
        gate.pass()
        await Self.whole(model)
        await Self.until { !news.isEmpty }
        // It says the conclusion and what is asked, once.
        #expect(news == [.init(title: "A correção está pronta, mas a produção ainda falha.", line: "Decida: publicar a correção agora ou revisar antes.", isDone: true)])
        model.refusesReply.toggle()
        for _ in 0..<50 { await Task.yield() }
        #expect(news.count == 1)
        stage.close()
        #expect(!model.isAside && model.source == nil)
    }

    @Test func aReadingThatFailsOutOfSightAlsoSaysIt() async {
        let (defaults, name) = Self.scratch()
        defer { defaults.removePersistentDomain(forName: name) }
        let model = Self.model(defaults, raw: nil, error: .serverUnreachable("local"))
        let stage = PresentationStageController(model: model)
        var news: [PresentationStageModel.AsideNews] = []
        stage.onAsideNews = { item, _ in news.append(item) }
        stage.isInCall = { false }
        model.present(Self.source)
        stage.goAside()
        await Self.whole(model)
        await Self.until { !news.isEmpty }
        #expect(news.count == 1 && news[0].isDone == false && news[0].line == model.readingError)
        stage.close()
    }

    /// The person asked to be told, and then read something else. The first one is not lost, and its card opens it and not the second.
    @Test func anotherReadingDoesNotBreakThePromise() async throws {
        let (defaults, name) = Self.scratch(), folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { defaults.removePersistentDomain(forName: name); try? FileManager.default.removeItem(at: folder) }
        let gate = Gate(), history = PresentationHistory(folder: folder, defaults: defaults)
        let model = PresentationStageModel(planner: PresentationPlanner { _, user, _, _ in
            if user.contains("Outro texto") { return Self.incident.replacingOccurrences(of: "A correção está pronta", with: "O outro está lido") }
            await gate.wait()
            return Self.incident
        }, preferences: Self.preferences(defaults), history: history)
        let stage = PresentationStageController(model: model)
        var news: [PresentationStageModel.AsideNews] = [], open: [@MainActor () -> Void] = [], opened: [PresentationRecord] = []
        stage.isInCall = { false }
        stage.onAsideNews = { news.append($0); open.append($1) }
        stage.onOpenPromised = { opened.append($0) }
        model.present(Self.source)
        let first = model.readingID
        stage.goAside()
        await Self.until { gate.isWaited }
        // What a second shortcut does.
        model.beginCapture()
        model.isAside = false
        model.present(PresentationSource(kind: .clipboard, name: "Outro", text: "Outro texto, com a sua conclusão.\nE uma linha a mais."))
        await Self.whole(model)
        #expect(model.readingTitle.hasPrefix("O outro está lido") && news.isEmpty)
        gate.pass()
        await Self.until { !news.isEmpty }
        #expect(news.map(\.title) == ["A correção está pronta, mas a produção ainda falha."] && model.readingTitle.hasPrefix("O outro está lido"))
        let press = try #require(open.first)
        press()
        let record = try #require(opened.first)
        #expect(record.id.uuidString == first && record.deck?.themes.count == 3 && history.open(record.id)?.deck?.themes.count == 3)
        // Parar is not a promise: nothing is told after it.
        model.present(PresentationSource(kind: .clipboard, name: "", text: "Um terceiro texto para ler.\nCom duas linhas."))
        stage.goAside()
        await Self.until { gate.isWaited }
        stage.close()
        gate.pass()
        for _ in 0..<200 { await Task.yield() }
        #expect(news.count == 1)
    }

    /// The same text asked for again, after a capture that took the page away: one reading, and no card over its own page.
    @Test func theSameTextIsNotToldTwice() async {
        let (defaults, name) = Self.scratch()
        defer { defaults.removePersistentDomain(forName: name) }
        let gate = Gate()
        let model = PresentationStageModel(planner: PresentationPlanner { _, _, _, _ in await gate.wait(); return Self.incident }, preferences: Self.preferences(defaults))
        let stage = PresentationStageController(model: model)
        var news = 0
        stage.isInCall = { false }
        stage.onAsideNews = { _, _ in news += 1 }
        model.present(Self.source)
        stage.goAside()
        await Self.until { gate.isWaited }
        model.beginCapture()
        model.isAside = false
        model.present(Self.source)
        gate.pass()
        gate.pass()
        await Self.whole(model)
        for _ in 0..<200 { await Task.yield() }
        #expect(model.status == .ready && news == 0)
    }

    @Test func theCardIsWholeOnEveryDisplay() {
        for area in ThreeScreenDesk.screens {
            for size in [CGSize(width: 640, height: 104), CGSize(width: 1210, height: 220)] {
                for atTop in [false, true] { #expect(area.contains(VetoNewsWindow.frame(size, in: area, atTop: atTop))) }
            }
        }
        let area = ThreeScreenDesk.notebook
        #expect(VetoNewsWindow.frame(CGSize(width: 640, height: 104), in: area, atTop: false) == CGRect(x: 436, y: 40, width: 640, height: 104))
        #expect(VetoNewsWindow.frame(CGSize(width: 640, height: 104), in: area, atTop: true).maxY == area.maxY - 40)
    }

    /// The card has the words of the text, and the display may be shared.
    @Test func noCardInACall() async {
        let (defaults, name) = Self.scratch()
        defer { defaults.removePersistentDomain(forName: name) }
        let model = Self.model(defaults, raw: Self.incident), stage = PresentationStageController(model: model)
        var news = 0
        stage.isInCall = { true }
        stage.onAsideNews = { _, _ in news += 1 }
        model.present(Self.source)
        stage.goAside()
        await Self.whole(model)
        for _ in 0..<200 { await Task.yield() }
        // The dot follows these: a live reading that is ready.
        #expect(news == 0 && model.isAside && model.readingIsShown && model.status == .ready)
        stage.close()
    }

    @Test func oneLineThatNobodyUnderstandsIsAnEndToo() async {
        let (defaults, name) = Self.scratch()
        defer { defaults.removePersistentDomain(forName: name) }
        let model = Self.model(defaults, raw: nil, error: .emptyResponse), stage = PresentationStageController(model: model)
        var news: [PresentationStageModel.AsideNews] = []
        stage.isInCall = { false }
        stage.onAsideNews = { item, _ in news.append(item) }
        model.present(PresentationSource(kind: .clipboard, name: "Texto copiado", text: "ok vamos assim então"))
        stage.goAside()
        await Self.whole(model)
        await Self.until { !news.isEmpty }
        #expect(news == [.init(problem: "Não consegui interpretar este trecho.")])
        stage.close()
    }

    /// A text that asks for no answer: the summary is whole before the end, and the button does what it says.
    @Test func theButtonThatWaitsNeverOpensTheQuestions() async {
        let (defaults, name) = Self.scratch()
        defer { defaults.removePersistentDomain(forName: name) }
        let gate = Gate(), start = #"{"essencia":"A loja abriu.","pontos":["96 clientes: vieram hoje."],"resposta":{},"temas":["#
        let model = PresentationStageModel(planner: PresentationPlanner { _, _, _, send in send(start); await gate.wait(); return Self.incident }, preferences: Self.preferences(defaults))
        var left = 0
        model.onStepAside = { left += 1 }
        model.present(PresentationSource(kind: .clipboard, name: "", text: "A loja abriu e 96 clientes vieram hoje.\nFoi um dia bom."))
        await Self.until { model.isCoreWhole }
        #expect(model.isCoreWhole && !model.showsReply && model.status == .thinking && model.compactReading)
        #expect(model.waitTitle == "Avisar quando terminar" && Self.press(model, 36, "\r") && left == 1 && !model.asking.isOpen)
        gate.pass()
        await Self.whole(model)
    }

    // MARK: The text without the signs of Markdown

    @Test func theWaitShowsTheTextClean() {
        let lines = ["## Situação", "**Impacto:** `R$ 480` perdidos em **12 de maio**, em `token_cache.ts`.", "---", "- Veja o [painel](https://exemplo.com/a) em 3 dias", "| Loja | Valor |", "|---|---|", "2 * 3 é conta, e snake_case é nome."]
        let clean = lines.compactMap(VetoProof.shown)
        #expect(clean == ["Situação", "Impacto: R$ 480 perdidos em 12 de maio, em token_cache.ts.", "• Veja o painel em 3 dias", "Loja  ·  Valor", "2 * 3 é conta, e snake_case é nome."])
        #expect(VetoReadingScript(clean, columns: 200).facts.map(\.value) == ["R$ 480", "12 de maio", "3 dias"])
        #expect(VetoCoreView.marked(clean[1]).runs.count { $0.inlinePresentationIntent == .stronglyEmphasized } == 2)
    }

    @Test func theListOfTheErrorPageIsCleanAndStillPointsAtTheOriginal() {
        let source = PresentationSource(kind: .screen, name: "Claude", text: """
        Resumo da investigação de hoje.
        **Impacto:** foram `143` pedidos, no valor de **R$ 18.220**.
        Nada mais mudou.
        ---
        **Correção:** mudei o `token_cache.ts` e abri o PR #482.
        - **Publicar** a correção
        - Devolver o dinheiro
        """)
        let deck = PresentationDeck.local(from: source)
        let words = deck.themes.flatMap { [$0.title, $0.line] + $0.items.flatMap { [$0.label, $0.value] } }
        #expect(!words.contains { $0.contains("*") || $0.contains("`") || $0.hasPrefix("- ") || $0 == "---" })
        #expect(words.contains { $0.contains("token_cache.ts") })
        // The numbers of the lines are the ones of the original, so its words are still found and marked.
        #expect(deck.themes.last?.lines == [5, 6, 7])
        let proof = VetoProof(source, deck.themes)
        #expect(proof.themes.allSatisfy { $0.kind == .words } && proof.themes.last?.marks[5]?.isEmpty == false)
    }

    // MARK: When it cannot read

    @Test func onePressAsksTheOtherReader() async {
        let (defaults, name) = Self.scratch()
        defer { defaults.removePersistentDomain(forName: name) }
        let model = PresentationStageModel(planner: PresentationPlanner { _, _, _, _ in throw MiniBoxAIRunnerError.serverUnreachable("local") },
                                           online: { _ in var planner = PresentationPlanner { _, _, _, _ in Self.incident }; planner.isOnline = true; return planner },
                                           preferences: Self.preferences(defaults))
        model.present(Self.source)
        await Self.whole(model)
        #expect(model.readingError != nil && !model.isOnline && model.otherReader.titles == ["Ler com o Claude"])
        model.otherReader.perform()
        #expect(model.isOnline && model.readingOrigin.hasSuffix("Online, com o Claude"))
        await Self.whole(model)
        #expect(model.status == .ready && model.hasCore && model.otherReader.titles == ["Ler com as suas IAs"])
        // A text with a key never goes out, also from here.
        model.isOnline = false
        model.present(.init(kind: .clipboard, name: "", text: "A chave do serviço é password=abc12345XYZ e vale até sexta."))
        await Self.whole(model)
        model.retry(online: true)
        #expect(model.status == .local(PresentationOnline.secret))
    }

    @Test func aTextThatNobodyReadStillSaysItsFacts() {
        let lines = ["# Situação", "**Custo:** foram `R$ 480` em 12 de maio. Ninguém respondeu.", "- O prazo é 3 dias. São R$ 480 de novo.", "Falta 1 hora."]
        #expect(VetoReadingScript.sentences(lines, limit: 4) == ["Custo: foram R$ 480 em 12 de maio.", "O prazo é 3 dias.", "Falta 1 hora."])
        #expect(VetoReadingScript.sentences(lines, limit: 1).count == 1 && VetoReadingScript.sentences(["Sem número."], limit: 4).isEmpty)
    }

    @Test func aMissingPermissionHasItsButton() {
        let (defaults, name) = Self.scratch()
        defer { defaults.removePersistentDomain(forName: name) }
        let model = Self.model(defaults, raw: nil)
        var opened: [URL] = [], asked: [PresentationSource.Kind] = []
        model.onOpen = { opened = $0 }
        model.onSource = { asked.append($0) }
        model.showEmpty(PresentationSource.missing(.screen, canSeeScreen: false))
        #expect(model.lacksAccess && Self.press(model, 36, "\r") && opened.first?.absoluteString.hasSuffix("Privacy_ScreenCapture") == true && asked.isEmpty)
        model.showEmpty(PresentationSource.missing(.clipboard))
        #expect(!model.lacksAccess && Self.press(model, 36, "\r") && asked == [.screen])
    }

    // MARK: From the summary to the rest

    /// What the summary found is on the page at once. The longer reading takes its place whole, and never under an open subject.
    @Test func theRestOpensWithoutAWait() async {
        let (defaults, name) = Self.scratch()
        defer { defaults.removePersistentDomain(forName: name) }
        let gate = Gate(), longer = Self.incident.replacingOccurrences(of: "Publique a correção", with: "Publique hoje a correção")
        let model = PresentationStageModel(planner: PresentationPlanner { system, _, _, send in
            if system.contains("primeira leitura") { return Self.incident }
            send(String(longer.prefix(300)))
            await gate.wait()
            return longer
        }, preferences: Self.preferences(defaults))
        model.present(Self.source)
        await Self.whole(model)
        #expect(model.compactReading && model.status == .ready)
        model.openLonger()
        #expect(!model.compactReading && model.showsDetails && model.isGrowing && model.readingCount == 3 && !model.isWaiting)
        #expect(model.reply != nil && !model.isWriting, "The reply does not go away and come back")
        for _ in 0..<50 { await Task.yield() }
        #expect(model.deck.themes[0].title == "Publique a correção", "Half of an answer does not shake the list")
        model.markReading(0)
        gate.pass()
        await model.work?.value
        #expect(model.status == .ready && !model.isGrowing && model.currentTopic?.title == "Publique a correção")
        model.leaveReading()
        #expect(model.deck.themes[0].title == "Publique hoje a correção")
        model.leaveReading()
        model.leaveReading()
        #expect(model.compactReading && model.deck.themes[0].title == "Publique a correção")
    }

    @Test func theSummaryStaysWhenTheRestDoesNotCome() async {
        let (defaults, name) = Self.scratch()
        defer { defaults.removePersistentDomain(forName: name) }
        let model = PresentationStageModel(planner: PresentationPlanner { system, _, _, _ in
            if system.contains("primeira leitura") { return Self.incident }
            throw MiniBoxAIRunnerError.serverUnreachable("local")
        }, preferences: Self.preferences(defaults))
        model.present(Self.source)
        await Self.whole(model)
        model.openLonger()
        await Self.whole(model)
        #expect(model.readingError != nil && model.hasPartialReading && model.readingCount == 3 && !model.isGrowing)
        #expect(model.reply != nil && !model.isWriting, "The reply was already on the page, and is still good")
    }

    /// The summary asked for no answer, and the longer reading found one while a subject was open.
    @Test func theReplyOfTheLongerReadingIsNotLost() async {
        let (defaults, name) = Self.scratch()
        defer { defaults.removePersistentDomain(forName: name) }
        let gate = Gate(), short = Self.incident.replacing(/"resposta":\{.*\]\},/, with: "")
        let model = PresentationStageModel(planner: PresentationPlanner { system, _, _, _ in
            if system.contains("primeira leitura") { return short }
            await gate.wait()
            return Self.incident
        }, preferences: Self.preferences(defaults))
        model.present(Self.source)
        await Self.whole(model)
        #expect(model.compactReading && model.reply == nil)
        model.openLonger()
        model.markReading(0)
        gate.pass()
        await Self.whole(model)
        model.leaveReading()
        #expect(model.status == .ready && model.reply != nil)
    }
}
