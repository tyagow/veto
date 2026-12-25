import Foundation
import os
import SwiftUI
import Testing
@testable import MiniBoxCore
@testable import MiniBoxRefine

/// A project on disk and an AI that answers what the test says.
private final class Bench: @unchecked Sendable {
    let home = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appending(path: "refinar-\(UUID().uuidString)")
    let asked = OSAllocatedUnfairLock(initialState: [String]())
    let answers: OSAllocatedUnfairLock<[String]>
    var found = #"{"fatos":[{"fato":"O botão de salvar já existe em Editor.swift","arquivo":"Editor.swift","trecho":"Button(\"Salvar\", action: save)"},{"fato":"O prazo é 12 dias","arquivo":"Editor.swift","trecho":"isto não está no arquivo"}],"faltou":["a cor do botão"]}"#
    var searches = 0

    init(_ answers: [String]) throws {
        self.answers = OSAllocatedUnfairLock(initialState: answers)
        try FileManager.default.createDirectory(at: home.appending(path: "loja/.git"), withIntermediateDirectories: true)
        try Data("struct Editor {\n  Button(\"Salvar\", action: save)\n}\n".utf8).write(to: file)
    }

    deinit { try? FileManager.default.removeItem(at: home) }

    var file: URL { home.appending(path: "loja/Editor.swift") }
    var window: MiniBoxWindowSeen { MiniBoxWindowSeen(app: "Xcode", pid: 7, title: "Editor.swift", document: file) }

    var engine: RefineContextEngine {
        RefineContextEngine(finder: MiniBoxPlaceFinder(database: home.appending(path: "nada"), home: home), complete: { [self] _, user, _, onPartial in
            asked.withLock { $0.append(user) }
            let answer = answers.withLock { $0.count > 1 ? $0.removeFirst() : $0.first ?? "" }
            onPartial?(answer)
            return answer
        }, search: { [self] _, _, _, step in searches += 1; step("Lendo Editor.swift"); return found }, engineLabel: "teste")
    }
}

@Suite("Refinar com contexto")
struct RefineContextTests {
    @Test("the amount and its unit must agree with the source in both the fact and the draft")
    func factUnits() {
        let monthly = "A economia é de R$ 7.440 por mês."
        let yearly = "A economia é de R$ 7.440 por ano."
        let amount = "A economia é de R$ 7.440."
        func proved(_ text: String, by source: String) -> Bool {
            MiniBoxFacts.prove((text, "janela", source), texts: ["janela": source], folder: nil, allows: { _ in false }) != nil
        }
        #expect(!proved(yearly, by: monthly))
        #expect(proved(monthly, by: monthly))
        let both = ["janela": monthly + " Outro plano custa R$ 7.440 por ano."]
        #expect(MiniBoxFacts.prove((yearly, "janela", monthly), texts: both, folder: nil, allows: { _ in false }) == nil)
        #expect(proved(yearly, by: amount))
        #expect(proved(amount, by: amount))
        #expect(MiniBoxFacts.unproven(in: yearly, sources: monthly) == ["7.440"])
        #expect(MiniBoxFacts.unproven(in: monthly, sources: monthly).isEmpty)
        #expect(MiniBoxFacts.unproven(in: yearly, sources: amount).isEmpty)
        #expect(MiniBoxFacts.unproven(in: "12 horas e 3 dias", sources: "12 dias e 3 horas") == ["12", "3"])
        #expect(!proved("2,3% por ano", by: "Taxa de 2,3% por dia."))
        #expect(!proved("Durou 47 horas", by: "Durou 47 minutos."))
    }

    @Test("ordinal spellings of the same number agree, but different ordinals do not")
    func factOrdinals() {
        #expect(MiniBoxFacts.unproven(in: "8º mês", sources: "8º mês").isEmpty)
        #expect(MiniBoxFacts.unproven(in: "8° e 8ª", sources: "oitavo").isEmpty)
        #expect(MiniBoxFacts.unproven(in: "oitavo mês", sources: "8º mês").isEmpty)
        #expect(!MiniBoxFacts.unproven(in: "8º mês", sources: "9º mês").isEmpty)
        #expect(!MiniBoxFacts.unproven(in: "oitavo mês", sources: "9º mês").isEmpty)
    }

