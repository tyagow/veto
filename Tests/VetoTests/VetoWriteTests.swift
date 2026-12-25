import SwiftUI
import Testing
@testable import MiniBoxCore
@testable import MiniBoxRefine

@MainActor
struct VetoWriteTests {
    static let draft = "Oi Helena, me confirma o que combinamos?"
    nonisolated static let source = VetoScreen.mail

    static func controller(_ defaults: UserDefaults) -> RefinePanelController {
        RefinePanelController(store: RefineStore(defaults: defaults), presentsPanel: false) { _ in
            RefineContextEngine(finder: MiniBoxPlaceFinder(database: URL(filePath: "/dev/null")), complete: { _,_,_,_ in
                "Helena, a gente renova com a Orbe.\nA taxa cai de 2,9% para 2,3%.\nA economia é de R$ 7.440 por mês.\nEm novembro, a maior queda durou 47 minutos.\nPor isso, queremos uma multa por queda no contrato.\nPodemos confirmar em 45 dias?"
            }, search: { _, question, _, _ in
                #expect(question.contains(source))
                return """
                {"fatos":[
                  {"fato":"2,9%","arquivo":"janela","trecho":"Hoje a taxa é de 2,9%, o que dá R$ 35.960."},
                  {"fato":"2,3%","arquivo":"janela","trecho":"A proposta nova é de 2,3%, ou R$ 28.520."},
                  {"fato":"R$ 7.440","arquivo":"janela","trecho":"São R$ 7.440 a menos por mês, sem mudar nada do nosso lado."},
                  {"fato":"47 minutos","arquivo":"janela","trecho":"Foram 3 em novembro, a maior de 47 minutos"}
                ],"faltou":["Quem assina?"]}
                """
            }, engineLabel: "Teste")
        }
    }

    static func ready(_ controller: RefinePanelController) async throws -> VetoWriteContent {
        let run = try #require(controller.state.deep)
        for _ in 0..<400 where run.status == .working { try await Task.sleep(for: .milliseconds(5)) }
        try #require(run.status == .ready)
        return VetoWriteContent(panel: controller.state, formats: controller.store.templates, choices: [])
    }

    final class Field: RefineReplyField {
        var isAvailable = true
        let pid: pid_t = 71
        let appName = "Mail"
        let previousText = "Oi Helena"
        var text = "Oi Helena"
        func write(_ text: String, hide: () -> Void) async -> Bool {
            hide()
            self.text = text
            return true
        }
        func release() {}
    }

    @Test func readAndPlace() async throws {
        let name = UUID().uuidString, defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let controller = Self.controller(defaults), panel = controller.state
        controller.writeFromReading(draft: Self.draft, source: Self.source, name: "Mail")
        #expect(panel.stage == .result && panel.showsDeep && panel.window == nil)
        #expect(panel.seen?.text == Self.source)
        let reading = VetoWriteContent(panel: panel, formats: [], choices: [])
        #expect(reading.state == .reading("Lendo a janela"))
        let content = try await Self.ready(controller)
        try #require(content.state == .ready && content.proofs.count == 4 && content.marks.count == 4)
        #expect(content.proofs[2].quote.contains("a menos por mês"))
        #expect(content.sentences.contains { $0.text.contains("R$ 7.440 por mês") })
        for (i, mark) in content.marks.enumerated() {
            let sentence = try #require(content.sentences.first { $0.id == mark.sentenceID })
            let matched = String(sentence.text[mark.range])
            #expect(matched.contains(["2,9", "2,3", "7.440", "47"][i]))
            let link = try #require(URL(string: "veto-proof:\(i)"))
            let index = try #require(content.proofIndex(link))
            let proof = content.proofs[index]
            #expect(proof.id == mark.proofID)
            #expect(proof.origin == "janela" && proof.quote.contains(matched))
        }
        #expect(content.unproven == ["45"] && content.sentences.last?.isVeto == true)
        #expect(content.missing.contains("Quem assina?"))
        let field = Field()
        controller.prepareReading(draft: Self.draft, source: Self.source, name: "Mail", field: field)
        _ = try await Self.ready(controller)
        await controller.placeReply(panel.shownOutput) { _ in Issue.record("Só copiou") }
        #expect(field.text == panel.shownOutput && panel.delivery == .placed(71))
        #expect(panel.previousText == "Oi Helena")
        await controller.undoDelivery { pid in
            #expect(pid == 71)
            field.text = panel.previousText
            return true
        }?.value
        #expect(field.text == "Oi Helena" && panel.delivery == nil)
        field.isAvailable = false
        controller.prepareReading(draft: Self.draft, source: Self.source, name: "Mail", field: field)
        _ = try await Self.ready(controller)
        var clipboard = ""
        await controller.placeReply(panel.shownOutput) { clipboard = $0 }
        #expect(field.text == "Oi Helena" && clipboard == panel.shownOutput && panel.delivery == .copied)
    }