    @Test("only facts that are in the file are used, and what was not found is said apart")
    func facts() async throws {
        let bench = try Bench(["Deixe o botão Salvar de Editor.swift mais claro."])
        let result = try await bench.engine.run(draft: "deixa o botão de salvar mais claro", window: bench.window, photo: { nil })
        #expect(result.facts.map(\.place) == ["Editor.swift:2"] && result.refused == 1)
        #expect(result.missing == ["a cor do botão"] && result.unproven.isEmpty)
        #expect(result.text == "Deixe o botão Salvar de Editor.swift mais claro.")
        #expect(bench.asked.withLock { $0 }.count == 1)
    }

    @Test("what was proved is remembered by project, checked again before use, and only the person's file has it")
    func memory() async throws {
        let bench = try Bench(["Deixe o botão Salvar de Editor.swift mais claro."]), folder = bench.home.appending(path: "loja")
        let memory = RefineMemory(file: bench.home.appending(path: "memoria/memoria.json"))
        var engine = bench.engine
        engine.memory = memory
        _ = try await engine.run(draft: "deixa o botão de salvar mais claro", window: bench.window, photo: { nil })
        _ = try await engine.run(draft: "deixa o botão de salvar mais claro", window: bench.window, photo: { nil })
        // Said two times, kept one time. The refused fact is not there.
        #expect(memory.projects().map(\.name) == ["loja"] && memory.projects().first?.facts.map(\.source) == ["Editor.swift"])
        let mode = try FileManager.default.attributesOfItem(atPath: memory.file.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
        #expect(memory.recall(for: "onde fica o botão de salvar?", in: folder) { _ in true }.map(\.place) == ["Editor.swift:2"])
        #expect(memory.recall(for: "o frete da transportadora", in: folder) { _ in true }.isEmpty)
        #expect(memory.recall(for: "onde fica o botão de salvar?", in: bench.home) { _ in true }.isEmpty, "another project")
        let known = memory.recall(for: "o botão de salvar", in: folder) { _ in true }
        #expect(RefineContextEngine.question(draft: "x", place: MiniBoxPlace(window: bench.window), screen: "", leads: "", known: known, git: "").contains("JÁ PROVADO"))
        // The file changed: the fact is gone, also from the list.
        try Data("struct Editor {}\n".utf8).write(to: bench.file)
        #expect(memory.recall(for: "onde fica o botão de salvar?", in: folder) { _ in true }.isEmpty && memory.projects().isEmpty)
    }

    @Test("what was said in a conversation or on the window is never kept, and forgetting deletes")
    func forget() throws {
        let bench = try Bench([]), memory = RefineMemory(file: bench.home.appending(path: "m/memoria.json")), folder = bench.home.appending(path: "loja")
        memory.learn([MiniBoxFact(text: "Ele prefere azul", source: "conversa", line: nil, quote: "prefiro azul", file: nil)], in: folder)
        #expect(memory.projects().isEmpty)
        let many = (0..<80).map { MiniBoxFact(text: "fato \($0)", source: "Editor.swift", line: 1, quote: "trecho número \($0)", file: bench.file) }
        memory.learn(many, in: folder)
        #expect(memory.projects().first?.facts.count == RefineMemory.maximum)
        memory.forget(try #require(memory.projects().first).id)
        #expect(memory.projects().isEmpty)
    }

    @Test("a name that is in no source is corrected once, and shown to the person if it stays")
    func unproven() async throws {
        let bench = try Bench(["Mude `SaveButton` em Tela.swift.", "Mude o botão em Tela.swift."])
        let result = try await bench.engine.run(draft: "muda o botão de salvar", window: bench.window, photo: { nil })
        #expect(result.text == "Mude o botão em Tela.swift." && result.unproven == ["Tela.swift"])
        #expect(bench.asked.withLock { $0 }.last?.contains("Tire do texto: SaveButton; Tela.swift") == true)
    }

    @Test("a text equal to the draft is sent back once, when there are facts to use")
    func echo() async throws {
        let draft = "Eu queria que o botão de salvar ficasse um pouco mais claro na tela do editor, por favor"
        let bench = try Bench([draft + ".", "Deixe o botão de salvar mais claro.\n\nHoje: ele fica em Editor.swift."])
        let result = try await bench.engine.run(draft: draft, window: bench.window, photo: { nil })
        #expect(result.text.hasSuffix("Hoje: ele fica em Editor.swift.") && result.unproven.isEmpty)
        #expect(bench.asked.withLock { $0 }.last?.contains("quase igual") == true)
        #expect(!RefineContextEngine.isEcho("Deixe o botão de salvar mais claro no editor, sem mudar o tamanho dele nem a cor do texto.", of: draft))
    }

    @Test("the conversation says what a word of the draft means")
    func said() {
        let messages = [MiniBoxPlace.Message(role: "user", text: "Vamos chamar isso de estúdio de brainstorm."), .init(role: "assistant", text: "Certo.\nO prazo é outro assunto.")]
        #expect(RefineContextEngine.said(for: "o estúdio tem que falar", in: messages) == "Pessoa: Vamos chamar isso de estúdio de brainstorm.")
        #expect(RefineContextEngine.said(for: "ok", in: messages).isEmpty)
    }

    @Test("new files of the project are searched, and a project inside it is not")
    func freshFiles() async throws {
        let bench = try Bench([]), folder = bench.home.appending(path: "loja")
        try FileManager.default.removeItem(at: folder.appending(path: ".git"))
        for place in [folder, folder.appending(path: "outro")] {
            try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
            let git = Process()
            git.executableURL = URL(filePath: "/usr/bin/git")
            git.arguments = ["init", "-q", place.path]
            // A git hook in a worktree sets GIT_DIR. With it, this command changed the real repository to `bare = true`.
            git.environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("GIT_") }
            try git.run()
            git.waitUntilExit()
        }
        try Data("let salvar = 1\n".utf8).write(to: folder.appending(path: "outro/Dentro.swift"))
        #expect(await RefineContextEngine.leads(for: "o botão salvar", in: folder) == "Editor.swift:2: Button(\"Salvar\", action: save)")
    }

    @Test("the agent must answer after the last round")
    func rounds() {
        let script = MiniBoxReadingAgent.limiter(2)
        #expect(script.contains("round > 2 ? { block: true") && script.contains("round === 2 ?"))
    }

    @Test("without a known project nothing is read, and the person is told")
    func unknown() async throws {
        let bench = try Bench(["Muda o botão."])
        let result = try await bench.engine.run(draft: "muda o botão", window: MiniBoxWindowSeen(app: "Notas", title: "Sem nome"), photo: { nil })
        #expect(bench.searches == 0 && result.facts.isEmpty)
        #expect(result.missing == ["Não descobri o projeto desta janela, então não li nenhum arquivo."])
    }
}

@MainActor
@Suite("Refinar: painel com contexto")
struct RefineDeepPanelTests {
    private func make(_ bench: Bench) -> RefinePanelController {
        let controller = RefinePanelController(store: RefineStore(defaults: UserDefaults(suiteName: "refinar-\(UUID().uuidString)")!), makeDeep: { _ in bench.engine })
        controller.state.prepare(with: MiniBoxCapturedSelection(text: "deixa o botão de salvar mais claro", source: .selection, sourceAppName: "Xcode", sourceAppPID: 7, canPasteBack: true), defaultEngine: nil)
        controller.state.window = bench.window
        controller.state.stage = .result
        controller.state.outputText = "Deixe o botão mais claro."
        return controller
    }