    @Test func shortcutWithoutText() async throws {
        let name = UUID().uuidString, defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let controller = RefinePanelController(store: RefineStore(defaults: defaults), presentsPanel: false) { _ in
            throw MiniBoxPi.Failure("Sem IA")
        }
        let panel = controller.state
        controller.prepareWriting(.init(text: "", source: .empty, sourceAppName: "Mail"), window: nil)
        #expect(panel.stage == .result && panel.showsDeep && panel.deep == nil)
        controller.writeAction(.draft(Self.draft), choices: [])
        let run = try #require(panel.deep)
        #expect(run.status == .working && run.draft == Self.draft)
        for _ in 0..<400 where run.status == .working { try await Task.sleep(for: .milliseconds(5)) }
        let content = VetoWriteContent(panel: panel, formats: [], choices: [])
        #expect(content.state == .failed("Sem IA") && content.original == Self.draft)
    }
}

extension VetoScreen {
    @MainActor func writing(_ original: VetoWriteContent) -> VetoWriteContent {
        var copy = original
        copy.unknownProject = self == .escreverSemprojeto
        copy.project = copy.unknownProject ? "Não achei pela janela" : "Contrato da Orbe"
        copy.projects = [.init(id: "orbe", title: "Contrato da Orbe"), .init(id: "login", title: "Login")]
        copy.unproven = []
        copy.sentences.removeLast()
        if self != .escreverFalta { copy.missing = [] }
        switch self {
        case .escreverLendo:
            copy.state = .reading("Lendo os arquivos")
            copy.proofs = []
            copy.marks = []
            copy.sentences = [.init(id: "original", text: copy.original)]
        case .escreverLeve, .escreverSemprojeto:
            copy.original = "oi helena me confirma o que combinamos"
            copy.isLight = self == .escreverLeve
            copy.proofs = []
            copy.marks = []
            copy.sentences = [.init(id: "leve", text: "Oi, Helena. Me confirma o que combinamos?")]
        case .escreverPlano:
            copy.isPlan = true
            copy.origin = "Pensar"
            copy.proofs = []
            copy.marks = []
            copy.original = "Manter a Orbe e preparar o Pix como segunda opção."
            copy.sentences = [.init(id: "plano", text: "Helena, vamos renovar com a Orbe. Se ela cair, oferecemos Pix.")]
        case .escreverColocado: copy.state = .placed
        case .escreverCopiou: copy.state = .copied
        default: break
        }
        return copy
    }
}

extension VetoShiftTests {
    @Test func writeSheets() async throws {
        let name = UUID().uuidString, defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let controller = VetoWriteTests.controller(defaults)
        controller.writeFromReading(draft: VetoWriteTests.draft, source: VetoWriteTests.source, name: "Mail")
        let content = try await VetoWriteTests.ready(controller)
        var largest: CGFloat = 0, comparisons = 0
        for screen in VetoScreen.allCases where screen.rawValue.hasPrefix("escrever") {
            let draft = screen.writing(content)
            let page: VetoWritePage = switch screen {
            case .escrever: .proof(2)
            case .escreverFalta: .missing(0)
            case .escreverFormato: .format
            case .escreverSemprojeto: .projects
            default: .base
            }
            for (w,h) in VetoSheetLayoutTests.screens {
                for scale in VetoSheetLayoutTests.scales {
                    for dark in [false, true] {
                        try autoreleasepool {
                            let state = controller.state
                            state.writePage = page
                            let view = VetoWriteSheet(draft, page: Bindable(state).writePage) { _ in }
                            let window = VetoTestWindow(view, screen: CGSize(width: w, height: h), form: .meia, scale: scale, dark: dark)
                            defer { window.window.contentView = nil }
                            try window.transition { _ in }
                            try window.photo(screen.rawValue)
                            if page != .base { try window.transition(opening: true) { if $0 == 1 { state.writePage = .base } } }
                            largest = max(largest, window.shift)
                            comparisons += window.comparisons
                        }
                        await Task.yield()
                    }
                }
            }
        }
        #expect(comparisons > 0)
        print("Escrever · \(largest) pt · \(comparisons) comparações")
    }
}