    private func end(_ run: RefineDeepRun) async throws {
        for _ in 0..<400 where run.status == .working { try await Task.sleep(for: .milliseconds(5)) }
    }

    @Test("the light text stays as it was, and only the version on the screen is delivered")
    func twoVersions() async throws {
        let bench = try Bench(["Deixe o botão Salvar de Editor.swift mais claro."]), controller = make(bench)
        controller.showTab(deep: true)
        let run = try #require(controller.state.deep)
        #expect(run.status == .working && controller.state.shownOutput.isEmpty)
        try await end(run)
        #expect(run.status == .ready && controller.state.shownOutput == "Deixe o botão Salvar de Editor.swift mais claro.")
        #expect(controller.state.outputText == "Deixe o botão mais claro.")
        controller.showTab(deep: false)
        #expect(controller.state.shownOutput == "Deixe o botão mais claro.")
        // Opening the tab again does not ask the AI again.
        controller.showTab(deep: true)
        #expect(controller.state.deep === run && bench.searches == 1)
        #expect(controller.store.history.first?.refinedText == run.text)
    }

    @Test("it starts from the first screen, before any format, and a format after it adds the light version")
    func fromTheFirstScreen() async throws {
        let bench = try Bench(["Deixe o botão Salvar de Editor.swift mais claro."]), controller = make(bench)
        controller.state.stage = .pick
        controller.state.outputText = ""
        controller.openDeep()
        let run = try #require(controller.state.deep)
        #expect(controller.state.stage == .result && controller.state.showsDeep && !controller.state.hasLight)
        try await end(run)
        #expect(controller.state.shownOutput == "Deixe o botão Salvar de Editor.swift mais claro.")
        // Back and again: the same work, not a new one.
        controller.state.stage = .pick
        controller.openDeep()
        #expect(controller.state.deep === run && bench.searches == 1)
        controller.state.stage = .pick
        controller.triggerAdHoc("mais curto")
        #expect(controller.state.deep === run && !controller.state.showsDeep && controller.state.hasLight)
        controller.triggerAdHoc("mais formal")
        #expect(controller.state.deep == nil)
        controller.dismiss()
        // Nothing to refine: it says so and starts nothing.
        controller.state.inputText = " "
        controller.openDeep()
        #expect(controller.state.deep == nil && controller.state.errorText != nil)
    }

    @Test("the first screen shows it", .enabled(if: ProcessInfo.processInfo.environment["REFINE_SHOT"] != nil))
    func picture() async throws {
        let bench = try Bench(["Deixe o botão Salvar de Editor.swift mais claro."]), controller = make(bench)
        controller.state.stage = .pick
        controller.state.outputText = ""
        let view = NSHostingView(rootView: RefinePanelView(controller: controller, store: controller.store, state: controller.state).frame(width: 640, height: 560))
        view.frame = CGRect(x: 0, y: 0, width: 640, height: 560)
        for name in ["pick", "deep"] {
            if name == "deep" { controller.openDeep(); try await end(try #require(controller.state.deep)) }
            try await Task.sleep(for: .milliseconds(300))
            view.layoutSubtreeIfNeeded()
            let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: URL(filePath: try #require(ProcessInfo.processInfo.environment["REFINE_SHOT"])).appending(path: "refinar-\(name).png"))
        }
    }

    @Test("stopped, it gives nothing; the same draft brings the panel back to the work that goes on")
    func stopAndReturn() async throws {
        let bench = try Bench(["x"]), controller = make(bench)
        func seen(_ text: String, _ source: MiniBoxCapturedSelection.Source = .selection) -> Bool {
            controller.returns(to: MiniBoxCapturedSelection(text: text, source: source, sourceAppName: "Xcode", sourceAppPID: 7))
        }
        #expect(!seen("deixa o botão de salvar mais claro"))
        controller.showTab(deep: true)
        #expect(seen("deixa o botão de salvar mais claro ") && seen("o que estava copiado", .clipboard) && !seen("outro texto"))
        let run = try #require(controller.state.deep)
        run.stop()
        try await Task.sleep(for: .milliseconds(80))
        #expect(run.status == .stopped && run.text.isEmpty && !seen("deixa o botão de salvar mais claro"))
        #expect(controller.store.history.isEmpty)
    }

    @Test("it replaces only the words that were selected at the start")
    func sameSelection() {
        let now = MiniBoxCapturedSelection(text: "meu texto\n", source: .selection, sourceAppName: "Xcode", sourceAppPID: 7)
        #expect(RefinePanelController.isSameSelection(now, as: "meu texto", pid: 7))
        #expect(!RefinePanelController.isSameSelection(now, as: "outro", pid: 7) && !RefinePanelController.isSameSelection(now, as: "meu texto", pid: 8))
        #expect(!RefinePanelController.isSameSelection(nil, as: "meu texto", pid: 7))
    }

    @Test("the two apps share the history, and neither erases what the other saved")
    func sharedHistory() throws {
        let defaults = try #require(UserDefaults(suiteName: "refinar-\(UUID().uuidString)"))
        let one = RefineStore(defaults: defaults), other = RefineStore(defaults: defaults)
        func item(_ text: String) -> RefineHistoryItem { RefineHistoryItem(templateName: "t", templateSymbol: "star", sourceAppName: "a", originalText: "o", refinedText: text, engineLabel: "e", elapsedMs: 1) }
        one.recordHistory(item("um"))
        other.recordHistory(item("dois"))
        one.recordHistory(item("três"))
        #expect(RefineStore(defaults: defaults).history.map(\.refinedText) == ["três", "dois", "um"])
    }
}
